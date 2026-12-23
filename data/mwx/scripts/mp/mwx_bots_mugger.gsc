// MWX: Mugger bots (BOT-BLOCK, 23 Dec 2026).
//
// Mugger (data\mwx\maps\mp\gametypes\mugger.gsc, IW6 port) is free-for-all where the score is the
// tags: a killed player drops one (level.mugger_tags[guid] -> { tag, expire }, 30 s), and anyone who
// walks within 90 units banks it (+1, player.mugger_banked). The gametype already says it:
// "test hook: bots do not walk to tags on their own" - H1 ships no bot script for the mode, so every
// bot kept the war think and only killed; the tags rotted on the ground (the CLEAN matrix run scored
// 15, kills only).
//
// The think body stays the stock personality update; the objective thread sends the bot to the
// nearest tag while one exists. Pickup itself is the gametype's (mgtagwatch), so there is nothing to
// duplicate here.
//
// Installed from scripts/mp init(), like the other mwx bot thinks.

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "mugger" )
		return;

	level thread mwx_mugger_bots_install();
}

mwx_mugger_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	level thread mwx_mugger_think_watch();

	mwx_mugger_log( "[mwx-mugger] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_mugger_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_mugger_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_mugger_think ) )
				player thread mwx_mugger_start_think();
		}
	}
}

mwx_mugger_start_think()
{
	self.mwx_mugger_think = 1;
	self thread mwx_mugger_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_mugger_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_mugger_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_mugger_think()
{
	self notify( "mwx_mugger_think" );
	self endon( "mwx_mugger_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_mugger_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_mugger_objective()
{
	self endon( "mwx_mugger_think" );
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 1.0;

		tag = mwx_mugger_nearest_tag();
		if ( isdefined( tag ) )
		{
			self.mwx_mugger_goal = 1;
			self botsetflag( "force_sprint", 1 );
			self botsetscriptgoal( mwx_mugger_node( tag.origin ), 24, "critical" );
		}
		else if ( isdefined( self.mwx_mugger_goal ) )
		{
			// no tag left: back to the free-for-all behaviour
			self.mwx_mugger_goal = undefined;
			self botsetflag( "force_sprint", 0 );
			self BotClearScriptGoal();
		}
	}
}

// the tag entity nearest to the bot (level.mugger_tags is keyed by guid, the value is a struct)
mwx_mugger_nearest_tag()
{
	if ( !isdefined( level.mugger_tags ) )
		return undefined;

	best = undefined;
	bestd = 1000000;

	foreach ( guid, data in level.mugger_tags )
	{
		if ( !isdefined( data ) || !isdefined( data.tag ) )
			continue;

		d = distance( self.origin, data.tag.origin );
		if ( d < bestd )
		{
			bestd = d;
			best = data.tag;
		}
	}

	return best;
}

mwx_mugger_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_mugger_log( line )
{
	print( line );
	logprint( line );
}
