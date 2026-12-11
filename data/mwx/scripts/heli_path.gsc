// MWX: the H1 heli node set for AW maps (Q6).
//
// HMW's `_helicopter::init()` (maps\mp\_helicopter.gsc) asserts on four node groups, by targetname:
//   heli_start, heli_loop_start, heli_leave, heli_crash_start
// AW maps carry none of them: their chopper path is `script_struct_heli` entities (targetname
// `chopper_boss_path_start` + a `script_linkname` chain), and H1's mapents converter drops that
// classname. The port's map script therefore passes the node origins - the AW chopper path when the
// map has one, else a rectangle derived from the map's entity bounds by tools\aw-port\port-map.ps1 -
// and this spawns them as script_origins.
//
// Call it BEFORE `maps\mp\_load::main()`: the gametype threads `_helicopter::init()` from
// `_hardpoints.gsc`, and it asserts when the nodes are missing (no heli/gunship killstreak).

mwx_heli_path(start, loop, leave, crash)
{
	mwx_heli_nodes("heli_start", start);
	mwx_heli_nodes("heli_loop_start", loop);
	mwx_heli_nodes("heli_leave", leave);
	mwx_heli_nodes("heli_crash_start", crash);
}

mwx_heli_nodes(targetname, origins)
{
	if (!isdefined(origins))
		return;

	foreach (origin in origins)
	{
		node = spawn("script_origin", origin);
		node.targetname = targetname;
		node.angles = (0, 0, 0);
		node.script_noteworthy = "mwx_heli_node";
	}
}