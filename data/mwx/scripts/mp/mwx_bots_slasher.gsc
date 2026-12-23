// MWX: Slasher bots (DAY3-MODES, 23 Dec 2026).
//
// Slasher is H1's hodgepodge 2 (data\mwx\maps\mp\gametypes\slasher.gsc): one axis player is the
// slasher (shovel, one life), every ally is a survivor with a pistol. H1 ships no bot script for the
// gametype, and _hodgepodge::initmmmode() sets level.bot_ignore_personality = 1 - the stock
// bot_war_think returns on that flag before its first personality update, so:
//   - the slasher bot stood in its spawn with a shovel and never looked for anyone;
//   - the survivors stood where they spawned as well: _hodgepodge::botmmlogic() (threaded for every
//     AI player from onmmspawnplayer) does set hide goals ("critical"), but nothing walked them.
//
// Our think runs the stock personality update (movement, combat, melee, the ignoreall handling in
// botmmlogic all need it) and adds one rule: the slasher sprints at the nearest survivor. The
// survivors keep botmmlogic's hide goals and the mode's own fight rule
// (mwx_hodgepodge::botslasheristargetingme_stub clears ignoreall within SLASHER_FIGHT_DIST).
//
// Installed from scripts/mp init(), like the other mwx bot thinks.

#define MWX_SLASHER_SEEK_RADIUS 0

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "slasher" )
		return;

	level thread mwx_slasher_bots_install();
}

mwx_slasher_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	// the test checks this: the mode sets bot_ignore_personality, so the stock think is not proof
	level.mwx_slasher_bots = 1;
	level.mwx_slasher_seeks = 0;

	level thread mwx_slasher_think_watch();

	mwx_slasher_log( "[mwx-slasher] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_slasher_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_slasher_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_slasher_think ) )
				player thread mwx_slasher_start_think();
		}
	}
}

mwx_slasher_start_think()
{
	self.mwx_slasher_think = 1;
	self thread mwx_slasher_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_slasher_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_slasher_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_slasher_think()
{
	self notify( "mwx_slasher_think" );
	self endon( "mwx_slasher_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	self thread mwx_slasher_objective();

	// no bot_ignore_personality check on purpose: the mode sets it, and with it the stock think
	// returns before the first update (the reason the bots stood still)
	for ( ;; )
	{
		if ( isdefined( self.personality_update_function ) )
			self[[self.personality_update_function]]();
		else if ( isdefined( level.bot_pers_update ) )
			self[[level.bot_pers_update["default"]]]();
		else
		{
			mwx_slasher_log( "[mwx-slasher] " + self.name + ": no personality update function" );
			return;
		}

		wait 0.05;
	}
}

mwx_slasher_objective()
{
	self endon( "mwx_slasher_think" );
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 2.0;

		// the survivors' hide goals come from the mode's own botmmlogic (onmmspawnplayer); only the
		// slasher needs a rule of ours. onfinalsurvivor() gives the last survivor the slasher powers
		// (isslasher), so both sides are covered by the same check.
		if ( !isdefined( self.isslasher ) || !self.isslasher )
			continue;

		target = mwx_slasher_nearest_enemy();
		if ( !isdefined( target ) )
			continue;

		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( target.origin, 40, "critical" );
		level.mwx_slasher_seeks = level.mwx_slasher_seeks + 1;
	}
}

mwx_slasher_nearest_enemy()
{
	best = undefined;
	bestdist = 0;

	foreach ( player in level.players )
	{
		if ( !isdefined( player ) || player == self || !isalive( player ) )
			continue;
		if ( !isdefined( player.team ) || !isdefined( self.team ) || player.team == self.team )
			continue;

		dist = distance( self.origin, player.origin );
		if ( !isdefined( best ) || dist < bestdist )
		{
			best = player;
			bestdist = dist;
		}
	}

	return best;
}

mwx_slasher_log( line )
{
	print( line );
	logprint( line );
}
