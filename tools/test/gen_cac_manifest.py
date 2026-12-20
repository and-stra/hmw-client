#!/usr/bin/env python3
"""Write the CAC test manifest (ref, class, category tab) from stock_weapons_data.hpp.

  <python> tools/test/gen_cac_manifest.py > build/cac_manifest.json

The header is read from the repo this script lives in (tools/test/.. -> repo root);
HMW_CLIENT_DIR overrides the repo root for a copy of the script outside the tree.
"""
import json
import os
import re
import sys
from pathlib import Path

REPO = Path(os.environ.get("HMW_CLIENT_DIR") or Path(__file__).resolve().parents[2])
HEADER = REPO / "src" / "client" / "component" / "stock_weapons_data.hpp"
if not HEADER.is_file():
    sys.exit(f"gen_cac_manifest: missing {HEADER}")
src = HEADER.read_text(encoding="utf-8", errors="ignore")

# rows are { id, id2, class, namekey, ref, ... }
rows = re.findall(r'\{ "([^"]*)", "([^"]*)", "([^"]*)", "([^"]*)", "([^"]+)"', src)

TABS = {
    "weapon_assault": ("Primary", 0),
    "weapon_smg": ("Primary", 1),
    "weapon_sniper": ("Primary", 2),
    "weapon_heavy": ("Primary", 3),
    "weapon_secondary_machine_pistol": ("Secondary", 0),
    "weapon_secondary_shotgun": ("Secondary", 1),
    "weapon_pistol": ("Secondary", 2),
    "weapon_projectile": ("Secondary", 3),
    "weapon_melee": ("Secondary", 4),
}

# WEAPONS-1: never listed in the CAC (data/mwx/ui_scripts/cac_weapons, docs/subsystems/weapons/mwr.md):
# the D1 duplicates, the two MWR rows outside the 11-gun DLC set, and the AW port (iw5_*)
OUT_OF_SCOPE = {"h1_janpst", "h1_junsho", "h1_feblmg", "h1_febsnp"}
# WEAPONS-1 (3 Dec): MWR stock guns HMW already offers as h2_* - no CAC row (stock_weapons.cpp in_cac_scope)
OUT_OF_SCOPE |= {"h1_ak47", "h1_g36c", "h1_m16", "h1_m4", "h1_ak74u", "h1_mp5", "h1_p90", "h1_uzi",
                 "h1_rpd", "h1_m1014", "h1_winchester1200", "h1_barrett", "h1_m21", "h1_m40a3",
                 "h1_beretta", "h1_colt45", "h1_deserteagle", "h1_usp", "h1_deserteagle55", "h1_rpg"}

out = []
for row_id, _id2, cls, namekey, ref in rows:
    if cls not in TABS or ref in OUT_OF_SCOPE:
        continue
    # QUEUE-19 part 9: the AW exo crossbow is in scope (sniper); every other AW ref is not
    if ref.startswith("iw5_") and ref != "iw5_exocrossbow":
        continue
    cat, tab = TABS[cls]
    out.append({"ref": ref, "class": cls, "name": namekey, "cat": cat, "tab": tab,
                "slot": "0" if cat == "Primary" else "1"})  # melee: Secondary pick (meleeWeapon is HMW's deathstreak)

json.dump(out, sys.stdout, indent=1)
