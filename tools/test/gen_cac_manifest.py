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

# WEAPONS-1: never listed in the CAC (data/mwx/ui_scripts/cac_weapons, docs/weapons/mwr.md):
# the D1 duplicates, the two MWR rows outside the 11-gun DLC set, and the AW port (iw5_*)
OUT_OF_SCOPE = {"h1_janpst", "h1_junsho", "h1_feblmg", "h1_febsnp"}

out = []
for row_id, _id2, cls, namekey, ref in rows:
    if cls not in TABS or ref in OUT_OF_SCOPE or ref.startswith("iw5_"):
        continue
    cat, tab = TABS[cls]
    out.append({"ref": ref, "class": cls, "name": namekey, "cat": cat, "tab": tab,
                "slot": "0" if cat == "Primary" else "1"})  # melee: Secondary pick (meleeWeapon is HMW's deathstreak)

json.dump(out, sys.stdout, indent=1)
