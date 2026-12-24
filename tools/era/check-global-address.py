#!/usr/bin/env python3
"""No `0x..._b` address literal in a GLOBAL initializer (v22, Claude 24 Dec 21:05).

    python tools\\era\\check-global-address.py

`0x5BCC20_b` is an operator that adds the module's base address, which main() sets before the
components' post_load runs. In a NAMESPACE-SCOPE initializer the operator runs during static
initialization, before the base is known, so the value is the raw RVA: the loader then says
"Unable to create hook at location: 00000000005BCC20" and the hook does nothing (integration 7/8
stalled at every start because of exactly one such line in fatal_box.cpp).

Rule: a `_b` literal is allowed inside a function body only. This checks every .cpp/.hpp under
src\\client and reports each occurrence that is at namespace/class scope.
"""
import glob
import io
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(REPO, 'src', 'client')
OUT = r'F:\hmw-workspace\reports\ERA\global-address.tsv'

ADDRESS = re.compile(r'0x[0-9A-Fa-f]+\s*_b\b')
NOT_A_FUNCTION = re.compile(r'\b(namespace|class|struct|union|enum)\b')


def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), text, flags=re.S)
    text = re.sub(r'//[^\n]*', '', text)
    return text


def global_addresses(path):
    """returns [(line, text)] of _b literals that are NOT inside a function body"""
    text = strip_comments(io.open(path, encoding='utf-8', errors='replace').read())

    hits = []
    # stack of booleans: True = the brace opened a function body
    stack = []
    pending = []            # text since the last ; { } - decides what the next { opens
    line = 1
    i = 0
    n = len(text)

    def current_is_function():
        return any(stack)

    while i < n:
        ch = text[i]
        if ch == '\n':
            line += 1
            i += 1
            continue
        if ch == '{':
            header = ''.join(pending).strip()
            is_function = (')' in header and '(' in header and not NOT_A_FUNCTION.search(header)
                           and '=' not in header.split('(')[0])
            stack.append(is_function)
            pending = []
            i += 1
            continue
        if ch == '}':
            if stack:
                stack.pop()
            pending = []
            i += 1
            continue
        if ch == ';':
            pending = []
            i += 1
            continue

        match = ADDRESS.match(text, i)
        if match and not current_is_function():
            start = text.rfind('\n', 0, i) + 1
            end = text.find('\n', i)
            snippet = text[start:end if end >= 0 else n].strip()
            hits.append((line, snippet))
            i = match.end()
            continue

        if match:
            i = match.end()
            continue

        pending.append(ch)
        i += 1

    return hits


def main():
    files = []
    for pattern in ('**/*.cpp', '**/*.hpp'):
        files.extend(glob.glob(os.path.join(SRC, pattern), recursive=True))

    # self-test: the checker must catch the exact bug of fatal_box.cpp (a namespace-scope `_b`) and
    # must not report an address taken inside a function
    sample = os.path.join(r'F:\hmw-workspace\tmp', 'global-address-selftest.cpp')
    os.makedirs(os.path.dirname(sample), exist_ok=True)
    io.open(sample, 'w', encoding='utf-8', newline='\n').write(
        'namespace a\n{\n\tnamespace\n\t{\n\t\tauto bad = 0x5BCC20_b;\n'
        '\t\tvoid good()\n\t\t{\n\t\t\thook.create(0x504660_b, stub);\n\t\t}\n\t}\n}\n')
    selftest = global_addresses(sample)
    selftest_ok = len(selftest) == 1 and '5BCC20' in selftest[0][1]
    os.remove(sample)

    rows = []
    offenders = 0
    scanned = 0
    for path in sorted(files):
        rel = os.path.relpath(path, REPO)
        text = io.open(path, encoding='utf-8', errors='replace').read()
        if not ADDRESS.search(text):
            continue
        scanned += 1
        hits = global_addresses(path)
        for line, snippet in hits:
            offenders += 1
            rows.append((rel, line, 'FAIL', snippet[:120]))

    # v24 (REPLY-CRASH-9): the fatal box must NOT detour anything inside the game image - Arxan's
    # integrity check found the 0x5BCC20 detour and killed the process right after post_load
    # (game+0x11776FA6). It hooks MessageBoxA / MessageBoxW of user32.dll instead.
    fatal = os.path.join(SRC, 'component', 'fatal_box.cpp')
    if os.path.isfile(fatal):
        text = strip_comments(io.open(fatal, encoding='utf-8', errors='replace').read())
        has_image_hook = ADDRESS.search(text) is not None
        has_api_hook = 'MessageBoxA' in text and 'MessageBoxW' in text
        rows.append(('src/client/component/fatal_box.cpp', 0,
                     'FAIL' if has_image_hook or not has_api_hook else 'PASS',
                     'no game-image address; MessageBoxA/W of user32' if not has_image_hook and has_api_hook
                     else ('a game-image address is back in fatal_box' if has_image_hook
                           else 'the MessageBoxA/W hooks are missing')))
        offenders += 1 if has_image_hook or not has_api_hook else 0

    lines = ['# no _b address literal in a global initializer (tools\\era\\check-global-address.py)',
             '# file\tline\tstate\tcode']
    lines += ['%s\t%d\t%s\t%s' % row for row in rows]
    lines.append('# %d FAIL over %d file(s) with _b literals, self-test %s' % (
        offenders, scanned, 'PASS' if selftest_ok else 'FAIL'))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        print('%-46s %5d  %s' % (row[0], row[1], row[3]))
    print('self-test %s (the fatal_box pattern is caught, a function-scope literal is not)'
          % ('PASS' if selftest_ok else 'FAIL'))
    print('%d global initializer(s) with _b over %d file(s) -> %s' % (offenders, scanned, OUT))
    return 0 if not offenders and selftest_ok else 1


if __name__ == '__main__':
    raise SystemExit(main())
