#!/usr/bin/env bash
# Fast local preflight before pushing to macOS CI:
#   1) Parse-check all App/ Swift files on Linux (catches syntax errors in <1s)
#   2) Static guard checks (known RealityKit footguns & public-repo hygiene)
#   3) Run ChessCore, MatchLink and AppCore unit tests with a scratch dir outside the repo
#   4) With --referee, also build and test the Referee server package (slow the first time)
#
# Usage: ci/preflight.sh [--app-only] [--filter <Regex>] [--no-tests] [--referee]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_ONLY=0
NO_TESTS=0
REFEREE=0
FILTER=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-only) APP_ONLY=1; shift ;;
    --no-tests) NO_TESTS=1; shift ;;
    --referee)  REFEREE=1; shift ;;
    --filter)   FILTER="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

SWIFT="${SWIFT_BIN:-$(command -v swift || true)}"
SWIFTC="${SWIFTC_BIN:-$(dirname "$SWIFT")/swiftc}"
if [[ -z "$SWIFT" || ! -x "$SWIFT" ]]; then
  echo "error: swift not found on PATH (set SWIFT_BIN or prepend Swift 6.4+ to PATH)" >&2
  exit 1
fi

# 1. Parse-check App/ Swift sources + standalone ci/*.swift scripts (no iOS SDK required)
mapfile -t APP_FILES < <(find App/Sources App/UITests -name '*.swift' -type f | sort)
T0=$(date +%s%3N)
"$SWIFTC" -parse "${APP_FILES[@]}"
for script in ci/*.swift; do
  [[ -f "$script" ]] && "$SWIFTC" -parse "$script"
done
T1=$(date +%s%3N)
echo "[ok] swiftc -parse: ${#APP_FILES[@]} App + ci Swift files ($((T1 - T0)) ms)"

# 2. Lightweight static footgun checks
if grep -rn 'TextureResource\.generate(' App/Sources >/dev/null 2>&1; then
  echo "error: deprecated TextureResource.generate(...) found; use TextureResource(image:withName:options:)" >&2
  grep -rn 'TextureResource\.generate(' App/Sources >&2
  exit 1
fi
if grep -rnE --exclude=preflight.sh '/mnt/vault/|/root/\.secrets/' App/ AppCore/Sources/ ChessCore/Sources/ MatchLink/Sources/ Referee/Sources/ ci/ >/dev/null 2>&1; then
  echo "error: local host path found in tracked source directory" >&2
  exit 1
fi
echo "[ok] static checks passed"

# Shader syntax and types, compiled as C++ (clang ships with the Swift toolchain)
if PATH="$(dirname "$SWIFT"):$PATH" command -v clang++ >/dev/null; then
  PATH="$(dirname "$SWIFT"):$PATH" python3 ci/shader-check/run.py
  echo "[ok] GardenFloor.metal compiles as C++"
fi

if [[ $NO_TESTS -eq 1 ]]; then
  exit 0
fi

# 3. SwiftPM unit tests using out-of-tree scratch dir (keeps .build/ out of repo)
SCRATCH_ROOT="${SWIFT_SCRATCH_ROOT:-${TMPDIR:-/tmp}/augmented-chess-swift-build}"
mkdir -p "$SCRATCH_ROOT"

run_pkg_tests() {
  local pkg="$1"
  shift
  local t0 t1 out rc=0
  t0=$(date +%s)
  local scratch="$SCRATCH_ROOT/$pkg"
  # The server's dependencies are big; REFEREE_SCRATCH reuses an existing build of them.
  if [[ $pkg == Referee && -n "${REFEREE_SCRATCH:-}" ]]; then scratch="$REFEREE_SCRATCH"; fi
  out=$("$SWIFT" test --package-path "$pkg" --scratch-path "$scratch" "$@" 2>&1) || rc=$?
  t1=$(date +%s)
  if [[ $rc -ne 0 ]]; then
    echo "[fail] $pkg tests ($((t1 - t0))s):" >&2
    echo "$out" | grep -E 'error:|warning:|XCTAssert|Test Case.*failed|Executed .* tests' | tail -40 >&2
    return $rc
  fi
  local summary
  summary=$(echo "$out" | grep -E 'Executed .* tests' | tail -1 || true)
  echo "[ok] $pkg ($((t1 - t0))s): ${summary:-passed}"
}

if [[ $APP_ONLY -eq 0 && -z "$FILTER" ]]; then
  run_pkg_tests ChessCore
  run_pkg_tests MatchLink
fi
if [[ -n "$FILTER" ]]; then
  run_pkg_tests AppCore --filter "$FILTER"
else
  run_pkg_tests AppCore
fi
if [[ $REFEREE -eq 1 ]]; then
  run_pkg_tests Referee
fi
