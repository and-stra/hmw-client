"""Candidate target techsets for the light gaps (DAY6-MODES item 1).

For a techset name that the built zone takes from a tree without TECHNIQUE_LIT_SPOT / LIT_OMNI,
list the techset names of the same family that DO have the technique in the copy the build would
use (the first tree in x64zt's search order), so an override line can be written.

usage: python techset-targets.py <substring> [<substring> ...]
"""
import glob
import io
import json
import os
import sys

GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
PATHS = os.path.join(GAME, 'zonetool_paths')


def load(path):
    try:
        return json.load(io.open(path, encoding='utf-8-sig', errors='replace'))
    except Exception:
        return None


def table():
    out = {}
    for root in sorted(glob.glob(os.path.join(PATHS, '*', 'dumped_techsets'))):
        tree = os.path.basename(os.path.dirname(root))
        for name in sorted(os.listdir(root)):
            if not name.endswith('.techset.json'):
                continue
            key = name[:-len('.techset.json')]
            if key in out:
                continue  # the first tree is the one the build takes
            tech = load(os.path.join(root, name))
            if not tech:
                continue
            techniques = tech.get('techniques') or {}
            out[key] = (tree, bool(techniques.get('TECHNIQUE_LIT_SPOT')),
                        bool(techniques.get('TECHNIQUE_LIT_OMNI')))
    return out


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    ts = table()
    for needle in sys.argv[1:]:
        hits = [(n, v) for n, v in ts.items() if needle in n]
        both = [(n, v) for n, v in hits if v[1] and v[2]]
        print('%s: %d name(s), %d with LIT_SPOT+LIT_OMNI' % (needle, len(hits), len(both)))
        for name, (tree, spot, omni) in sorted(both)[:12]:
            print('   %-56s %s%s  (%s)' % (name, 'SPOT ' if spot else '     ', 'OMNI' if omni else '', tree))
        if not both:
            for name, (tree, spot, omni) in sorted(hits)[:6]:
                print('   (none both) %-48s SPOT %d OMNI %d (%s)' % (name, spot, omni, tree))
    return 0


if __name__ == '__main__':
    sys.exit(main())
