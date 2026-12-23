"""Check a ported map's zone_source csv against a working H1 port's (WAW-PILOT-1-18 item 2).

The H1 build only builds what the csv lists (plus the dependencies of those assets), so a type the
working port has and our csv lacks is a missing part of the zone - that is how mp_waw_dome shipped
without a `phys_worldmap` (the game crashes at 0x1404C3066: no PhysWorld in the zone) and without
the 24 `netconststrings` (BLOCKED-Q24-1-3).

Compares, row by row, the *asset types* and the *map group* of our csv with the reference
(`zone_source\\mp_nuked.csv`, read only) and fails on a missing type. A type that a WaW port really
cannot have is passed with `--allow <type>:<reason>` and printed as an explained line.

Note: `loadscreen_mp_waw_<x>` and `loadscreen_mp_waw_<x>_vote` are not assets of the map zone - the
client asks for them in the map list / vote screen and they come with the `mwx_ui_waw` card zone
(`work\\stage\\mwx_ui_waw`), so their absence here is correct and not reported.

    python tools\\waw-port\\check-waw-csv.py --csv <zone_source\\<map>.csv>
        [--reference "F:\\games\\Call of Duty Modern Warfare Remastered\\zone_source\\mp_nuked.csv"]
        [--allow type:reason]...
"""
import argparse
import collections
import io
import os
import sys

MAP_GROUP = ('com_map', 'fx_map', 'gfx_map', 'aipaths', 'map_ents', 'glass_map', 'phys_worldmap',
             'col_map_mp')
DEFAULT_REFERENCE = (r'F:\games\Call of Duty Modern Warfare Remastered\zone_source\mp_nuked.csv')


def types_of(path):
    """Asset type -> row count; commented (`#`) and `//` lines are not assets."""
    counter = collections.Counter()
    for line in io.open(path, encoding='utf-8', errors='replace'):
        line = line.rstrip('\r\n')
        if not line or line.startswith('//') or line.startswith('#'):
            continue
        counter[line.split(',', 1)[0]] += 1
    return counter


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--csv', required=True)
    ap.add_argument('--reference', default=DEFAULT_REFERENCE)
    ap.add_argument('--allow', action='append', default=[],
                    help='<type>:<reason> - a reference type this map cannot have')
    args = ap.parse_args()

    ours = types_of(args.csv)
    reference = types_of(args.reference)
    allowed = {}
    for entry in args.allow:
        kind, _, reason = entry.partition(':')
        allowed[kind.strip()] = reason.strip() or 'allowed'

    problems = []
    for kind in sorted(reference):
        if ours.get(kind):
            continue
        if kind in allowed:
            print('allowed without %s: %s' % (kind, allowed[kind]))
            continue
        problems.append('the reference port has %d %s rows, this csv has none' % (reference[kind], kind))

    missing_group = [kind for kind in MAP_GROUP if not ours.get(kind)]
    for kind in missing_group:
        problems.append('map group row %s missing' % kind)

    extra = sorted(set(ours) - set(reference))
    print('%s: %d asset types, %d rows; reference %s: %d types, %d rows'
          % (os.path.basename(args.csv), len(ours), sum(ours.values()),
             os.path.basename(args.reference), len(reference), sum(reference.values())))
    print('  map group: %s' % ', '.join('%s=%d' % (k, ours.get(k, 0)) for k in MAP_GROUP))
    if extra:
        print('  extra types (fine, the WaW dump has more): %s' % ', '.join(extra))
    for problem in problems:
        print('  FAIL ' + problem)
    return 2 if problems else 0


if __name__ == '__main__':
    raise SystemExit(main())
