#!/usr/bin/env python3
"""Check the test-mode missing-asset log against the approved removal list.

PT-FIX-3 item 7 (hard rule): a removed asset must not be missed at runtime. The client writes every
default-asset fallback to `mwx-logs\\missing-assets.log` in test mode (`type,name`); this intersects
it with `tools\\zone\\removals-approved.txt` and fails when a *removed* name is in the log. Other
entries are pre-existing gaps of the loaded content (e.g. the depot/loot UI assets HMW keeps in a zone
we do not ship), listed separately so they are visible but do not mask a removal regression.

    python check-missing-log.py --log <GAME>\\mwx-logs\\missing-assets.log [--removals <list>]
"""
import argparse
import os
import sys


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument('--log', required=True)
    ap.add_argument('--removals', default='')
    args = ap.parse_args(argv)

    repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    removals_file = args.removals or os.path.join(repo, 'tools', 'zone', 'removals-approved.txt')
    approved = set()
    if os.path.isfile(removals_file):
        for line in open(removals_file, encoding='utf-8', errors='replace'):
            if line.strip() and not line.startswith('//'):
                approved.add(line.split('\t')[0].strip())

    entries = []
    if os.path.isfile(args.log):
        for line in open(args.log, encoding='utf-8', errors='replace'):
            line = line.strip()
            if not line:
                continue
            name = line.split(',', 1)[1] if ',' in line else line
            entries.append((line, name))

    removed_hits = [(l, n) for l, n in entries if n in approved]
    other = [(l, n) for l, n in entries if n not in approved]

    print('missing-asset log: %d entr(ies), %d removed-name hit(s), %d other' % (len(entries), len(removed_hits), len(other)))
    for l, _ in removed_hits[:20]:
        print('  REMOVED BUT MISSED: %s' % l)
    if other:
        groups = {}
        for l, _ in other:
            groups[l.split(',')[0]] = groups.get(l.split(',')[0], 0) + 1
        print('  other (pre-existing) by type: %s' % ', '.join('%s=%d' % kv for kv in sorted(groups.items())))
        print('  first 5: %s' % ', '.join(l for l, _ in other[:5]))
    return 1 if removed_hits else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
