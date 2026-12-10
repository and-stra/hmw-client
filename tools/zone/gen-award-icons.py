"""The four AAR award materials HMW's `mp/awardtable.csv` names but no zone ships (PT-FIX-2 Part B).

`awardtable.csv` (hmw_files) has 89 rows; 83 name a `medal_*` material that exists. Six rows name
`award_skull` (kills, longest killstreak, kd ratio), `award_hero` (knife kills), `award_trophy`
(assists) and `award_triumph` (deaths), and no zone or dump of this install has that art. This
script writes each as a copy of the closest stock medal material (same 2d techset, same image slot),
listed in the report as a substitution:

    award_skull   <- medal_kill_headshot   (headshot medal)
    award_hero    <- medal_kill_savior     (the "hero" rescue medal)
    award_trophy  <- medal_kill_avenger
    award_triumph <- medal_kill_after_life

    python tools\\zone\\gen-award-icons.py --write     # writes work\\dump\\mwx_award_icons
"""
import argparse
import io
import json
import os
import shutil

SRC = r"F:\games\Call of Duty Modern Warfare Remastered\dump\hmw_patch_common_mp"
OUT = r"F:\hmw-workspace\work\dump\mwx_award_icons"
PAIRS = [
    ("award_skull", "medal_kill_headshot"),
    ("award_hero", "medal_kill_savior"),
    ("award_trophy", "medal_kill_avenger"),
    ("award_triumph", "medal_kill_after_life"),
]
EXTS = {
    "state": ("statebits", "statebitsmap", "stateinfo"),
    "constantbuffer": ("cbi", "cbt"),
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    if not args.write:
        for t, s in PAIRS:
            print("%s <- %s" % (t, s))
        return
    if os.path.isdir(OUT):
        raise SystemExit("%s exists - move it to F:\\archive first" % OUT)
    rows = []
    for target, source in PAIRS:
        src = os.path.join(SRC, "materials", source + ".json")
        mat = json.load(io.open(src, encoding="utf-8"))
        mat["name"] = target
        dst = os.path.join(OUT, "materials", target + ".json")
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with io.open(dst, "w", encoding="utf-8", newline="\n") as f:
            json.dump(mat, f, indent=4)
            f.write("\n")
        for kind, exts in EXTS.items():
            for ext in exts:
                s = os.path.join(SRC, "techsets", kind, "2d", source + "." + ext)
                if not os.path.exists(s):
                    continue
                d = os.path.join(OUT, "techsets", kind, "2d", target + "." + ext)
                os.makedirs(os.path.dirname(d), exist_ok=True)
                shutil.copyfile(s, d)
        rows.append((target, source))
    with io.open(os.path.join(OUT, "mwx_award_icons.csv"), "w", encoding="utf-8",
                 newline="\r\n") as f:
        f.write("// AAR award materials HMW names but ships no art - tools\\zone\\gen-award-icons.py\n")
        for target, source in rows:
            f.write("// %s <- %s\n" % (target, source))
            f.write("material,%s\n" % target)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
