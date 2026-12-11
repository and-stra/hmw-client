"""Re-apply the H1 helper mapping to the loose map scripts of the AW ports.

Three AW maps (mp_spark, mp_terrace, mp_urban) ship their AW `main()` in the map zone; their
loose `data\\mwx\\maps\\mp\\<map>.gsc` is that script with H1's helpers substituted, because AW's
`common_scripts\\utility::getstruct(name, key)` / `getstructarray(name, key)` do not exist in H1
(they are `getent` / `getentarray` there).

The factions are *not* written here any more: every port's arena carries `allieschar "delta"` /
`axischar "pmcmw3"`, and the engine's in-match `getmapcustom()` reads the client's 128-slot arena
list, so the arena is the single source (verified 10 Dec on mp_dam, direct map start and via
`map mp_dam` from the menu).

    python tools\\aw-port\\fix-aw-map-helpers.py            # dry run
    python tools\\aw-port\\fix-aw-map-helpers.py --write
"""
import argparse
import io
import os
import re
import subprocess
import tempfile

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
TOOL = os.path.join(GAME, "x64zt.exe")
REPO = r"F:\hmw-client-pt"
OUT = os.path.join(REPO, "data", "mwx", "maps", "mp")
MAPS = ["mp_spark", "mp_terrace", "mp_urban"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)

    work = tempfile.mkdtemp(prefix="mapgsc-")
    written = 0
    for map_name in MAPS:
        ff = os.path.join(GAME, "hmw-usermaps", map_name, map_name + ".ff")
        if not os.path.isfile(ff):
            print("skip (no map):", map_name)
            continue
        subprocess.run([TOOL, "-game", "h1", "dumpasset", "rawfile", "maps/mp/%s.gsc" % map_name, ff],
                       cwd=work, capture_output=True, text=True)
        src = os.path.join(work, "dump", "assets", "maps", "mp", map_name + ".gsc")
        if not os.path.isfile(src):
            print("skip (no script in the zone):", map_name)
            continue
        text = io.open(src, encoding="utf-8", errors="replace", newline="").read()
        if "common_scripts\\utility::getstruct" not in text:
            print("nothing to map:", map_name)
            continue
        # AW's utility helpers have no H1 equivalent under the same name: getstruct(name, key) is
        # H1's getent(name, key), getstructarray is getentarray.
        text = text.replace("common_scripts\\utility::getstructarray(", "getentarray(")
        text = text.replace("common_scripts\\utility::getstruct(", "getent(")
        print("helpers ->", map_name)
        if not args.write:
            continue
        dst = os.path.join(OUT, map_name + ".gsc")
        io.open(dst, "w", encoding="utf-8", newline="").write(text)
        written += 1
    if args.write:
        print("wrote %d loose map script(s) to %s" % (written, OUT))


if __name__ == "__main__":
    main()
