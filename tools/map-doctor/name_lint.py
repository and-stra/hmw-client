"""name_lint.py - asset names that our own text and tables ask for but no loaded zone has.

Three checks, all read-only (no game, no build):

  ents    the map's entity lump (`*.d3dbsp.ents`, plain text) - `model`, `material`, `sound`,
          `fx`, `weapon`, `item` values, resolved against the loaded zones **plus the map's own
          zone**. Catches props a port dropped (they silently do not spawn).
  tables  mp/gametypestable.csv (mode preview material), mp/factiontable.csv (emblem, `_soft`,
          spawn/victory sound, flag model, head icon), mp/awardtable.csv (medal material).
          Catches CLEAN-FIX-3 C5 and C7 at the table level.
  text    asset-taking calls in `data\\mwx` GSC/Lua (`RegisterMaterial("x")`, `precachemodel("x")`,
          ...). The `elsewhere` column is `yes` when the name exists in a zone that is NOT loaded
          - that is the "shipped but in a zone we do not load" class (h1_playlist_infect).

    python tools\\map-doctor\\name_lint.py --all
    python tools\\map-doctor\\name_lint.py --tables --text
    python tools\\map-doctor\\name_lint.py --all --tables --text --fail --fail-text
"""
import argparse
import datetime
import os
import re
import sys

# the workspace python is an embeddable build (python312._pth): no script dir on sys.path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import common

# table -> [(column, (asset types to accept))], 0-based columns of the csv
TABLES = [
    (os.path.join("dump", "assets", "mp", "gametypestable.csv"),
     [(3, ("material", "image"))]),                      # column is called "image", holds materials
    (os.path.join("dump", "assets", "mp", "factiontable.csv"),
     [(5, ("material",)), (6, ("material",)), (8, ("sound",)), (9, ("sound",)),
      (10, ("xmodel",)), (17, ("material",))]),
    (os.path.join("dump", "hmw_files", "mp", "awardtable.csv"),
     [(2, ("material",))]),
]

ENT_KEYS = {"model": ("xmodel",), "material": ("material",), "sound": ("sound",),
            "fx": ("fx",), "weapon": ("weapon",), "item": ("weapon", "item")}

ANY_KIND = ("material", "image", "xmodel", "sound", "fx", "techset", "localize", "stringtable",
            "scriptfile", "rawfile", "weapon", "attachment", "xanim", "item")

CALL = re.compile(
    r"(?:Register|Precache|Load|Set)(Material|Image|Model|Sound|FxEffectDef|Fx|Techset|"
    r"StringTable|Localize|Weapon|Item|Anim)\s*\(\s*\"([^\"]{3,96})\"", re.I)
CALL_KIND = {"material": "material", "image": "image", "model": "xmodel", "sound": "sound",
             "fx": "fx", "fxeffectdef": "fx", "techset": "techset", "stringtable": "stringtable",
             "localize": "localize", "weapon": "weapon", "item": "item", "anim": "xanim"}

SAFE_NAME = re.compile(r"^[a-z0-9_./~&-]+$")


def is_brush(value):
    """Brush/entity indices (`*12`, `?3`, `#5`), names with spaces, paths we cannot resolve."""
    return (not value) or value[0] in "*?#" or " " in value or not SAFE_NAME.match(value)


def is_map_name(game, value):
    return (common.listing_path(game, value) is not None
            or os.path.isdir(os.path.join(game, "hmw-usermaps", value)))


def map_sets(game, zones, name):
    """The startup zones + this map's own zone (a fresh copy per map)."""
    sets = {kind: set(names) for kind, names in common.asset_sets(game, zones).items()}
    common.add_zone(sets, game, name)
    return sets


def check_ents(game, name, zones, rows):
    path = common.ents_path(game, name)
    if not path:
        return 0, "no ents dump"
    sets = map_sets(game, zones, name)
    found = {}
    for entity in common.read_ents(path):
        for key, kinds in ENT_KEYS.items():
            value = entity.get(key)
            if not value or is_brush(value):
                continue
            if common.has_any(sets, kinds, value):
                continue
            slot = (kinds[0], value)
            if slot in found:
                found[slot][1] += 1
            else:
                found[slot] = ["%s on %s" % (key, entity.get("classname", "?")), 1]
    for (kind, value), (where, count) in sorted(found.items(), key=lambda item: -item[1][1]):
        rows.append([name, "ents", kind, value, where, "", count])
    return sum(item[1] for item in found.values()), "ents=%d (%d name(s))" % (
        sum(item[1] for item in found.values()), len(found))


def check_tables(game, sets, rows):
    found = 0
    for relative, columns in TABLES:
        path = os.path.join(game, relative)
        if not os.path.isfile(path):
            continue
        label = os.path.basename(relative)
        with open(path, encoding="utf-8", errors="replace") as handle:
            lines = [line.rstrip("\r\n") for line in handle if line.strip()]
        for index, line in enumerate(lines):
            cells = line.split(",")
            if index == 0 and (cells[0].lower() in ("ref", "a0") or "image" in cells):
                continue
            for column, kinds in columns:
                if column >= len(cells):
                    continue
                value = cells[column].strip()
                if not value or is_brush(value):
                    continue
                if common.has_any(sets, kinds, value):
                    continue
                rows.append([cells[0], "table", kinds[0], value, label])
                found += 1
    return found, "tables=%d" % found


def check_text(game, sets, rows, roots):
    """Asset-taking calls in our own scripts; `elsewhere` marks a name that exists in a zone we
    do not load (still a bug, different fix)."""
    found = 0
    files = []
    for root in roots:
        if os.path.isfile(root):
            files.append(root)
            continue
        for base, _dirs, names in os.walk(root):
            for name in names:
                if os.path.splitext(name)[1].lower() in (".gsc", ".lua", ".menu"):
                    files.append(os.path.join(base, name))
    names = None
    for path in files:
        try:
            with open(path, encoding="utf-8", errors="replace") as handle:
                lines = handle.readlines()
        except OSError:
            continue
        for number, line in enumerate(lines, 1):
            for match in CALL.finditer(line):
                kind = CALL_KIND.get(match.group(1).lower(), "?")
                value = match.group(2)
                if is_brush(value) or is_map_name(game, value):
                    continue
                if common.has_any(sets, (kind,), value) or common.has_any(sets, ANY_KIND, value):
                    continue
                if names is None:
                    names = common.global_names(game)
                elsewhere = "yes" if value.lower() in names else ""
                rows.append([os.path.basename(path), "text", kind, value,
                             "%s:%d" % (os.path.relpath(path, game), number), elsewhere])
                found += 1
    return found, "text=%d" % found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--map", action="append", default=[])
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--tables", action="store_true", help="check mp/*table.csv")
    parser.add_argument("--text", action="store_true", help="check asset calls in data\\mwx")
    parser.add_argument("--text-root", action="append", default=[],
                        help="folder/file to lint (default: <game>\\mwx\\ui_scripts|scripts|maps)")
    parser.add_argument("--game", default=None)
    parser.add_argument("--zones", default=None)
    parser.add_argument("--out", default=None)
    parser.add_argument("--fail", action="store_true", help="exit 1 on ents/table findings")
    parser.add_argument("--fail-text", action="store_true", help="exit 1 on text findings too")
    parser.add_argument("--show", type=int, default=12)
    args = parser.parse_args(argv)

    game = common.game_dir(args.game)
    zones = common.loaded_zones(game, args.zones)
    sets = common.asset_sets(game, zones)

    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    out = args.out or os.path.join(r"F:\hmw-workspace\reports", "map-doctor", stamp)
    os.makedirs(out, exist_ok=True)

    rows = []
    ents_found = table_found = text_found = 0
    maps = list(args.map)
    if args.all or (not maps and not args.tables and not args.text):
        maps = common.usermaps(game)

    for name in maps:
        count, note = check_ents(game, name, zones, rows)
        ents_found += count
        print("%-22s %s" % (name, note))
        common.write_tsv(os.path.join(out, "ents-" + name + ".tsv"),
                         [row for row in rows if row[0] == name],
                         ["map", "check", "type", "name", "where"])
    if args.tables:
        table_found, note = check_tables(game, sets, rows)
        print("tables                   %s" % note)
    if args.text:
        roots = args.text_root or [os.path.join(game, "mwx", "ui_scripts"),
                                   os.path.join(game, "mwx", "scripts"),
                                   os.path.join(game, "mwx", "maps")]
        text_found, note = check_text(game, sets, rows, roots)
        print("text                     %s" % note)

    common.write_tsv(os.path.join(out, "name-lint.tsv"), rows,
                     ["source", "check", "type", "name", "where", "elsewhere", "count"])
    for row in rows[:args.show]:
        print("    %-10s %-6s %-10s %-42s %-38s %-4s %s"
              % (row[0], row[1], row[2], row[3], row[4],
                 row[5] if len(row) > 5 else "", row[6] if len(row) > 6 else ""))
    if len(rows) > args.show:
        print("    ... %d more (see the tsv)" % (len(rows) - args.show))
    print("\nents=%d table=%d text=%d -> %s" % (ents_found, table_found, text_found, out))

    if args.fail and (ents_found or table_found):
        return 1
    if args.fail_text and text_found:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
