// MWX: Infected bots (BOT-BLOCK B3, 23 Dec 2026).
//
// Infected (data\mwx\maps\mp\gametypes\infect.gsc) is our own gametype and H1 ships no bot script
// for it, so every bot kept bot_war_think: survivors roam and shoot, which is nearly right, but an
// infected has no gun - a war think walks it into fights it cannot win and never chases a survivor
// across the map. The mode then stalls: nobody gets infected, axis score stays 0.
//
// Port of AW's maps\mp\bots\_bots_gametype_infect.gsc (S1X-GSC dump) onto H1's bot framework, in our
// own words and cut to what H1 has:
//   * the think body is the stock one - `self[[self.personality_update_function]]()` every tick - so
//     combat, melee and movement keep working; the objective work runs beside it in a child thread.
//   * infected (axis) get a script goal on the nearest living survivor and sprint at it; inside melee
//     range the goal is cleared so the personality's melee takes over (the mode gives them a hatchet).
//   * survivors (allies) keep the war behaviour: no script goal, they fight what they see.
//   * the think branches on `self.team` every tick, so a survivor that dies and comes back infected
//     (infect.gsc: onplayerkilled -> axis) switches role without a restart. The per-life flag is
//     cleared on death, so the watch below re-starts the think on respawn as well.
//   * infected never pick weapons up (AW bot_should_pickup_weapons_infect): a bot with a gun stops
//     being an infected.
//
// Installed from scripts/mp init() (runs before the gametype main()), like the koth and gridiron
// installs in mwx_bots_objectives.gsc / mwx_bots_gridiron.gsc.

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "infect" )
		return;

	level thread mwx_infect_bots_install();
}

mwx_infect_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	level thread mwx_infect_think_watch();

	mwx_infect_log( "[mwx-infect] " + getdvar( "mapname" ) + ": bot think installed" );
}

// _bots.gsc::setup_callbacks() runs later and puts bot_war_think back, and a bot starts its think
// once per life, so re-install the callback and start the think on every bot that has none.
mwx_infect_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_infect_think;
		level.bot_funcs["should_pickup_weapons"] = ::mwx_infect_should_pickup;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_infect_think ) )
				player thread mwx_infect_start_think();
		}
	}
}

mwx_infect_start_think()
{
	self.mwx_infect_think = 1;
	self thread mwx_infect_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_infect_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_infect_think = undefined;
}

// AW: an infected does not pick weapons up; the survivors keep the stock rule
mwx_infect_should_pickup()
{
	if ( isdefined( self.team ) && self.team == "axis" )
		return false;

	return maps\mp\bots\_bots::bot_should_pickup_weapons();
}

// --- the think ---------------------------------------------------------------------------------

mwx_infect_think()
{
	self notify( "mwx_infect_think" );
	self endon( "mwx_infect_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_infect_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_infect_objective()
{
	self endon( "mwx_infect_think" );
	self endon( "death" );
	self endon( "disconnect" );

	self botsetflag( "grenade_objectives", 0 );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( self.team ) )
			continue;

		if ( self.team == "axis" )
			mwx_infect_hunt();
		else
			mwx_infect_survive();
	}
}

// the nearest living survivor, at a node it can stand on; close enough to melee -> no goal, the
// personality's melee logic takes the enemy in front of it
mwx_infect_hunt()
{
	target = mwx_infect_nearest_survivor();
	if ( !isdefined( target ) )
	{
		self BotClearScriptGoal();
		return;
	}

	if ( distance( self.origin, target.origin ) <= 64 )
	{
		self BotClearScriptGoal();
		return;
	}

	self botsetflag( "force_sprint", 1 );
	self botsetscriptgoal( mwx_infect_node( target.origin ), 24, "critical" );
}

mwx_infect_survive()
{
	// no script goal: the war behaviour (roam, fight what it sees) is what a survivor does. The
	// flag only stops a stale infected goal from a previous life.
	self botsetflag( "force_sprint", 0 );
	if ( self BotGetScriptGoalType() == "critical" )
		self BotClearScriptGoal();
}

mwx_infect_nearest_survivor()
{
	best = undefined;
	bestd = 1000000;

	foreach ( player in level.players )
	{
		if ( !isdefined( player.team ) || player.team != "allies" )
			continue;
		if ( !isalive( player ) )
			continue;

		d = distance( self.origin, player.origin );
		if ( d < bestd )
		{
			bestd = d;
			best = player;
		}
	}

	return best;
}

mwx_infect_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_infect_log( line )
{
	print( line );
	logprint( line );
}
