"""map_doctor.py - every texture/techset a map's materials name, resolved against the zones
that load with that map. Read-only: no game, no build.

Why: the build checker only proves that the names a *zone source* lists have definitions; it
never looks at what those definitions reference. A material can be in the zone while the image
it draws is not - the engine then draws the default (the red / magenta panels and blobs of
CLEAN-FIX-3 C6/C7/C10). This walks `zonetool\\<map>\\materials\\*.json` (our own build output)
and checks `textureTable[].image` and `techniqueSet->name` against the loaded zone set plus the
map's own zone.

Columns of the tsv: map, type, name, refs (how many materials name it), referrer (one of them),
in_ents (the map's entity lump names it), elsewhere (it exists in a zone that is NOT loaded).

    python tools\\map-doctor\\map_doctor.py --map mp_carbon
    python tools\\map-doctor\\map_doctor.py --all --fail
    python tools\\map-doctor\\map_doctor.py --all --out F:\\hmw-workspace\\reports\\map-doctor

Exit code 1 with --fail when a map has findings (so it can gate a build/test step).
"""
import argparse
import collections
import datetime
import os
import re
import sys

# the workspace python is an embeddable build (python312._pth): no script dir on sys.path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import common

HEADER = ["map", "type", "name", "refs", "referrer", "in_ents", "elsewhere"]


def material_refs(document):
    """(kind, name) pairs a material document references."""
    out = []
    techset = document.get("techniqueSet->name")
    if techset:
        out.append(("techset", techset))
    for entry in document.get("textureTable") or []:
        image = entry.get("image")
        if image:
            out.append(("image", image))
    for sub in document.get("subMaterials") or []:
        if isinstance(sub, str) and sub:
            out.append(("material", sub))
        elif isinstance(sub, dict):
            out.extend(material_refs(sub))
    return out


def scan_map(game, name, zones, ents_names):
    sets = common.asset_sets(game, zones)
    own = common.add_zone(sets, game, name)
    directory = common.materials_dir(game, name)
    if not directory:
        return None, own, "no material dump (zonetool\\%s\\materials)" % name, sets

    refs = collections.Counter()
    referrer = {}
    scanned = 0
    for path in common.iter_materials(directory):
        document = common.load_json(path)
        if not isinstance(document, dict):
            continue
        scanned += 1
        who = document.get("name") or os.path.splitext(os.path.basename(path))[0]
        for kind, ref in material_refs(document):
            if common.has(sets, kind, ref):
                continue
            refs[(kind, ref)] += 1
            referrer.setdefault((kind, ref), who)

    rows = []
    names = common.global_names(game) if refs else set()
    for (kind, ref), count in sorted(refs.items(), key=lambda item: (-item[1], item[0][1])):
        rows.append([name, kind, ref, count, referrer[(kind, ref)],
                     "ents" if ref in ents_names else "",
                     "yes" if ref.lower() in names else ""])
    return rows, own, "materials=%d" % scanned, sets


def check_card(game, name, sets):
    """The map's arena card and loading screen (CLEAN-FIX-3 C2/C3), from the arena text."""
    rows = []
    arena = os.path.join(game, "hmw-usermaps", name, name + ".arena")
    if not os.path.isfile(arena):
        return [[name, "card", "-", "-", "no arena"]]
    with open(arena, encoding="utf-8", errors="replace") as handle:
        text = handle.read()
    match = re.search(r'mapimage\s+"([^"]*)"', text)
    image = match.group(1) if match else None
    if not image:
        rows.append([name, "card", "material", "-", "arena has no mapimage"])
    elif not common.has_any(sets, ("material", "image"), image):
        rows.append([name, "card", "material", image, "MISSING (arena mapimage)"])
    elif image.startswith("preview_") and common.has(sets, "material", "loadscreen_" + name):
        rows.append([name, "card", "material", image, "LOWRES (loadscreen_%s exists)" % name])
    if not common.has_any(sets, ("material", "image"), "loadscreen_" + name):
        rows.append([name, "card", "image", "loadscreen_" + name, "NO_LOADSCREEN"])
    return rows


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--map", action="append", default=[], help="map/zone name (repeatable)")
    parser.add_argument("--all", action="store_true", help="every installed usermap")
    parser.add_argument("--game", default=None)
    parser.add_argument("--zones", default=None, help="file: one loaded zone per line")
    parser.add_argument("--out", default=None, help="output folder (default reports\\map-doctor)")
    parser.add_argument("--fail", action="store_true", help="exit 1 when a map has findings")
    parser.add_argument("--quiet", action="store_true")
    parser.add_argument("--show", type=int, default=10, help="findings printed per map")
    args = parser.parse_args(argv)

    game = common.game_dir(args.game)
    zones = common.loaded_zones(game, args.zones)
    maps = list(args.map)
    if args.all or not maps:
        maps = common.usermaps(game)
    if not maps:
        sys.exit("no maps: pass --map <name> or install usermaps")

    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    out = args.out or os.path.join(r"F:\hmw-workspace\reports", "map-doctor", stamp)
    os.makedirs(out, exist_ok=True)

    print("loaded zones: %d (%s)"
          % (len(zones), ", ".join(zones[:6]) + (", ..." if len(zones) > 6 else "")))
    all_rows = []
    card_rows = []
    findings = 0
    for name in maps:
        ents = common.ents_path(game, name)
        ents_names = set()
        if ents:
            for entity in common.read_ents(ents):
                for key in ("model", "material", "sound", "fx"):
                    if entity.get(key):
                        ents_names.add(entity[key])
        rows, own, note, sets = scan_map(game, name, zones, ents_names)
        if rows is None:
            print("%-22s SKIP  %s" % (name, note))
            continue
        all_rows.extend(rows)
        findings += len(rows)
        images = sum(1 for row in rows if row[1] == "image")
        techsets = len(rows) - images
        cards = check_card(game, name, sets)
        card_rows.extend(cards)
        print("%-22s %-24s missing: %4d image, %3d techset%s"
              % (name, note, images, techsets, "" if own else "  (no own listing!)"))
        for card in cards:
            print("    card     %-44s %s" % (card[3], card[4]))
        if not args.quiet:
            for row in rows[:args.show]:
                print("    %-8s %-46s x%-3d %s%s%s"
                      % (row[1], row[2], row[3], row[4],
                         "  [ents]" if row[5] else "",
                         "  [elsewhere]" if row[6] else ""))
            if len(rows) > args.show:
                print("    ... %d more (see the tsv)" % (len(rows) - args.show))
        common.write_tsv(os.path.join(out, name + ".tsv"), rows, HEADER)

    common.write_tsv(os.path.join(out, "all.tsv"), all_rows, HEADER)
    common.write_tsv(os.path.join(out, "cards.tsv"), card_rows,
                     ["map", "check", "type", "name", "verdict"])
    print("\n%d finding(s) over %d map(s), %d card finding(s) -> %s"
          % (findings, len(maps), len(card_rows), out))
    if args.fail and findings:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
