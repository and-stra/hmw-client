// MWX: the air support set-up of the World at War ports (23 Dec 2026).
//
// WaW has no helicopters, so its maps ship neither the heli nodes nor `airstrikeheight`:
//  - `_helicopter::init()` returns without `heli_start`/`heli_loop_start`, and every helicopter
//    streak (ah6_mp, helicopter_mp, pavelow_mp) refused;
//  - planes, care packages and the harrier fell back to z 850, which is inside mp_waw_subway.
//
// This spawns both from the map's own geometry: the spawns give the play area, traces give the sky
// and the highest roof. The heli path is LINKED (heli_fly_simple_path/heli_fly_loop_path follow
// `target`; nodes without one leave the helicopter hovering where it came in).
//
// Inlined into every WaW map script by tools\waw-port\gen-waw-scripts.py (a usermap zone rawfile
// cannot #include it). Call it BEFORE `maps\mp\_load::main()`.

mwx_waw_air()
{
	if ( isdefined( getent( "heli_start", "targetname" ) ) )
		return;

	spawns = [];
	foreach ( name in strtok( "mp_tdm_spawn mp_dm_spawn mp_dom_spawn", " " ) )
	{
		foreach ( ent in getentarray( name, "classname" ) )
			spawns[spawns.size] = ent.origin;
	}
	if ( spawns.size == 0 )
		return;

	lo = spawns[0];
	hi = spawns[0];
	foreach ( o in spawns )
	{
		lo = ( min( lo[0], o[0] ), min( lo[1], o[1] ), min( lo[2], o[2] ) );
		hi = ( max( hi[0], o[0] ), max( hi[1], o[1] ), max( hi[2], o[2] ) );
	}

	// the sky brush is the first "default" surface straight above an outdoor spawn; no spawn under the
	// sky (a fully roofed map): no limit
	sky = undefined;
	foreach ( o in spawns )
	{
		trace = bullettrace( o + ( 0, 0, 60 ), o + ( 0, 0, 12000 ), 0, undefined );
		if ( trace["fraction"] < 1 && trace["surfacetype"] == "default" && trace["position"][2] > hi[2] + 500 )
		{
			if ( !isdefined( sky ) || trace["position"][2] > sky )
				sky = trace["position"][2];
		}
	}

	center = ( ( lo[0] + hi[0] ) / 2, ( lo[1] + hi[1] ) / 2, 0 );
	rx = max( ( hi[0] - lo[0] ) * 0.35, 700 );
	ry = max( ( hi[1] - lo[1] ) * 0.35, 700 );

	// the highest roof under the circuit and inside it
	roof = hi[2];
	if ( isdefined( sky ) )
	{
		for ( ring = 1; ring <= 4; ring++ )
		{
			for ( yaw = 0; yaw < 360; yaw += 15 )
			{
				p = center + ( cos( yaw ) * rx * ring / 4, sin( yaw ) * ry * ring / 4, 0 );
				trace = bullettrace( p + ( 0, 0, sky - 32 ), p + ( 0, 0, lo[2] - 200 ), 0, undefined );
				if ( trace["fraction"] > 0 && trace["fraction"] < 1 && trace["position"][2] > roof )
					roof = trace["position"][2];
			}
		}
	}

	height = max( roof + 450, ( lo[2] + hi[2] ) / 2 + 1100 );
	if ( isdefined( sky ) )
		height = min( height, sky - 150 );
	center = ( center[0], center[1], height );

	marker = spawn( "script_origin", center );
	marker.targetname = "airstrikeheight";

	// the loop: 8 linked nodes, the last one points back at heli_loop_start
	count = 8;
	for ( i = 0; i < count; i++ )
	{
		yaw = i * 360 / count;
		name = "mwx_heli_loop_" + i;
		if ( i == 0 )
			name = "heli_loop_start";
		target = "mwx_heli_loop_" + ( i + 1 );
		if ( i == count - 1 )
			target = "heli_loop_start";
		mwx_waw_air_node( name, target, center + ( cos( yaw ) * rx, sin( yaw ) * ry, 0 ), yaw + 90 );
	}

	// in from both ends of the map, out over both sides, down in the middle
	mwx_waw_air_node( "heli_start", "mwx_heli_in", center + ( rx + 9000, 0, 600 ), 180 );
	mwx_waw_air_node( "heli_start", "mwx_heli_in", center + ( rx + 6000, -7000, 600 ), 135 );
	mwx_waw_air_node( "mwx_heli_in", undefined, center + ( rx * 0.9, 0, 0 ), 90 );
	mwx_waw_air_node( "heli_leave", undefined, center + ( 0, ry + 14000, 1200 ), 90 );
	mwx_waw_air_node( "heli_leave", undefined, center + ( 0, 0 - ry - 14000, 1200 ), 270 );
	mwx_waw_air_node( "heli_crash_start", "mwx_heli_crash_end", center, 0 );
	mwx_waw_air_node( "mwx_heli_crash_end", undefined, ( center[0], center[1], min( roof + 80, height ) ), 0 );

	level.mwx_waw_air = spawnstruct();
	level.mwx_waw_air.sky = sky;
	level.mwx_waw_air.roof = roof;
	level.mwx_waw_air.height = height;
}

mwx_waw_air_node( name, target, origin, yaw )
{
	node = spawn( "script_origin", origin );
	node.targetname = name;
	node.angles = ( 0, yaw, 0 );
	if ( isdefined( target ) )
		node.target = target;
}
