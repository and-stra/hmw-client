#!/usr/bin/env python
"""verify-all - "a name may move, never vanish", across the whole zone set (STREAM).

For every rebuilt zone: take the installed zone's asset list, find the names the new zone
does not contain, and classify each one:

  moved      - on the drop list this build applied, and the zone that keeps it defines it
  kept       - still defined by one of the other zones of ours, stock or HMW (a stock or
               map zone provides it; nothing to do)
  LOST       - defined by no zone at all: the one thing the removal rule forbids

    python verify-all.py            -> out\\name-check.txt
"""
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib.util

spec = importlib.util.spec_from_file_location("dn", os.path.join(HERE, "diff-names.py"))
dn = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dn)

OURS = ["mwx_ui", "mwx_gameplay", "mwx_attachments", "mwx_factions", "mwx_mw2_rifles",
        "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_weapons", "mwx_mwr",
        "mwx_mw2_plus"]


def main():
    listing_dir = os.path.join(dn.GAME, "asset_listing", "h1")
    everywhere = {}
    for path in glob.glob(os.path.join(listing_dir, "*.zone")):
        zone = os.path.basename(path)[:-5]
        for line in open(path, encoding="utf-8", errors="replace"):
            p = line.rstrip("\n").split(",")
            if len(p) == 2 and p[1]:
                everywhere.setdefault(p[1], set()).add(zone)
    installed = {z: dn.installed_names(z) for z in OURS}
    built = sorted(os.path.basename(p)[:-3] for p in glob.glob(os.path.join(dn.OUT, "*.ff")))
    data = {}
    for z in OURS:
        path = os.path.join(dn.OUT, z + ".ff")
        if os.path.exists(path):
            raw = dn.zone_data(path)
            data[z] = (set(dn.TOKEN.findall(raw)), raw)
    rows = []
    total_lost = 0
    for zone in built:
        if not installed.get(zone):
            continue
        tokens, raw = data[zone]
        drops = dn.applied_drops(zone)
        missing = [n for n in sorted(installed[zone])
                   if n.encode("ascii", "replace") not in tokens
                   and n.encode("ascii", "replace") not in raw]
        moved = kept = lost = 0
        lost_names = []
        for name in missing:
            if name in drops and name in installed.get(drops[name], ()):
                moved += 1
                continue
            b = name.encode("ascii", "replace")
            found = False
            for other in OURS:
                if other == zone:
                    continue
                if other in data:
                    t, r = data[other]
                    if b in t or b in r:
                        found = True
                        break
                if name in installed.get(other, ()):
                    found = True
                    break
            if not found and everywhere.get(name):
                found = True
            if found:
                kept += 1
            else:
                lost += 1
                lost_names.append(name)
        total_lost += lost
        rows.append((zone, len(installed[zone]), len(missing), moved, kept, lost, lost_names))
    lines = ["%-26s %7s %7s %6s %6s %5s" % ("zone", "listed", "missing", "moved", "kept",
                                            "LOST")]
    for zone, n, m, mv, kp, lo, _names in rows:
        lines.append("%-26s %7d %7d %6d %6d %5d" % (zone, n, m, mv, kp, lo))
    for zone, n, m, mv, kp, lo, names in rows:
        for name in names[:40]:
            lines.append("LOST\t%s\t%s" % (zone, name))
        if lo > 40:
            lines.append("LOST\t%s\t... %d more" % (zone, lo - 40))
    text = "\n".join(lines) + "\n"
    open(os.path.join(dn.OUT, "name-check.txt"), "w", encoding="utf-8", newline="\n").write(text)
    print(text, end="")
    return 0 if total_lost == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
