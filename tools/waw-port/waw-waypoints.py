#!/usr/bin/env python3
"""WaW path nodes -> HMW bot graph (WAW-PILOT-1 item 7).

WaW's MP maps carry the path nodes its attack dogs used: `node_pathnode` entities with only an
origin (no `target` links, no angles - checked on all 23 maps, `work\\waw\\bots\\bots.tsv`). HMW's
bots are GSC (`maps/mp/bots/_bots*`) and ask the engine for path nodes, which a ported map does not
have, so the module below feeds them the same way the MW3 port does
(`tools/mw3-port/bw-waypoints.py`): `level.teleportgetactivenodesfunc` returns the origins and
`level.bot_random_path_function` sends a bot to a random one with `botsetscriptgoal`.

Differences from the MW3 script: the graph comes from the entity string (not a Bot Warfare
`wps_*.gsc`), and because WaW's nodes carry no links the links are built by distance.

    python tools\\waw-port\\waw-waypoints.py --ents <map>.d3dbsp.ents --map mp_dome \\
        --gsc-out work\\waw\\bots\\mp_dome_bots.gsc --csv-out work\\waw\\bots\\mp_dome_paths.csv

The map script must call `maps\\mp\\<map>_bots::setup()` before `maps\\mp\\_load::main()` and
`maps\\mp\\<map>_bots::override_wander()` after it (both are written by gen-waw-scripts.py when the
`_bots.gsc` exists).
"""
import argparse
import math
import re
from pathlib import Path

ENTITY = re.compile(r"\{([^{}]*)\}")
KEY = re.compile(r'"([^"]+)"\s+"([^"]*)"')
NODE_CLASS = "node_pathnode"
SPAWN_CLASS = re.compile(r'^mp_[a-z0-9_]*spawn[a-z0-9_]*$')
GOAL_TARGET = re.compile(r"^(hq_hardpoint|flag_primary|flag_secondary|bombzone|dd_bombzone|"
                         r"sab_bomb_[a-z]+|ctf_zone_[a-z]+|ctf_flag_[a-z]+|radiotrigger)$")

GSC_TEMPLATE = '''
// ---- WaW path nodes ({count} nodes, from {source}) --------------------------------------
// Written by tools\\waw-port\\waw-waypoints.py. The map script calls mwx_bw_setup() before
// _load::main() and mwx_bw_override_wander() after it (gen-waw-scripts.py adds both).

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


def parse_entities(text):
    for block in ENTITY.findall(text):
        ent = dict(KEY.findall(block))
        if ent:
            yield ent


def origin(ent):
    try:
        return tuple(float(v) for v in ent["origin"].split())
    except (KeyError, ValueError):
        return None


def load(ents_path):
    nodes, spawns, goals = [], [], []
    for ent in parse_entities(ents_path.read_text(encoding="utf-8", errors="replace")):
        cls = ent.get("classname", "")
        o = origin(ent)
        if o is None:
            continue
        if cls == NODE_CLASS:
            nodes.append(o)
        elif SPAWN_CLASS.match(cls):
            spawns.append(o)
        elif GOAL_TARGET.match(ent.get("targetname", "")):
            goals.append(o)
    return nodes, spawns, goals


def add_spawn_nodes(nodes, spawns, goals, gap, goal_gap, radius, max_links):
    """A bot that spawns far from every node stands still (the MW3 port's CLEAN-STATE M7 finding),
    and so does a bot ordered to a goal it cannot reach on foot: give each such point a node of its
    own, linked to its nearest nodes."""
    added = []
    for point, limit in [(p, gap) for p in spawns] + [(p, goal_gap) for p in goals]:
        if min(math.dist(point, n) for n in nodes) <= limit:
            continue
        if added and min(math.dist(point, n) for n in added) < 64.0:
            continue
        nodes.append(point)
        added.append(point)
    return len(added)


def link(nodes, radius, max_links):
    links = []
    for i, a in enumerate(nodes):
        ranked = sorted((j for j in range(len(nodes)) if j != i and math.dist(a, nodes[j]) <= radius),
                        key=lambda j: math.dist(a, nodes[j]))
        links.append(ranked[:max_links])
    return links


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--ents", type=Path, required=True, help="map .d3dbsp.ents from the OAT dump")
    ap.add_argument("--map", required=True)
    ap.add_argument("--gsc-out", type=Path)
    ap.add_argument("--csv-out", type=Path)
    ap.add_argument("--link-radius", type=float, default=260.0)
    ap.add_argument("--max-links", type=int, default=8)
    ap.add_argument("--spawn-gap", type=float, default=128.0)
    ap.add_argument("--goal-gap", type=float, default=64.0)
    args = ap.parse_args()

    nodes, spawns, goals = load(args.ents)
    if not nodes:
        print("no %s entities in %s" % (NODE_CLASS, args.ents))
        return 1
    base = len(nodes)
    added = add_spawn_nodes(nodes, spawns, goals, args.spawn_gap, args.goal_gap,
                            args.link_radius, args.max_links)
    links = link(nodes, args.link_radius, args.max_links)

    if args.gsc_out:
        # WAW-PILOT-1-27 item 2: %.6g prints exponent notation for small values (8.74228e-08 on
        # kwai), which GSC cannot parse ("syntax error, unexpected identifier"). Fixed point, and a
        # value that rounds to zero is written as a plain 0.
        points = "\n".join("\tpoints[points.size] = (%.6f, %.6f, %.6f);" % n for n in nodes)
        text = GSC_TEMPLATE.format(source=args.ents.name, count=len(nodes), points=points)
        args.gsc_out.parent.mkdir(parents=True, exist_ok=True)
        args.gsc_out.write_text(text, encoding="utf-8", newline="\n")
        print("%s: %d nodes (+%d spawn/goal) -> %s" % (args.map, base, added, args.gsc_out))

    if args.csv_out:
        out = [str(len(nodes))]
        for i, n in enumerate(nodes):
            out.append(",".join(["%.6f %.6f %.6f" % n, " ".join(str(j) for j in links[i]),
                                 "stand", "0 0 0"]))
        args.csv_out.parent.mkdir(parents=True, exist_ok=True)
        args.csv_out.write_text("\n".join(out) + "\n", encoding="utf-8")
        print("%s: %d nodes -> %s" % (args.map, len(nodes), args.csv_out))

    if not (args.gsc_out or args.csv_out):
        print("nothing to write: pass --gsc-out and/or --csv-out")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
