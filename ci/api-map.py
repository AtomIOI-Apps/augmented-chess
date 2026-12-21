#!/usr/bin/env python3
"""Emit a compact public API signature map for ChessCore and AppCore.

Replaces manually maintained API cheat sheets and prevents re-reading full
implementation files just to recall property/method names.

Usage:
  python3 ci/api-map.py                # both packages
  python3 ci/api-map.py AppCore        # single package
  python3 ci/api-map.py MatchController # filter by type/file substring
  python3 ci/api-map.py App             # App/ (SwiftUI) type index
  python3 ci/api-map.py App DraftStyle  # App/ members (line-numbered) in files mentioning a name
  python3 ci/api-map.py --outline MatchView          # MARKs, members, @State, accessibility ids + line numbers
  python3 ci/api-map.py --body MatchView bottomHUD   # one declaration's full body, line-numbered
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


APP_DECL_RE = re.compile(
    r'^(\s*)(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|public|internal|static|override|mutating|nonisolated)\s+)*'
    r'(struct|class|enum|extension|protocol|func|init|var|let)\b\s*([^\n{=]*)'
)


def app_items(path: Path, outline: bool) -> list[str]:
    """Line-numbered map of an App/ SwiftUI file (types are internal there, so no `public`).

    Default: types, stored inputs (non-private top-level let/var) and func/`some View` members.
    outline=True also adds `// MARK:` lines and accessibility identifiers.
    """
    out: list[str] = []
    depth = 0
    for n, raw in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
        s = raw.strip()
        if outline and s.startswith('// MARK:'):
            out.append(f"{n:5}  {s}")
        elif outline and 'accessibilityIdentifier(' in s:
            ident = s.split('accessibilityIdentifier(', 1)[1].rsplit(')', 1)[0]
            out.append(f"{n:5}      id {ident}")
        elif not s.startswith('//'):
            m = APP_DECL_RE.match(raw)
            if m and depth <= 1:
                kind, rest = m.group(2), re.sub(r'\s+', ' ', m.group(3)).strip()
                is_private = re.search(r'\b(private|fileprivate)\b', raw.split(kind, 1)[0]) is not None
                keep = (kind in ('struct', 'class', 'enum', 'extension', 'protocol', 'func', 'init')
                        or (kind in ('var', 'let') and ('some View' in raw or (depth == 1 and not is_private)))
                        or (kind in ('var', 'let') and depth == 1 and '@State' in raw and outline))
                if keep:
                    pad = '' if depth == 0 else '  '
                    priv = 'private ' if is_private and kind not in ('struct', 'class', 'enum') else ''
                    out.append(f"{n:5}  {pad}{priv}{kind} {rest}".rstrip())
        depth += raw.count('{') - raw.count('}')
    return out


def find_file(name: str) -> Path:
    p = (ROOT / name)
    if p.is_file():
        return p
    hits = [f for f in ROOT.rglob('*.swift') if f.name == name or f.stem == name]
    hits = [f for f in hits if '.build' not in f.parts]
    if len(hits) != 1:
        sys.exit(f"api-map: '{name}' matched {len(hits)} files: {[str(h.relative_to(ROOT)) for h in hits]}")
    return hits[0]


def print_body(path: Path, symbol: str) -> None:
    """Print one declaration (func/var/struct/init) and its brace-matched body, with line numbers."""
    lines = path.read_text(encoding='utf-8').splitlines()
    pat = re.compile(rf'\b(func|var|let|struct|class|enum|case)\s+{re.escape(symbol)}\b|\binit\b' if symbol == 'init'
                     else rf'\b(func|var|let|struct|class|enum)\s+{re.escape(symbol)}\b')
    starts = [i for i, l in enumerate(lines) if pat.search(l) and not l.strip().startswith('//')]
    if not starts:
        sys.exit(f"api-map: no declaration '{symbol}' in {path.relative_to(ROOT)}")
    for start in starts:
        depth, opened, end = 0, False, start
        for j in range(start, len(lines)):
            depth += lines[j].count('{') - lines[j].count('}')
            opened = opened or '{' in lines[j]
            end = j
            if opened and depth <= 0:
                break
            if not opened and j > start + 3:
                break
        print(f"# {path.relative_to(ROOT)}:{start + 1}-{end + 1}")
        for k in range(start, end + 1):
            print(f"{k + 1:5}| {lines[k]}")


def app_main(args: list[str]) -> None:
    if args and args[0] == '--outline':
        path = find_file(args[1])
        print(f"# {path.relative_to(ROOT)} ({len(path.read_text(encoding='utf-8').splitlines())} lines)")
        print('\n'.join(app_items(path, outline=True)))
        return
    if args and args[0] == '--body':
        print_body(find_file(args[1]), args[2])
        return
    flt = args[1].lower() if len(args) > 1 else ''
    for f in sorted((ROOT / 'App').rglob('*.swift')):
        rel = f.relative_to(ROOT)
        items = app_items(f, outline=False)
        if flt and flt not in f.name.lower() and not any(flt in l.lower() for l in items):
            continue
        if not flt:
            types = [l.split(None, 1)[1] for l in items if re.match(r'\s*\d+\s{2}(struct|class|enum)\b', l)]
            if types:
                print(f"{rel}: {', '.join(t.split(':')[0] for t in types)}")
        else:
            print(f"# {rel}")
            print('\n'.join(items))


def main() -> None:
    if len(sys.argv) > 1 and (sys.argv[1] in ('App', '--outline', '--body')):
        app_main(sys.argv[1:])
        return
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
