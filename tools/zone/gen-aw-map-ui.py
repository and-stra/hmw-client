#!/usr/bin/env python3
"""N40: the AW maps' 2d UI materials that no loaded zone has.

The maps' own killstreak HUD asks for per-map materials (`dpad_killstreak_<map>` and its
`_inactive`/`_static` variants, `compass_objpoint_*`), mp_dam's killstreak asks for the
`s1_railgun_hud_*` pieces and `charged_shot_reticle`. All of them live in AW's ui_mp/patch_ui_mp
zones, so the port never shipped them and the HUD drew the default checkerboard. They are all
`2d_s1` (a 2d techset), so - unlike the AW *model* materials (item E, parked) - they carry no
renderer risk.

Input : the per-map missing lists (`work\\aw-missing-<map>.txt`, the mwx-logs\\missing-assets.log
        format) and the AW map dumps (`zonetool.exe -game s1 dumpmap <map> --target h1`).
Output: the row list `GAME\\zone_source\\mwx_gameplay\\aw_map_ui.txt` the repack part `aw_map_ui`
        builds (files staged by tools\\zone\\stage-aw-map-assets.py into work\\dump\\aw_map_assets).

`dpad_killstreak_dam_static` exists in no AW zone: it ships as a copy of `dpad_killstreak_dam`
(same image, the "static" variant is the icon without the pulse).

    python tools\\zone\\gen-aw-map-ui.py --write
    python tools\\zone\\gen-aw-map-ui.py            # dry run
"""
import argparse
import io
import json
import os

AW = r"F:\games\Call of Duty Advanced Warfare\dump"
WORK = r"F:\hmw-workspace\work"
OUT = r"F:\games\Call of Duty Modern Warfare Remastered\zone_source\mwx_gameplay\aw_map_ui.txt"
STAGE = os.path.join(WORK, "dump", "aw_map_assets")
MAPS = ("mp_dam", "mp_greenband", "mp_blackbox", "mp_seoul2", "mp_terrace", "mp_urban", "mp_comeback")
# stand-ins for the names no AW zone ships (the closest shipped asset, as baseline_assets does)
STANDINS = {"dpad_killstreak_dam_static": "dpad_killstreak_dam"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    rows, missing = [], []
    for map_name in MAPS:
        names_file = os.path.join(WORK, "aw-missing-ui-%s.txt" % map_name)
        if not os.path.isfile(names_file):
            continue
        for line in io.open(names_file, encoding="utf-8"):
            line = line.strip()
            if not line.startswith("material,"):
                continue
            name = line.split(",", 1)[1]
            path = os.path.join(AW, map_name, "materials", name + ".json")
            if not os.path.isfile(path):
                if name in STANDINS:
                    continue  # written by the stand-in below
                missing.append(line)
                continue
            doc = json.load(io.open(path, encoding="utf-8"))
            rows.append("material," + name)
            for tex in doc.get("textureTable") or []:
                if tex.get("image"):
                    rows.append("image," + tex["image"])
    for name, source in STANDINS.items():
        rows.append("material," + name)
        src = os.path.join(STAGE, "materials", source + ".json")
        if args.write:
            text = io.open(src, encoding="utf-8-sig").read().replace('"name": "%s"' % source, '"name": "%s"' % name)
            io.open(os.path.join(STAGE, "materials", name + ".json"), "w", encoding="utf-8-sig", newline="").write(text)
    seen, unique = set(), []
    for r in rows:
        if r not in seen:
            seen.add(r)
            unique.append(r)
    if args.write:
        os.makedirs(os.path.dirname(OUT), exist_ok=True)
        with io.open(OUT, "w", encoding="utf-8", newline="\r\n") as f:
            f.write("// N40: the AW maps' 2d UI materials no loaded zone has (dpad killstreak icons, railgun\n")
            f.write("// HUD, reticles). 2d techsets only - no renderer risk, unlike the AW model materials.\n")
            for r in unique:
                f.write(r + "\n")
    print("%d row(s), %d material(s) -> %s%s" % (len(unique), len([r for r in unique if r.startswith("material,")]),
                                                 OUT, "" if args.write else " (dry run)"))
    for m in missing:
        print("  not in the dump:", m)


if __name__ == "__main__":
    main()
