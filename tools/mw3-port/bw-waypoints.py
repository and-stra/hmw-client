#!/usr/bin/env python3
"""Convert Bot Warfare (IW5) waypoint GSC into GSC that HMW's own bots can use on a ported map.

Two outputs, both from the same waypoint file:

1. `--gsc-out <file>`: a GSC module for our map zone. HMW's bots are GSC
   (`maps/mp/bots/_bots*` in `patch_common_bots_mp.ff`): they walk by asking the engine for path
   nodes (`getallnodes()`, `botfindnoderandom()`), which ported MW3 maps do not have. This module
   replaces that source with the Bot Warfare graph:
     - `level.teleportgetactivenodesfunc` returns `{origin}` structs built from the waypoints, so
       `_bots::initbotmapextents()` gets real map bounds (with 0 nodes every extent stays 0 and the
       bots never move);
     - `level.bot_random_path_function[team]` returns `self botsetscriptgoal(<waypoint>, 128, "hunt")`
       - the origin-based goal the default personality already uses, so no engine nodes are needed.
   The map script must call `maps\\mp\\<map>_bots::setup()` before `_load::main()` and
   `maps\\mp\\<map>_bots::override_wander()` after it (the table is created inside `_bots::init`).

2. `--csv-out <file>`: the waypoint CSV x64-zt's `path_data::parse_from_botwarfare()` reads (only
   used when real engine path data is wanted; the module above does not need it).

Usage:
    python bw-waypoints.py --gsc wps_getaway.gsc --gsc-out mp_hillside_ss_bots.gsc \
        --name mp_hillside_ss
"""
import argparse
import math
import re
import sys
from pathlib import Path

ORIGIN = re.compile(r"waypoints\[(\d+)\]\.origin\s*=\s*\(\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*\)")
TYPE = re.compile(r'waypoints\[(\d+)\]\.type\s*=\s*"([^"]+)"')
CHILD = re.compile(r"waypoints\[(\d+)\]\.children\[(\d+)\]\s*=\s*(\d+)")
ANGLES = re.compile(r"waypoints\[(\d+)\]\.angles\s*=\s*\(\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*\)")

GSC_TEMPLATE = '''
// ---- Bot Warfare waypoints ({count} nodes, from {source}) -------------------------------
// Appended by tools\\mw3-port\\bw-waypoints.py. The map script calls mwx_bw_setup() before
// _load::main() and mwx_bw_override_wander() after it.

mwx_bw_setup()
{{
	level.mwx_bots_setup = 1;
	level.mwx_waypoints = mwx_bw_points();
	level.teleportgetactivenodesfunc = ::mwx_bw_nodes;
}}

mwx_bw_override_wander()
{{
	level.mwx_wander_pending = 1;
	level thread mwx_bw_wait_for_table();
}}

mwx_bw_wait_for_table()
{{
	level endon( "game_ended" );
	for ( i = 0; i < 600; i++ )
	{{
		if ( isdefined( level.bot_random_path_function ) )
		{{
			level.bot_random_path_function["allies"] = ::mwx_bw_random_path;
			level.bot_random_path_function["axis"] = ::mwx_bw_random_path;
			level.mwx_wander_done = 1;
			return;
		}}
		wait 0.1;
	}}
}}

mwx_bw_points()
{{
	points = [];
{points}
	return points;
}}

// what initbotmapextents() asks for: structs with an origin
mwx_bw_nodes()
{{
	out = [];
	points = level.mwx_waypoints;
	if ( !isdefined( points ) )
	{{
		points = mwx_bw_points();
	}}
	for ( i = 0; i < points.size; i++ )
	{{
		n = spawnstruct();
		n.origin = points[i];
		out[out.size] = n;
	}}
	return out;
}}

mwx_bw_random_path()
{{
	points = level.mwx_waypoints;
	if ( !isdefined( points ) || points.size == 0 )
	{{
		return 0;
	}}
	return self botsetscriptgoal( points[randomint( points.size )], 128, "hunt" );
}}
'''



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


SPAWN_CLASS = re.compile(r'"classname" "(mp_[a-z0-9_]*spawn[a-z0-9_]*)"')
SPAWN_ORIGIN = re.compile(r'"origin" "([-0-9.e]+) ([-0-9.e]+) ([-0-9.e]+)"')
# B5 (15 Dec): mode objectives bots walk to - hp/koth radios, dom flags, bomb/ctf/dd zones. mp_aground_ss
# hp zone 3 sat 120 units from the nearest node (0 within 100) and the hp bots stood still.
GOAL_TARGET = re.compile(r'"targetname" "(hq_hardpoint|flag_primary|flag_secondary|bombzone|dd_bombzone|'
                         r'sab_bomb_[a-z]+|ctf_zone_[a-z]+|ctf_flag_[a-z]+)"')


def add_spawn_nodes(nodes: dict, indices: list, ents: Path, gap: float, max_links: int,
                    goal_gap: float = 64.0) -> int:
    """Liberation (CLEAN-STATE M7, 15 Dec 2026): Bot Warfare's IW5 bots path from the nearest
    waypoint at any distance, the engine does not: a bot that spawns 211-626 units from every node
    stands still (65 of mp_park's 253 spawns are > 256 units out; Getaway's worst is 168). Teleported
    onto a node the same bots walk. So every spawn farther than `gap` from the graph gets a node of
    its own, linked both ways to its two nearest nodes on about the same height (|dz| < 80, else the
    nearest at all), skipping nodes whose links are full (the CSV caps them at --max-links and would
    drop a graph link). Spawns closer than 64 to an added node share it. Mode objectives (GOAL_TARGET)
    get the same treatment with the tighter `goal_gap`: a bot ordered to a goal must reach it on foot."""
    text = ents.read_text(encoding="utf-8", errors="replace")
    blocks = re.findall(r"\{[^{}]*\}", text)
    base = [(i, tuple(float(v) for v in nodes[i]["origin"])) for i in indices]
    triggers = []
    for block in blocks:
        if '"targetname" "radiotrigger"' not in block:
            continue
        o = SPAWN_ORIGIN.search(block)
        if o:
            triggers.append(tuple(float(v) for v in o.groups()))
    spawns = []
    for block in blocks:
        o = SPAWN_ORIGIN.search(block)
        if not o:
            continue
        if SPAWN_CLASS.search(block):
            spawns.append((tuple(float(v) for v in o.groups()), gap))
        elif GOAL_TARGET.search(block):
            origin = tuple(float(v) for v in o.groups())
            if '"targetname" "hq_hardpoint"' in block and triggers:
                # the capture volume is the radiotrigger brush: a node at the radio model
                # origin can sit outside it. Use the trigger origin xy and the floor height
                # of the nearest waypoint at that xy.
                trig = min(triggers, key=lambda p: (p[0] - origin[0]) ** 2 + (p[1] - origin[1]) ** 2)
                near = min(base, key=lambda e: (e[1][0] - trig[0]) ** 2 + (e[1][1] - trig[1]) ** 2)
                if (near[1][0] - trig[0]) ** 2 + (near[1][1] - trig[1]) ** 2 < 512 ** 2:
                    origin = (trig[0], trig[1], near[1][2])
                else:
                    origin = trig
            spawns.append((origin, goal_gap))
    added: list[tuple[int, tuple]] = []
    next_index = max(nodes) + 1
    for s, limit in spawns:
        if min(math.dist(s, p) for _, p in base + added) <= limit:
            continue
        if added and min(math.dist(s, p) for _, p in added) < min(64.0, limit):
            continue
        ranked = sorted((e for e in base if len(nodes[e[0]]["children"]) < max_links),
                        key=lambda e: math.dist(s, e[1]))
        level = [e for e in ranked if abs(e[1][2] - s[2]) < 80][:2] or ranked[:1]
        idx = next_index
        next_index += 1
        nodes[idx] = {"origin": [f"{v:g}" for v in s], "type": "stand",
                      "children": [e[0] for e in level], "angles": None}
        for e in level:
            nodes[e[0]]["children"].append(idx)
        added.append((idx, s))
    return len(added)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gsc", type=Path, required=True, help="Bot Warfare wps_*.gsc")
    parser.add_argument("--gsc-out", type=Path, help="write the <map>_bots.gsc module here")
    parser.add_argument("--csv-out", type=Path, help="write the x64-zt aipaths CSV here")
    parser.add_argument("--map", required=True, help="map/zone name, e.g. mp_hillside_ss")
    parser.add_argument("--max-links", type=int, default=8, help="cap the links per node (CSV only)")
    parser.add_argument("--spawn-ents", type=Path,
                        help="map .ents: add a linked node at every spawn point far from the graph (CSV only)")
    parser.add_argument("--spawn-gap", type=float, default=128.0,
                        help="a spawn this far (units) from every node gets its own node (default 128)")
    parser.add_argument("--goal-gap", type=float, default=64.0,
                        help="a mode objective (radio, flag, bomb/ctf zone) this far from every node gets its own node")
    args = parser.parse_args()

    nodes = parse(args.gsc.read_text(encoding="utf-8", errors="replace"))
    if not nodes:
        print(f"no waypoints in {args.gsc}", file=sys.stderr)
        return 1

    indices = sorted(i for i in nodes if nodes[i]["origin"])
    missing = [i for i in nodes if not nodes[i]["origin"]]
    if missing:
        print(f"warning: {len(missing)} waypoints without origin: {missing[:5]}", file=sys.stderr)

    if args.gsc_out:
        points = "\n".join(
            f"\tpoints[points.size] = ({nodes[i]['origin'][0]}, {nodes[i]['origin'][1]}, {nodes[i]['origin'][2]});"
            for i in indices
        )
        text = GSC_TEMPLATE.format(
            source=args.gsc.name,
            count=len(indices),
            map=args.map,
            name=args.map,
            points=points,
        )
        args.gsc_out.parent.mkdir(parents=True, exist_ok=True)
        args.gsc_out.write_text(text, encoding="utf-8")
        print(f"{args.gsc.name}: {len(indices)} waypoints -> {args.gsc_out}")

    if args.csv_out and args.spawn_ents:
        added = add_spawn_nodes(nodes, indices, args.spawn_ents, args.spawn_gap, args.max_links, args.goal_gap)
        indices = sorted(i for i in nodes if nodes[i]["origin"])
        print(f"{args.spawn_ents.name}: {added} spawn nodes added (spawns > {args.spawn_gap:g} units from the graph)")

    if args.csv_out:
        remap = {old: new for new, old in enumerate(indices)}
        out = [str(len(indices))]
        dropped = 0
        for old in indices:
            n = nodes[old]
            links = [remap[c] for c in n["children"] if c in remap]
            if len(links) > args.max_links:
                dropped += len(links) - args.max_links
                links = links[: args.max_links]
            angles = n["angles"] or ["0", "0", "0"]
            out.append(",".join([" ".join(n["origin"]), " ".join(str(x) for x in links), n["type"], " ".join(angles)]))
        args.csv_out.parent.mkdir(parents=True, exist_ok=True)
        args.csv_out.write_text("\n".join(out) + "\n", encoding="utf-8")
        print(f"{args.gsc.name}: {len(indices)} nodes -> {args.csv_out} ({dropped} links dropped)")

    if not (args.gsc_out or args.csv_out):
        print("nothing to write: pass --gsc-out and/or --csv-out", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())