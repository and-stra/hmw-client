r"""HMW parity inventory (PT-FIX-2 Part A).

Reads HMW's own data tables (dumped from hmw_pre_gfx / hmw_files with x64zt) and emits one row per
thing official HMW offers, together with the assets the game must resolve for it. The runtime half
(`bin\hmw-parity.ps1`) asks the game about every name (debug RPC `asset_exists`) and drives the
gameplay checks; this file is the content list.

    python tools\parity\parity_inventory.py --game <GAME> --out <json> [--tsv <tsv>]

The tables (GAME\dump\assets\mp, GAME\dump\hmw_files\mp):
    statstable.csv        weapons + attachkits + furniturekits (display name, image, ref)
    customweapons.csv     the CAC list (ref, class, Primary/Secondary/Lethal/Tactical)
    attachkits.csv        attachment kits (components, name, image)
    camotable.csv         camos (name, image, material, unlock tiers)
    perktable.csv         perks (name, slot, icon material)
    killstreaktable.csv   killstreaks (weapon ref, earn sound, medal, popup art, support/assault)
    gametypestable.csv    game modes (ref, name, image)
    basemaps.arena        HMW's map rotation (map, longname, gametypes, map image, factions)
    emblemsorbackings.csv emblems (name, model, material)
    callingcards.csv      calling cards (material, name)
    awardtable.csv        medals/awards (image, name)
    factiontable.csv      factions (name, emblem, spawn/victory art, models)

Check kinds: weapon / attachment / model / art (material or image) / sound / mapfile / localize.
`localize` is checked in game (the listings carry hashes, not tokens). Perks and game modes have no
asset type of their own in H1 (they are script + icon material), so their rows carry the icon and
the runtime half proves the behaviour (`giveperk`, a match on the mode). Reticles have no table in
this install (they are fields of the attachment defs); the report says so.
"""
import argparse
import csv
import io
import json
import os
import re

ap = argparse.ArgumentParser()
ap.add_argument("--game", required=True)
ap.add_argument("--out", required=True)
ap.add_argument("--tsv", default="")
a = ap.parse_args()

MP = os.path.join(a.game, "dump", "assets", "mp")
FILES = os.path.join(a.game, "dump", "hmw_files", "mp")

WEAPON_CLASSES = {
    "weapon_assault", "weapon_smg", "weapon_sniper", "weapon_heavy", "weapon_pistol",
    "weapon_secondary_shotgun", "weapon_secondary_machine_pistol", "weapon_projectile",
    "weapon_melee", "weapon_grenade",
}


def rows(name, base=MP):
    p = os.path.join(base, name)
    if not os.path.exists(p):
        return []
    with io.open(p, "r", encoding="utf-8", errors="replace", newline="") as f:
        return [r for r in csv.reader(f) if r and any(x.strip() for x in r)]


def cell(r, i):
    return r[i].strip() if i < len(r) else ""


items = []


def art(checks, name):
    if name and name not in ("0", "null") and not name.replace(".", "", 1).isdigit():
        checks.append(["art", name])


def add(kind, item_id, display, checks, table, idx=None):
    seen = []
    for c in checks:
        if c and c not in seen:
            seen.append(c)
    items.append({"kind": kind, "id": item_id, "display": display,
                  "checks": seen, "table": table, "idx": idx})


# statstable: ref -> (name token, image, class)
stats = {}
for r in rows("statstable.csv")[1:]:
    ref = cell(r, 4)
    if not ref:
        continue
    stats[ref] = {"name": cell(r, 3), "image": cell(r, 6), "class": cell(r, 2)}


def weapon_asset(ref):
    return ref if ref.endswith("_mp") else ref + "_mp"


def weapon_checks(ref):
    c = [["weapon", weapon_asset(ref)]]
    s = stats.get(ref) or stats.get(weapon_asset(ref))
    if s:
        if s["image"] and s["image"] != "weapon_missing_image":
            art(c, s["image"])
        if s["name"]:
            c.append(["localize", s["name"]])
    return c


# --- weapons + equipment: the CAC list (customweapons.csv) plus the statstable weapon rows it omits
seen_weapons = set()
for r in rows("customweapons.csv"):
    ref, cls = cell(r, 0), cell(r, 1)
    if not ref or not cls.startswith(("weapon_", "equipment_")):
        continue
    seen_weapons.add(ref)
    seen_weapons.add(weapon_asset(ref))
    if ref.startswith("specialty_"):
        # HMW's table lists 5 MW3 perks/deathstreaks as Melee/Lethal rows; no weapon asset exists
        # (verified against every zone listing), so mwx keeps them out of the CAC (Part B, N23 family)
        add("cac-row-without-asset", ref, "", [["weapon", weapon_asset(ref)]], "customweapons.csv")
        continue
    kind = "equipment" if cls.startswith("equipment_") else "weapon"
    add(kind, ref, (stats.get(ref) or {}).get("name", ""), weapon_checks(ref), "customweapons.csv")
for ref, s in sorted(stats.items()):
    if ref in seen_weapons or weapon_asset(ref) in seen_weapons:
        continue
    if s["class"] not in WEAPON_CLASSES or ref.startswith(("specialty_", "h2m_weapon_", "weapon_")):
        continue
    add("weapon-notincac", ref, s["name"], weapon_checks(ref), "statstable.csv")

# --- attachments: the components of every kit in attachkits.csv (the statstable's ak_* rows are the
# kit refs the class passes to buildweaponname, not assets). `guns` = CAC guns whose def lists the
# kit's component, so the runtime half gives only names the class can really build (an invalid
# weapon name drops the match: ERR_SCRIPT_DROP).
def load_defs():
    import glob
    out = {}
    for root in (r"F:\hmw-workspace\work\dump", os.path.join(a.game, "dump")):
        for path in glob.glob(os.path.join(root, "*", "weapons", "*_mp.json")):
            ref = os.path.basename(path)[:-len("_mp.json")]
            if ref in out:
                continue
            try:
                out[ref] = json.load(io.open(path, encoding="utf-8"))
            except ValueError:
                pass
    return out


def cac_refs():
    refs = []
    for r in rows("customweapons.csv"):
        ref, cls = cell(r, 0), cell(r, 1)
        if ref and cls.startswith(("weapon_", "equipment_")) and not ref.startswith("specialty_"):
            refs.append(ref)
    hpp = os.path.join(r"F:\hmw-client-pt", "src", "client", "component", "stock_weapons_data.hpp")
    if os.path.exists(hpp):
        text = io.open(hpp, encoding="utf-8", errors="replace").read()
        for m in re.finditer(r'\{\s*"[^"]*",\s*"[^"]*",\s*"weapon_[a-z_]+",\s*"[^"]*",\s*"([a-z0-9_]+)"', text):
            if m.group(1) not in refs:
                refs.append(m.group(1))
    return refs


defs = load_defs()
cac = cac_refs()
for r in rows("attachkits.csv")[1:]:
    kit = cell(r, 1)
    if not kit or kit == "none":
        continue
    comps = [cell(r, i) for i in range(2, 6)]
    checks = [["attachment", x] for x in comps if x]
    art(checks, cell(r, 10))
    if cell(r, 8):
        checks.append(["localize", cell(r, 8)])
    want = {c.lower() for c in comps if c} | {kit.lower()}
    guns = [ref for ref in cac if ref in defs and
            want & {str(x).lower() for x in (defs[ref].get("attachments") or [])}]
    add("attachment", kit, cell(r, 8), checks, "attachkits.csv")
    items[-1]["guns"] = guns[:4]

# --- camos: camotable.csv (row 0 is "none")
for r in rows("camotable.csv"):
    idx, ref = cell(r, 0), cell(r, 1)
    if not idx.isdigit() or int(idx) == 0:
        continue
    checks = []
    for i in (4, 5, 8):
        art(checks, cell(r, i))
    if cell(r, 2):
        checks.append(["localize", cell(r, 2)])
    add("camo", ref, cell(r, 2), checks, "camotable.csv", idx=int(idx))

# --- perks: perktable.csv (row 0 is none); the perk itself is script, its icon is the material.
# col13 == "specialty" separates the perk rows from the equipment rows the same table carries.
for r in rows("perktable.csv")[1:]:
    ref = cell(r, 1)
    if not ref or ref == "specialty_null" or cell(r, 13) != "specialty":
        continue
    checks = []
    # col3 is the perk's own (iw5) material, col1 the display ref; HMW ships the iw5 icon only
    art(checks, cell(r, 3) or ref)
    if cell(r, 2):
        checks.append(["localize", cell(r, 2)])
    add("perk", ref, cell(r, 2), checks, "perktable.csv")
    items[-1]["specialty"] = cell(r, 3)

# --- killstreaks: killstreaktable.csv (row 0 is none)
for r in rows("killstreaktable.csv")[1:]:
    ref = cell(r, 1)
    if not ref or ref == "none":
        continue
    checks = [["weapon", ref]]
    if cell(r, 6):
        checks.append(["sound", cell(r, 6)])
    for i in (12, 18, 19, 20, 25, 26):
        art(checks, cell(r, i))
    if cell(r, 2):
        checks.append(["localize", cell(r, 2)])
    add("killstreak", ref, cell(r, 2), checks, "killstreaktable.csv")

# --- game modes (the mode itself is a script; the row carries its icon and name)
for r in rows("gametypestable.csv")[1:]:
    ref = cell(r, 0)
    if not ref:
        continue
    checks = []
    art(checks, cell(r, 3))
    if cell(r, 1):
        checks.append(["localize", cell(r, 1)])
    add("gametype", ref, cell(r, 1), checks, "gametypestable.csv")

# --- maps: HMW's arena rotation
arena = os.path.join(MP, "basemaps.arena")
maps = []
if os.path.exists(arena):
    text = io.open(arena, "r", encoding="utf-8", errors="replace").read()
    for m in re.finditer(r'map\s+"([^"]+)"', text):
        name = m.group(1)
        if name not in maps:
            maps.append(name)
for name in maps:
    add("map", name, "", [["mapfile", name]], "basemaps.arena")

# --- emblems: the table's own art columns are the stock names HMW does not ship; HMW renamed the
# 316 emblem stickers to h2_emblemsticker_000..313 + _default (hmw_patch_common_mp), and the LUI
# indexes them by the row's number (col13). Check what the game draws.
for r in rows("emblemsorbackings.csv")[1:]:
    ref = cell(r, 3)
    if not ref:
        continue
    checks = []
    n = cell(r, 13)
    if n.isdigit() and int(n) > 0:
        art(checks, "h2_emblemsticker_%03d" % (int(n) - 1))
    else:
        art(checks, "h2_emblemsticker_default")
    if cell(r, 4):
        checks.append(["localize", cell(r, 4)])
    add("emblem", ref, cell(r, 4), checks, "emblemsorbackings.csv")

# --- calling cards: the material the table names, and the playercard image that material draws
PC_MATS = os.path.join(a.game, "dump", "hmw_patch_common_mp", "materials")
for r in rows("callingcards.csv")[1:]:
    ref = cell(r, 1)
    if not ref:
        continue
    checks = []
    art(checks, ref)
    mp = os.path.join(PC_MATS, ref + ".json")
    if os.path.exists(mp):
        import json as _json
        try:
            mat = _json.load(io.open(mp, encoding="utf-8"))
            for tex in (mat.get("textureTable") or []):
                art(checks, tex.get("image"))
        except ValueError:
            pass
    if cell(r, 2):
        checks.append(["localize", cell(r, 2)])
    add("callsign", ref, cell(r, 2), checks, "callingcards.csv")

# --- medals / awards (the splash art)
for r in rows("awardtable.csv", FILES):
    ref = cell(r, 2)
    if not ref:
        continue
    checks = []
    art(checks, ref)
    if cell(r, 3):
        checks.append(["localize", cell(r, 3)])
    add("award", cell(r, 1) or ref, cell(r, 3), checks, "awardtable.csv")

# --- factions: col5/6 are the team art, col8/9 the spawn/victory sounds, col17-19 the head icon /
# deploy models
for r in rows("factiontable.csv"):
    ref = cell(r, 0)
    if not ref or ref == "a0":
        continue
    checks = []
    for i in (5, 6, 17, 18, 19):
        art(checks, cell(r, i))
    for i in (8, 9):
        v = cell(r, i)
        if v:
            checks.append(["sound", v])
    if cell(r, 1):
        checks.append(["localize", cell(r, 1)])
    add("faction", ref, cell(r, 1), checks, "factiontable.csv")

with io.open(a.out, "w", encoding="utf-8", newline="\n") as f:
    json.dump(items, f, indent=1)
if a.tsv:
    with io.open(a.tsv, "w", encoding="utf-8", newline="\n") as f:
        for it in items:
            f.write("%s\t%s\t%s\t%s\t%s\n" % (
                it["kind"], it["id"], it["display"], it["table"],
                ";".join("%s:%s" % (t, n) for t, n in it["checks"])))

kinds = {}
for it in items:
    kinds[it["kind"]] = kinds.get(it["kind"], 0) + 1
print("%d item(s): %s" % (len(items), ", ".join("%s %d" % (k, v) for k, v in sorted(kinds.items()))))
print("wrote %s" % a.out)

