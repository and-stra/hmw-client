"""Drop the stale state bits of a material whose techset was remapped after the dump (DAY-SIDE 4).

`wawport`/the H1 stage writes `techsets/state/<techset>/<material group>/<material>.statebits`
(+ `.statebitsmap`) under the techset the material had at dump time. `fix-waw-materials.py
--only-fallbacks` later rewrites `techniqueSet->name` for the materials that were on a `2d` fallback
(the 11 camo-net/eye/gore materials of the four WaW armies). Their old `2d` state bits do not fit the
new techset ("referencing more statebit entries than it has"), so the build has to take a sibling
material's state bits from the *same* techset (x64zt `parse_statebits` fallback, which is what every
ported WaW map does).

This deletes only those stale pairs - a material whose state bits sit under its current techset is
left alone, and a material with no sibling in the new techset is reported (the build would fail).

    python tools\\waw-port\\fix-waw-statebits.py --tree <build tree> [--write]
"""
import argparse
import glob
import io
import json
import os
import sys

REPORT_ONLY_MISSING = True


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--tree', action='append', required=True)
    ap.add_argument('--write', action='store_true')
    args = ap.parse_args()
    for tree in args.tree:
        state_root = os.path.join(tree, 'techsets', 'state')
        if not os.path.isdir(state_root):
            print('%s: no techsets/state' % tree)
            continue
        owner = {}
        for path in glob.glob(os.path.join(state_root, '**', '*.statebits'), recursive=True):
            techset = os.path.relpath(path, state_root).split(os.sep)[0]
            owner.setdefault(os.path.basename(path)[:-len('.statebits')], set()).add(techset)
        dropped = stale = 0
        for path in glob.glob(os.path.join(tree, 'materials', '**', '*.json'), recursive=True):
            try:
                doc = json.load(io.open(path, encoding='utf-8', errors='replace'))
            except ValueError:
                continue
            name = doc.get('name')
            techset = doc.get('techniqueSet->name')
            if not name or not techset:
                continue
            group, material = name.split('/')[0], name.split('/')[-1]
            techsets = owner.get(material, set())
            if techset not in techsets:
                print('  %s has no state bits under %s (has: %s)' % (material, techset, ', '.join(sorted(techsets)) or '-'))
                continue
            if len(techsets) == 1:
                continue
            target_dir = os.path.join(state_root, techset, group)
            for suffix in ('.statebits', '.statebitsmap'):
                target = os.path.join(target_dir, material + suffix)
                if not os.path.exists(target):
                    continue
                dropped += 1
                stale += 1
                if args.write:
                    os.remove(target)
                print('  drop %s/%s%s (also under %s)' % (techset, material, suffix,
                                                          ', '.join(sorted(techsets - {techset}))))
        print('%s: %d stale state file(s) %s' % (tree, dropped, 'dropped' if args.write else 'to drop'))
    return 0


if __name__ == '__main__':
    sys.exit(main())
