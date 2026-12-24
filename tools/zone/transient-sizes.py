#!/usr/bin/env python
"""transient-sizes - size of every mp_vm_/mp_wm_ transient zone against the pool slots.

ZONE-DESIGN principle 2: a weapon model loads as a transient file into a fixed slot
(16 viewmodel, 104 worldweapon/lobby). Each file must fit the stock slot or the pool grows
(x slots x extra bytes) and an oversized one is an ERR_DROP at startup.

Slot sizes (ZONE-SPLIT-STEP1 3 / docs\\subsystems\\zones.md): vm 0x71C000 (7,454,720),
wm/lm 0x857000 (8,741,888).

    python transient-sizes.py --out F:\\hmw-workspace\\reports\\ERA\\transients.tsv
"""
import argparse
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ffhdr

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
ZONE_DIRS = [("zone", "stock"), (r"mwx\zone", "ours"), (r"hmw-mod\zone", "hmw")]
SLOTS = {"vm": 0x71C000, "wm": 0x857000, "lm": 0x857000}

MW2_GUNS = set(x[3:] if x.startswith("h2_") else x for x in """
h2_m4 h2_famas h2_scar h2_tavor h2_fal h2_m16 h2_masada h2_fn2000 h2_ak47
h2_mp5k h2_ump45 h2_kriss h2_p90 h2_uzi h2_ak74u
h2_sa80 h2_rpd h2_mg4 h2_aug h2_m240
h2_cheytac h2_barrett h2_wa2000 h2_m21
h2_spas12 h2_aa12 h2_striker h2_m1014 h2_model1887 h2_ranger
h2_usp h2_m9 h2_colt45 h2_deserteagle h2_coltanaconda
h2_pp2000 h2_glock h2_beretta393 h2_tmp
h2_m79 h2_rpg h2_m320 h2_semtex
""".split())

MWR_GUNS = set("""
ak47 g3 g36c m14 m16 m4 mp44 xmlar aprast augast
ak74u mp5 p90 skorpion uzi febsmg aprsmg augsmg
m60e4 rpd saw feblmg junlmg
barrett dragunov m21 m40a3 remington700 febsnp junsnp
m1014 winchester1200 kam12 junsho
beretta colt45 deserteagle usp deserteagle55 janpst aprpst augpst
rpg at4 stinger javelin
""".split())

NAME_RE = re.compile(r"^mp_(vm|wm|lm)_(.+?)_tr\.ff$")


def era_of(ref):
    if ref.startswith("h1_"):
        return "mwr"
    if ref.startswith(("h2_", "iw5_", "iw6_", "iw7_", "iw9_", "aw_")):
        base = ref[3:] if ref.startswith("h2_") else ref
        for gun in sorted(MW2_GUNS, key=len, reverse=True):
            if base == gun or base.startswith(gun + "_"):
                return "mw2"
        return "other"
    for gun in sorted(MWR_GUNS, key=len, reverse=True):
        if ref == gun or ref.startswith(gun + "_"):
            return "mwr"
    return "base"


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(r"F:\hmw-workspace\reports\ERA", "transients.tsv"))
    args = ap.parse_args(argv)

    rows = []
    for sub, origin in ZONE_DIRS:
        root = os.path.join(GAME, sub)
        if not os.path.isdir(root):
            continue
        for name in sorted(os.listdir(root)):
            m = NAME_RE.match(name)
            if not m:
                continue
            slot, ref = m.group(1), m.group(2)
            path = os.path.join(root, name)
            h = ffhdr.header(path)
            if not h:
                continue
            size = ffhdr.resident(path) or h["file"]
            rows.append((era_of(ref), slot, ref, origin, name, size, SLOTS[slot], h["file"]))

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("era\tslot\tref\torigin\tfile\tbytes\tslot_limit\tfile_bytes\tover\n")
        for era, slot, ref, origin, name, size, limit, fbytes in sorted(rows):
            f.write("%s\t%s\t%s\t%s\t%s\t%d\t%d\t%d\t%s\n" % (
                era, slot, ref, origin, name, size, limit, fbytes,
                "yes" if size > limit else ""))

    print("# %d transient files (%s)" % (len(rows), ", ".join(sorted(set(r[3] for r in rows)))))
    print("era\tslot\tfiles\tmax_MB\tsum_MB\tover_limit")
    for era in ("base", "mwr", "mw2", "other"):
        for slot in ("vm", "wm", "lm"):
            sel = [r for r in rows if r[0] == era and r[1] == slot]
            if not sel:
                continue
            over = [r for r in sel if r[5] > r[6]]
            print("%s\t%s\t%d\t%.2f\t%.0f\t%d" % (
                era, slot, len(sel), max(r[5] for r in sel) / 1048576.0,
                sum(r[5] for r in sel) / 1048576.0, len(over)))
    over = [r for r in rows if r[5] > r[6]]
    print("# over the slot limit: %d" % len(over))
    for r in over:
        print("  %s %s %s %.2f MB > %.2f MB" % (r[0], r[1], r[4], r[5] / 1048576.0,
                                                r[6] / 1048576.0))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
