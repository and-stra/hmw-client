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

	// NIGHT2-MODES (23 Dec 2026): the WaW ports carry no map script of ours, so mwx_mode_tags()
	// never runs there and hp loses the two things it gets on the AW/MW3 ports: the keep list
	// entry that stops _gameobjects::main() from deleting the `script_gameobjectname "hq"` radios
	// (H1's hp writes level.globalvariable[0] only for its own map names) and level.zones. The
	// entry is set here, before hp's onstartgametype reads it; zones are built in setupzones.
	if ( !isdefined( level.globalvariable ) )
		level.globalvariable = [];
	if ( !isdefined( level.globalvariable[0] ) )
		level.globalvariable[0] = "hp";

	// ish1map is HMW's own function (the stock H1 hp.gsc has no such check - refs\dumps\hmw_files\
	// maps\mp\gametypes\hp.gsc:69), so it is replaced only in the eras that load HMW's hp.gsc (role
	// hp_hmw_layer); initspawns/setupzones are stock names and are replaced in every era. One path,
	// the era's data decides - no era name here.
	if ( scripts\mp\mwx_era::role( "hp_hmw_layer" ) == "1" )
		replacefunc( maps\mp\gametypes\hp::ish1map, ::mwx_hp_ish1map );

	replacefunc( maps\mp\gametypes\hp::initspawns, ::mwx_hp_initspawns );
	replacefunc( maps\mp\gametypes\hp::setupzones, ::mwx_hp_setupzones );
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
		scripts\mp\mwx_hp_spawn::apply();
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

// CF3-OBJ: stock hp::setupzones(), plus a reachability filter for the AW ports. AW's hp zones sit
// on exo-suit-only spots (rooftops / cliff tops); the H1 path graph has no link to those nodes, so
// a bot ordered to the zone gets no path (getpathdist -1) and, since a hardpoint lasts 60 s before
// it moves, a first zone like that leaves the team score at 0. A zone whose nearest path node is
// not reachable from the map's own spawn points cannot be walked into by anyone without an exo
// suit either, so the AW ports keep only the reachable ones. Stock H1 maps run the stock body.
mwx_hp_setupzones()
{
	// IW4/MW3 port: mwx_mode_tags() already built level.zones from the map's hq_hardpoint radios
	// with hp::matchzonestotriggers(); keep them (this copy only holds the H1 hp_zone branch).
	if ( !mwx_hp_ish1map() )
	{
		// NIGHT2-MODES (23 Dec 2026): the WaW ports carry no map script of ours, so mode_tags' hp
		// block never ran and level.zones stayed undefined: hardpointmainloop() then had no zone to
		// activate and the team score stayed 0 on every WaW map (games_mp.log "h1 path 0, zones 0"
		// on mp_waw_castle/airfield/dome/hangar/makin_day). They ship neither hp_zone_center nor
		// hp_zone_trigger (work\p3\ents\mp_waw_*.ents: 0 of both on all 22), only WaW's own HQ set,
		// so build the list from those radios here, where hp is about to read it.
		if ( !isdefined( level.zones ) )
			level.zones = mwx_hp_port_zones();

		level.all_hp_zones = level.zones;
		return 1;
	}

	zoneorigins = maps\mp\gametypes\hp::getzonearray( "hp_zone_center" );
	zonetrigs = getEntArray( "hp_zone_trigger", "targetname" );
	level.zones = maps\mp\gametypes\hp::matchzonestotriggers( zoneorigins, zonetrigs );
	augorigins = maps\mp\gametypes\hp::getzonearray( "hp_zone_center_augmented" );
	augtrigs = getEntArray( "hp_zone_trigger_augmented", "targetname" );

	if ( isDefined( augorigins ) && isDefined( augtrigs ) )
	{
		augorigins = maps\mp\gametypes\hp::matchzonestotriggers( augorigins, augtrigs );

		if ( maps\mp\_utility::isaugmentedgamemode() )
		{
			foreach ( azone in augorigins )
			{
				for ( i = 0; i < level.zones.size; i++ )
				{
					if ( level.zones[i].script_index == azone.script_index )
					{
						level.zones[i] = azone;
					}
				}
			}
		}
	}


	if ( level.mwx_hp_aw && isdefined( level.zones ) && level.zones.size > 1 )
	{
		totalzones = level.zones.size;
		walkable = mwx_hp_walkable_zones( level.zones );
		if ( isdefined( walkable ) && walkable.size > 0 )
			level.zones = walkable;
		// CF3-KOTH: hp's getnextzonefromqueue -> shufflezones does
		// randomintrange(1, level.zonespawnqueue.size) and swap(0, index); with one zone
		// (mp_sector17: 4 of 5 dropped) the index is out of bounds and the match crashes
		// when the first hill expires (~120 s, dump 0x14013325C). Fixed order uses
		// getnextzone(), whose modulo-1 index is safe.
		if ( level.zones.size == 1 )
			level.randomzonespawn = 0;
		line = "[mwx-hp] " + getdvar( "mapname" ) + ": hp zones " + level.zones.size + "/" + totalzones + " random " + level.randomzonespawn;
		print( line );
		logprint( line );
	}

	level.all_hp_zones = level.zones;
	return 1;
}

// NIGHT2-MODES (23 Dec 2026): the hp zone list of a map that has no hp_zone_center and no map
// script of ours - the WaW ports. mwx_mode_tags() never runs there, so nothing built level.zones;
// setupzones() then handed an undefined list to hardpointmainloop() and no zone ever activated,
// so the team score stayed 0 on every WaW map (games_mp.log: "h1 path 0, zones 0" on
// mp_waw_castle/airfield/dome/hangar/makin_day). The maps ship WaW's HQ set - 7 `hq_hardpoint`
// radios, each inside its own `radiotrigger` brush (work\p3\ents\mp_waw_castle.ents) - which is
// exactly what H1's hardpoint needs, so the gametype's own matcher builds the zones from them.
mwx_hp_port_zones()
{
	mapname = getdvar( "mapname" );
	radios = getentarray( "hq_hardpoint", "targetname" );
	if ( !isdefined( radios ) || radios.size == 0 )
	{
		line = "[mwx-hp] " + mapname + ": no hp zone and no hq radio, hp has nothing to score on";
		print( line );
		logprint( line );
		return undefined;
	}

	// a radio that no radiotrigger touches is dropped by the matcher: give it a radius trigger
	// (mode_tags does the same for the MW3 ports)
	spawned = 0;
	foreach ( radio in radios )
	{
		covered = 0;
		trigs = getentarray( "radiotrigger", "targetname" );
		if ( isdefined( trigs ) )
		{
			foreach ( trig in trigs )
			{
				if ( radio istouching( trig ) )
				{
					covered = 1;
					break;
				}
			}
		}
		if ( !covered )
		{
			trig = spawn( "trigger_radius", radio.origin, ( 0, 0, 0 ), 96, 96 );
			trig.targetname = "radiotrigger";
			spawned++;
		}
	}

	// the matcher creates the zone useobjects (with objective ids); _gameobjects::init() resets
	// level.objidstart to 0 later, so keep our ids above that range (mode_tags does the same)
	if ( !isdefined( level.objidstart ) )
		level.objidstart = 100;

	zones = maps\mp\gametypes\hp::matchzonestotriggers( radios, getentarray( "radiotrigger", "targetname" ) );
	count = 0;
	if ( isdefined( zones ) )
		count = zones.size;

	line = "[mwx-hp] " + mapname + ": port zones " + count + " from " + radios.size + " hq radios (triggers spawned " + spawned + ")";
	print( line );
	logprint( line );

	return zones;
}


// CF3-OBJ: the AW ports keep AW's own hardpoint spots, and AW's path graph joins its cliff-top /
// rooftop hardpoints to the ground only through NEGOTIATION_BEGIN/END links (AW exo-suit boosts:
// a 136-155 unit vertical step). H1 bots cannot climb those links, so a bot ordered there walks to
// the cliff base and never touches the trigger; with hp's 60 s zone duration the team score stays 0
// (mp_climate_3, mp_lair, mp_liberty, mp_sector17). The table lists, per AW map, the
// hp_zone_center origins whose nearest path nodes are outside the map's largest walkable path
// component (built from the map's aipaths asset: links with negotiationLink == 0 only).
// setupzones() drops those zones on the AW ports; stock H1 and IW4/MW3 maps never reach this code.
mwx_hp_walkable_zones( zones )
{
	mapname = getdvar( "mapname" );
	out = [];

	for ( i = 0; i < zones.size; i++ )
	{
		z = zones[i];
		if ( mwx_hp_zone_walkable( mapname, z.origin ) )
		{
			out[out.size] = z;
		}
		else
		{
			line = "[mwx-hp] " + mapname + ": drop elevated hp zone " + z.script_index + " at " + z.origin;
			print( line );
			logprint( line );
		}
	}

	return out;
}

mwx_hp_zone_walkable( mapname, origin )
{
	switch ( mapname )
	{
	case "mp_blackbox":
		if ( distance( origin, (-1060, -456, 1148) ) < 64 )
			return 0;
		if ( distance( origin, (-1600, 1332, 852) ) < 64 )
			return 0;
		break;
	case "mp_climate_3":
		if ( distance( origin, (42, 1260, 216) ) < 64 )
			return 0;
		if ( distance( origin, (288, -1361, 272) ) < 64 )
			return 0;
		break;
	case "mp_clowntown3":
		if ( distance( origin, (-1040, -1128, 256) ) < 64 )
			return 0;
		break;
	case "mp_dam":
		if ( distance( origin, (824, 2308, 44) ) < 64 )
			return 0;
		break;
	case "mp_greenband":
		if ( distance( origin, (-92, 636, 71) ) < 64 )
			return 0;
		if ( distance( origin, (-488, -572, 51) ) < 64 )
			return 0;
		break;
	case "mp_highrise2":
		if ( distance( origin, (588, 6400, 2892) ) < 64 )
			return 0;
		break;
	case "mp_lab2":
		if ( distance( origin, (-1548, -615, 460) ) < 64 )
			return 0;
		if ( distance( origin, (-1020, 222, 383) ) < 64 )
			return 0;
		break;
	case "mp_lair":
		if ( distance( origin, (-434, -1236, 880) ) < 64 )
			return 0;
		if ( distance( origin, (-1600, 32, 792) ) < 64 )
			return 0;
		break;
	case "mp_laser2":
		if ( distance( origin, (1664, 448, 378) ) < 64 )
			return 0;
		if ( distance( origin, (-8, 400, 312) ) < 64 )
			return 0;
		break;
	case "mp_levity":
		if ( distance( origin, (1371, -2558, 1521) ) < 64 )
			return 0;
		if ( distance( origin, (-2024, -1863, 1457) ) < 64 )
			return 0;
		break;
	case "mp_liberty":
		if ( distance( origin, (-1188, 224, 212) ) < 64 )
			return 0;
		if ( distance( origin, (584, 2076, 204) ) < 64 )
			return 0;
		break;
	case "mp_perplex_1":
		if ( distance( origin, (448, 368, 264) ) < 64 )
			return 0;
		if ( distance( origin, (-568, -408, 712) ) < 64 )
			return 0;
		if ( distance( origin, (744, 392, 712) ) < 64 )
			return 0;
		break;
	case "mp_recovery":
		if ( distance( origin, (-64, 604, 193) ) < 64 )
			return 0;
		break;
	case "mp_sector17":
		if ( distance( origin, (1030, 1765, 1262) ) < 64 )
			return 0;
		if ( distance( origin, (-1344, 258, 1470) ) < 64 )
			return 0;
		if ( distance( origin, (-400, 1256, 1408) ) < 64 )
			return 0;
		if ( distance( origin, (-1272, 2322, 1403) ) < 64 )
			return 0;
		break;
	case "mp_seoul2":
		if ( distance( origin, (-420, 2164, 263) ) < 64 )
			return 0;
		if ( distance( origin, (-1242, 1267, 404) ) < 64 )
			return 0;
		break;
	case "mp_torqued":
		if ( distance( origin, (-188, -954, 1082) ) < 64 )
			return 0;
		break;
	case "mp_venus":
		if ( distance( origin, (-1736, 744, 624) ) < 64 )
			return 0;
		break;
	}

	return 1;
}
