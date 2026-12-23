// MWX: Reinforce bots (BOT-BLOCK, 23 Dec 2026).
//
// Reinforce (data\mwx\maps\mp\gametypes\reinforce.gsc) is rounds with one life and one neutral flag at
// the map centre: taking it respawns your dead teammates, or you win the round by wiping the enemy.
// H1 ships no bot script for it, so bots fought and left the flag alone - the CLEAN matrix run
// scored 950 (kills only). Same shape as arena, one difference: the flag belongs to a team
// (level.rf_owner, "neutral" while unclaimed), and it only counts while level.rf_active.
//
// Installed from scripts/mp init(), like the other mwx bot thinks.

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "reinforce" )
		return;

	level thread mwx_reinforce_bots_install();
}

mwx_reinforce_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	level thread mwx_reinforce_think_watch();

	mwx_reinforce_log( "[mwx-reinforce] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_reinforce_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_reinforce_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_reinforce_think ) )
				player thread mwx_reinforce_start_think();
		}
	}
}

mwx_reinforce_start_think()
{
	self.mwx_reinforce_think = 1;
	self thread mwx_reinforce_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_reinforce_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_reinforce_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_reinforce_think()
{
	self notify( "mwx_reinforce_think" );
	self endon( "mwx_reinforce_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_reinforce_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_reinforce_objective()
{
	self endon( "mwx_reinforce_think" );
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 1.0;

		// the flag is up and not ours: take it (the gametype counts the hold, RF_RADIUS)
		if ( isdefined( level.rf_flag ) && isdefined( level.rf_flagorigin ) && isdefined( level.rf_owner )
			&& level.rf_owner != self.team )
		{
			self.mwx_reinforce_goal = 1;
			self botsetflag( "force_sprint", 1 );
			self botsetscriptgoal( mwx_reinforce_node( level.rf_flagorigin ), 24, "critical" );
		}
		else if ( isdefined( self.mwx_reinforce_goal ) )
		{
			// ours (or no flag): hold the ground around it instead of chasing
			self.mwx_reinforce_goal = undefined;
			self botsetflag( "force_sprint", 0 );
			if ( isdefined( level.rf_flagorigin ) && level.rf_owner == self.team )
				maps\mp\bots\_bots_strategy::bot_protect_point( mwx_reinforce_node( level.rf_flagorigin ), 400, [] );
			else
				self BotClearScriptGoal();
		}
	}
}

mwx_reinforce_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_reinforce_log( line )
{
	print( line );
	logprint( line );
}
