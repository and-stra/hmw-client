"""ATTACH-FIT-1 (22 Dec, user decision 6): the tactical knife of the HMW pistols that have the tac-knife
animations but no attachment asset. Each is a copy of tacknifem9 (stat-only: no view/world model, so
nothing to mount) with its own name; the kit rows are in src\\client\\component\\attach_kits.cpp and the
def/stat rows in stock_weapons.cpp. h2_colt45 needs no copy: hmw_attachments already ships
tacknifecolt45, only its kit row was missing.

Writes work\\dump\\mwx_tacknife (attachments\\<name>.json + mwx_tacknife.csv) and repack.ps1 builds it
as part 'tacknife_copies' of mwx_attachments. Run it, then repack mwx_attachments.

usage: python -I gen-tacknife-copies.py
"""
import json
import os

SRC = r"F:\hmw-workspace\work\dump\hmw_attachments\attachments\tacknifem9.json"
DST = r"F:\hmw-workspace\work\dump\mwx_tacknife"
NAMES = ["tacknifeberetta393", "tacknifefmg9", "tacknifeglock", "tacknifepp2000", "tacknifetmp"]

os.makedirs(os.path.join(DST, "attachments"), exist_ok=True)
with open(SRC, encoding="utf-8") as f:
    base = json.load(f)

rows = []
for name in NAMES:
    data = dict(base)
    data["internalName"] = name
    path = os.path.join(DST, "attachments", name + ".json")
    with open(path, "w", encoding="utf-8", newline="\r\n") as f:
        json.dump(data, f, indent=4)
        f.write("\n")
    rows.append("attachment," + name)
    print("wrote " + path)

csv = os.path.join(DST, "mwx_tacknife.csv")
with open(csv, "w", encoding="utf-8", newline="\r\n") as f:
    f.write("\r\n".join(rows) + "\r\n")
print("csv: %d rows" % len(rows))
