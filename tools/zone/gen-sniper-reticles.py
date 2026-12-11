"""Generate the four sniper reticle materials HMW never shipped (round 2, 10 Dec).

The MWR snipers ask for `mtl_ret_h1_{099,239,246,248}_sniper` (missing-asset log) but HMW's
zones only ship the `_reflex` variant of each. The shipped `_sniper` variants of the other ids
differ from their `_reflex` material in exactly one texture row: the reticle background is
`ret_h1_reddot_background_solid_col` instead of the reflex background. This script dumps the
four `_reflex` materials from HMW's zone, writes the `_sniper` material (same techset, same
reticle image, the solid background) and copies the techset state/constant-buffer files to the
new material name (the build requires `<material>.stateinfo` for the techset).

Output: work\\dump\\mwx_fixes\\materials\\mtl_ret_h1_<id>_sniper.json + techsets\\... (the
repack.ps1 part `reticle_sniper` of mwx_weapons builds them).

    python tools\\zone\\gen-sniper-reticles.py            # dry run
    python tools\\zone\\gen-sniper-reticles.py --write
"""
import argparse
import io
import json
import os
import shutil
import subprocess

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work"
TOOL = os.path.join(GAME, "x64zt.exe")
ZONE = os.path.join(GAME, "hmw-mod", "zone", "hmw_patch_common_mp.ff")
TMP = os.path.join(WORK, "sniper-reticles-dump")
OUT = os.path.join(WORK, "dump", "mwx_fixes")
IDS = ("099", "239", "246", "248")
TECHSET = "reflexsight_cso_hss"
BACKGROUND = "ret_h1_reddot_background_solid_col"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    shutil.rmtree(TMP, ignore_errors=True)
    os.makedirs(TMP, exist_ok=True)
    for rid in IDS:
        p = subprocess.run([TOOL, "-game", "h1", "dumpasset", "material",
                            "mtl_ret_h1_%s_reflex" % rid, ZONE], cwd=TMP, capture_output=True, text=True)
        if "dumped to" not in (p.stdout + p.stderr):
            raise SystemExit("dumpasset failed for %s: %s" % (rid, (p.stdout + p.stderr)[-300:]))

    assets = os.path.join(TMP, "dump", "assets")
    mats = os.path.join(OUT, "materials")
    os.makedirs(mats, exist_ok=True)
    for rid in IDS:
        src = os.path.join(assets, "materials", "mtl_ret_h1_%s_reflex.json" % rid)
        data = json.load(io.open(src, encoding="utf-8-sig"))
        name = "mtl_ret_h1_%s_sniper" % rid
        data["name"] = name
        for tex in data.get("textureTable", []):
            if str(tex.get("image", "")).startswith("ret_h1_reddot_background"):
                tex["image"] = BACKGROUND
        print("%s -> %s (%s)" % (src, name, [t["image"] for t in data["textureTable"]]))
        if not args.write:
            continue
        io.open(os.path.join(mats, name + ".json"), "w", encoding="utf-8", newline="\n").write(
            json.dumps(data, indent=4) + "\n")
        for kind, exts in (("state", ("statebits", "statebitsmap", "stateinfo")),
                           ("constantbuffer", ("cbi", "cbt"))):
            for ext in exts:
                s = os.path.join(assets, "techsets", kind, TECHSET, "mtl_ret_h1_%s_reflex.%s" % (rid, ext))
                if not os.path.isfile(s):
                    raise SystemExit("missing techset file " + s)
                d = os.path.join(OUT, "techsets", kind, TECHSET, "%s.%s" % (name, ext))
                os.makedirs(os.path.dirname(d), exist_ok=True)
                shutil.copyfile(s, d)

    if args.write:
        print("wrote", OUT)
        print("now: powershell -File tools\\zone\\repack.ps1 -Zone mwx_weapons -NoDump")


if __name__ == "__main__":
    main()
