// MWX: the enemy interface of the survival mode (24 Dec 2026).
//
// The mode never spawns an enemy itself: it calls these functions, and the backend decides whether the
// enemy is an H1 agent (preferred) or a bot (fallback). Backend: dvar `mwx_survival_backend`
// ("agents" | "bots"), read once at the first spawn.
//
// Agents (H1's own framework, see reports\AGENTS-STUDY.md):
//   maps\mp\agents\_agents::main()        installs level.agent_funcs["player"] and adds the slots
//   add_humanoid_agent("player", team, class, origin, angles)
//   the class's think is maps\mp\bots\_bots_gametype_war::bot_war_think
//   the slots come from the string dvar scr_<g_gametype>_maxagents, set before the map load
// Bots (fallback): the client's own bot, spawned with `executecommand("spawnBot")`, goal through the
//   bots' script goal API (botsetscriptenemy / botsetscriptgoal).
//
// Every enemy is kept in level.mwx_surv.enemies with its kind, so the mode can count and clean up.

mwx_surv_enemies()
{
	if ( !isdefined( level.mwx_surv ) )
	{
		level.mwx_surv = spawnstruct();
		level.mwx_surv.enemies = [];
		level.mwx_surv.kills = 0;
		level.mwx_surv.backend = getdvar( "mwx_survival_backend" );
		if ( level.mwx_surv.backend == "" )
		{
			level.mwx_surv.backend = "agents";
		}
		if ( level.mwx_surv.backend == "agents" )
		{
			maps\mp\agents\_agents::main();
		}
	}
	return level.mwx_surv;
}

mwx_surv_backend()
{
	return mwx_surv_enemies().backend;
}

// spawn one enemy of a type at an origin; returns the entity or undefined
mwx_surv_spawn( type, origin, angles )
{
	state = mwx_surv_enemies();
	enemy = undefined;

	// agents only when the client set agent slots AND the agent callbacks are installed: after the
	// map load _agents::main() returns at once, so agent_funcs is missing and the call cannot work
	if ( state.backend == "agents" && getmaxagents() > 0 && isdefined( level.agent_funcs ) )
	{
		enemy = maps\mp\agents\_agents::add_humanoid_agent( "player", "axis", type, origin, angles );
	}

	if ( !isdefined( enemy ) )
	{
		// the bot fallback (also the case when the agent slots are 0)
		before = mwx_surv_bot_names();
		executecommand( "spawnBot" );

		// executecommand is asynchronous: the bot appears a moment later. Waiting for a NEW bot by
		// name is what keeps the human player out of the enemy list (the old newest-untagged-player
		// search returned the human on the first spawn).
		for ( waited = 0; waited < 50 && !isdefined( enemy ); waited++ )
		{
			wait 0.1;
			enemy = mwx_surv_new_bot( before );
		}

		if ( isdefined( enemy ) )
		{
			enemy setorigin( origin );
			enemy.angles = angles;
			enemy.pers["team"] = "axis";
		}
	}

	if ( isdefined( enemy ) )
	{
		state.enemies[state.enemies.size] = enemy;
		enemy.mwx_surv_type = type;
		enemy thread mwx_surv_watch( enemy );
	}
	return enemy;
}

// the names of the bots on the server right now (a human can never be in it)
mwx_surv_bot_names()
{
	names = [];
	foreach ( p in level.players )
	{
		if ( isdefined( p ) && isbot( p ) )
			names[names.size] = p.name;
	}
	return names;
}

// the first bot that was not there before the spawnBot command
mwx_surv_new_bot( before )
{
	foreach ( p in level.players )
	{
		if ( !isdefined( p ) || !isbot( p ) || isdefined( p.mwx_surv_type ) )
			continue;

		known = 0;
		foreach ( name in before )
		{
			if ( name == p.name )
				known = 1;
		}

		if ( !known )
			return p;
	}
	return undefined;
}

// removed: mwx_surv_last_bot() tagged any untagged player, which is the HUMAN on the first spawn.
// mwx_surv_new_bot() (above) only ever returns a bot that appeared after the spawnBot command.

// the enemy hunts a player; agents take a goal entity, bots a script enemy
mwx_surv_set_goal( enemy, player )
{
	if ( !isdefined( enemy ) || !isdefined( player ) )
	{
		return;
	}
	if ( isagent( enemy ) )
	{
		enemy setgoalentity( player );
		enemy setagentattacker( player );
	}
	else
	{
		enemy botsetscriptenemy( player );
		enemy botsetscriptgoal( player.origin );
	}
}

mwx_surv_alive( enemy )
{
	if ( !isdefined( enemy ) )
	{
		return false;
	}
	return isalive( enemy );
}

mwx_surv_count_alive()
{
	state = mwx_surv_enemies();
	alive = 0;
	foreach ( e in state.enemies )
	{
		if ( mwx_surv_alive( e ) )
		{
			alive++;
		}
	}
	return alive;
}

mwx_surv_despawn( enemy )
{
	if ( !isdefined( enemy ) )
	{
		return;
	}
	if ( isagent( enemy ) )
	{
		enemy despawnagent();
	}
	else
	{
		// a bot cannot be despawned from GSC; it goes to spectator and the mode stops counting it
		enemy.pers["team"] = "spectator";
	}
}

// the death watcher: one thread per enemy, so the mode counts a kill exactly once
mwx_surv_watch( enemy )
{
	level endon( "game_ended" );
	while ( mwx_surv_alive( enemy ) )
	{
		wait 0.25;
	}
	state = mwx_surv_enemies();
	state.kills++;
	if ( isdefined( level.mwx_surv_on_kill ) )
	{
		[[ level.mwx_surv_on_kill ]]( enemy );
	}
}
