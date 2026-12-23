// MWX: Arena bots (BOT-BLOCK, 23 Dec 2026).
//
// Arena (data\mwx\maps\mp\gametypes\arena.gsc) is rounds with one life: a neutral flag appears at the
// map centre when the round timer runs low (scr_arena_flagtime, 60 s) or a team is down to one, and
// whoever holds it for AR_CAPTURETIME wins the round. H1 ships no bot script for it, so every bot
// kept the war think: they fought and ignored the flag, and the round went to whoever stumbled into
// the centre. The CLEAN matrix run scored 850 (kills + round ends).
//
// The think body stays the stock personality update; the objective thread only acts while the flag
// exists (level.ar_flag, level.ar_flagorigin).
//
// Installed from scripts/mp init(), like the other mwx bot thinks.

#define MWX_ARENA_PROTECT 400

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "arena" )
		return;

	level thread mwx_arena_bots_install();
}

mwx_arena_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	level thread mwx_arena_think_watch();

	mwx_arena_log( "[mwx-arena] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_arena_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_arena_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_arena_think ) )
				player thread mwx_arena_start_think();
		}
	}
}

mwx_arena_start_think()
{
	self.mwx_arena_think = 1;
	self thread mwx_arena_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_arena_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_arena_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_arena_think()
{
	self notify( "mwx_arena_think" );
	self endon( "mwx_arena_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_arena_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_arena_objective()
{
	self endon( "mwx_arena_think" );
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 1.0;

		if ( isdefined( level.ar_flag ) && isdefined( level.ar_flagorigin ) )
		{
			// the flag is up: take it (the gametype counts the hold time)
			self.mwx_arena_goal = 1;
			self botsetflag( "force_sprint", 1 );
			self botsetscriptgoal( mwx_arena_node( level.ar_flagorigin ), 24, "critical" );
		}
		else if ( isdefined( self.mwx_arena_goal ) )
		{
			// no flag: back to the free fight of the round
			self.mwx_arena_goal = undefined;
			self botsetflag( "force_sprint", 0 );
			self BotClearScriptGoal();
		}
	}
}

mwx_arena_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_arena_log( line )
{
	print( line );
	logprint( line );
}
