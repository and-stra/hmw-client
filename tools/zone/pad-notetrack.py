"""Pad weapon JSONs whose notetrackSoundMap is shorter than 36 entries.

x64-zt's weapondef.cpp reads `notetrackSoundMap[i]["Key"]` for i in 0..35 unconditionally, so a
dump that wrote an empty list (`[]`, a weapon without a notetrack map) makes the build die with
"type must be string, but is null". Empty entries are the same as no map. Work copy only.

    python pad-notetrack.py <zone source dir>
"""
import glob
import json
import os
import sys

PAD = {"Key": "", "Value": ""}


def main(root):
    changed = 0
    for p in glob.glob(os.path.join(root, "weapons", "*.json")):
        try:
            data = json.load(open(p, encoding="utf-8"))
        except (ValueError, OSError):
            continue
        touched = False
        ntm = data.get("notetrackSoundMap")
        if isinstance(ntm, list) and len(ntm) < 36:
            data["notetrackSoundMap"] = ntm + [dict(PAD)] * (36 - len(ntm))
            touched = True
        for override in data.get("notetrackOverrides") or []:
            m = override.get("notetrackSoundMap")
            if isinstance(m, list) and len(m) < 36:
                override["notetrackSoundMap"] = m + [dict(PAD)] * (36 - len(m))
                touched = True
        if touched:
            with open(p, "w", encoding="utf-8", newline="\n") as f:
                json.dump(data, f, indent=1)
            changed += 1
    print("padded %d weapon json(s) in %s" % (changed, root))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
