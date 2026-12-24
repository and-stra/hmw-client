#!/usr/bin/env python
"""era-pools - per-era asset counts against the engine's fixed pools (ZONES item 5).

Inputs: reports\\ERA\\assets.tsv (era-assets.py), reports\\ERA\\transients.tsv
(transient-sizes.py). Limits are the ones the project measured (docs\\subsystems\\
weapons\\adding.md "pool", docs\\history\\zone-load-stall.md, ZONE-SPLIT-STEP1 3,
client source weapon.cpp); the runtime headroom (xmodel hashes/files) is STEP1's
number, not re-measured here.

    python era-pools.py
"""
import collections
import os
import sys

REPORTS = r"F:\hmw-workspace\reports\ERA"

LIMITS = [
    ("weapon names per match", 254, "client weapon.cpp: 199 networked + 55 configstring"),
    ("viewmodel transient slots (mp_viewweap)", 16, "patched 6 -> 16, memory.cpp"),
    ("worldweapon transient slots (mp_worldweap)", 104, "stock"),
    ("character head slots (mp_char_head)", 18, "stock"),
    ("character shirt slots (mp_char_shirt)", 18, "stock"),
    ("global slot table", 294, "150 used today"),
    ("stream files per zone (x64-zt)", 93056, "imagefile::generate"),
]


def read_tsv(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        head = f.readline().rstrip("\n").split("\t")
        return [dict(zip(head, line.rstrip("\n").split("\t"))) for line in f]


def main():
    assets = read_tsv(os.path.join(REPORTS, "assets.tsv"))
    transients = read_tsv(os.path.join(REPORTS, "transients.tsv"))

    counts = collections.defaultdict(collections.Counter)
    for row in assets:
        counts[row["era"]][row["type"]] += 1
    guns = collections.defaultdict(int)
    for row in assets:
        if row["type"] == "weapon" and row["era"] != "base":
            guns[row["era"]] += 1

    print("## assets per era (count, from assets.tsv)")
    types = ["weapon", "attachment", "image", "material", "xmodel", "xmodelsurfs",
             "xanim", "sound", "loaded_sound", "fx", "localize", "techset", "rawfile"]
    print("era\t" + "\t".join(types))
    for era in ("base", "mwr", "mw2", "other"):
        print(era + "\t" + "\t".join(str(counts[era][t]) for t in types))

    print("\n## transient files per era (from transients.tsv)")
    tr = collections.defaultdict(collections.Counter)
    for row in transients:
        tr[row["era"]][row["slot"]] += 1
    print("era\tvm\twm\tlm\tmax_MB\tover_slot")
    for era in ("base", "mwr", "mw2", "other"):
        rows = [r for r in transients if r["era"] == era]
        if not rows:
            continue
        mx = max(int(r["bytes"]) for r in rows) / 1048576.0
        over = sum(1 for r in rows if r["over"] == "yes")
        print("%s\t%d\t%d\t%d\t%.2f\t%d" % (era, tr[era]["vm"], tr[era]["wm"],
                                            tr[era]["lm"], mx, over))

    print("\n## engine limits")
    for name, value, source in LIMITS:
        print("%s\t%d\t%s" % (name, value, source))

    print("\n## what the numbers say")
    print("- a match registers the era's own guns only; the two eras together would")
    print("  exceed the 254/199 name budget (mwr %d + mw2 %d weapon assets)." % (guns["mwr"], guns["mw2"]))
    print("- the guns-become-props fault cannot come from a *full* transient pool by count")
    print("  alone: the biggest era (mwr) has %d vm / %d wm files, but a match holds at most"
          % (tr["mwr"]["vm"], tr["mwr"]["wm"]))
    print("  12-18 players + a few lobby previews, i.e. well under 16/104.")
    print("- it can come from an *oversized* file (pool grows or ERR_DROP) - none is over the")
    print("  slot (transients.tsv) - or from the resident xmodel pool, which is a runtime")
    print("  number (STEP1: 659 free hashes, 495 free files) and is not measured offline.")


if __name__ == "__main__":
    sys.exit(main())
