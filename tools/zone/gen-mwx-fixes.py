"""The `mwx_fixes` zone source: assets our zones ship that no dump has (F4/F5, 6 Dec 2026).

Writes `work\\dump\\mwx_fixes\\` (the repack part `mwx_fixes` in `mwx_factions`):

  materials/m/mtl_viewmodel_arab_opfor_glove.json
      The Arab/OpFor faction viewhands model (`viewhands_h1_arab_desert_mp_camo`, stock
      hmw_patch_common_mp) references this material, which no zone in this install defines - the
      hands rendered with the missing material (the playtest's "red hands"). It is a copy of a
      working faction glove (Henchmen, whose images are non-streamed and already in mwx_factions).

  override/mp/camotable.csv
      The camo tabs are the groups of this table (a row with an empty first column separates two
      tabs). HMW's copy leaves Toxic Waste after an extra empty group (never offered), puts Doomsday
      in Bonus and Diamond in Classic. The override is the full table in the stock MWR order:
      Classic, Solid Colors, Reflective (+Diamond), Elements (+Doomsday, +Toxic Waste), Bonus.

    python tools\\zone\\gen-mwx-fixes.py            # dry run: what it would write
    python tools\\zone\\gen-mwx-fixes.py --write     # write work\\dump\\mwx_fixes

Then `powershell -File tools\\zone\\repack.ps1 -Zone mwx_factions`.
"""
import argparse
import io
import json
import os

DUMP = r"F:\hmw-workspace\work\dump"
GAME_DUMP = r"F:\games\Call of Duty Modern Warfare Remastered\dump"
OUT = os.path.join(DUMP, "mwx_fixes")

GLOVE_SOURCE = os.path.join(DUMP, "hmw_dlc_factions", "materials", "mc", "mtl_viewmodel_henchmen_glove.json")
GLOVE_NAME = "m/mtl_viewmodel_arab_opfor_glove"
CAMO_SOURCE = os.path.join(GAME_DUMP, "assets", "mp", "camotable.csv")

# the camo that moves into another tab: name -> index of the tab it belongs to (0-based)
MOVE_TO_TAB = {
    "golddiamond": 2,   # Diamond -> Reflective Solid Colors (assumed: MWR look not dumpable)
    "camo057": 3,       # Doomsday -> Elements
    "toxicwaste": 3,    # Toxic Waste -> Elements (HMW leaves it outside every tab)
}
TABS = 5


def read_camo_groups(path):
    raw = io.open(path, encoding="utf-8", errors="replace", newline="").read().replace("\r\n", "\n")
    groups, current = [], []
    for line in raw.split("\n"):
        if not line.strip():
            continue
        if line.split(",")[0].strip() == "":
            if current:
                groups.append(current)
                current = []
            continue
        current.append(line)
    if current:
        groups.append(current)
    return groups


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    groups = read_camo_groups(CAMO_SOURCE)
    if len(groups) < TABS:
        raise SystemExit("camotable: %d groups, expected at least %d" % (len(groups), TABS))

    # a moved camo may sit in a group past the last tab (HMW leaves Toxic Waste there)
    moved = {}
    for name in MOVE_TO_TAB:
        for g in groups:
            for i, line in enumerate(g):
                if line.split(",")[1] == name:
                    moved[name] = g.pop(i)
                    break
            if name in moved:
                break
        if name not in moved:
            raise SystemExit("camotable: %s not found" % name)
    groups = [g for g in groups[:TABS] if g]
    for name, tab in MOVE_TO_TAB.items():
        groups[tab].append(moved[name])

    print("camotable: %d tabs" % len(groups))
    for i, g in enumerate(groups):
        print("  tab %d (%2d): %s" % (i + 1, len(g), ", ".join(line.split(",")[1] for line in g)))
    print("glove: %s from %s" % (GLOVE_NAME, os.path.basename(GLOVE_SOURCE)))

    if not args.write:
        return

    material = json.load(io.open(GLOVE_SOURCE, "r", encoding="utf-8"))
    material["name"] = GLOVE_NAME
    mat_dir = os.path.join(OUT, "materials", "m")
    os.makedirs(mat_dir, exist_ok=True)
    with io.open(os.path.join(mat_dir, "mtl_viewmodel_arab_opfor_glove.json"), "w",
                 encoding="utf-8", newline="\n") as f:
        json.dump(material, f, indent=4)
        f.write("\n")

    camo_dir = os.path.join(OUT, "override", "mp")
    os.makedirs(camo_dir, exist_ok=True)
    lines = []
    for i, g in enumerate(groups):
        if i:
            lines.append("," * 21)
        lines.extend(g)
    with io.open(os.path.join(camo_dir, "camotable.csv"), "w", encoding="utf-8", newline="\r\n") as f:
        f.write("\r\n".join(lines) + "\r\n")

    with io.open(os.path.join(OUT, "mwx_fixes.csv"), "w", encoding="utf-8", newline="\r\n") as f:
        f.write("// F4/F5 (6 Dec): assets our zones ship that no dump has - tools\\zone\\gen-mwx-fixes.py\n")
        f.write("material,%s\n" % GLOVE_NAME)
        f.write("stringtable,override/mp/camotable.csv\n")

    print("wrote", OUT)


if __name__ == "__main__":
    main()
