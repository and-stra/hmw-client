// MWX: Cranked bots (BOT-BLOCK, 23 Dec 2026).
//
// Cranked (data\mwx\maps\mp\gametypes\cranked.gsc, ported from IW6) makes a player who kills
// "cranked": a 30 s timer runs and, when it expires, the player explodes. A kill resets it
// (self.cranked_end_time). Bots already fight, but they fight like it is Team Deathmatch - they take
// cover, reload, wander. When a bot is about to explode it must instead run at the nearest enemy and
// take the fight, which is the one thing the mode needs from a bot.
//
// The think body stays the stock personality update (combat/melee/movement keep working); the
// objective thread only changes the goal while the bot is cranked and the timer is short.
// Installed from scripts/mp init(), like mwx_bots_infect.gsc / mwx_bots_ctf.gsc.

// how much time has to be left before the bot goes hunting (ms - cranked.gsc stores ms)
#define MWX_CRANKED_RUSH_MS 9000
#define MWX_CRANKED_HUNT_RADIUS 3000

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "cranked" )
		return;

	level thread mwx_cranked_bots_install();
}

mwx_cranked_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	level thread mwx_cranked_think_watch();

	mwx_cranked_log( "[mwx-cranked] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_cranked_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_cranked_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_cranked_think ) )
				player thread mwx_cranked_start_think();
		}
	}
}

mwx_cranked_start_think()
{
	self.mwx_cranked_think = 1;
	self thread mwx_cranked_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_cranked_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_cranked_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_cranked_think()
{
	self notify( "mwx_cranked_think" );
	self endon( "mwx_cranked_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_cranked_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_cranked_objective()
{
	self endon( "mwx_cranked_think" );
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 0.5;

		// not cranked (or no timer): the war behaviour is right, no goal of ours
		if ( !isdefined( self.cranked ) || !isdefined( self.cranked_end_time ) )
		{
			if ( isdefined( self.mwx_cranked_rushing ) )
			{
				self BotClearScriptGoal();
				self.mwx_cranked_rushing = undefined;
			}
			continue;
		}

		// plenty of time left: still no need to run at anyone
		if ( self.cranked_end_time - gettime() > MWX_CRANKED_RUSH_MS )
		{
			if ( isdefined( self.mwx_cranked_rushing ) )
			{
				self BotClearScriptGoal();
				self.mwx_cranked_rushing = undefined;
			}
			continue;
		}

		// about to explode: take the nearest fight, sprinting
		target = mwx_cranked_nearest_enemy();
		if ( !isdefined( target ) )
			continue;

		self.mwx_cranked_rushing = 1;
		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( mwx_cranked_node( target.origin ), 24, "critical" );
	}
}

mwx_cranked_nearest_enemy()
{
	best = undefined;
	bestd = 1000000;

	foreach ( player in level.players )
	{
		if ( !isdefined( player.team ) || player.team == self.team )
			continue;
		if ( !isalive( player ) )
			continue;

		d = distance( self.origin, player.origin );
		if ( d < bestd && d <= MWX_CRANKED_HUNT_RADIUS )
		{
			bestd = d;
			best = player;
		}
	}

	return best;
}

mwx_cranked_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_cranked_log( line )
{
	print( line );
	logprint( line );
}
