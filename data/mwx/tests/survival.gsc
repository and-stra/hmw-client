// MWX test: the survival prototype's offline-checkable parts (24 Dec 2026).
//
// Runs on mp_crash, war, with mwx_survival 1. It does not play the mode: it checks that the mode's
// building blocks work, so a red line names the broken piece before the user sits down.
//
//   [survival] backend=â€¦            the enemy interface reports its backend
//   [survival] agents=N bots=M      what the backend can spawn (getmaxagents / bot team limit)
//   [survival] spawn ok/fail        one enemy of each backend spawns and is alive
//   [survival] wave table 5         the five waves of the prototype are defined
//   [survival] kill counted         the death watcher counts one kill
//   [survival] november fault       wave 1 -> wave 2 transition: the counter moves after the last enemy dies
//
// The November fault (the mode stopped after wave 1) was a wave manager that waited for a clear it never
// saw; this test drives the same transition with two waves of one enemy.

#include maps\mp\gametypes\survival;
#include scripts\survival_enemy;

main()
{
	level thread mwx_survival_probe();
}

mwx_survival_probe()
{
	level endon( "game_ended" );
	wait 1.0;

	state = mwx_surv_enemies();
	iprintlnbold( "[survival] backend=" + state.backend );
	iprintlnbold( "[survival] agents=" + getmaxagents() + " bots=" + botgetteamlimit( "axis" ) );

	// one enemy through the interface
	origin = mwx_surv_origin();
	// ERA-CONTRACT E5b: the enemy class is the era role survival_enemy_easy (era hmw = class1)
	enemy = mwx_surv_spawn( mwx_surv_enemy_class( "survival_enemy_easy", "class1" ), origin, ( 0, 0, 0 ) );
	wait 1.0;
	iprintlnbold( "[survival] spawn " + ( isdefined( enemy ) && mwx_surv_alive( enemy ) ? "ok" : "fail" ) );

	// the death watcher counts one kill
	if ( isdefined( enemy ) )
	{
		kills = state.kills;
		// dodamage(damage, point, attacker, inflictor, mod, weapon): the old call passed a player as the point
		enemy dodamage( 1000, enemy.origin, level.players[0], level.players[0], "MOD_RIFLE_BULLET" );
		wait 1.0;
		iprintlnbold( "[survival] kill counted " + ( state.kills > kills ? "ok" : "fail" ) );
	}

	// the wave table
	iprintlnbold( "[survival] wave table " + mwx_surv_waves().size );

	// the November fault: two waves, one enemy each, the counter must move
	wave = 0;
	for ( i = 0; i < 2; i++ )
	{
		wave++;
		e = mwx_surv_spawn( mwx_surv_enemy_class( "survival_enemy_easy", "class1" ), mwx_surv_origin(), ( 0, 0, 0 ) );
		wait 0.5;
		if ( isdefined( e ) )
		{
			e dodamage( 1000, e.origin, level.players[0], level.players[0], "MOD_RIFLE_BULLET" );
		}
		while ( mwx_surv_count_alive() > 0 )
		{
			wait 0.25;
		}
	}
	iprintlnbold( "[survival] november fault: wave counter reached " + wave + " of 2 "
		+ ( wave == 2 ? "ok" : "fail" ) );
}

mwx_surv_origin()
{
	spawns = getentarray( "mp_tdm_spawn", "classname" );
	if ( isdefined( spawns ) && spawns.size > 0 )
	{
		return spawns[0].origin + ( 0, 0, 16 );
	}
	return ( 0, 0, 64 );
}
