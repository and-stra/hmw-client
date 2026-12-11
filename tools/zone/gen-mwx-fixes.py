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

  attachments/thermalmwr*.json (part `thermal_mwr` in `mwx_attachments`)
      W4 (7 Dec): MWR's thermal scope model is untextured as shipped (attach_h1_scope_thermal_vm_mp:
      m/mtl_wpn_h1_scope_thermal = colour map `grey`; the npc model uses m/lambert1). User: thermal
      must look the same on every gun, the better model -> the four MWR thermal attachments (stock
      hmw_patch_common_mp copies, everything else unchanged) use MW2's textured attach_h2_thermal_vm
      (same root bone tag_thermal_scope; MW2's own thermal uses it as view and world model too).

    python tools\\zone\\gen-mwx-fixes.py            # dry run: what it would write
    python tools\\zone\\gen-mwx-fixes.py --write     # write work\\dump\\mwx_fixes

Then `powershell -File tools\\zone\\repack.ps1 -Zone mwx_factions`.
"""
import argparse
import io
import json
import os
import shutil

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

THERMAL_SOURCE = os.path.join(GAME_DUMP, "hmw_patch_common_mp", "attachments")
THERMALS = ["thermalmwr", "thermalmwrm60e4", "thermalmwrrpd", "thermalmwrsaw"]
THERMAL_MODELS = {
    "attach_h1_scope_thermal_vm_mp": "attach_h2_thermal_vm",
    "attach_h1_scope_thermal_npc_mp": "attach_h2_thermal_vm",
}


ICON_DIR = r"F:\hmw-workspace\work\icons"
ICON_TEMPLATE = os.path.join(DUMP, "hmw_nightshade")
ICON_TEMPLATE_NAME = "weapon_mp7"
# HMW's own icon image names (not h2m_weapon_*): the CM901, the M320 launcher and the two
# pistols. The client's use_mwx_icons rewrites these statstable cells as well.
HMW_ICON_EXTRA = ("weapon_cm901", "weapon_m320", "weapon_mp412", "weapon_p226", "weapon_l118a")


def hmw_icons():
    """h2m_weapon_* CAC icons: HMW's early zones define these 2d materials, and a same-name asset
    in a later zone does NOT replace an asset already registered (checked in game 7 Dec: the
    overrides kept HMW's icons). So ours get new names: material and image mwx_<name> (a 2d_h2
    material like HMW's weapon_mp7), in mwx_factions; the client points the statstable icon
    column (6) at mwx_<name> when that material is loaded (stock_weapons.cpp use_mwx_icons)."""
    out = []
    if not os.path.isdir(ICON_DIR):
        return out
    for name in sorted(os.listdir(ICON_DIR)):
        if not name.endswith(".tga"):
            continue
        stem = name[:-4]
        if stem.startswith("h2m_weapon_") and stem != "h2m_weapon_fmg9":
            out.append(stem)   # fmg9: its material/image are in mwx_weapons (repack $ICON_IMAGES)
        elif stem in HMW_ICON_EXTRA:
            # 7 Dec (QUEUE-21 part 3): HMW's own weapon_* / mp412 / weapon_p226 icon images - the
            # client's use_mwx_icons rewrites those statstable cells too.
            out.append(stem)
    return out


def thermal_attachment(name):
    data = json.load(io.open(os.path.join(THERMAL_SOURCE, name + ".json"), "r", encoding="utf-8"))
    for key in ("worldModels", "viewModels"):
        models = data[key]
        for i, model in enumerate(models):
            if model in THERMAL_MODELS:
                models[i] = THERMAL_MODELS[model]
        if THERMAL_MODELS["attach_h1_scope_thermal_vm_mp"] not in models:
            raise SystemExit("%s: %s has no MWR thermal model (%s)" % (name, key, models))
    return data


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
    thermals = {name: thermal_attachment(name) for name in THERMALS}
    print("thermal: %s -> attach_h2_thermal_vm" % ", ".join(THERMALS))
    icons = hmw_icons()
    print("icons: %d materials (h2m_weapon_* + %s) -> mwx_<name> images" % (len(icons), ", ".join(HMW_ICON_EXTRA)))

    if not args.write:
        return

    template = json.load(io.open(os.path.join(ICON_TEMPLATE, "materials", ICON_TEMPLATE_NAME + ".json"), encoding="utf-8"))
    techset = template["techniqueSet->name"]
    for name in icons:
        material = dict(template)
        material["name"] = "mwx_" + name
        material["textureTable"] = [dict(template["textureTable"][0], image="mwx_" + name)]
        os.makedirs(os.path.join(OUT, "materials"), exist_ok=True)
        with io.open(os.path.join(OUT, "materials", "mwx_" + name + ".json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump(material, f, indent=4)
            f.write("\n")
        for kind, exts in (("state", ("statebits", "statebitsmap", "stateinfo")), ("constantbuffer", ("cbi", "cbt"))):
            for ext in exts:
                src = os.path.join(ICON_TEMPLATE, "techsets", kind, techset, ICON_TEMPLATE_NAME + "." + ext)
                dst_dir = os.path.join(OUT, "techsets", kind, techset)
                os.makedirs(dst_dir, exist_ok=True)
                shutil.copyfile(src, os.path.join(dst_dir, "mwx_" + name + "." + ext))
        os.makedirs(os.path.join(OUT, "images"), exist_ok=True)
        shutil.copyfile(os.path.join(ICON_DIR, name + ".tga"), os.path.join(OUT, "images", "mwx_" + name + ".tga"))

    att_dir = os.path.join(OUT, "attachments")
    os.makedirs(att_dir, exist_ok=True)
    for name, data in thermals.items():
        with io.open(os.path.join(att_dir, name + ".json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump(data, f, indent=4)
            f.write("\n")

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
        for name in THERMALS:
            f.write("attachment,%s\n" % name)
        for name in icons:
            f.write("image,mwx_%s\n" % name)
            f.write("material,mwx_%s\n" % name)

    print("wrote", OUT)


if __name__ == "__main__":
    main()
