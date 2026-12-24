// MWX: the sabotage (sab) spawns on the ported AW maps (AW-BOTS, 14 Dec 2026).
//
// H1's sab.gsc takes every spawn from the map's own `mp_sab_spawn*` set: the start spawns
// (mp_sab_spawn_<team>_start) while level.usestartspawns, then level.spawn_allies/axis from
// getspawnpointarray("mp_sab_spawn") sorted by script_noteworthy. There is no fallback.
//
// AW never shipped Sabotage: the AW sab spawn sets are leftover development data. On lab2 one
// allies and one axis respawn point are left, plus start spawns ~1530 units below the map centre;
// every player (the host too) spawned there, off the playable area, so the bots stood still for the
// whole match (AW-BOTS: lab2 static 3 of 3 runs; dam, whose leftover set is usable, moves 3 of 3).
//
// On an AW port the two functions below take the map's generic tdm spawns instead: start spawns
// mp_tdm_spawn_<team>_start (the pool itself when a map carries none), respawn pool mp_tdm_spawn for
// both teams. The stock branch is HMW's shipped sab.gsc copied unchanged, so the stock H1/IW4/MW3
// maps behave exactly as before. No sab.gsc copy, no zone change.
//
// Installed from init(): scripts/mp init() runs before the gametype main() in the load pass (the same
// place mwx_hp_aw.gsc relies on).

init()
{
	// scripts/mp also load in the frontend (virtual lobby); only run for a real map
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	// nothing else reads these hooks; leave every other gametype untouched
	if ( getdvar( "g_gametype" ) != "sab" )
		return;

	replacefunc( maps\mp\gametypes\sab::initspawns, ::mwx_sab_initspawns );
	replacefunc( maps\mp\gametypes\sab::getspawnpoint, ::mwx_sab_getspawnpoint );
}

// An AW port, recognised the way mwx_hp_aw.gsc does it: the map carries H1's hp_zone_center set
// (work\aw-ents: 4-6 per AW map, work\mw3-ents: 0). The stock H1 maps are excluded by hp's own map
// list. Cached: _gameobjects::main() may delete script entities later in the match.
mwx_sab_isaw()
{
	if ( isdefined( level.mwx_sab_aw ) )
		return level.mwx_sab_aw;

	level.mwx_sab_aw = 0;

	switch ( getdvar( "mapname" ) )
	{
	case "mp_backlot":
	case "mp_bloc":
	case "mp_bog":
	case "mp_bog_summer":
	case "mp_broadcast":
	case "mp_carentan":
	case "mp_cargoship":
	case "mp_citystreets":
	case "mp_convoy":
	case "mp_countdown":
	case "mp_crash":
	case "mp_crash_snow":
	case "mp_creek":
	case "mp_crossfire":
	case "mp_farm":
	case "mp_farm_spring":
	case "mp_killhouse":
	case "mp_overgrown":
	case "mp_pipeline":
	case "mp_shipment":
	case "mp_showdown":
	case "mp_strike":
	case "mp_vacant":
		return 0;
	}

	zones = getentarray( "hp_zone_center", "targetname" );
	if ( isdefined( zones ) && zones.size > 0 )
		level.mwx_sab_aw = 1;

	return level.mwx_sab_aw;
}

// sab::initspawns. The stock maps keep the stock branch; the AW ports take the tdm pool.
mwx_sab_initspawns()
{
	if ( !mwx_sab_isaw() )
	{
		mwx_sab_initspawns_stock();
		return;
	}

	level.spawnmins = ( 0.0, 0.0, 0.0 );
	level.spawnmaxs = ( 0.0, 0.0, 0.0 );

	// a map without tdm start spawns would spawn the first wave from nothing (getrandomstartspawn
	// on an empty set returns undefined and the player stays in spectator), so the pool is the start
	// set then
	startallies = "mp_tdm_spawn_allies_start";
	startaxis = "mp_tdm_spawn_axis_start";
	startsallies = mwx_sab_spawncount( startallies );
	startsaxis = mwx_sab_spawncount( startaxis );
	if ( startsallies == 0 )
		startallies = "mp_tdm_spawn";
	if ( startsaxis == 0 )
		startaxis = "mp_tdm_spawn";

	// the allies start next to the zone they defend; when the port's tdm allies start is on the other
	// side of the map, the two start names swap for this map
	swapped = 0;
	if ( startallies != "mp_tdm_spawn" && startaxis != "mp_tdm_spawn" )
	{
		if ( mwx_sab_swapstarts( startallies ) )
		{
			swapped = 1;
			name = startallies;
			startallies = startaxis;
			startaxis = name;
		}
	}

	maps\mp\gametypes\_spawnlogic::addstartspawnpoints( startallies );
	maps\mp\gametypes\_spawnlogic::addstartspawnpoints( startaxis );
	maps\mp\gametypes\_spawnlogic::addspawnpoints( "allies", "mp_tdm_spawn" );
	maps\mp\gametypes\_spawnlogic::addspawnpoints( "axis", "mp_tdm_spawn" );
	level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter( level.spawnmins, level.spawnmaxs );
	setmapcenter( level.mapcenter );

	level.spawn_axis = [];
	level.spawn_axis_planted = [];
	level.spawn_allies = [];
	level.spawn_allies_planted = [];

	pool = maps\mp\gametypes\_spawnlogic::getspawnpointarray( "mp_tdm_spawn" );
	foreach ( spawn_point in pool )
	{
		level.spawn_axis[level.spawn_axis.size] = spawn_point;
		level.spawn_axis_planted[level.spawn_axis_planted.size] = spawn_point;
		level.spawn_allies[level.spawn_allies.size] = spawn_point;
		level.spawn_allies_planted[level.spawn_allies_planted.size] = spawn_point;
	}

	level.mwx_sab_start_allies = startallies;
	level.mwx_sab_start_axis = startaxis;

	sides = "kept";
	if ( swapped )
		sides = "swapped";

	// print() for the live console, logprint() so the line also lands in hmw-mod\logs\games_mp.log
	line = "[mwx-sab] " + getdvar( "mapname" ) + ": spawns tdm, starts " + startsallies + "/" + startsaxis +
		", pool " + pool.size + ", sides " + sides;
	print( line );
	logprint( line );
}

mwx_sab_initspawns_stock()
{
	level.spawnmins = ( 0.0, 0.0, 0.0 );
	level.spawnmaxs = ( 0.0, 0.0, 0.0 );
	maps\mp\gametypes\_spawnlogic::addstartspawnpoints( "mp_sab_spawn_allies_start" );
	maps\mp\gametypes\_spawnlogic::addstartspawnpoints( "mp_sab_spawn_axis_start" );
	maps\mp\gametypes\_spawnlogic::addspawnpoints( "allies", "mp_sab_spawn" );
	maps\mp\gametypes\_spawnlogic::addspawnpoints( "axis", "mp_sab_spawn" );
	level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter( level.spawnmins, level.spawnmaxs );
	setmapcenter( level.mapcenter );
	level.spawn_axis = [];
	level.spawn_axis_planted = [];
	level.spawn_axis_planted = [];
	level.spawn_axis_planted = [];
	level.spawn_allies = [];
	level.spawn_allies_planted = [];
	level.spawn_allies_planted = [];
	level.spawn_allies_planted = [];

	spawn_allies = maps\mp\gametypes\_spawnlogic::getspawnpointarray( "mp_sab_spawn_allies_start" );

	foreach ( spawn_point in spawn_allies )
		level.spawn_allies[level.spawn_allies.size] = spawn_point;

	spawn_axis = maps\mp\gametypes\_spawnlogic::getspawnpointarray( "mp_sab_spawn_axis_start" );

	foreach ( spawn_point in spawn_axis )
		level.spawn_axis[level.spawn_axis.size] = spawn_point;

	var_0 = maps\mp\gametypes\_spawnlogic::getspawnpointarray( "mp_sab_spawn" );

	foreach ( var_2 in var_0 )
	{
		if ( !isdefined( var_2.script_noteworthy ) )
		{
			mwx_sab_spawn_error( var_2 );
			continue;
		}

		switch ( var_2.script_noteworthy )
		{
		case "axis":
			level.spawn_axis[level.spawn_axis.size] = var_2;
		case "axis_planted":
			level.spawn_axis_planted[level.spawn_axis_planted.size] = var_2;
			continue;
		case "allies":
			level.spawn_allies[level.spawn_allies.size] = var_2;
		case "allies_planted":
			level.spawn_allies_planted[level.spawn_allies_planted.size] = var_2;
			continue;
		default:
			mwx_sab_spawn_error( var_2 );
			continue;
		}
	}
}

// Era mwr (tasks\ERA-CONTRACT.md): sab::spawnpointerror is HMW's own function (the stock H1 sab.gsc
// has no such name - refs\dumps\hmw_files\maps\mp\gametypes\sab.gsc), so the same message is logged
// here instead of calling it. Era hmw keeps the HMW function below.
mwx_sab_spawn_error( spawnpoint )
{
	if ( scripts\mp\mwx_era::name() == "mwr" )
	{
		logprint( "mwx sab: spawn point without script_noteworthy: " + spawnpoint.origin );
		return;
	}

	maps\mp\gametypes\sab::spawnpointerror( spawnpoint );
}

// sab::getspawnpoint. Stock branch = HMW's shipped sab.gsc (its planted-spawn branch is commented
// out there: "this array of spawn point is broken on some maps").
mwx_sab_getspawnpoint()
{
	if ( !mwx_sab_isaw() )
	{
		var_0 = self.pers["team"];

		if ( game["switchedsides"] )
			var_0 = maps\mp\_utility::getotherteam( var_0 );

		if ( level.usestartspawns )
			var_1 = maps\mp\gametypes\_spawnlogic::getrandomstartspawn( "mp_sab_spawn_" + var_0 + "_start" );
		else if ( var_0 == "axis" )
			var_1 = maps\mp\gametypes\_spawnscoring::getspawnpoint_awayfromenemies( level.spawn_axis );
		else
			var_1 = maps\mp\gametypes\_spawnscoring::getspawnpoint_awayfromenemies( level.spawn_allies );

		return var_1;
	}

	team = self.pers["team"];

	if ( game["switchedsides"] )
		team = maps\mp\_utility::getotherteam( team );

	if ( level.usestartspawns )
	{
		startname = "mp_tdm_spawn";
		if ( team == "axis" )
		{
			if ( isdefined( level.mwx_sab_start_axis ) )
				startname = level.mwx_sab_start_axis;
		}
		else if ( isdefined( level.mwx_sab_start_allies ) )
			startname = level.mwx_sab_start_allies;

		return maps\mp\gametypes\_spawnlogic::getrandomstartspawn( startname );
	}

	if ( team == "axis" )
		return maps\mp\gametypes\_spawnscoring::getspawnpoint_awayfromenemies( level.spawn_axis );

	return maps\mp\gametypes\_spawnscoring::getspawnpoint_awayfromenemies( level.spawn_allies );
}

mwx_sab_spawncount( name )
{
	points = maps\mp\gametypes\_spawnlogic::getspawnpointarray( name );
	if ( !isdefined( points ) )
		return 0;

	return points.size;
}

// 1 when the allies start set is closer to the axis bomb zone than to its own (sab_bomb_allies is
// the zone the allies defend), so this map's two start names should swap
mwx_sab_swapstarts( startname )
{
	zoneallies = getent( "sab_bomb_allies", "targetname" );
	zoneaxis = getent( "sab_bomb_axis", "targetname" );
	if ( !isdefined( zoneallies ) || !isdefined( zoneaxis ) )
		return 0;

	points = maps\mp\gametypes\_spawnlogic::getspawnpointarray( startname );
	if ( !isdefined( points ) || points.size == 0 )
		return 0;

	centre = ( 0.0, 0.0, 0.0 );
	foreach ( spawn_point in points )
		centre = centre + spawn_point.origin;
	centre = centre / points.size;

	if ( distance( centre, zoneaxis.origin ) < distance( centre, zoneallies.origin ) )
		return 1;

	return 0;
}
