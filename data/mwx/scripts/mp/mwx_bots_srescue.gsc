// MWX: Search & Rescue bots (BOT-BLOCK, 23 Dec 2026).
//
// S&R (data\mwx\maps\mp\gametypes\srescue.gsc, S1X sr.gsc port) is rounds with one life: a killed
// player drops a tag for 25 s, a TEAMMATE who reaches it revives him in the same round, and an enemy
// reaching it confirms the kill. H1 ships no bot script for it, so bots fought and let their dead
// teammates stay dead - the CLEAN matrix run scored 1000 (kills only).
//
// The think body stays the stock personality update; the objective thread sends the bot to the
// nearest tag of a teammate (level.sr_tags[guid] -> { tag, victim, team, expire }). The revive itself
// is the gametype's srtagwatch, so nothing is duplicated here.
//
// Installed from scripts/mp init(), like the other mwx bot thinks.

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "srescue" )
		return;

	level thread mwx_srescue_bots_install();
}

mwx_srescue_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	level thread mwx_srescue_think_watch();

	mwx_srescue_log( "[mwx-srescue] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_srescue_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_srescue_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_srescue_think ) )
				player thread mwx_srescue_start_think();
		}
	}
}

mwx_srescue_start_think()
{
	self.mwx_srescue_think = 1;
	self thread mwx_srescue_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_srescue_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_srescue_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_srescue_think()
{
	self notify( "mwx_srescue_think" );
	self endon( "mwx_srescue_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_srescue_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_srescue_objective()
{
	self endon( "mwx_srescue_think" );
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 1.0;

		tag = mwx_srescue_nearest_tag();
		if ( isdefined( tag ) )
		{
			self.mwx_srescue_goal = 1;
			self botsetflag( "force_sprint", 1 );
			self botsetscriptgoal( mwx_srescue_node( tag.origin ), 24, "critical" );
		}
		else if ( isdefined( self.mwx_srescue_goal ) )
		{
			self.mwx_srescue_goal = undefined;
			self botsetflag( "force_sprint", 0 );
			self BotClearScriptGoal();
		}
	}
}

// the nearest tag of a dead TEAMMATE (an enemy tag is a confirm, not a rescue)
mwx_srescue_nearest_tag()
{
	if ( !isdefined( level.sr_tags ) )
		return undefined;

	best = undefined;
	bestd = 1000000;

	foreach ( guid, data in level.sr_tags )
	{
		if ( !isdefined( data ) || !isdefined( data.tag ) )
			continue;
		if ( !isdefined( data.team ) || data.team != self.team )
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

mwx_srescue_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_srescue_log( line )
{
	print( line );
	logprint( line );
}
