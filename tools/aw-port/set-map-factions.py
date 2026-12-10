"""Give the ported AW maps their factions (AW-FIX-1 item B: Delta vs PMC).

The maps' arenas carry `allieschar "delta"` / `axischar "pmcmw3"`, but the engine's in-match
`getmapcustom()` only knows the arenas of HMW's `mp/basemaps.arena` (a ported usermap's own
`.arena` is in our 128-slot list for the UI only), so `getmapcustom("allieschar")` returns ""
and `_gamelogic` falls back to `game["allies"]` ("marines"). This script writes a loose map
script per map (`data\\mwx\\maps\\mp\\<map>.gsc`, which the engine loads before the zone rawfile)
that sets `game["allies"]`/`game["axis"]` right after `maps\\mp\\_load::main()` - the same lines
port-map.ps1's Write-MapScript emits for a fresh port.

    python tools\\aw-port\\set-map-factions.py            # dry run
    python tools\\aw-port\\set-map-factions.py --write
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
MAPS = [
    "mp_refraction", "mp_dam", "mp_lab2", "mp_spark", "mp_climate_3", "mp_comeback", "mp_sector17",
    "mp_lost", "mp_laser2", "mp_detroit", "mp_torqued", "mp_fracture", "mp_greenband", "mp_levity",
    "mp_instinct", "mp_kremlin", "mp_lair", "mp_bigben2", "mp_perplex_1", "mp_liberty", "mp_recovery",
    "mp_venus", "mp_prison", "mp_clowntown3", "mp_blackbox", "mp_highrise2", "mp_solar", "mp_seoul2",
    "mp_terrace", "mp_urban", "mp_hillside_ss",
]
FACTIONS = (
    "\n\t// AW-FIX-1 item B: the engine's in-match arena lookup has no entry for a ported map\n"
    "\t// (getmapcustom(\"allieschar\") is empty), so _gamelogic falls back to these.\n"
    "\tgame[\"allies\"] = \"delta\";\n"
    "\tgame[\"axis\"] = \"pmcmw3\";\n"
)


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
        if "game[\"allies\"]" in text:
            print("already has the factions:", map_name)
            continue
        if not re.search(r"maps\\mp\\_load::main\(\);", text):
            print("skip (no _load::main):", map_name)
            continue
        text = re.sub(r"(maps\\mp\\_load::main\(\);[ \t]*\r?\n)", lambda m: m.group(1) + FACTIONS, text, count=1)
        # AW's utility helpers have no H1 equivalent under the same name: getstruct(name, key) is
        # H1's getent(name, key), getstructarray is getentarray (spark/terrace/urban call them).
        text = text.replace("common_scripts\\utility::getstructarray(", "getentarray(")
        text = text.replace("common_scripts\\utility::getstruct(", "getent(")
        print("factions ->", map_name)
        if not args.write:
            continue
        dst = os.path.join(OUT, map_name + ".gsc")
        io.open(dst, "w", encoding="utf-8", newline="").write(text)
        written += 1
    if args.write:
        print("wrote %d loose map script(s) to %s" % (written, OUT))


if __name__ == "__main__":
    main()
