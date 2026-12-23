// MWX: CTF bots (BOT-BLOCK, 23 Dec 2026).
//
// H1 ships bot scripts for conf, dd, dm, dom, gun, hp, koth, oldschool, sab, sd and war - not for
// ctf, so every ctf bot kept bot_war_think: it roamed and fought, nobody ever touched a flag, and
// the score stayed 0 unless a human captured. Port of AW's maps\mp\bots\_bots_gametype_ctf.gsc
// (S1X-GSC dump) onto H1's framework and H1's ctf fields (maps\mp\gametypes\ctf.gsc):
//
//   level.teamflags[team]            the flag entity (at base or dropped; follows the carrier)
//   level.capzones[team]             the capture zone of that team
//   level.alliesflagstatus / axisflagstatus   0 base, 1 dropped, 2 carried
//   level.<team>flagcarrierclientnum           who carries it (-1 = nobody)
//   maps\mp\_utility::getotherteam(team)      the enemy team
//
// The think body stays the stock personality update (combat/melee/movement keep working); the
// objective work runs beside it:
//   attacker - I carry the enemy flag -> run at my own capture zone; the enemy flag is at base or
//              dropped -> go take it; a teammate carries it -> escort him (goal next to the carrier).
//   defender - our flag is dropped -> go return it; carried -> go at the carrier; at base -> protect
//              the base (bot_protect_point).
// Roles come from the shared attacker/defender director (2/3 attackers), as in the gridiron port.
//
// Installed from scripts/mp init(), like mwx_bots_infect.gsc / mwx_bots_gridiron.gsc.

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	if ( getdvar( "g_gametype" ) != "ctf" )
		return;

	level thread mwx_ctf_bots_install();
}

mwx_ctf_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	// the flags exist once the gametype has set up (ctf(): createteamflag / createcapzone)
	waited = 0;
	while ( waited < 60 && ( !isdefined( level.teamflags ) || !isdefined( level.capzones ) ) )
	{
		wait 0.5;
		waited = waited + 0.5;
	}

	level.bot_gametype_attacker_limit_for_team = ::mwx_ctf_attacker_limit;
	level.bot_gametype_defender_limit_for_team = ::mwx_ctf_defender_limit;
	level.bot_gametype_allied_attackers_for_team = ::mwx_ctf_attackers_for_team;
	level.bot_gametype_allied_defenders_for_team = ::mwx_ctf_defenders_for_team;

	level thread maps\mp\bots\_bots_gametype_common::bot_gametype_attacker_defender_ai_director_update();
	level thread mwx_ctf_think_watch();

	mwx_ctf_log( "[mwx-ctf] " + getdvar( "mapname" ) + ": bot think installed" );
}

mwx_ctf_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_ctf_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_ctf_think ) )
				player thread mwx_ctf_start_think();
		}
	}
}

mwx_ctf_start_think()
{
	self.mwx_ctf_think = 1;
	self thread mwx_ctf_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_ctf_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_ctf_think = undefined;
}

// --- role director hooks (one argument each, as the director calls them) ----------------------

mwx_ctf_attacker_limit( team )
{
	n = maps\mp\bots\_bots_gametype_common::bot_gametype_get_num_players_on_team( team );
	if ( n <= 1 )
		return n;

	limit = int( n * 0.67 + 0.5 );
	if ( limit < 1 )
		limit = 1;
	if ( limit > n - 1 )
		limit = n - 1;
	return limit;
}

mwx_ctf_defender_limit( team )
{
	n = maps\mp\bots\_bots_gametype_common::bot_gametype_get_num_players_on_team( team );
	return n - mwx_ctf_attacker_limit( team );
}

mwx_ctf_attackers_for_team( team )
{
	if ( !isdefined( level.teamflags ) )
		return [];

	enemy = maps\mp\_utility::getotherteam( team );
	if ( !isdefined( level.teamflags[enemy] ) )
		return [];

	return maps\mp\bots\_bots_gametype_common::bot_gametype_get_allied_attackers_for_team( team, level.teamflags[enemy].origin, mwx_ctf_protect_radius() );
}

mwx_ctf_defenders_for_team( team )
{
	if ( !isdefined( level.teamflags ) || !isdefined( level.teamflags[team] ) )
		return [];

	return maps\mp\bots\_bots_gametype_common::bot_gametype_get_allied_defenders_for_team( team, level.teamflags[team].origin, mwx_ctf_protect_radius() );
}

mwx_ctf_protect_radius()
{
	return 600;
}

// --- the think ---------------------------------------------------------------------------------

mwx_ctf_think()
{
	self notify( "mwx_ctf_think" );
	self endon( "mwx_ctf_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	if ( isdefined( level.bot_ignore_personality ) )
		return;

	self thread mwx_ctf_objective();

	for ( ;; )
	{
		self[[self.personality_update_function]]();
		wait 0.05;
	}
}

mwx_ctf_objective()
{
	self endon( "mwx_ctf_think" );
	self endon( "death" );
	self endon( "disconnect" );

	self botsetflag( "separation", 0 );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( self.team ) || !isdefined( level.teamflags ) )
			continue;

		if ( !isdefined( self.role ) )
			maps\mp\bots\_bots_gametype_common::bot_gametype_initialize_attacker_defender_role();

		if ( self.role == "defender" )
			mwx_ctf_defend();
		else
			mwx_ctf_attack();
	}
}

mwx_ctf_attack()
{
	enemy = maps\mp\_utility::getotherteam( self.team );

	// I have the enemy flag: bring it home
	if ( mwx_ctf_status( enemy ) == 2 && mwx_ctf_carrier( enemy ) == self )
	{
		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( mwx_ctf_node( level.capzones[self.team].origin ), 24, "critical" );
		return;
	}

	// the enemy flag lies on the ground: go and take it
	if ( mwx_ctf_status( enemy ) == 1 && isdefined( level.teamflags[enemy] ) )
	{
		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( mwx_ctf_node( level.teamflags[enemy].origin ), 24, "critical" );
		return;
	}

	// it is at its base: take it
	if ( mwx_ctf_status( enemy ) == 0 && isdefined( level.teamflags[enemy] ) )
	{
		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( mwx_ctf_node( level.teamflags[enemy].origin ), 24, "critical" );
		return;
	}

	// a teammate carries it: escort him towards our base
	carrier = mwx_ctf_carrier( enemy );
	if ( isdefined( carrier ) && isalive( carrier ) )
	{
		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( mwx_ctf_node( carrier.origin ), 16, "guard" );
		return;
	}

	// nothing to do forward: hold the middle
	self botsetflag( "force_sprint", 0 );
	self botsetscriptgoal( mwx_ctf_node( level.mapcenter ), 8, "guard" );
}

mwx_ctf_defend()
{
	// our flag is on the ground: return it (touching it is enough)
	if ( mwx_ctf_status( self.team ) == 1 && isdefined( level.teamflags[self.team] ) )
	{
		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( mwx_ctf_node( level.teamflags[self.team].origin ), 24, "critical" );
		return;
	}

	// an enemy carries it: go at him
	if ( mwx_ctf_status( self.team ) == 2 )
	{
		carrier = mwx_ctf_carrier( self.team );
		if ( isdefined( carrier ) && isalive( carrier ) )
		{
			self botsetflag( "force_sprint", 1 );
			self botsetscriptgoal( mwx_ctf_node( carrier.origin ), 24, "critical" );
			return;
		}
	}

	// otherwise guard the base
	self botsetflag( "force_sprint", 0 );
	params = [];
	maps\mp\bots\_bots_strategy::bot_protect_point( mwx_ctf_node( level.teamflags[self.team].origin ), mwx_ctf_protect_radius(), params );
}

// H1's ctf keeps the status in two plain fields (ctf.gsc: onpickupflaghudstatus/ondropflaghudstatus)
mwx_ctf_status( team )
{
	if ( team == "allies" )
	{
		if ( isdefined( level.alliesflagstatus ) )
			return level.alliesflagstatus;
		return 0;
	}

	if ( isdefined( level.axisflagstatus ) )
		return level.axisflagstatus;
	return 0;
}

// who carries the flag of `team` (the enemy of the team that took it)
mwx_ctf_carrier( team )
{
	num = -1;
	if ( team == "allies" && isdefined( level.alliesflagcarrierclientnum ) )
		num = level.alliesflagcarrierclientnum;
	if ( team == "axis" && isdefined( level.axisflagcarrierclientnum ) )
		num = level.axisflagcarrierclientnum;

	if ( num < 0 )
		return undefined;

	foreach ( player in level.players )
	{
		if ( player getentitynumber() == num )
			return player;
	}

	return undefined;
}

mwx_ctf_node( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_ctf_log( line )
{
	print( line );
	logprint( line );
}
