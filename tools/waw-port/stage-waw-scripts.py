"""Put a ported map's scripts where the H1 build reads them (WAW-PILOT-1-17 items 3 and 4).

The build tree is the dump (`zonetool\\<map>\\` for the tester, `dump\\<map>` in the pipeline), and
the zone_source csv lists the scripts as `rawfile` rows. x64zt's `generatecsv` writes a script row
commented out (`#rawfile,...`) when the file is not in the tree, and a commented row is not built:
that is why `maps/createfx/mp_waw_dome_fx` failed to link with "unknown script" while the main map
script (copied loose into `GAME\\mwx\\maps\\mp`) worked.

So, from the generated scripts dir:

    scripts\\mp\\<file>                  -> <dump>\\maps\\mp\\<file>
    scripts\\mp\\createfx\\<file>        -> <dump>\\maps\\createfx\\<file>
    scripts\\mp\\createart\\<file>       -> <dump>\\maps\\createart\\<file>
    scripts\\<map>.arena                -> <dump>\\<map>   (the `rawfile,<map>` row of the MW3 ports)

    python tools\\waw-port\\stage-waw-scripts.py --dump <dump\\map> --scripts <scripts dir> [--dry]
"""
import argparse
import os
import shutil


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dump', required=True)
    ap.add_argument('--scripts', required=True)
    ap.add_argument('--map', help='default the dump folder name')
    ap.add_argument('--dry', action='store_true')
    args = ap.parse_args()

    dump = os.path.abspath(args.dump)
    scripts = os.path.abspath(args.scripts)
    map_name = args.map or os.path.basename(dump)

    copies = []
    # the scripts dir mirrors maps\ (mp\, createfx\, createart\)
    for root, _, files in os.walk(scripts):
        for f in files:
            source = os.path.join(root, f)
            if source == os.path.join(scripts, map_name + '.arena'):
                continue
            target = os.path.join(dump, 'maps', os.path.relpath(source, scripts))
            copies.append((source, target))
    arena = os.path.join(scripts, map_name + '.arena')
    if os.path.isfile(arena):
        copies.append((arena, os.path.join(dump, map_name)))

    for source, target in copies:
        if args.dry:
            print('would copy %s -> %s' % (os.path.relpath(source, scripts), os.path.relpath(target, dump)))
            continue
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.copyfile(source, target)
    print('%s: %d script files staged into the build tree%s'
          % (map_name, len(copies), ' (dry run)' if args.dry else ''))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
