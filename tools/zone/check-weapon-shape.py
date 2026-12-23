"""Check a converted AW->H1 weapon def against the stock H1 template (DAY5-MODES, item 3).

The H1 weapon reader takes back exactly the shape x64-zt dumps from an H1 zone, so the converted
def must have the template's field set, the template's JSON type for every field, the template's
keys inside every dict, and no null where the template has an object or an array. This is the
offline gate before a zone build.

usage: python check-weapon-shape.py <converted.json> <template.json>
"""
import json
import io
import sys


def load(path):
    return json.load(io.open(path, encoding='utf-8-sig'))


def walk(problems, path, want, have):
    if isinstance(want, dict):
        if not isinstance(have, dict):
            problems.append('%s: %s instead of an object' % (path, type(have).__name__))
            return
        missing = sorted(set(want) - set(have))
        if missing:
            problems.append('%s: %d missing key(s): %s' % (path, len(missing), ' '.join(missing[:6])))
        for key in want:
            if key in have:
                walk(problems, '%s.%s' % (path, key), want[key], have[key])
        return
    if isinstance(want, list):
        if have is None:
            problems.append('%s: null instead of an array' % path)
        elif not isinstance(have, list):
            problems.append('%s: %s instead of an array' % (path, type(have).__name__))
        return
    if isinstance(want, bool):
        if not isinstance(have, bool):
            problems.append('%s: %r instead of a bool' % (path, have))
        return
    if isinstance(want, (int, float)):
        if not isinstance(have, (int, float)) or isinstance(have, bool):
            problems.append('%s: %r instead of a number' % (path, have))
        return
    if isinstance(want, str):
        if not isinstance(have, str):
            problems.append('%s: %r instead of a string' % (path, have))


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    have = load(sys.argv[1])
    want = load(sys.argv[2])
    problems = []
    missing = sorted(set(want) - set(have))
    extra = sorted(set(have) - set(want))
    if missing:
        problems.append('%d field(s) of the template are missing: %s' % (len(missing), ' '.join(missing)))
    if extra:
        problems.append('%d field(s) the template does not have: %s' % (len(extra), ' '.join(extra)))
    for key in want:
        if key in have:
            walk(problems, key, want[key], have[key])
    name = have.get('szInternalName')
    if name != sys.argv[1].replace('\\', '/').rsplit('/', 1)[-1][:-5]:
        problems.append('szInternalName is %r, not the file name' % name)
    if problems:
        for problem in problems[:40]:
            print('FAIL ' + problem)
        print('%d problem(s)' % len(problems))
        return 1
    print('OK %s: %d fields, same shape as %s, name %s'
          % (sys.argv[1].rsplit('\\', 1)[-1], len(have), sys.argv[2].rsplit('\\', 1)[-1], name))
    return 0


if __name__ == '__main__':
    sys.exit(main())
