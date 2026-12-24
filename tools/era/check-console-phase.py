#!/usr/bin/env python3
"""No console:: call in a post_load or a component constructor (v25, Claude 24 Dec 22:02).

    python tools\\era\\check-console-phase.py

The console component creates its printf detour in its **post_unpack**. A line logged from another
component's `post_load` (or from its constructor) therefore went through an EMPTY detour - a call
through a null pointer, the start crash of integration 10b / 10c
(`mwx!console::dispatch_message <- console::print <- component_loader::post_load`).

Both ends are guarded now (console::print and utils::hook::detour::invoke check for a missing original),
but a console:: call in that phase is still wrong: the line goes nowhere. Log in post_unpack instead.
"""
import glob
import io
import os
import re

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(REPO, 'src', 'client')
OUT = r'F:\hmw-workspace\reports\ERA\console-phase.tsv'

FUNCTIONS = (
    re.compile(r'void\s+post_load\s*\(\s*\)\s*(?:override)?\s*\{'),
    re.compile(r'\bcomponent\s*\(\s*\)\s*\{'),
)


def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), text, flags=re.S)
    return re.sub(r'//[^\n]*', '', text)


def body_of(text, open_brace):
    depth = 0
    for i in range(open_brace, len(text)):
        if text[i] == '{':
            depth += 1
        elif text[i] == '}':
            depth -= 1
            if depth == 0:
                return text[open_brace:i + 1], text.count('\n', 0, open_brace) + 1
    return text[open_brace:], text.count('\n', 0, open_brace) + 1


def main():
    rows = []
    files = []
    for pattern in ('**/*.cpp',):
        files.extend(glob.glob(os.path.join(SRC, pattern), recursive=True))

    for path in sorted(files):
        rel = os.path.relpath(path, REPO)
        text = strip_comments(io.open(path, encoding='utf-8', errors='replace').read())
        for regex in FUNCTIONS:
            for match in regex.finditer(text):
                open_brace = text.find('{', match.start())
                body, first_line = body_of(text, open_brace)
                for offset, line in enumerate(body.split('\n')):
                    if 'console::' in line:
                        rows.append((rel, first_line + offset, line.strip()[:110]))

    lines = ['# console:: in a post_load / component constructor (tools\\era\\check-console-phase.py)',
             '# file\tline\tcode']
    lines += ['%s\t%d\t%s' % row for row in rows]
    lines.append('# %d call(s); the console exists from post_unpack on' % len(rows))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        print('%-46s %5d  %s' % row)
    print('%d console:: call(s) in post_load/constructor -> %s' % (len(rows), OUT))
    return 1 if rows else 0


if __name__ == '__main__':
    raise SystemExit(main())
