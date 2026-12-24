#!/usr/bin/env python3
"""No new field on a MODULE table (v22 point 8).

    python tools\\era\\check-lua-module-writes.py

`LUI.FlowManager` and `LUI.CacDataProvider` are Lua 5.1 `module()` tables: writing a NEW field on them
raises "LUI Error: Tried to create module variable" at load time (ui_script_load.log, integration 8).
Flags have to go in with `rawset` (and come back with `rawget`).

This check reports a direct `LUI.<table>.__mwx... =` assignment in any of our ui_scripts.
"""
import glob
import io
import os
import re

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPTS = os.path.join(REPO, 'data', 'mwx', 'ui_scripts')
OUT = r'F:\hmw-workspace\reports\ERA\lua-module-writes.tsv'

MODULE_TABLES = ('LUI.FlowManager', 'LUI.CacDataProvider')
ASSIGN = re.compile(r'(%s)\s*\.\s*([A-Za-z_]\w*)\s*=' % '|'.join(re.escape(t) for t in MODULE_TABLES))


def main():
    rows = []
    files = glob.glob(os.path.join(SCRIPTS, '**', '*.lua'), recursive=True)
    for path in sorted(files):
        rel = os.path.relpath(path, REPO)
        for number, line in enumerate(io.open(path, encoding='utf-8', errors='replace'), 1):
            code = line.split('--')[0]
            for match in ASSIGN.finditer(code):
                field = match.group(2)
                # replacing an EXISTING function (RequestAddMenu, GetRestricted) is fine; only a NEW
                # field raises, and ours are all named __mwx*
                if not field.startswith('__mwx'):
                    continue
                rows.append((rel, number, match.group(1), field, code.strip()[:100]))

    lines = ['# no new field on a module table (tools\\era\\check-lua-module-writes.py)',
             '# file\tline\ttable\tfield\tcode']
    lines += ['%s\t%d\t%s\t%s\t%s' % row for row in rows]
    lines.append('# %d direct assignment(s) over %d script(s); use rawset/rawget' % (len(rows), len(files)))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        print('%-46s %4d  %s.%s' % (row[0], row[1], row[2], row[3]))
    print('%d direct module-table assignment(s) -> %s' % (len(rows), OUT))
    return 1 if rows else 0


if __name__ == '__main__':
    raise SystemExit(main())
