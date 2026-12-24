// MWX survival mode, prototype (24 Dec 2026) - one map, two players, 5 waves, no shop.
//
// Needs dvar `mwx_survival 1`; without it the same gametype plays as Team Deathmatch (never a dead
// server). Rules from reports\SURVIVAL-BLUEPRINT.md, the wave numbers from MW2CR's
// survival_waves.csv (wave 1 easy 7, 2 easy 9, 3 easy 9 + dogs, 4 regular 9, 5 regular 12), scaled
// for the number of HUMAN players the way MW3 does it (+1 enemy per extra player).
//
// The enemies come from data\mwx\scripts\survival_enemy.gsc (agents first, bots as the fallback,
// dvar mwx_survival_backend). Money per kill, a 30 s break with an ammo refill, and an end screen
// with wave + kills. Last stand is NOT in this prototype (see the header of the wave manager).
//
// Fixed 24 Dec (reports\ERA\survival-critical.md): the stock gametype setup (1), the human can no
// longer be taken as an enemy by the bot fallback (2), human-only counting and targets (4), spawn
// points from _mwx_modes.gsc (6), money for the real killer and for late joiners (7), the match ends
// through _gamelogic::endgame (8).

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_mwx_modes;
#include scripts\survival_enemy;

main()
{
	if ( getdvar( "mapname" ) == "mp_background" )
	{
		return;
	}

	// the stock gametype setup every mode does; without it there is no spawn logic and no death
	// handling at all (the prototype called maps\mp\_load::main() here, which is the MAP's entry)
	maps\mp\gametypes\_globallogic::init();
	maps\mp\gametypes\_callbacksetup::setupcallbacks();
	maps\mp\gametypes\_globallogic::setupcallbacks();

	if ( isusingmatchrulesdata() )
	{
		level.initializematchrules = ::initializematchrules;
		[[level.initializematchrules]]();
		level thread maps\mp\_utility::reinitializematchrulesonmigration();
	}
	else
	{
		maps\mp\_utility::registertimelimitdvar( level.gametype, 30 );
		maps\mp\_utility::registerscorelimitdvar( level.gametype, 0 );
		maps\mp\_utility::registerroundlimitdvar( level.gametype, 1 );
		maps\mp\_utility::registerwinlimitdvar( level.gametype, 1 );
		maps\mp\_utility::registernumlivesdvar( level.gametype, 0 );
		maps\mp\_utility::registerhalftimedvar( level.gametype, 0 );
		level.matchrules_damagemultiplier = 0;
		level.matchrules_vampirism = 0;
	}

	level.teambased = 1;
	level.classicgamemode = 1;
	level.getspawnpoint = maps\mp\gametypes\war::getspawnpoint;
	level.onnormaldeath = ::mwx_surv_normaldeath;
	level.onstartgametype = maps\mp\gametypes\war::onstartgametype;
	game["dialog"]["gametype"] = "team_deathmtch";

	if ( getdvar( "mwx_survival" ) != "1" )
	{
		// the dvar is off: the same gametype is a plain Team Deathmatch, never a dead server
		print( "[survival] mwx_survival is not 1 - running as Team Deathmatch" );
		return;
	}

	level.mwx_surv = spawnstruct();
	level.mwx_surv.enemies = [];
	level.mwx_surv.kills = 0;
	level.mwx_surv.wave = 0;
	level.mwx_surv.money = [];
	level.mwx_surv.down = [];
	level.mwx_surv.state = "wait";
	level.mwx_surv.backend = getdvar( "mwx_survival_backend" );
	if ( level.mwx_surv.backend == "" )
	{
		level.mwx_surv.backend = "bots";
	}

	level thread mwx_surv_main();
}

initializematchrules()
{
	maps\mp\_utility::setcommonrulesfrommatchrulesdata( 1 );

	setdynamicdvar( "scr_survival_roundswitch", 0 );
	maps\mp\_utility::registerroundswitchdvar( level.gametype, 0, 0, 9 );
	setdynamicdvar( "scr_survival_roundlimit", 1 );
	maps\mp\_utility::registerroundlimitdvar( level.gametype, 1 );
	setdynamicdvar( "scr_survival_winlimit", 1 );
	maps\mp\_utility::registerwinlimitdvar( level.gametype, 1 );
	setdynamicdvar( "scr_survival_halftime", 0 );
	maps\mp\_utility::registerhalftimedvar( level.gametype, 0 );

	// the wave manager decides when the match ends, not a score limit
	maps\mp\_utility::setoverridewatchdvar( "scorelimit", 0 );
}

// the human players only: level.players holds the bots too, and counting them made every bot an
// "extra player" (wave size exploded) and every enemy a target for every other enemy
mwx_surv_humans()
{
	humans = [];

	foreach ( player in level.players )
	{
		if ( !isdefined( player ) || isbot( player ) )
		{
			continue;
		}

		humans[humans.size] = player;
	}

	return humans;
}

mwx_surv_money( player )
{
	id = player getentitynumber();

	if ( !isdefined( level.mwx_surv.money[id] ) )
	{
		level.mwx_surv.money[id] = 500;
	}

	return level.mwx_surv.money[id];
}

mwx_surv_addmoney( player, amount )
{
	id = player getentitynumber();
	level.mwx_surv.money[id] = mwx_surv_money( player ) + amount;
}

// a kill of a player by a player: the killer gets the money (the prototype always paid the host)
mwx_surv_normaldeath( victim, attacker, inflictor )
{
	if ( !isdefined( level.mwx_surv ) )
	{
		return;
	}

	if ( !isdefined( attacker ) || !isplayer( attacker ) || attacker == victim || isbot( attacker ) )
	{
		return;
	}

	mwx_surv_addmoney( attacker, 60 );
}

// wave table: [type, count] per wave; dogs are extra easy enemies (wave 3)
// ERA-CONTRACT E5b: the enemy types are ROLES of the era (mwx_era::role "survival_enemy_*"), not
// class refs of this mode. Era hmw answers class1 / class2, so nothing changes there; an era with
// no answer gets the mode's own default and one line says so.
mwx_surv_waves()
{
	easy = mwx_surv_enemy_class("survival_enemy_easy", "class1");
	regular = mwx_surv_enemy_class("survival_enemy_regular", "class2");

	return [
		[ [ easy, 7 ] ],
		[ [ easy, 9 ] ],
		[ [ easy, 9 ], [ easy, 2 ] ],
		[ [ regular, 9 ] ],
		[ [ regular, 12 ] ]
	];
}

mwx_surv_enemy_class(role, fallback)
{
	value = scripts\mp\mwx_era::role(role);
	if (!isdefined(value) || value == "none")
	{
		iprintln("[survival] era " + scripts\mp\mwx_era::name() + ": no " + role + ", using " + fallback);
		return fallback;
	}
	return value;
}

mwx_surv_main()
{
	level endon( "game_ended" );
	level.mwx_surv_on_kill = ::mwx_surv_killed;

	// money is created on first use (mwx_surv_money), so a late joiner is fine
	foreach ( player in mwx_surv_humans() )
	{
		level.mwx_surv.down[player getentitynumber()] = 0;
	}

	// no enemy may be created before the humans are on the map, and the wave loop waits for at
	// least one human: with nobody in, the "all down" check would end the match at once
	while ( mwx_surv_humans().size == 0 )
	{
		wait 0.5;
	}

	wait 3.0;
	waves = mwx_surv_waves();
	for ( wave = 1; wave <= waves.size; wave++ )
	{
		level.mwx_surv.wave = wave;
		level.mwx_surv.state = "wave";
		extra = mwx_surv_extra_players();
		iprintlnbold( "SURVIVAL WAVE " + wave + " of " + waves.size + ( extra > 0 ? " (+" + extra + " for two players)" : "" ) );
		mwx_surv_hud();

		spawned = 0;
		foreach ( group in waves[wave - 1] )
		{
			count = group[1] + extra;
			for ( i = 0; i < count; i++ )
			{
				origin = mwx_surv_spawn_origin();
				e = mwx_surv_spawn( group[0], origin, ( 0, randomint( 360 ), 0 ) );
				if ( isdefined( e ) )
				{
					mwx_surv_set_goal( e, mwx_surv_nearest_player( e.origin ) );
					spawned++;
				}
			}
		}
		iprintlnbold( "SURVIVAL: " + spawned + " enemies" );

		// the wave runs until every enemy is dead; a stuck enemy is re-tasked, a lost one respawned
		while ( mwx_surv_count_alive() > 0 )
		{
			wait 1.0;
			mwx_surv_police();
			mwx_surv_hud();
			if ( mwx_surv_all_down() )
			{
				mwx_surv_end( "defeat" );
				return;
			}
		}

		iprintlnbold( "SURVIVAL: wave " + wave + " cleared" );
		if ( wave < waves.size )
		{
			level.mwx_surv.state = "break";
			mwx_surv_hud();
			wait 30.0;
			mwx_surv_refill();
		}
	}

	mwx_surv_end( "victory" );
}

mwx_surv_extra_players()
{
	players = mwx_surv_humans().size;
	if ( players > 1 )
	{
		return players - 1;
	}
	return 0;
}

// a spawn point out of the players' sight, at least 600 units away. The tiered sides of
// _mwx_modes.gsc (start spawns -> tdm spawns -> ctf bases -> map bounds) work on every map we have;
// mp_tdm_spawn alone does not exist on the AW/MW3 ports, where the old fallback was (0, 0, 64).
mwx_surv_spawn_origin()
{
	for ( attempt = 0; attempt < 12; attempt++ )
	{
		candidate = mwxmodes_spawnpoint( "axis" );
		if ( !isdefined( candidate ) || !isdefined( candidate.origin ) )
		{
			break;
		}

		far = 1;
		foreach ( player in mwx_surv_humans() )
		{
			if ( isdefined( player ) && isalive( player ) && distance( player.origin, candidate.origin ) < 600 )
			{
				far = 0;
			}
		}

		if ( far )
		{
			return candidate.origin + ( 0, 0, 16 );
		}
	}

	spawns = getentarray( "mp_tdm_spawn", "classname" );
	if ( isdefined( spawns ) && spawns.size > 0 )
	{
		return spawns[randomint( spawns.size )].origin + ( 0, 0, 16 );
	}

	return mwxmodes_reachable( mwxmodes_sideorigin( "axis" ) );
}

mwx_surv_nearest_player( origin )
{
	best = undefined;
	best_distance = 999999;
	foreach ( player in mwx_surv_humans() )
	{
		if ( !isdefined( player ) || !isalive( player ) )
		{
			continue;
		}
		d = distance( origin, player.origin );
		if ( d < best_distance )
		{
			best_distance = d;
			best = player;
		}
	}
	return best;
}

// nobody stands still: no progress for 5 s = new goal, 15 s = respawn somewhere else (logged)
mwx_surv_police()
{
	state = mwx_surv_enemies();
	foreach ( e in state.enemies )
	{
		if ( !mwx_surv_alive( e ) )
		{
			continue;
		}
		if ( !isdefined( e.mwx_surv_last_origin ) )
		{
			e.mwx_surv_last_origin = e.origin;
			e.mwx_surv_stuck = 0;
			continue;
		}
		if ( distance( e.origin, e.mwx_surv_last_origin ) < 32 )
		{
			e.mwx_surv_stuck++;
		}
		else
		{
			e.mwx_surv_stuck = 0;
			e.mwx_surv_last_origin = e.origin;
		}
		if ( e.mwx_surv_stuck == 5 )
		{
			player = mwx_surv_nearest_player( e.origin );
			mwx_surv_set_goal( e, player );
			iprintlnbold( "[survival] enemy stuck 5 s, new goal" );
		}
		if ( e.mwx_surv_stuck >= 15 )
		{
			e setorigin( mwx_surv_spawn_origin() );
			e.mwx_surv_stuck = 0;
			e.mwx_surv_last_origin = e.origin;
			player = mwx_surv_nearest_player( e.origin );
			mwx_surv_set_goal( e, player );
			iprintlnbold( "[survival] enemy stuck 15 s, respawned elsewhere" );
		}
	}
}

mwx_surv_killed( enemy )
{
	// the money is paid in mwx_surv_normaldeath (the real killer); here only the count moves, so a
	// kill is never paid twice and never to the host when the partner shot
	if ( isdefined( level.mwx_surv.last_kill ) && level.mwx_surv.last_kill == enemy )
	{
		return;
	}

	level.mwx_surv.last_kill = enemy;
}

mwx_surv_all_down()
{
	count = 0;
	down = 0;
	foreach ( player in mwx_surv_humans() )
	{
		if ( !isdefined( player ) )
		{
			continue;
		}
		count++;
		if ( !isalive( player ) || player.mwx_surv_laststand )
		{
			down++;
		}
	}
	return count > 0 && down == count;
}

mwx_surv_refill()
{
	foreach ( player in mwx_surv_humans() )
	{
		if ( !isdefined( player ) || !isalive( player ) )
		{
			continue;
		}
		if ( mwx_surv_money( player ) >= 100 )
		{
			id = player getentitynumber();
			level.mwx_surv.money[id] = level.mwx_surv.money[id] - 100;
			player setweaponammoclip( player getcurrentweapon(), 999 );
			player setweaponammostock( player getcurrentweapon(), 999 );
			iprintlnbold( "SURVIVAL: ammo refilled for 100" );
		}
	}
}

mwx_surv_hud()
{
	foreach ( player in mwx_surv_humans() )
	{
		if ( !isdefined( player ) )
		{
			continue;
		}
		iprintln( "wave " + level.mwx_surv.wave + " | enemies " + mwx_surv_count_alive()
			+ " | money " + mwx_surv_money( player ) + " | kills " + level.mwx_surv.kills );
	}
}

mwx_surv_end( result )
{
	level.mwx_surv.state = "end";

	foreach ( player in mwx_surv_humans() )
	{
		if ( !isdefined( player ) )
		{
			continue;
		}
		player iprintlnbold( "SURVIVAL " + toupper( result ) + ": wave " + level.mwx_surv.wave
			+ ", kills " + level.mwx_surv.kills );
	}

	wait 5.0;

	// H1 ends a match through _gamelogic::endgame: winner, scoreboard and the map change. The
	// prototype wrote scr_<gametype>_timelimit 0 and notified game_ended, which leaves the server in
	// the ended state without a winner.
	winner = "allies";
	level thread maps\mp\gametypes\_gamelogic::endgame( winner, game["end_reason"]["game_ended"] );
}
