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

	if ( state.backend == "agents" && getmaxagents() > 0 )
	{
		enemy = maps\mp\agents\_agents::add_humanoid_agent( "player", "axis", type, origin, angles );
	}

	if ( !isdefined( enemy ) )
	{
		// the bot fallback (also the case when the agent slots are 0)
		executecommand( "spawnBot" );
		enemy = mwx_surv_last_bot();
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

// the newest bot: the one without a survival tag yet
mwx_surv_last_bot()
{
	players = getentarray( "player", "classname" );
	newest = undefined;
	if ( !isdefined( players ) )
	{
		return undefined;
	}
	foreach ( p in players )
	{
		if ( !isdefined( p.mwx_surv_type ) && !isdefined( p.mwx_surv_seen ) )
		{
			p.mwx_surv_seen = 1;
			newest = p;
		}
	}
	return newest;
}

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
