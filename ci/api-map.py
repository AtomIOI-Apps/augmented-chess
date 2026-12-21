#!/usr/bin/env python3
"""Emit a compact public API signature map for ChessCore and AppCore.

Replaces manually maintained API cheat sheets and prevents re-reading full
implementation files just to recall property/method names.

Usage:
  python3 ci/api-map.py                # both packages
  python3 ci/api-map.py AppCore        # single package
  python3 ci/api-map.py MatchController # filter by type/file substring
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TYPE_RE = re.compile(
    r'^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+'
    r'(?:final\s+|indirect\s+)?(struct|class|enum|protocol|actor|extension)\s+([^{]+)'
)
MEMBER_RE = re.compile(
    r'^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+'
    r'(?:static\s+|class\s+|override\s+|mutating\s+|nonisolated\s+|async\s+)*'
    r'(func|init|var|let|subscript|typealias)\b(.+)'
)
CASE_RE = re.compile(r'^\s*(?:indirect\s+)?case\s+(.+)')


def clean_sig(line: str) -> str:
    s = line.strip()
    # Strip trailing inline body `{ ... }` while preserving property `{ get }` / `{ get set }`
    if '{' in s:
        head, tail = s.split('{', 1)
        tail_s = tail.strip()
        if tail_s in ('get }', 'get set }', 'get', 'get set'):
            s = head.strip() + ' { ' + tail_s.replace('}', '').strip() + ' }'
        else:
            s = head.strip()
    # Strip default value assignment noise only if very long
    s = re.sub(r'\s+', ' ', s)
    return s


def parse_file(path: Path) -> list[str]:
    out: list[str] = []
    lines = path.read_text(encoding='utf-8').splitlines()
    in_public_enum = False
    enum_depth = 0
    brace_depth = 0

    for raw in lines:
        stripped = raw.strip()
        if stripped.startswith('//') or stripped.startswith('/*') or stripped.startswith('*'):
            continue

        tm = TYPE_RE.match(raw)
        if tm:
            kind, rest = tm.group(1), clean_sig(tm.group(2))
            out.append(f"{kind} {rest}")
            if kind == 'enum':
                in_public_enum = True
                enum_depth = brace_depth + raw.count('{') - raw.count('}')
        else:
            mm = MEMBER_RE.match(raw)
            if mm:
                sig = clean_sig(raw)
                # Remove leading public/open for compactness
                sig = re.sub(r'^(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+', '', sig)
                out.append(f"  {sig}")
            elif in_public_enum and brace_depth == enum_depth:
                cm = CASE_RE.match(raw)
                if cm:
                    out.append(f"  case {clean_sig(cm.group(1))}")

        brace_depth += raw.count('{') - raw.count('}')
        if in_public_enum and brace_depth < enum_depth:
            in_public_enum = False

    return out


def main() -> None:
    arg = sys.argv[1] if len(sys.argv) > 1 else ''
    summary_only = (arg == '')
    flt = '' if arg in ('', '--all') else arg.lower()
    packages = ['ChessCore', 'AppCore']
    if flt in ('chesscore', 'appcore'):
        packages = [p for p in packages if p.lower() == flt]
        flt = ''

    for pkg in packages:
        src_dir = ROOT / pkg / 'Sources'
        if not src_dir.exists():
            continue
        pkg_lines: list[str] = []
        for swift_file in sorted(src_dir.rglob('*.swift')):
            if any('TestSupport' in part for part in swift_file.parts):
                continue
            items = parse_file(swift_file)
            if not items:
                continue
            if flt and flt not in swift_file.name.lower() and not any(flt in l.lower() for l in items):
                continue
            rel = swift_file.relative_to(ROOT)
            if summary_only:
                types = [l for l in items if not l.startswith('  ')]
                if types:
                    pkg_lines.append(f"{rel}: {', '.join(types)}")
            else:
                pkg_lines.append(f"# {rel}")
                pkg_lines.extend(items)
        if pkg_lines:
            print(f"=== {pkg} ===")
            print('\n'.join(pkg_lines))
    if summary_only:
        print('\n# Pass a type/file name (e.g. MatchController, Models) or --all for member signatures.')


if __name__ == '__main__':
    main()
