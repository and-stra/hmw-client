"""A world material on a techset without LIT_SPOT / LIT_OMNI draws black where a spot lights it.

    check-spot-gap.py --tree <dump> --paths <GAME>/zonetool_paths

Proven on mp_waw_bgate (DONE-DAY2-LIGHT): with the env table of stock H1 the road stayed black
because the material's techset had no TECHNIQUE_LIT_SPOT; the env-0 build (which keeps only the sun)
lit it. So every material that is not an effect must have both techniques. Effects and 2d materials
are skipped: they are unlit and never take part in the lit pass.
"""
import argparse
import glob
import json
import os
import sys

SKIP_PREFIX = ("gfx_", "fx_", "$", "shadowcaster")
SKIP_TECHSET = ("2d", "effect", "particle", "distortion", "shadowcaster", "unlit", "wc_ocean_nolm", "tools", "particle_cloud")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--tree", required=True)
    ap.add_argument("--paths", required=True)
    args = ap.parse_args()

    cap = {}
    for folder in glob.glob(os.path.join(args.paths, "*", "dumped_techsets")):
        for entry in os.scandir(folder):
            if not entry.name.endswith(".techset.json"):
                continue
            name = entry.name[:-len(".techset.json")]
            techniques = json.load(open(entry.path, encoding="utf-8"))["techniques"]
            info = cap.setdefault(name, [False, False])
            info[0] = info[0] or bool(techniques.get("TECHNIQUE_LIT_SPOT"))
            info[1] = info[1] or bool(techniques.get("TECHNIQUE_LIT_OMNI"))

    gaps = {}
    total = 0
    for path in glob.glob(os.path.join(args.tree, "materials", "**", "*.json"), recursive=True):
        try:
            material = json.load(open(path, encoding="utf-8"))
        except (ValueError, OSError):
            continue
        name = material.get("name") or ""
        techset = material.get("techniqueSet->name") or ""
        if name.startswith(SKIP_PREFIX) or any(t in techset for t in SKIP_TECHSET) or not techset:
            continue
        total += 1
        spot, omni = cap.get(techset, [False, False])
        if not (spot and omni):
            gaps.setdefault((techset, spot, omni), []).append(name)

    print("%d materials checked, %d techsets without LIT_SPOT+LIT_OMNI" % (total, len(gaps)))
    for (techset, spot, omni), names in sorted(gaps.items()):
        print("  %-46s SPOT %s OMNI %s  %d materials, e.g. %s"
              % (techset, spot, omni, len(names), ", ".join(names[:3])))
    return 1 if gaps else 0


if __name__ == "__main__":
    sys.exit(main())
