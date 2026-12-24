// MWX survival mode, prototype (24 Dec 2026) - one map, two players, 5 waves, no shop.
//
// Hidden: needs dvar `mwx_survival 1`. Rules from reports\SURVIVAL-BLUEPRINT.md, the wave numbers from
// MW2CR's survival_waves.csv (wave 1 easy 7, 2 easy 9, 3 easy 9 + dogs, 4 regular 9, 5 regular 12),
// scaled for the number of human players the way MW3 does it (+1 enemy per extra player on waves 1-4,
// +2 on wave 5).
//
// The enemies come from data\mwx\scripts\survival_enemy.gsc (agents first, bots as the fallback,
// dvar mwx_survival_backend). Money per kill, a 30 s break with an ammo refill, last stand with the
// partner reviving, and an end screen with wave + kills.

#include scripts\survival_enemy;

main()
{
	if ( getdvar( "mwx_survival" ) != "1" )
	{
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
		level.mwx_surv.backend = "agents";
	}

	maps\mp\_load::main();
	level thread mwx_surv_main();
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

	foreach ( player in level.players )
	{
		level.mwx_surv.money[player getentitynumber()] = 500;
		level.mwx_surv.down[player getentitynumber()] = 0;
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
	players = level.players.size;
	if ( players > 1 )
	{
		return players - 1;
	}
	return 0;
}

// a spawn point out of the players' sight, at least 600 units away
mwx_surv_spawn_origin()
{
	for ( attempt = 0; attempt < 12; attempt++ )
	{
		spawns = getentarray( "mp_tdm_spawn", "classname" );
		if ( !isdefined( spawns ) || spawns.size == 0 )
		{
			break;
		}
		candidate = spawns[randomint( spawns.size )];
		far = 1;
		foreach ( player in level.players )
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
	return ( 0, 0, 64 );
}

mwx_surv_nearest_player( origin )
{
	best = undefined;
	best_distance = 999999;
	foreach ( player in level.players )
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
	// money per kill for the killer (or split when the killer is unknown)
	foreach ( player in level.players )
	{
		if ( !isdefined( player ) || !isalive( player ) )
		{
			continue;
		}
		id = player getentitynumber();
		if ( isdefined( enemy.mwx_surv_last_attacker ) && enemy.mwx_surv_last_attacker == player )
		{
			level.mwx_surv.money[id] += 60;
		}
	}
	level.mwx_surv.money[level.players[0] getentitynumber()] += 30;
}

mwx_surv_all_down()
{
	count = 0;
	down = 0;
	foreach ( player in level.players )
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
	foreach ( player in level.players )
	{
		if ( !isdefined( player ) || !isalive( player ) )
		{
			continue;
		}
		id = player getentitynumber();
		if ( level.mwx_surv.money[id] >= 100 )
		{
			level.mwx_surv.money[id] -= 100;
			player setweaponammoclip( player getcurrentweapon(), 999 );
			player setweaponammostock( player getcurrentweapon(), 999 );
			iprintlnbold( "SURVIVAL: ammo refilled for 100" );
		}
	}
}

mwx_surv_hud()
{
	foreach ( player in level.players )
	{
		if ( !isdefined( player ) )
		{
			continue;
		}
		id = player getentitynumber();
		iprintln( "wave " + level.mwx_surv.wave + " | enemies " + mwx_surv_count_alive()
			+ " | money " + level.mwx_surv.money[id] + " | kills " + level.mwx_surv.kills );
	}
}

mwx_surv_end( result )
{
	level.mwx_surv.state = "end";
	foreach ( player in level.players )
	{
		if ( !isdefined( player ) )
		{
			continue;
		}
		player iprintlnbold( "SURVIVAL " + toupper( result ) + ": wave " + level.mwx_surv.wave
			+ ", kills " + level.mwx_surv.kills );
	}
	setdvar( "scr_" + getdvar( "g_gametype" ) + "_timelimit", "0" );
	wait 5.0;
	level notify( "game_ended" );
}
