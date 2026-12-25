#!/usr/bin/env python
"""plan - where every asset of our eight zones belongs (STREAM, 25 Dec).

Two decisions per zone, both offline and both written out as a list a reviewer can check:

1. KEEPER (dedupe). An asset that sits in two zones the engine always loads together may
   stay in ONE. Which one:
     - the resolved era of the asset (reports\\ERA\\target-zones.tsv, the ZONES fixpoint:
       no reference crosses an era boundary after the sort) decides:
         mw2  -> a zone of the MW2 set   (mwx_mw2_rifles / _smg_lmg_sniper / _secondaries)
         mwr  -> a zone of the MWR set   (mwx_weapons / mwx_mwr)
         core -> a shared zone, the first loaded (mwx_ui, mwx_gameplay, mwx_attachments,
                 mwx_factions - era_zones.cpp order)
       so an MW2-only asset leaves the always-loaded zones instead of being copied there.
     - an asset whose name appears in any text of data\\mwx (Lua/GSC/CSV/JSON) is drawn or
       loaded by name, not only through an asset reference: it stays where it is.
2. ERA LEFTOVER (list only, ERA-ZONES-DESIGN S4): era-specific assets of a shared zone that
   no other zone holds cannot be dropped without a destination zone; they are listed with
   their MB so the S4 build can move them.

    python plan.py [zone ...]     -> out\\plan-<zone>.tsv, out\\plan-summary.txt
"""
import collections
import os
import re
import sys

REPORTS = r"F:\hmw-workspace\reports\ERA"
GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
OUT = os.path.join(os.environ.get("MWX_STREAM_WORK") or r"F:\hmw-workspace\work\stream", "out")
DATA = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "mwx")

SHARED = ["mwx_ui", "mwx_gameplay", "mwx_attachments", "mwx_factions"]
SET_MW2 = ["mwx_mw2_rifles", "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_mw2_plus"]
SET_MWR = ["mwx_weapons", "mwx_mwr"]
LOAD_ORDER = SHARED + SET_MW2 + SET_MWR
OURS = SHARED + ["mwx_mw2_rifles", "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries",
                 "mwx_weapons", "mwx_mwr"]


def together(a, b):
    if a == b:
        return False
    if a in SHARED and b in SHARED:
        return True
    if a in SET_MW2 and b in SET_MW2:
        return True
    if a in SET_MWR and b in SET_MWR:
        return True
    return a in SHARED or b in SHARED


def listing(zone):
    path = os.path.join(GAME, "asset_listing", "h1", zone + ".zone")
    out = set()
    if not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\n").split(",")
        if len(p) == 2 and p[1]:
            out.add((p[0], p[1]))
    return out


def text_tokens():
    tokens = set()
    pat = re.compile(r"[A-Za-z0-9_$~./-]{3,}")
    for root, _dirs, files in os.walk(DATA):
        for f in files:
            if not f.lower().endswith((".gsc", ".lua", ".csv", ".json", ".txt", ".menu")):
                continue
            try:
                blob = open(os.path.join(root, f), encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            tokens.update(pat.findall(blob))
    return tokens


def main():
    zones = sys.argv[1:] or OURS
    dup = []
    for line in open(os.path.join(REPORTS, "zone-duplicates.tsv"), encoding="utf-8"):
        p = line.rstrip("\n").split("\t")
        if len(p) < 5 or p[0] == "type":
            continue
        dup.append((p[0], p[1], p[2].split(","), float(p[3])))
    target = {}
    for line in open(os.path.join(REPORTS, "target-zones.tsv"), encoding="utf-8"):
        p = line.rstrip("\n").split("\t")
        if len(p) < 6 or p[0] == "target_zone":
            continue
        target[(p[2], p[3])] = (p[1], int(p[4]), p[5])       # era, unique bytes, why
    tokens = text_tokens()
    lists = {z: listing(z) for z in LOAD_ORDER}
    os.makedirs(OUT, exist_ok=True)
    summary = []
    for zone in zones:
        rows = []
        for atype, name, zs, mb in dup:
            if zone not in zs:
                continue
            others = [z for z in zs if together(zone, z)]
            if not others:
                continue
            era = target.get((atype, name), ("core", 0, "not in target-zones"))[0]
            if era == "mw2":
                pool = [z for z in others if z in SET_MW2]
            elif era == "mwr":
                pool = [z for z in others if z in SET_MWR]
            elif era == "core":
                pool = [z for z in others if z in SHARED]
            else:                                            # hmw-only: no era gain
                pool = []
            if not pool:
                continue
            keep = sorted(pool, key=LOAD_ORDER.index)[0]
            named = (len(name) >= 6 or "_" in name) and name in tokens
            if named:
                rows.append(["keep", zone, keep, atype, name, "%.2f" % mb,
                             "name in data\\mwx text: drawn/loaded by name"])
                continue
            rows.append(["drop", zone, keep, atype, name, "%.2f" % mb, "era " + era])
        if zone in SHARED:
            dropped = {(r[3], r[4]) for r in rows if r[0] == "drop"}
            for (atype, name) in sorted(lists.get(zone, ())):
                e = target.get((atype, name))
                if not e or e[0] not in ("mwr", "mw2"):
                    continue
                if (atype, name) in dropped:
                    continue
                rows.append(["s4", zone, "-", atype, name, "%.2f" % (e[1] / 1e6),
                             "era %s, no copy elsewhere" % e[0]])
        path = os.path.join(OUT, "plan-%s.tsv" % zone)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write("kind\tzone\tother\ttype\tname\tMB\twhy\n")
            for r in rows:
                f.write("\t".join(r) + "\n")
        drop = [r for r in rows if r[0] == "drop"]
        keep = [r for r in rows if r[0] == "keep"]
        s4 = [r for r in rows if r[0] == "s4"]
        per = collections.Counter()
        for r in drop:
            per[r[2]] += float(r[5])
        summary.append((zone, len(drop), sum(float(r[5]) for r in drop), len(keep),
                        len(s4), sum(float(r[5]) for r in s4),
                        ", ".join("%s %.0f" % k for k in per.most_common(3))))
    lines = ["%-26s %5s %9s %5s | %5s %9s | to" % ("zone", "drop", "MB", "keep", "s4", "MB")]
    for z, dn, dmb, kn, sn, smb, to in summary:
        lines.append("%-26s %5d %9.1f %5d | %5d %9.1f | %s" % (z, dn, dmb, kn, sn, smb, to))
    text = "\n".join(lines) + "\n"
    open(os.path.join(OUT, "plan-summary.txt"), "w", encoding="utf-8", newline="\n").write(text)
    print(text, end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
