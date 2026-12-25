// MWX: the enemy interface of the survival mode (24 Dec 2026).
//
// The mode never spawns an enemy itself: it calls these functions, and the backend decides whether the
// enemy is an H1 agent (first choice) or a bot (fallback), chosen by itself at mode start:
//   mwx_survival_backend ""/"auto" -> try agents, fall back to bots (the default)
//                        "agents"  -> agents only, bots if the agent path fails
//                        "bots"    -> bots only
// The agent side is survival_agents.gsc (H1's framework, entered the way the round-2 probe found).
// Bots: the client's own bot, asked for with the dvar `mwx_surv_bots` (GSC cannot run console
// commands), goal through the bots'
// script goal API (botsetscriptenemy / botsetscriptgoal).
//
// Every enemy is kept in level.mwx_surv.enemies with its kind, so the mode can count and clean up.

// the agent backend (slots, our own agent type, the body check), the helicopter and the attack dogs
#include scripts\mp\survival_data;
#include scripts\mp\survival_agents;
#include scripts\mp\survival_chopper;
#include scripts\mp\survival_dogs;

mwx_surv_enemies()
{
	if ( !isdefined( level.mwx_surv ) )
	{
		level.mwx_surv = spawnstruct();
		level.mwx_surv.enemies = [];
		level.mwx_surv.kills = 0;
		level.mwx_surv.backend = getdvar( "mwx_survival_backend" );
	}
	return level.mwx_surv;
}

mwx_surv_backend()
{
	return mwx_surv_enemies().backend;
}

// spawn one enemy of a type at an origin; returns the entity or undefined. `team` is the map's
// hostile army (the gametype's mwx_surv_enemy_team()): factions belong to the map, never the era
mwx_surv_spawn( type, origin, angles, team, scale )
{
	state = mwx_surv_enemies();
	enemy = undefined;

	// a caller without the team (a test) gets the map's hostile side
	if ( !isdefined( team ) || team == "" )
		team = "axis";

	// a placeholder type is spawned as the type that works (survival_data.gsc names both)
	resolved = mwx_surv_spawn_type( type );
	spawn_as = resolved[0];

	// agents only when the client set agent slots AND the agent callbacks are installed: after the
	// the helicopter is not an agent: it has its own spawn (survival_chopper.gsc)
	if ( spawn_as == "chopper" )
		return mwx_surv_chopper_spawn( origin, scale );

	// the attack dogs are not agents either: their own spawn (survival_dogs.gsc). Without the dog
	// zone mwx_surv_spawn_type() already turned the type into the soldier that replaces it
	if ( mwx_surv_is_dog_type( spawn_as ) )
		return mwx_surv_dog_spawn( origin, spawn_as, scale );

	// agents first: our own type, with the slots added by hand at mode start (survival_agents.gsc)
	if ( state.backend == "agents" && mwx_surv_agents_ready() )
	{
		// the 9th argument is the bot difficulty (spawn_agent_player: agent_override_difficulty);
		// the difficulty is where a type's accuracy comes from. The 3rd is the class override: it
		// must stay undefined - a type name there becomes an invalid class loadout
		types = mwx_surv_types();
		difficulty = undefined;
		if ( isdefined( types[spawn_as] ) )
			difficulty = types[spawn_as][5];

		enemy = maps\mp\agents\_agents::add_humanoid_agent( "survival", team, undefined, origin,
			angles, undefined, undefined, undefined, difficulty );

		// no body after 5 s = the agent path is dead for this match; the bots take over
		if ( !mwx_surv_agent_body_check( enemy ) )
			enemy = undefined;
	}

	if ( !isdefined( enemy ) )
	{
		// the bot fallback (also the case when the agent slots are 0). GSC cannot run console
		// commands (executecommand is not a H1 function), so the client spawns the bot: it watches
		// mwx_surv_bots and resets it (gamemodes.cpp, one bot per request).
		before = mwx_surv_bot_names();
		setdvar( "mwx_surv_bots", 1 );

		// the spawn is asynchronous: the bot appears a moment later. Waiting for a NEW bot by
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
			enemy.pers["team"] = team;
		}
	}

	if ( isdefined( enemy ) )
	{
		// an agent slot is used again after a death: the entity must not be in the list twice, or one
		// living enemy counts as two and the wave never ends
		kept = [];
		foreach ( e in state.enemies )
		{
			if ( isdefined( e ) && e != enemy )
				kept[kept.size] = e;
		}
		kept[kept.size] = enemy;
		state.enemies = kept;

		if ( !isdefined( state.nextid ) )
			state.nextid = 0;
		state.nextid++;
		enemy.mwx_surv_id = state.nextid;
		enemy.mwx_surv_paid = undefined;
		enemy.mwx_surv_goal = undefined;
		enemy.mwx_surv_last_origin = undefined;
		enemy.mwx_surv_type = type;
		enemy.mwx_surv_spawn_as = spawn_as;
		enemy.mwx_surv_placeholder = resolved[1];

		// the type's own data: weapon, health and speed (survival_data.gsc); the endless waves past
		// 15 pass a health scale
		enemy thread mwx_surv_apply_type( enemy, spawn_as, health_scale );

		enemy thread mwx_surv_watch( enemy );
	}
	return enemy;
}

// the weapon, health, speed and accuracy of a type, applied once the enemy is alive. `scale` is the
// endless-wave boost (survival_data.gsc mwx_surv_scale: [health, speed, accuracy])
mwx_surv_apply_type( enemy, type, scale )
{
	types = mwx_surv_types();

	if ( !isdefined( types[type] ) )
		return;

	data = types[type];
	enemy endon( "death" );

	// the enemy spawns with the class loadout; the type overrides the primary weapon
	ref = scripts\mp\mwx_era::role( data[0] );
	if ( isdefined( ref ) && ref != "none" )
	{
		weapon = scripts\mp\mwx_era_gunsets::mwx_era_weaponname( ref );

		// only the type's weapon: with the class guns still in the bag the bot logic switches back
		enemy takeallweapons();
		enemy giveweapon( weapon );
		enemy givemaxammo( weapon );
		enemy switchtoweaponimmediate( weapon );
		enemy.primaryweapon = weapon;

		// the body belongs to the weapon class, like a player's
		if ( isagent( enemy ) )
			mwx_surv_agent_body( enemy, weapon );
	}

	// two grenades in the belt (the reference's setup_attributes: grenadeammo 2)
	lethal = scripts\mp\mwx_era::role( "survival_lethal" );
	if ( isdefined( lethal ) && lethal != "none" )
	{
		enemy setlethalweapon( lethal );
		enemy giveweapon( lethal );
	}

	health = 0;
	speed = 0;
	accuracy = 0;

	if ( isdefined( data[1] ) && data[1] > 0 )
		health = data[1];

	if ( isdefined( data[2] ) && data[2] > 0 )
		speed = data[2];

	if ( isdefined( data[6] ) )
		accuracy = data[6];

	// the endless waves past 21 (the reference's repeat boosts: +10% health, +5% speed to 1.5,
	// +0.2 accuracy per pass)
	if ( isdefined( scale ) && scale.size >= 3 )
	{
		health = int( health * scale[0] );
		speed = speed * scale[1];
		if ( speed > 1.5 )
			speed = 1.5;
		accuracy = accuracy + scale[2];
	}

	if ( health > 0 )
	{
		enemy.maxhealth = health;
		enemy.health = health;
	}

	if ( speed > 0 )
		enemy setmovespeedscale( speed );

	// the type's difficulty (accuracy) also applies to the bot backend
	if ( isdefined( data[5] ) && isbot( enemy ) )
		maps\mp\bots\_bots_util::bot_set_difficulty( data[5] );
}

// the air support station's friendly squads (the reference's friendly_support_delta / _riotshield
// rows): soldiers on the humans' team that hunt the wave's enemies. They live in their own list, so a
// living ally never keeps a wave open.
mwx_surv_spawn_squad( player, type, count )
{
	level endon( "game_ended" );

	if ( !isdefined( player ) )
		return;

	for ( i = 0; i < count; i++ )
	{
		origin = player.origin + ( randomfloatrange( -96, 96 ), randomfloatrange( -96, 96 ), 0 );
		ally = mwx_surv_spawn( type, origin, ( 0, randomint( 360 ), 0 ), player.pers["team"], undefined );

		if ( !isdefined( ally ) )
			continue;

		// out of the wave's enemy list
		state = mwx_surv_enemies();
		kept = [];

		foreach ( e in state.enemies )
		{
			if ( isdefined( e ) && e != ally )
				kept[kept.size] = e;
		}

		state.enemies = kept;

		if ( !isdefined( state.allies ) )
			state.allies = [];

		state.allies[state.allies.size] = ally;
		ally.mwx_surv_ally = 1;

		ally thread mwx_surv_ally_think( ally );
	}
}

// an ally hunts the nearest living enemy; with none left he stays near his buyer
mwx_surv_ally_think( ally )
{
	level endon( "game_ended" );

	while ( mwx_surv_alive( ally ) )
	{
		target = mwx_surv_nearest_enemy( ally.origin );

		if ( isdefined( target ) )
			ally botsetscriptgoal( target.origin, 256, "critical" );

		wait 1.0;
	}
}

// the nearest living enemy of the wave (allies are not targets)
mwx_surv_nearest_enemy( origin )
{
	state = mwx_surv_enemies();
	best = undefined;
	best_distance = 999999;

	foreach ( e in state.enemies )
	{
		if ( !mwx_surv_alive( e ) || isdefined( e.mwx_surv_ally ) )
			continue;

		d = distance( origin, e.origin );

		if ( d < best_distance )
		{
			best_distance = d;
			best = e;
		}
	}

	return best;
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

// the enemy hunts a player. Agents run the bots' think, so both kinds take the bots' script goal;
// the goal is only set again when the player has moved (a new goal every second makes them stutter)
mwx_surv_set_goal( enemy, player )
{
	if ( !isdefined( enemy ) || !isdefined( player ) || isdefined( enemy.mwx_surv_chopper )
		|| isdefined( enemy.mwx_surv_dog ) )
		return;

	if ( isdefined( enemy.mwx_surv_goal ) && distance( enemy.mwx_surv_goal, player.origin ) < 160 )
		return;

	enemy.mwx_surv_goal = player.origin;
	enemy botsetscriptgoal( player.origin, 192, "critical" );
}

mwx_surv_alive( enemy )
{
	if ( !isdefined( enemy ) )
	{
		return false;
	}

	// the helicopter and the dogs are script models with their own flag (no actor)
	if ( ( isdefined( enemy.mwx_surv_chopper ) && enemy.mwx_surv_chopper )
		|| ( isdefined( enemy.mwx_surv_dog ) && enemy.mwx_surv_dog ) )
	{
		return isdefined( enemy.mwx_surv_up ) && enemy.mwx_surv_up;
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

// the death watcher: one thread per enemy, so the mode counts a kill exactly once. It also runs the
// type's death effect (martyrdom: a grenade goes off where he fell).
mwx_surv_watch( enemy )
{
	level endon( "game_ended" );

	// the slot's script variables are cleared 0.05 s after the death: remember what is needed here
	id = enemy.mwx_surv_id;
	type = enemy.mwx_surv_spawn_as;
	origin = enemy.origin;

	while ( isdefined( enemy ) && isdefined( enemy.mwx_surv_id ) && enemy.mwx_surv_id == id && mwx_surv_alive( enemy ) )
	{
		origin = enemy.origin;
		wait 0.05;
	}

	state = mwx_surv_enemies();

	// a dead ally is no kill of the wave and pays nobody
	if ( isdefined( enemy.mwx_surv_ally ) && enemy.mwx_surv_ally )
	{
		print( "[survival] an ally is down" );
		return;
	}

	state.kills++;

	types = mwx_surv_types();

	if ( isdefined( type ) && isdefined( types[type] ) && issubstr( types[type][4], "martyrdom" ) )
		level thread mwx_surv_martyrdom( origin );

	if ( isdefined( level.mwx_surv_on_kill ) )
	{
		[[ level.mwx_surv_on_kill ]]( enemy );
	}
}

// martyrdom: a live grenade on the spot, 1 s after the death (the reference's "grenade on death";
// a scripted explosion, not a physical grenade entity - noted in READY-SURVIVAL-2)
mwx_surv_martyrdom( origin )
{
	wait 1.0;
	radiusdamage( origin + ( 0, 0, 16 ), 200, 120, 20, undefined, "MOD_EXPLOSIVE", "h1_fraggrenade_mp" );
}
