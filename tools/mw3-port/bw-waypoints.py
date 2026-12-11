#!/usr/bin/env python3
"""Convert Bot Warfare (IW5) waypoint GSC into the CSV that x64-zt reads for an `aipaths` asset.

x64-zt's H1 `path_data::init` tries `parse_from_botwarfare()` first: it opens the name from the
zone CSV row (`aipaths,<path>`) as a CSV of waypoints and builds the engine `PathData` (pathnodes,
links with distances, the node tree, and `node_pathnode` entities for the map ents). That is the
only way a ported MW3 map gets path nodes: MW3 MP zones carry no path data at all (checked with
`x64zt -game iw5 listzone`), so HMW's bots - which call getallnodes()/getnodesinradius() - find an
empty graph and stand still.

Input: a Bot Warfare waypoint file, e.g.
    waypoints[N].origin = ( x, y, z );
    waypoints[N].type   = "stand";
    waypoints[N].children[0] = M;
    waypoints[N].angles = ( pitch, yaw, roll );

Output (x64-zt csv::parser, ',' delimiter, space inside a field):
    <node count>
    x y z,<link indices separated by spaces>,<type>,<pitch yaw roll>

Usage:
    python bw-waypoints.py --gsc wps_vortex.gsc --out aipaths/mp_six_ss.csv
"""
import argparse
import re
import sys
from pathlib import Path

ORIGIN = re.compile(r"waypoints\[(\d+)\]\.origin\s*=\s*\(\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*\)")
TYPE = re.compile(r'waypoints\[(\d+)\]\.type\s*=\s*"([^"]+)"')
CHILD = re.compile(r"waypoints\[(\d+)\]\.children\[(\d+)\]\s*=\s*(\d+)")
ANGLES = re.compile(r"waypoints\[(\d+)\]\.angles\s*=\s*\(\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*\)")


def parse(text: str):
    nodes: dict[int, dict] = {}

    def node(index: int) -> dict:
        return nodes.setdefault(index, {"origin": None, "type": "stand", "children": [], "angles": None})

    for match in ORIGIN.finditer(text):
        node(int(match.group(1)))["origin"] = [match.group(2), match.group(3), match.group(4)]
    for match in TYPE.finditer(text):
        node(int(match.group(1)))["type"] = match.group(2)
    for match in CHILD.finditer(text):
        node(int(match.group(1)))["children"].append(int(match.group(3)))
    for match in ANGLES.finditer(text):
        node(int(match.group(1)))["angles"] = [match.group(2), match.group(3), match.group(4)]
    return nodes


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gsc", type=Path, required=True, help="Bot Warfare wps_*.gsc")
    parser.add_argument("--out", type=Path, required=True, help="the <tree>/aipaths/<map>.csv to write")
    parser.add_argument("--max-links", type=int, default=8, help="cap the links per node (BW can have more)")
    args = parser.parse_args()

    nodes = parse(args.gsc.read_text(encoding="utf-8", errors="replace"))
    if not nodes:
        print(f"no waypoints in {args.gsc}", file=sys.stderr)
        return 1

    missing = [i for i, n in nodes.items() if not n["origin"]]
    if missing:
        print(f"warning: {len(missing)} waypoints without origin: {missing[:5]}", file=sys.stderr)

    indices = sorted(i for i in nodes if nodes[i]["origin"])
    remap = {old: new for new, old in enumerate(indices)}
    count = len(indices)

    out = [str(count)]
    dropped = 0
    for old in indices:
        n = nodes[old]
        links = []
        for child in n["children"]:
            if child in remap:
                links.append(remap[child])
            else:
                dropped += 1
        if len(links) > args.max_links:
            dropped += len(links) - args.max_links
            links = links[: args.max_links]
        angles = n["angles"] or ["0", "0", "0"]
        out.append(",".join([" ".join(n["origin"]), " ".join(str(x) for x in links), n["type"], " ".join(angles)]))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"{args.gsc.name}: {count} nodes -> {args.out} ({dropped} links dropped)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())