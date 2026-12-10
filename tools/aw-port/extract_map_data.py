#!/usr/bin/env python3
"""Extract the data the port needs from an AW map's entity string (x64-zt `*.d3dbsp.ents`).

Prints JSON:
  heli     { start: [...], loop: [...], leave: [...], crash: [...] }   (AW chopper path nodes, if any)
  bounds   [minx, miny, minz, maxx, maxy, maxz]                        (all entity origins)
  center   [x, y, z]
  modes    { dom: n, sd: n, hp: n, sab: n, ctf: n, gtnw: n, twar: n }  (gameobject counts)

AW marks the chopper path with `script_struct_heli` + `script_noteworthy so_chopper_boss_path_struct`
and `targetname chopper_boss_path_start`, the rest linked through `script_linkname`. H1 drops that
classname, so the port has to recreate H1's heli nodes from these origins (or from bounds).

Usage: extract_map_data.py <map>.d3dbsp.ents
"""
import json
import re
import sys

ENTITY = re.compile(r"\{([^{}]*)\}", re.S)
KV = re.compile(r'"([^"]+)"\s+"([^"]*)"')


def parse(path):
    text = open(path, encoding="latin-1", errors="replace").read()
    out = []
    for block in ENTITY.findall(text):
        out.append(dict(KV.findall(block)))
    return out


def origin(ent):
    value = ent.get("origin")
    if not value:
        return None
    try:
        x, y, z = (float(v) for v in value.split())
    except ValueError:
        return None
    return [x, y, z]


def main(path):
    ents = parse(path)
    nodes = {"start": [], "loop": [], "leave": [], "crash": []}
    for ent in ents:
        if ent.get("classname") == "script_struct_heli" or ent.get("script_noteworthy") == "so_chopper_boss_path_struct":
            o = origin(ent)
            if o is None:
                continue
            if ent.get("targetname") == "chopper_boss_path_start":
                nodes["start"].append(o)      # the approach node(s)
            else:
                nodes["loop"].append(o)       # the script_linkname chain (the orbit)
    # the playable area: spawn points (all entity origins include skybox props far outside the map,
    # torqued's reached 34000 units in y); all origins only when a map has no spawns
    spawns = [o for o in (origin(e) for e in ents if str(e.get("classname", "")).startswith("mp_") and "spawn" in str(e.get("classname", ""))) if o]
    origins = spawns or [o for o in (origin(e) for e in ents) if o]
    bounds = None
    center = None
    if origins:
        xs, ys, zs = zip(*origins)
        bounds = [min(xs), min(ys), min(zs), max(xs), max(ys), max(zs)]
        center = [(min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2, (min(zs) + max(zs)) / 2]

    def count(name):
        return sum(1 for e in ents if e.get("script_gameobjectname") == name or e.get("targetname") == name)

    data = {
        "entities": len(ents),
        "heli": nodes,
        "bounds": bounds,
        "center": center,
        "modes": {k: count(k) for k in ("dom", "sd", "hp", "sab", "ctf", "gtnw", "twar")},
    }
    json.dump(data, sys.stdout, indent=2)
    print()
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    sys.exit(main(sys.argv[1]))