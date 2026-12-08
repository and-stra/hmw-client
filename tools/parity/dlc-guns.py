"""DLC gun comparison (PT-FIX-2 Part B, N25): which of the five unreleased HMW DLC guns are already
in the Create-a-Class, and which would be a same-model duplicate?

For each candidate and every CAC gun this reads the weapon def (dump JSON) and compares the view
model, the world model, the display name and the gameplay stats. A candidate whose models AND name
match an existing CAC gun is a duplicate and stays out; a unique one belongs in the CAC.

    python tools\\parity\\dlc-guns.py --out <md>

The CAC list is HMW's mp/customweapons.csv (weapons only) plus the rows our client appends from
src\\client\\component\\stock_weapons_data.hpp (the MWR/CoD4/HMW-DLC guns HMW's table omits).
"""
import argparse
import csv
import glob
import io
import json
import os
import re

ap = argparse.ArgumentParser()
ap.add_argument("--game", default=r"F:\games\Call of Duty Modern Warfare Remastered")
ap.add_argument("--work", default=r"F:\hmw-workspace\work\dump")
ap.add_argument("--client", default=r"F:\hmw-client-pt")
ap.add_argument("--out", default=r"F:\hmw-workspace\reports\PTFIX2-dlc-guns.md")
a = ap.parse_args()

CANDIDATES = ["h2_bizon", "h2_mp7", "h2_fmg9", "h2_pm9", "h2_mp412"]


def load(path):
    return json.load(io.open(path, "r", encoding="utf-8"))


# --- every weapon def we have: ref -> (path, def)
defs = {}
for root in (a.work, os.path.join(a.game, "dump")):
    for path in glob.glob(os.path.join(root, "*", "weapons", "*_mp.json")):
        ref = os.path.basename(path)[:-len("_mp.json")]
        defs.setdefault(ref, (path, load(path)))

# --- the CAC list: HMW's customweapons.csv (weapons) + the rows stock_weapons_data.hpp adds
cac = []
with io.open(os.path.join(a.game, "dump", "assets", "mp", "customweapons.csv"), encoding="utf-8",
             errors="replace") as f:
    for row in csv.reader(f):
        if len(row) > 1 and row[1].startswith("weapon_") and row[0] not in cac:
            cac.append(row[0])
hpp = os.path.join(a.client, "src", "client", "component", "stock_weapons_data.hpp")
if os.path.exists(hpp):
    text = io.open(hpp, encoding="utf-8", errors="replace").read()
    for m in re.finditer(r'\{\s*"[^"]*",\s*"[^"]*",\s*"weapon_[a-z_]+",\s*"[^"]*",\s*"([a-z0-9_]+)"', text):
        if m.group(1) not in cac:
            cac.append(m.group(1))

FIELDS = ("szDisplayName", "weapClass", "gunModel", "worldModel", "clipSize", "maxAmmo",
          "damage", "minDamage", "maxDamageRange", "minDamageRange", "fireType", "moveSpeedScale")


def row(ref):
    path, d = defs[ref]
    gun = (d.get("gunModel") or [""])[0]
    world = (d.get("worldModel") or [""])[0]
    return {
        "ref": ref,
        "name": d.get("szDisplayName", ""),
        "class": d.get("weapClass", ""),
        "gun": gun,
        "world": world,
        "clip": d.get("clipSize", 0),
        "maxammo": d.get("maxAmmo", 0),
        "damage": d.get("damage", 0),
        "mindamage": d.get("minDamage", 0),
        "maxrange": d.get("maxDamageRange", 0),
        "minrange": d.get("minDamageRange", 0),
        "fire": d.get("fireType", 0),
        "move": d.get("moveSpeedScale", 0),
    }


rows = []
for ref in cac:
    if ref in defs:
        rows.append(row(ref))

lines = []
lines.append("# DLC gun comparison (N25)\n")
lines.append("Candidates: %s\n" % ", ".join(CANDIDATES))
lines.append("CAC guns compared: %d (HMW's customweapons.csv + the rows our client adds)\n" % len(rows))
lines.append("| gun | in CAC | name | class | view model | world model | clip | damage | range | fire |")
lines.append("|---|---|---|---|---|---|---|---|---|---|")

missing_def = []
for ref in CANDIDATES:
    if ref not in defs:
        missing_def.append(ref)
        continue
    r = row(ref)
    in_cac = ref in cac
    dup = [x for x in rows if x["ref"] != ref and
           (x["gun"] == r["gun"] or x["world"] == r["world"])]
    state = "yes" if in_cac else "NO"
    if dup:
        state += " (dup of %s)" % ", ".join(d["ref"] for d in dup)
    lines.append("| **%s** | %s | %s | %s | `%s` | `%s` | %d | %d-%d | %.0f-%.0f | %d |" % (
        ref, state, r["name"], r["class"], r["gun"], r["world"], r["clip"], r["mindamage"],
        r["damage"], r["maxrange"], r["minrange"], r["fire"]))

lines.append("\n## every CAC gun (models + stats)\n")
lines.append("| ref | name | class | view model | world model | clip | damage | range |")
lines.append("|---|---|---|---|---|---|---|---|")
for r in sorted(rows, key=lambda x: (x["class"], x["ref"])):
    lines.append("| %s | %s | %s | `%s` | `%s` | %d | %d-%d | %.0f-%.0f |" % (
        r["ref"], r["name"], r["class"], r["gun"], r["world"], r["clip"], r["mindamage"],
        r["damage"], r["maxrange"], r["minrange"]))

lines.append("\n## result\n")
for ref in CANDIDATES:
    if ref in missing_def:
        lines.append("- %s: **no def in any dump**" % ref)
        continue
    r = row(ref)
    dup = [x for x in rows if x["ref"] != ref and
           (x["gun"] == r["gun"] or x["world"] == r["world"])]
    if ref in cac:
        lines.append("- %s: already in the CAC%s" % (
            ref, (" (same models as " + ", ".join(d["ref"] for d in dup) + ")") if dup else ""))
    elif dup:
        lines.append("- %s: **stays out** - same view/world model as %s" % (
            ref, ", ".join(d["ref"] for d in dup)))
    else:
        lines.append("- %s: unique, **should be added**" % ref)

io.open(a.out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
print("\n".join(lines[-8:]))
print("wrote", a.out)
