// MWX: bots on koth, and the hp/koth nearest-node fallback (PARALLEL-6, 14 Dec 2026).
//
// K1 (reports\PARALLEL-6.md): H1 ships maps\mp\bots\_bots_gametype_koth.gsc (scriptfile in the
// game's patch_common_bots_mp.ff). Its main() is the only place that does what a koth bot needs:
// setup_callbacks() sets level.bot_funcs["gametype_think"] = bot_koth_think, setup_bot_koth()
// gives every radio a script_label, its node set (bot_get_valid_nodes_in_trigger(radio.trig)), the
// entrance precache and level.bot_gametype_radios_precached[radio getentitynumber()]. Nothing
// calls it: no GSC in H1-GSC, HMW-GSC or our data names it, and the client's bot component only
// adds bots (src\client\component\bots.cpp). So on a koth map the default gametype think stays
// bot_war_think (maps\mp\bots\_bots.gsc::setup_callbacks), which only runs the personality update:
// the bots roam and fight and never walk into a hill - stock mp_crash included (AW-BOTS-2).
//
// The fix keeps the shipped script: we call its main() ourselves, once, and only when the shipped
// setup did not run (checked through the level flag that setup_bot_koth writes, so a build that
// does load it costs nothing). No copy of the koth think, no zone change.
//
// Second part, both modes: setup_bot_hp/setup_bot_koth fill zone.nodes with the nodes inside the
// zone trigger. A zone whose trigger holds no path node (BOT-AI-ANALYSIS row 1: aground_ss zone 3,
// 0 nodes within 100) leaves nodes empty, calculate_zone_node_extents divides a zero extent,
// zone_get_node_nearest_2d_bounds returns undefined and `node.origin` kills the precache thread -
// so no zone of that mode gets cached and every bot stays static. The replacement below is the
// stock body plus a nearest-node fallback, so a zone with nodes behaves exactly as before.
//
// Installed from init(): scripts/mp init() runs before the gametype main() in the load pass (the
// same place mwx_hp_aw.gsc and mwx_sab_aw.gsc rely on).

init()
{
	// scripts/mp also load in the frontend (virtual lobby); only run for a real map
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	gametype = getdvar( "g_gametype" );

	// NIGHT2-MODES (23 Dec 2026): a map that carries no map script of ours (the WaW ports) never
	// runs mwx_mode_tags(), so its HQ radios keep `script_gameobjectname "hq"` and
	// _gameobjects::main() deletes them once the gametype has paired them - the hill is then a
	// trigger with no radio, and no capture ever registers. Tag them with the running gametype the
	// way mode_tags does for the AW/MW3 ports (idempotent: issubstr guards a second pass).
	if ( gametype == "hp" || gametype == "koth" )
	{
		radios = getentarray( "hq_hardpoint", "targetname" );
		if ( isdefined( radios ) )
		{
			foreach ( radio in radios )
			{
				name = "";
				if ( isdefined( radio.script_gameobjectname ) )
					name = radio.script_gameobjectname;
				if ( !issubstr( name, gametype ) )
					radio.script_gameobjectname = name + " " + gametype;
			}
		}
	}

	// hp and koth are the two modes that build their node sets through this function; the other
	// gametypes keep the stock one
	if ( gametype == "hp" || gametype == "koth" )
		replacefunc( maps\mp\bots\_bots_gametype_common::bot_cache_entrances_to_zones, ::mwx_bot_cache_entrances_to_zones );

	if ( gametype == "koth" )
	{
		level thread mwx_koth_bots_install();
		level thread mwx_koth_settle_radios();
	}

	if ( gametype == "hp" )
		level thread mwx_hp_bots_install();

	if ( gametype == "dom" || gametype == "sd" || gametype == "sab" || gametype == "conf" )
		level thread mwx_mode_bots_install( gametype );

	// DAY3-MODES (23 Dec 2026): dd (demolition) has the same fault as dom/sd/sab/conf - the shipped
	// _bots_gametype_dd::main() installs bot_dd_think and is overwritten by _bots.gsc's default
	// think - but its think needs the bombzone setup from that main() (level.bombzones[*].bottargets,
	// the director that sets level.protect_radius), so the install runs main() once when its
	// precache flag is missing instead of only re-installing the callbacks.
	if ( gametype == "dd" )
		level thread mwx_dd_bots_install();

	// NIGHT2-MODES (23 Dec 2026): `set mwx_modes_debug 1` prints, every 10 s, everything a koth/hp
	// capture depends on (radios, their triggers, who stands inside, the zone lists), so one run
	// says which link is broken instead of only "team score 0". The thread waits for the dvar, so
	// it can be set before or during the match.
	level thread mwx_objectives_debug();
}

// One line per hill: origin, whether the gametype paired a trigger to it, how many players stand
// inside it (bots included), and the zone counts hp/koth read. Off unless mwx_modes_debug is 1 -
// but the thread always starts and waits for the dvar (NIGHT3-MODES, 23 Dec: the switch was read
// once in init(), and a dvar set from the lobby or during the match came too late, so a 120 s run
// printed nothing and the run told us nothing).
mwx_objectives_debug()
{
	level endon( "game_ended" );

	while ( getdvarint( "mwx_modes_debug", 0 ) == 0 )
		wait 2.0;

	wait 5.0;

	for ( ;; )
	{
		line = "[mwx-obj] " + getdvar( "mapname" ) + " " + getdvar( "g_gametype" );

		if ( isdefined( level.radios ) )
		{
			line = line + ": radios " + level.radios.size;
			foreach ( radio in level.radios )
			{
				inside = 0;
				has = 0;
				at = "";
				size = "";
				if ( isdefined( radio.trig ) )
				{
					has = 1;
					at = "" + radio.trig.origin;
					if ( isdefined( radio.trig.maxs ) && isdefined( radio.trig.mins ) )
						size = "" + ( radio.trig.maxs - radio.trig.mins );
					foreach ( player in level.players )
					{
						if ( isalive( player ) && player istouching( radio.trig ) )
							inside++;
					}
				}
				line = line + " [" + radio.origin + " trig " + has + " " + at + " size " + size + " in " + inside + "]";
			}
		}
		else
		{
			line = line + ": radios undefined";
		}

		if ( isdefined( level.zones ) )
		{
			line = line + ", zones " + level.zones.size;
			foreach ( zone in level.zones )
			{
				if ( isdefined( zone.origin ) )
					line = line + " " + zone.origin;
			}
		}
		if ( isdefined( level.all_hp_zones ) )
		{
			line = line + ", hp zones " + level.all_hp_zones.size;
			// DAY4-MODES (23 Dec 2026): the capture needs a player inside the zone's trigger, so print
			// the trigger box, who stands in it and the floor spot the bots are sent to
			foreach ( zone in level.all_hp_zones )
			{
				has = 0;
				at = "";
				bounds = "";
				inside = 0;
				spot = "none";
				if ( isdefined( zone.trig ) )
				{
					has = 1;
					at = "" + zone.trig.origin;
					if ( isdefined( zone.trig.mins ) && isdefined( zone.trig.maxs ) )
						bounds = "" + zone.trig.mins + ".." + zone.trig.maxs;
					foreach ( player in level.players )
					{
						if ( isalive( player ) && player istouching( zone.trig ) )
							inside++;
					}
				}
				if ( isdefined( zone.mwx_inside ) )
					spot = "" + zone.mwx_inside;
				line = line + " [hp " + zone.origin + " trig " + has + " " + at + " " + bounds + " in " + inside + " spot " + spot + "]";
			}
		}

		bots = 0;
		homed = 0;
		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;
			bots++;
			if ( isdefined( player.current_zone ) )
				homed++;
		}
		line = line + ", bots " + bots + " in zone " + homed;

		mwx_bots_log( line );
		wait 10.0;
	}
}

// CF4-PRE (18 Dec): dom, sd, sab and conf had the hp/koth fault too. The mode's main() runs, but
// _bots.gsc::setup_callbacks() comes later and puts bot_war_think back, so bots played Team Deathmatch
// on every map, stock ones included: in dom no bot had a flag as its goal. The tests missed it because
// they ran with Team Deathmatch's rules, where walking past a flag captured it at once.
// Unlike hp/koth the think is started once per life, not every 2 s: bot_dom_think picks a new flag
// every time it starts. A respawned bot falls back to the war think, so each life needs the start.
mwx_mode_bots_install( gametype )
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	// sabotage's tie break is played as Team Deathmatch
	if ( gametype == "sab" && maps\mp\_utility::is_true( game["tiebreaker"] ) )
		return;

	// the think of dom, sd and sab waits for this flag; without it the bots would stand still
	if ( gametype != "conf" )
	{
		while ( !isdefined( level.bot_gametype_precaching_done ) )
			wait 0.5;
	}

	mwx_bots_log( "[mwx-bots] " + getdvar( "mapname" ) + ": " + gametype + " think installed" );

	for ( ;; )
	{
		mwx_mode_bots_callbacks( gametype );

		foreach ( player in level.players )
		{
			if ( isai( player ) && isalive( player ) && !isdefined( player.mwx_mode_think ) )
				player thread mwx_mode_bot_start_think();
		}

		wait 1.0;
	}
}

mwx_mode_bot_start_think()
{
	self.mwx_mode_think = 1;
	self thread mwx_mode_bot_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_mode_bot_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_mode_think = undefined;
}

mwx_mode_bots_callbacks( gametype )
{
	switch ( gametype )
	{
		case "dom":
			maps\mp\bots\_bots_gametype_dom::setup_callbacks();
			break;
		case "sd":
			maps\mp\bots\_bots_gametype_sd::setup_callbacks();
			break;
		case "sab":
			maps\mp\bots\_bots_gametype_sab::setup_callbacks();
			break;
		case "conf":
			maps\mp\bots\_bots_gametype_conf::setup_callbacks();
			break;
	}
}

// DAY3-MODES (23 Dec 2026): dd. H1's dd.gsc is a real gametype (both bomb sites must go off) and H1
// ships maps\mp\bots\_bots_gametype_dd.gsc, but the engine's start of its main() does not survive
// _bots.gsc::setup_callbacks() (same fault as dom/sd/sab/conf, 18 Dec). The dd think also needs what
// main() builds: bot_setup_bombzone_bottargets() (level.bombzones[*].bottargets) and
// bot_dd_ai_director_update() (level.protect_radius). So: run main() once when its precache flag is
// missing, then keep the callbacks installed and the think running on every bot.
// Maps: the MW3/AW ports carry dd_bombzone gameobjects and mp_dd_spawn* spawns (checked 23 Dec, 30
// of 35 port trees); the WaW ports carry neither, so dd stays a lobby option there, not a playable
// mode - that is a map limit, not this script.
mwx_dd_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	if ( !isdefined( level.bot_gametype_precaching_done ) )
		maps\mp\bots\_bots_gametype_dd::main();

	waited = 0;
	while ( waited < 20 && !isdefined( level.bot_gametype_precaching_done ) )
	{
		wait 0.5;
		waited = waited + 0.5;
	}

	zones = -1;
	if ( isdefined( level.bombzones ) )
		zones = level.bombzones.size;

	// the test checks this
	level.mwx_dd_bots = 1;

	mwx_bots_log( "[mwx-dd] " + getdvar( "mapname" ) + ": bombzones " + zones +
		", think installed" );

	for ( ;; )
	{
		maps\mp\bots\_bots_gametype_dd::setup_callbacks();

		foreach ( player in level.players )
		{
			if ( isai( player ) && isalive( player ) && !isdefined( player.mwx_dd_think ) )
				player thread mwx_dd_bot_start_think();
		}

		wait 1.0;
	}
}

mwx_dd_bot_start_think()
{
	self.mwx_dd_think = 1;
	self thread mwx_dd_bot_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_dd_bot_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_dd_think = undefined;
}

// CF3-OBJ: hp's shipped bot setup runs early, but _bots.gsc::setup_callbacks() installs the default
// (war) think and the hp callbacks do not stay installed - the bots kept bot_war_think and never
// contested the zone (team score 0 on the failing port maps, current_zone never set). Re-install
// hp's callbacks after bots exist and restart the think on the current bots, same as koth.
mwx_hp_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
	{
		wait 0.5;
	}

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	wait 1.0;

	// CF3-KOTH: same respawn watchdog as koth: keep hp's callbacks installed and re-thread the
	// hp think on every bot so a respawned bot never falls back to the war think.
	level thread mwx_hp_think_watch();
	level thread mwx_hp_step_inside_watch();

	// DAY4-MODES (23 Dec 2026): level.all_hp_zones is written by hp::setupzones() in
	// onstartgametype(), i.e. after this thread starts on a map without a map script of ours (the
	// WaW ports). A one-shot check found it undefined, so only setup_callbacks() ran,
	// level.bot_gametype_precaching_done stayed unset and bot_hp_think waited for it forever: every
	// bot kept the war think and no team ever scored (hp castle 7 zones, score 0/0, 23 Dec).
	waited = 0;
	while ( waited < 120 && !isdefined( level.all_hp_zones ) )
	{
		wait 1.0;
		waited = waited + 1.0;
	}

	if ( !isdefined( level.bot_gametype_precaching_done ) && isdefined( level.all_hp_zones ) )
	{
		maps\mp\bots\_bots_gametype_hp::main();
	}
	else
	{
		maps\mp\bots\_bots_gametype_hp::setup_callbacks();
	}

	mwx_bots_log( "[mwx-hp] " + getdvar( "mapname" ) + ": hp think installed, restarting on current bots" );
	mwx_hp_restart_think_on_bots();
}

mwx_hp_restart_think_on_bots()
{
	if ( !isdefined( level.bot_funcs ) || !isdefined( level.bot_funcs["gametype_think"] ) )
		return;

	foreach ( player in level.players )
	{
		if ( !isai( player ) )
			continue;

		player notify( "bot_hp_think" );
		player notify( "bot_war_think" );
		wait 0.05;
		player thread[[level.bot_funcs["gametype_think"]]]();
	}
}

// CF3-KOTH: keep the koth callbacks installed and the koth think alive on every bot.
mwx_koth_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 2.0;
		if ( !isdefined( level.bot_funcs ) || !isdefined( level.radios ) || level.radios.size == 0 )
			continue;

		maps\mp\bots\_bots_gametype_koth::setup_callbacks();
		foreach ( player in level.players )
		{
			if ( !isai( player ) )
				continue;

			player notify( "bot_war_think" );
			player thread[[level.bot_funcs["gametype_think"]]]();
		}
	}
}

// CLEAN-FIX-5 (19 Dec 2026): a radio whose trigger holds no path node gets the nearest node as its
// goal (mwx_zone_nearest_nodes), and that node is outside the trigger: on mp_exchange the bots stood
// 100 units from the radio at -522 84 258 and never took it. For those radios only, a bot that is
// close walks on to a spot on the floor inside the trigger and stays there.
// DAY4-MODES (23 Dec 2026): the node sets are filled by setup_bot_koth(), which runs after this
// thread starts; the old single 5 s look found no nodes, gave up for the whole match ("found == 0"
// returned) and no hill got a step-inside spot. It now retries, and a radio with no nodes at all
// falls back to the trigger's own floor (mwx_zone_inside_spot).
mwx_koth_step_inside_watch()
{
	level endon( "game_ended" );

	wait 2.0;
	found = 0;
	for ( attempt = 0; attempt < 20 && found == 0; attempt++ )
	{
		found = 0;
		foreach ( radio in level.radios )
		{
			if ( !isdefined( radio.nodes ) || radio.nodes.size == 0 )
				radio.mwx_inside = mwx_zone_inside_spot( radio );
			else
				radio.mwx_inside = mwx_koth_inside_spot( radio );

			if ( isdefined( radio.mwx_inside ) )
			{
				found++;
				mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": radio " + radio.origin + " has fewer than two nodes inside, bots step to " + radio.mwx_inside );
			}
		}
		if ( found == 0 )
			wait 1.0;
	}
	if ( found == 0 )
	{
		mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": no radio needs a step-inside spot" );
		return;
	}

	for ( ;; )
	{
		wait 0.5;
		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) || !isdefined( player.current_zone ) || !isdefined( player.current_zone.mwx_inside ) )
				continue;

			if ( distance( player.origin, player.current_zone.mwx_inside ) < 320 )
				player botsetscriptgoal( player.current_zone.mwx_inside, 24, "critical" );
		}
	}
}

// DAY4-MODES (23 Dec 2026): hp has no step-inside watch (koth's is mwx_koth_step_inside_watch). hp
// zones are the map's radios, and the radio is not the capture volume: bot_capture_hp_zone() sends
// the bot to zone.origin, so on the WaW ports every bot stood around the radio and no player was
// ever inside a trigger (hp castle: 7 zones, 0/0). One run prints both numbers in the debug line.
mwx_hp_step_inside_watch()
{
	level endon( "game_ended" );

	waited = 0;
	while ( waited < 120 && !isdefined( level.all_hp_zones ) )
	{
		wait 1.0;
		waited = waited + 1.0;
	}
	if ( !isdefined( level.all_hp_zones ) )
		return;

	found = 0;
	foreach ( zone in level.all_hp_zones )
	{
		zone.mwx_inside = mwx_zone_inside_spot( zone );
		if ( isdefined( zone.mwx_inside ) )
			found++;
	}
	mwx_bots_log( "[mwx-hp] " + getdvar( "mapname" ) + ": " + found + "/" + level.all_hp_zones.size + " hp zones have a spot inside the trigger" );
	if ( found == 0 )
		return;

	for ( ;; )
	{
		wait 0.5;
		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) || !isdefined( player.current_zone ) || !isdefined( player.current_zone.mwx_inside ) )
				continue;

			if ( distance( player.origin, player.current_zone.mwx_inside ) < 320 )
				player botsetscriptgoal( player.current_zone.mwx_inside, 24, "critical" );
		}
	}
}

// A standable point inside the entity's own capture trigger, from the trigger's real bounds: the
// engine links a brush entity, so trig.mins/trig.maxs are the world box the touch test uses.
// 1. the floor under the box centre, when it touches the trigger; 2. a path node inside the box.
mwx_zone_inside_spot( zone )
{
	if ( !isdefined( zone ) || !isdefined( zone.trig ) )
		return undefined;

	trig = zone.trig;
	centre = trig.origin - mwx_trig_shift( trig );

	trace = bullettrace( centre + ( 0, 0, 48 ), centre - ( 0, 0, 384 ), 0, trig );
	if ( trace["fraction"] < 1 && canspawn( trace["position"] + ( 0, 0, 2 ) ) )
	{
		if ( mwx_point_touches( trace["position"] + ( 0, 0, 24 ), trig ) )
			return trace["position"];
	}

	if ( isdefined( zone.nodes ) && zone.nodes.size > 0 )
	{
		foreach ( node in zone.nodes )
		{
			if ( mwx_point_touches( node.origin + ( 0, 0, 20 ), trig ) )
				return node.origin;
		}
	}

	return undefined;
}

// 20 Dec 2026: the radios our AW map scripts spawn (target "mwx_hq_visual") have to touch their trigger
// when koth reads them, and the trigger's centre can be off the floor, inside a prop or below the ground
// (mp_lost: laptop 184 units under the sand). Once koth has paired them, put prop and icon on the floor:
// under the trigger's centre when a player fits there, else at the nearest path node inside the trigger.
mwx_koth_settle_radios()
{
	level endon( "game_ended" );

	while ( !isdefined( level.radios ) )
		wait 0.05;

	wait 0.5;
	foreach ( radio in level.radios )
	{
		if ( !isdefined( radio.target ) || radio.target != "mwx_hq_visual" || !isdefined( radio.trig ) )
			continue;

		spot = mwx_koth_radio_floor( radio );
		if ( !isdefined( spot ) )
		{
			mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": radio " + radio.origin + " no floor spot, left in place" );
			continue;
		}
		// the stock crate's origin is its centre (bounds z -15.6 .. 14.1), the laptop's its bottom
		if ( issubstr( radio.model, "plasticcase" ) )
			spot = spot + ( 0, 0, 15.6 );

		move = spot - radio.origin;
		if ( length( move ) < 1 )
			continue;

		mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": radio " + radio.origin + " settled at " + spot );
		radio.origin = spot;
		object = radio.gameobject;
		if ( !isdefined( object ) || !isdefined( object.offset3d ) )
			continue;

		object.offset3d = object.offset3d + move;
		if ( isdefined( object.objpoints ) )
		{
			foreach ( point in object.objpoints )
				point maps\mp\gametypes\_objpoints::updateorigin( object.curorigin + object.offset3d );
		}
	}
}

mwx_koth_radio_floor( radio )
{
	centre = radio.trig.origin;
	trace = bullettrace( centre, centre + ( 0, 0, -512 ), 0, radio );
	if ( trace["fraction"] < 1 && canspawn( trace["position"] + ( 0, 0, 2 ) ) && mwx_point_touches( trace["position"] + ( 0, 0, 36 ), radio.trig ) )
		return trace["position"];

	best = undefined;
	bestd = 1000000;
	foreach ( node in getallnodes() )
	{
		d = distance( node.origin, centre );
		if ( d < bestd && d < 512 && mwx_point_touches( node.origin + ( 0, 0, 20 ), radio.trig ) )
		{
			best = node;
			bestd = d;
		}
	}
	if ( !isdefined( best ) )
		return undefined;

	trace = bullettrace( best.origin + ( 0, 0, 30 ), best.origin + ( 0, 0, -60 ), 0, radio );
	if ( trace["fraction"] < 1 )
		return trace["position"];
	return best.origin;
}

// undefined when two or more of the radio's nodes are inside its trigger (the normal case). With one
// node inside, the floor at the trigger's centre (20 Dec 2026, mp_cement radio -1040 896 369: the one
// node was on the edge behind a wall, the bots got stuck 230 units away and the score stayed 0). With none, a floor spot inside the trigger on the straight line from the
// nearest node to the trigger centre.
mwx_koth_inside_spot( radio )
{
	if ( !isdefined( radio.trig ) || !isdefined( radio.nodes ) || radio.nodes.size == 0 )
		return undefined;

	inside = [];
	foreach ( node in radio.nodes )
	{
		if ( mwx_point_touches( node.origin + ( 0, 0, 20 ), radio.trig ) )
			inside[inside.size] = node;
	}
	if ( inside.size > 1 )
		return undefined;
	if ( inside.size == 1 )
	{
		// not the node itself: mp_cement's sits on the trigger's edge behind a wall. The floor under
		// the trigger's centre, when a player can stand there
		trace = bullettrace( radio.trig.origin, radio.trig.origin + ( 0, 0, -160 ), 0, undefined );
		if ( trace["fraction"] < 1 && canspawn( trace["position"] + ( 0, 0, 2 ) ) && mwx_point_touches( trace["position"] + ( 0, 0, 20 ), radio.trig ) )
			return trace["position"];
		return inside[0].origin;
	}

	start = radio.nodes[0].origin + ( 0, 0, 40 );
	end = ( radio.trig.origin[0], radio.trig.origin[1], start[2] );
	spot = undefined;
	for ( i = 1; i <= 10; i++ )
	{
		point = start + ( end - start ) * ( i / 10 );
		if ( bullettrace( start, point, 0, undefined )["fraction"] < 1 )
			break;
		trace = bullettrace( point, point + ( 0, 0, -160 ), 0, undefined );
		if ( trace["fraction"] < 1 && mwx_point_touches( trace["position"] + ( 0, 0, 20 ), radio.trig ) )
		{
			// the second spot that touches is clear of the trigger's edge
			if ( isdefined( spot ) )
				return trace["position"];
			spot = trace["position"];
		}
	}
	return spot;
}

// an entity keeps the bounds of the place it was spawned at until the next frame: spawn at the point
// An inactive zone's trigger is switched off by moving it 10000 units down (trigger_off), so the point
// moves with it: the answer is about the place where the trigger sits when the zone is active.
mwx_trig_shift( trig )
{
	if ( trig.origin[2] < -9000 )
		return ( 0, 0, -10000 );
	return ( 0, 0, 0 );
}

mwx_point_touches( point, trig )
{
	point = point + mwx_trig_shift( trig );
	ent = spawn( "script_origin", point );
	hit = ent istouching( trig );
	ent delete();
	return hit;
}

// CF3-KOTH: keep the hp callbacks installed and the hp think alive on every bot.
mwx_hp_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 2.0;
		if ( !isdefined( level.bot_funcs ) || !isdefined( level.all_hp_zones ) )
			continue;

		maps\mp\bots\_bots_gametype_hp::setup_callbacks();
		foreach ( player in level.players )
		{
			if ( !isai( player ) )
				continue;

			player notify( "bot_hp_think" );
			player notify( "bot_war_think" );
			player thread[[level.bot_funcs["gametype_think"]]]();
		}
	}
}

// The shipped koth bot setup, run here when nothing else ran it. Guards, in order:
//   - the bot system must have loaded (_bots.gsc main() creates level.bot_funcs at map load);
//   - bots must exist (bot_waittill_bots_enabled; the setup's own first line waits for the same);
//   - koth's setupradios() must have produced level.radios (it aborts the level when the map has
//     fewer than two radios, or a radio that is not inside exactly one radiotrigger);
//   - level.bot_gametype_radios_precached is the flag setup_bot_koth writes, so a run where the
//     engine loaded the script leaves this thread a no-op.
mwx_koth_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
	{
		wait 0.5;
	}

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	wait 1.0;

	// DAY4-MODES (23 Dec 2026): koth's setupradios() is a thread of onstartgametype(), so on a map
	// without a map script of ours (the WaW ports) level.radios appears after this thread started.
	// The old single check logged "no radios" and returned, the shipped koth setup never ran and no
	// bot walked into a hill (koth castle 0/0, 23 Dec). Wait for the list instead.
	waited = 0;
	while ( waited < 120 && ( !isdefined( level.radios ) || level.radios.size == 0 ) )
	{
		wait 1.0;
		waited = waited + 1.0;
	}

	if ( !isdefined( level.radios ) || level.radios.size == 0 )
	{
		mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": no radios, bot setup skipped" );
		return;
	}

	// CF3-KOTH: a bot that respawns re-enters bot_think_gametype, and when the callbacks
	// were overwritten (or the think ended on death) only a few bots kept the koth think:
	// live probes showed alive bots with current_zone set but bot_defending=0, scattered
	// and fighting outside the hill. Keep the koth callbacks installed and re-thread the
	// koth think on every bot every 2 s; re-threading is safe (the think ends its previous
	// copy on "bot_koth_think" and only starts capture when not already capturing).
	level thread mwx_koth_think_watch();
	level thread mwx_koth_step_inside_watch();

	if ( isdefined( level.bot_gametype_radios_precached ) )
	{
		// CLEAN-FIX-1 F2 (16 Dec 2026): the radios are precached, but a bot that was already in the
		// game when the koth think was installed still carries the default bot_war_think from its
		// spawn (maps\mp\bots\_bots.gsc::bot_think_gametype starts the think once, on spawn). Those
		// bots roam and fight and never walk into a hill, so the team never scores -
		// mp_nola/mp_climate_3/mp_instinct scored 0 with the bots fighting. Restarting here does not
		// re-run main() (the precache guard is respected), it only re-threads the installed koth
		// think on the current bots, which is a no-op on a bot that already has it.
		// CF3-KOTH: _bots.gsc::setup_callbacks() may run after koth's main() and overwrite
		// gametype_think with default_gametype_think / war; re-install the koth callbacks
		// every time before restarting, otherwise bots stand in the trigger with def=0.
		maps\mp\bots\_bots_gametype_koth::setup_callbacks();
		mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": radios " + level.radios.size + ", setup was already installed, restarting koth think on current bots" );
		mwx_koth_restart_think_on_bots();
		return;
	}

	maps\mp\bots\_bots_gametype_koth::main();
	mwx_koth_restart_think_on_bots();

	mwx_bots_log( "[mwx-koth] " + getdvar( "mapname" ) + ": radios " + level.radios.size + ", setup installed here" );
}

// A bot starts its gametype think once, when it spawns (maps\mp\bots\_bots.gsc::bot_think_gametype),
// so a bot already in the game when koth is set up keeps the default bot_war_think: end it and start
// the koth think on every ai. Re-threading the think a bot already runs is harmless.
mwx_koth_restart_think_on_bots()
{
	if ( !isdefined( level.bot_funcs ) || !isdefined( level.bot_funcs["gametype_think"] ) )
		return;

	foreach ( player in level.players )
	{
		if ( !isai( player ) )
			continue;

		player notify( "bot_war_think" );
		wait 0.05;
		player thread[[level.bot_funcs["gametype_think"]]]();
	}
}

// Stock maps\mp\bots\_bots_gametype_common::bot_cache_entrances_to_zones, with one change: a zone
// whose node set is empty (or missing) first gets the path node nearest its centre, and a zone with
// no node within reach is cached without entrances instead of dividing a zero extent and killing
// the precache of every other zone in the list.
mwx_bot_cache_entrances_to_zones( zones )
{
	origins = [];
	labels = [];
	index = 0;

	foreach ( zone in zones )
	{
		if ( !isdefined( zone.nodes ) || zone.nodes.size == 0 )
			zone.nodes = mwx_zone_nearest_nodes( zone );

		if ( !isdefined( zone.nodes ) || zone.nodes.size == 0 )
		{
			// nothing on the path grid within reach: keep the zone usable (a zero-size box at its
			// centre, so koth's protect radius stays defined) but cache no entrance for it
			zone.entrance_indices = [];
			zone.zone_bounds = spawnStruct();
			zone.zone_bounds.center = zone.origin;
			zone.zone_bounds.half_size = ( 0, 0, 0 );
			zone.zone_bounds.radius = 0;
			zone.center_node = undefined;
			mwx_bots_log( "[mwx-bots] " + getdvar( "mapname" ) + ": no path node near " + zone.script_label );
			continue;
		}

		slot = 0;
		zone.entrance_indices = [];
		zone.zone_bounds = maps\mp\bots\_bots_gametype_common::calculate_zone_node_extents( zone );
		zone.center_node = maps\mp\bots\_bots_gametype_common::zone_get_node_nearest_2d_bounds( zone, 0, 0 );
		corners = [(0, 0, 0), (1, 1, 0), (1, -1, 0), (-1, 1, 0), (-1, -1, 0)];

		foreach ( corner in corners )
		{
			node = maps\mp\bots\_bots_gametype_common::zone_get_node_nearest_2d_bounds( zone, corner[0], corner[1] );
			label = zone.script_label + "_" + slot;
			origins[index] = node.origin;
			labels[index] = label;
			zone.entrance_indices[zone.entrance_indices.size] = label;
			index++;
			slot++;
		}
	}

	maps\mp\bots\_bots_gametype_common::bot_cache_entrances( origins, labels, 1 );
}

// The node a zone with no node in its trigger falls back to: the nearest node the bot can see from
// the zone centre (getclosestnodeinsight), else the nearest one within 512, else within 1024. An
// AW port keeps its hp zone brushes and its path grid, so one of these resolves on every zone that
// is on the grid at all; the radii are only there for a zone whose floor sits off the grid.
mwx_zone_nearest_nodes( zone )
{
	nodes = [];
	node = getclosestnodeinsight( zone.origin );

	if ( !isdefined( node ) )
	{
		near = getnodesinradiussorted( zone.origin, 512, 0 );
		if ( isdefined( near ) && near.size > 0 )
			node = near[0];
	}

	if ( !isdefined( node ) )
	{
		near = getnodesinradiussorted( zone.origin, 1024, 0 );
		if ( isdefined( near ) && near.size > 0 )
			node = near[0];
	}

	if ( isdefined( node ) )
		nodes[nodes.size] = node;

	return nodes;
}

// print() for the live console, logprint() so the line also lands in hmw-mod\logs\games_mp.log
mwx_bots_log( line )
{
	print( line );
	logprint( line );
}
