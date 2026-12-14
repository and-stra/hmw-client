// MWX: the H1 hardpoint (hp) path on the ported AW maps (AW-HP, 14 Dec 2026).
//
// HMW's shipped maps\mp\gametypes\hp.gsc gates the mode on two hard-coded map lists:
//   * scripts\mp_patches\common::is_not_h1_map()   (the IW4/MW3 maps -> the hq radios)
//   * hp::ish1map()                                (the 23 stock H1 maps -> hp_zone_*)
// An AW map is in neither, so onstartgametype() never writes level.globalvariable[0] = "hp":
// _gameobjects::main() then deletes every `script_gameobjectname "hp"` entity (the hp_zone_N
// brushmodels), setupzones() sets nothing, and hardpointmainloop() runs on undefined zones. With
// script errors suppressed in the ship build the VM carries a stale reference and the next `++`
// dies at 0x14050D195 (AW-FINISH F6: 24 of 25 AW maps; stock mp_crash/mp_strike clean).
//
// The AW ports already carry H1's hp data: hp_zone_center (script_origin, target hp_zone_N),
// hp_zone_trigger (trigger_multiple) and the hp_zone_N brushmodels with `script_gameobjectname
// "hp"` (work\aw-ents). An AW map only needs to take hp's H1 branch; the hooks below do that.
// No hp.gsc copy, no zone change.
//
// Installed from init(): scripts/mp init() runs before the gametype main() in the load pass (the
// same place mwx_hodgepodge.gsc relies on), so hp::main() itself already calls mwx_hp_ish1map().
// The stock branches are copied unchanged, so stock H1 and IW4/MW3 maps behave exactly as before.

init()
{
	// scripts/mp also load in the frontend (virtual lobby); only run for a real map
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	// nothing else reads these hooks; leave every other gametype untouched
	if ( getdvar( "g_gametype" ) != "hp" )
		return;

	replacefunc( maps\mp\gametypes\hp::ish1map, ::mwx_hp_ish1map );
	replacefunc( maps\mp\gametypes\hp::initspawns, ::mwx_hp_initspawns );
}

// hp::ish1map, plus the AW ports (recognised by the H1 hp entities they carry).
// Cached: _gameobjects::main() deletes the `script_gameobjectname "hp"` entities after
// onstartgametype() asked, so a later getentarray() would say "not an hp map".
mwx_hp_ish1map()
{
	if ( isdefined( level.mwx_hp_h1path ) )
		return level.mwx_hp_h1path;

	map = getdvar( "mapname" );
	switch ( map )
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
		level.mwx_hp_aw = 0;
		level.mwx_hp_h1path = 1;
		return 1;
	}

	level.mwx_hp_h1path = 0;
	level.mwx_hp_aw = 0;

	// An AW port carries the H1 hp set; an IW4/MW3 map does not (work\mw3-ents: 0 hp_zone_center
	// on all 6, and HMW runs hp there on the hq_hardpoint radios). No cross-script map list is
	// called: the shipped scripts name it is_not_h1_map(), the GSC checker's reference snapshot
	// spells it is_iw4_map, and a link error in a scripts/mp file stalls the lobby (seen 07:32).
	zones = getentarray( "hp_zone_center", "targetname" );
	if ( isdefined( zones ) && zones.size > 0 )
	{
		level.mwx_hp_aw = 1;
		level.mwx_hp_h1path = 1;
	}

	return level.mwx_hp_h1path;
}

// hp::initspawns. Stock H1 maps keep the stock branch untouched; the AW ports use the map's generic
// spawnpoints and the IW4 respawn logic (AW maps carry no mp_hp_spawn set, work\aw-ents: 0 on all 31,
// and H1's branch wants the mp_hp_spawn_<team>_start start spawns during the grace period).
// The decision is level.mwx_hp_aw from mwx_hp_ish1map(): spawn points are not visible to
// getentarray(<spawn name>, "classname") - that is empty on stock H1 maps too - so an entity test
// here cannot tell the two families apart.
mwx_hp_initspawns()
{
	level.spawnmins = ( 0.0, 0.0, 0.0 );
	level.spawnmaxs = ( 0.0, 0.0, 0.0 );
	spawns = "tdm";
	h1 = mwx_hp_ish1map();

	if ( h1 && !level.mwx_hp_aw )
	{
		maps\mp\gametypes\_spawnlogic::addstartspawnpoints( "mp_hp_spawn_allies_start" );
		maps\mp\gametypes\_spawnlogic::addstartspawnpoints( "mp_hp_spawn_axis_start" );
		maps\mp\gametypes\_spawnlogic::addspawnpoints( "allies", "mp_hp_spawn" );
		maps\mp\gametypes\_spawnlogic::addspawnpoints( "axis", "mp_hp_spawn" );
		spawns = "hp";
	}
	else if ( h1 )
	{
		maps\mp\gametypes\_spawnlogic::addspawnpoints( "allies", "mp_tdm_spawn" );
		maps\mp\gametypes\_spawnlogic::addspawnpoints( "axis", "mp_tdm_spawn" );
		level.getspawnpoint = maps\mp\gametypes\hp::getspawnpointiw4;
	}
	else
	{
		maps\mp\gametypes\_spawnlogic::addspawnpoints( "allies", "mp_tdm_spawn" );
		maps\mp\gametypes\_spawnlogic::addspawnpoints( "axis", "mp_tdm_spawn" );
	}

	level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter( level.spawnmins, level.spawnmaxs );
	setmapcenter( level.mapcenter );

	zones = getentarray( "hp_zone_center", "targetname" );
	zonecount = 0;
	if ( isdefined( zones ) )
		zonecount = zones.size;
	// print() for the live console, logprint() so the line also lands in hmw-mod\logs\games_mp.log
	line = "[mwx-hp] " + getdvar( "mapname" ) + ": h1 path " + mwx_hp_ish1map() + ", zones " + zonecount + ", spawns " + spawns;
	print( line );
	logprint( line );
}
