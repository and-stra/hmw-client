"""Checks the H1 dump of a ported map for what the H1 build and the client need (WAW-PILOT-1-11).

The converter cannot produce these itself (IW3 has no glass_map/fx_map/aipaths asset), so the
pipeline stages them - and fails the map when one is missing:

  glassmap, fxmap            maps/mp/<map>.d3dbsp.glassmap / .fxmap
  aipaths                    aipaths/<map>.csv + the `aipaths,aipaths/<map>.csv` csv row
  trigger table              maps/mp/<map>.d3dbsp.ents.triggers with models/hulls,
                             every `trigger_*` entity's "*N" inside the model count
  entity models              every non-brush "model" name of the .ents is an xmodel of the dump
  vote image                 compass_map_<map>_vote (the vote screen asks for it)

    python tools\\waw-port\\check-dump.py <dump dir> <map>
"""
import argparse
import io
import os
import re
import struct
import sys


def read_text(path):
    return io.open(path, encoding="utf-8", errors="replace").read()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("dump")
    ap.add_argument("map")
    args = ap.parse_args()

    dump = args.dump
    map_name = args.map
    maps_dir = os.path.join(dump, "maps", "mp")
    csv_path = os.path.join(dump, "%s.csv" % map_name)
    problems = []

    for extension in ("glassmap", "fxmap"):
        path = os.path.join(maps_dir, "%s.d3dbsp.%s" % (map_name, extension))
        if not os.path.isfile(path) or os.path.getsize(path) == 0:
            problems.append("%s missing" % extension)

    aipaths = os.path.join(dump, "aipaths", "%s.csv" % map_name)
    if not os.path.isfile(aipaths) or os.path.getsize(aipaths) == 0:
        problems.append("aipaths csv missing")
    if os.path.isfile(csv_path):
        rows = [line.rstrip("\n") for line in io.open(csv_path, encoding="utf-8", errors="replace")]
        if "aipaths,aipaths/%s.csv" % map_name not in rows:
            problems.append("csv row aipaths,aipaths/%s.csv missing" % map_name)
    else:
        problems.append("%s.csv missing" % map_name)

    ents_path = os.path.join(maps_dir, "%s.d3dbsp.ents" % map_name)
    triggers_path = ents_path + ".triggers"
    ents = read_text(ents_path) if os.path.isfile(ents_path) else ""
    trigger_count = 0
    if os.path.isfile(triggers_path):
        data = io.open(triggers_path, "rb").read()
        # the dump starts with the model count as a 32 bit value in the x64-zt asset format
        if len(data) >= 5:
            # x64-zt's dump: 0x03, then the model count as a 32 bit value
            trigger_count = struct.unpack("<I", data[1:5])[0]
    if trigger_count == 0:
        problems.append("trigger table empty")

    if ents:
        referenced = [int(n) for n in re.findall(r'"model"\s+"\*(\d+)"', ents)]
        if referenced:
            worst = max(referenced)
            if trigger_count and worst >= trigger_count:
                problems.append("entity model *%d but the trigger table has %d models" % (worst, trigger_count))
            if not trigger_count:
                problems.append("entity references *%d but there is no trigger table" % worst)

        names = {m for m in re.findall(r'"model"\s+"([^"]+)"', ents) if not m.startswith("*")}
        have = set()
        if os.path.isfile(csv_path):
            for line in io.open(csv_path, encoding="utf-8", errors="replace"):
                parts = line.rstrip("\n").split(",")
                if len(parts) >= 2 and parts[0] == "xmodel":
                    have.add(parts[-1].lstrip(","))
        known = set()
        known_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), "known-missing-models.txt")
        if os.path.isfile(known_file):
            for line in io.open(known_file, encoding="utf-8", errors="replace"):
                entry = line.split("#")[0].strip()
                if entry:
                    known.add(entry)
        for name in sorted(names - have):
            if name in known:
                print("known gap: entity model %s (no loaded zone provides it)" % name)
                continue
            problems.append("entity model %s is not in the dump" % name)

    vote = "compass_map_%s_vote" % map_name
    if os.path.isfile(csv_path):
        images = set()
        for line in io.open(csv_path, encoding="utf-8", errors="replace"):
            parts = line.rstrip("\n").split(",")
            if len(parts) >= 2 and parts[0] == "image":
                images.add(parts[-1].lstrip(","))
        if vote not in images:
            problems.append("vote image %s missing" % vote)

    if problems:
        for problem in problems:
            print("FAIL " + problem)
        return 2
    print("%s: glassmap/fxmap/aipaths/triggers(%d models)/models/vote image ok" % (map_name, trigger_count))
    return 0


if __name__ == "__main__":
    sys.exit(main())
