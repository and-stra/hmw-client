#!/usr/bin/env python3
"""Find prop-hunt props that cannot be drawn as an entity (CLEAN-FIX-5, 19 Dec 2026).

A model whose materials are `mv/...` (vertex-lit) or `ml/...` (lightmapped) only works as a static
model. As a prop it ends the match: "Com_Error: Vertex type 1 doesn't have the information used by
shader lpo_sm_vl_... in material mv/...". The model name does not always show it (mp_derail's
ch_crate24x24), so this reads the materials of every listed prop from the map's fastfile.

    python tools\\ph-props\\check-materials.py                 # every map with a prop list
    python tools\\ph-props\\check-materials.py mp_recovery     # one or more maps

The zone is only read (a hard link in the work folder, removed again). Exit code 1 = a bad prop.
Props that are not in the map's own zone (stock models) are counted, not checked.
"""
import os
import re
import shutil
import subprocess
import sys

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LISTS = os.path.join(REPO, "data", "mwx", "ph_props")
WORK = r"F:\hmw-workspace\tmp\ph-props-check"
STATIC = re.compile(rb"m[vl]/[\w$~]+")


def props(map_name):
    with open(os.path.join(LISTS, "ph_props_%s.csv" % map_name), encoding="utf-8") as f:
        return [line.split(",")[0].strip() for line in f if line.strip()]


def dump_models(map_name, fastfile):
    """Every xmodel of the zone as .xmb in WORK\\<map>; returns that folder."""
    root = os.path.join(WORK, "root", "zone")
    out = os.path.join(WORK, map_name)
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(root, exist_ok=True)
    os.makedirs(out)
    link = os.path.join(root, map_name + ".ff")
    if os.path.exists(link):
        os.remove(link)
    os.link(fastfile, link)
    try:
        with open(os.path.join(out, "dump.log"), "wb") as log:
            subprocess.run([os.path.join(GAME, "x64zt.exe"), "-game", "h1", "-path", os.path.dirname(root),
                            "dumpasset", "xmodel", "*", map_name], cwd=out, stdout=log, stderr=log,
                           stdin=subprocess.DEVNULL, timeout=900)
    finally:
        os.remove(link)
    return os.path.join(out, "dump", "assets", "xmodel")


def main():
    maps = sys.argv[1:] or sorted(f[len("ph_props_"):-4] for f in os.listdir(LISTS) if f.endswith(".csv"))
    bad = 0
    for map_name in maps:
        fastfile = os.path.join(GAME, "hmw-usermaps", map_name, map_name + ".ff")
        if not os.path.exists(fastfile):
            print("%-16s no usermap zone, not checked" % map_name)
            continue
        models = dump_models(map_name, fastfile)
        if not os.path.isdir(models) or not os.listdir(models):
            print("%-16s FAIL: no models dumped (%s)" % (map_name, os.path.join(WORK, map_name, "dump.log")))
            bad += 1
            continue
        names = props(map_name)
        foreign = 0
        for name in names:
            path = os.path.join(models, name + ".xmb")
            if not os.path.exists(path):
                foreign += 1
                continue
            with open(path, "rb") as f:
                static = sorted({m.decode() for m in STATIC.findall(f.read())} - {name})
            if static:
                bad += 1
                print("%-16s BAD %s: %s" % (map_name, name, ", ".join(static)))
        print("%-16s %d props, %d not in the map zone" % (map_name, len(names), foreign), flush=True)
        shutil.rmtree(os.path.join(WORK, map_name), ignore_errors=True)
    print("%d bad" % bad)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
