// MWX: Prop Hunt (ph) and Mad Props (mprops) bots (DAY3-MODES, 23 Dec 2026).
//
// Both modes are H1's hodgepodge 9 (data\mwx\maps\mp\gametypes\ph.gsc / mprops.gsc): the defenders get
// a prop model from level.proplist and lose their weapons, the attackers keep a soldier loadout; the
// props win by surviving (ph) or by eliminating every soldier (mprops).
//
// H1 ships no bot script for it, and _hodgepodge::initprophunt() sets level.bot_ignore_personality = 1
// - the stock bot_war_think returns on that flag before its first personality update, so the bots
// never moved, never hid and never hunted: the round was the timer running out.
//
// Our think runs the stock personality update anyway (combat, melee, pathing keep working) and adds
// the objective beside it:
//   prop hunt   props (defenders): walk to a hide node (node_hide_anywhere) and freeze there
//               (disable_movement/rotation, as the S2 prop bot does); a hunter within
//               MWX_PH_FLEE_DIST unfreezes the prop and it picks a new node.
//               soldiers (attackers): a prop player is hidden (playerhide) but still an entity, so
//               they get a guessed position near a living prop (botgetimperfectenemyinfo) and sweep
//               towards it instead of standing in the spawn.
//   mad props   props (defenders): sprint at the nearest soldier - they carry no weapon, the mode's
//               melee and explode key do the damage.
//               soldiers (attackers): the same sweep, so they face the props instead of the spawn.
//
// The prop side is game["defenders"] in both modes (_hodgepodge_ph::onspawnplayer gives handleprop()
// to that team); a player's prop model is self.prop.
//
// Installed from scripts/mp init(), like the other mwx bot thinks.

#define MWX_PH_HIDE_RADIUS 1800
#define MWX_PH_FLEE_DIST 200
#define MWX_PH_SEEK_OFFSET 300
#define MWX_PH_SWEEP_RADIUS 2500

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	gametype = getdvar( "g_gametype" );
	if ( gametype != "ph" && gametype != "mprops" )
		return;

	level thread mwx_ph_bots_install();
}

mwx_ph_bots_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	maps\mp\_utility::gameflagwait( "prematch_done" );
	wait 1.0;

	// the test checks this: the mode sets bot_ignore_personality, so the stock think is not proof
	level.mwx_ph_bots = 1;
	level.mwx_ph_hidden_count = 0;
	level.mwx_ph_sweeps = 0;

	level thread mwx_ph_think_watch();

	proplist = -1;
	if ( isdefined( level.proplist ) )
		proplist = level.proplist.size;

	mwx_ph_log( "[mwx-ph] " + getdvar( "mapname" ) + " " + getdvar( "g_gametype" ) +
		": bot think installed, proplist " + proplist + ", madprops " + mwx_ph_madprops() );
}

mwx_ph_madprops()
{
	if ( isdefined( level.madpropsmode ) && level.madpropsmode )
		return 1;

	return 0;
}

mwx_ph_think_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( !isdefined( level.bot_funcs ) )
			continue;

		level.bot_funcs["gametype_think"] = ::mwx_ph_think;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_ph_think ) )
				player thread mwx_ph_start_think();
		}
	}
}

mwx_ph_start_think()
{
	self.mwx_ph_think = 1;
	self thread mwx_ph_clear_on_death();
	self notify( "bot_war_think" );
	self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_ph_clear_on_death()
{
	self endon( "disconnect" );
	self waittill( "death" );
	self.mwx_ph_think = undefined;
}

// --- the think ---------------------------------------------------------------------------------

mwx_ph_think()
{
	self notify( "mwx_ph_think" );
	self endon( "mwx_ph_think" );
	self endon( "death" );
	self endon( "disconnect" );
	level endon( "game_ended" );
	self endon( "owner_disconnect" );

	self thread mwx_ph_objective();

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
			mwx_ph_log( "[mwx-ph] " + self.name + ": no personality update function" );
			return;
		}

		wait 0.05;
	}
}

mwx_ph_objective()
{
	self endon( "mwx_ph_think" );
	self endon( "death" );
	self endon( "disconnect" );

	// the prop model arrives with the first applyLoadout after the spawn; the team is the fallback
	// (a defender without a model is still the prop side)
	waited = 0;
	while ( waited < 10 && !isdefined( self.prop ) )
	{
		wait 0.5;
		waited = waited + 0.5;
	}

	if ( mwx_ph_is_prop() )
		mwx_ph_prop();
	else
		mwx_ph_soldier();
}

mwx_ph_is_prop()
{
	if ( isdefined( self.prop ) )
		return 1;

	if ( isdefined( game["defenders"] ) && isdefined( self.team ) && self.team == game["defenders"] )
		return 1;

	return 0;
}

// --- the prop side -----------------------------------------------------------------------------

mwx_ph_prop()
{
	self botsetflag( "disable_movement", 0 );
	self botsetflag( "disable_rotation", 0 );

	for ( ;; )
	{
		// mad props: the props hunt the soldiers
		if ( mwx_ph_madprops() )
		{
			target = mwx_ph_nearest_enemy();
			if ( isdefined( target ) )
			{
				self botsetflag( "force_sprint", 1 );
				self botsetscriptgoal( target.origin, 40, "critical" );
			}
			wait 1.0;
			continue;
		}

		// prop hunt: a hunter nearby ends the hiding spot (run, then hide again)
		hunter = mwx_ph_nearest_enemy( MWX_PH_FLEE_DIST );
		if ( isdefined( hunter ) )
		{
			self.mwx_ph_hidden = undefined;
			self botsetflag( "disable_movement", 0 );
			self botsetflag( "disable_rotation", 0 );
		}
		else if ( isdefined( self.mwx_ph_hidden ) )
		{
			wait 1.0;
			continue;
		}

		node = mwx_ph_hide_node( MWX_PH_HIDE_RADIUS, "node_hide_anywhere" );
		if ( !isdefined( node ) )
		{
			wait 2.0;
			continue;
		}

		self botsetflag( "force_sprint", 1 );
		self botsetscriptgoal( node.origin, 24, "critical" );

		waited = 0;
		while ( waited < 20 && distance( self.origin, node.origin ) > 48 )
		{
			if ( isdefined( mwx_ph_nearest_enemy( MWX_PH_FLEE_DIST ) ) )
				break;

			wait 0.5;
			waited = waited + 0.5;
		}

		self botsetflag( "force_sprint", 0 );

		if ( distance( self.origin, node.origin ) > 48 )
			continue;

		// arrived: stand still and look like the prop the gametype gave us
		self BotClearScriptGoal();
		self botsetflag( "disable_movement", 1 );
		self botsetflag( "disable_rotation", 1 );
		self.mwx_ph_hidden = 1;
		level.mwx_ph_hidden_count = level.mwx_ph_hidden_count + 1;

		mwx_ph_log( "[mwx-ph] " + self.name + " hides at " + node.origin + " (hidden " +
			level.mwx_ph_hidden_count + ")" );
	}
}

// --- the soldier side --------------------------------------------------------------------------

mwx_ph_soldier()
{
	for ( ;; )
	{
		target = mwx_ph_nearest_enemy();
		if ( isdefined( target ) )
		{
			// the prop player is hidden, so the bot gets a guessed position near it and sweeps
			// there: botgetimperfectenemyinfo is the bot system's "I think he is over there"
			guess = target.origin + ( randomfloatrange( -MWX_PH_SEEK_OFFSET, MWX_PH_SEEK_OFFSET ),
				randomfloatrange( -MWX_PH_SEEK_OFFSET, MWX_PH_SEEK_OFFSET ), 0 );

			self botgetimperfectenemyinfo( target, guess );
			self botsetflag( "force_sprint", 1 );
			self botsetscriptgoal( mwx_ph_goal_origin( guess ), 40, "critical" );
			level.mwx_ph_sweeps = level.mwx_ph_sweeps + 1;
		}
		else
		{
			node = mwx_ph_hide_node( MWX_PH_SWEEP_RADIUS, "node_traffic" );
			if ( isdefined( node ) )
				self botsetscriptgoal( node.origin, 40, "critical" );
		}

		wait 8.0;
	}
}

// --- helpers -----------------------------------------------------------------------------------

// nearest living enemy player, optionally only within `radius` (0 = anywhere)
mwx_ph_nearest_enemy( radius )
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
		if ( isdefined( radius ) && radius > 0 && dist > radius )
			continue;

		if ( !isdefined( best ) || dist < bestdist )
		{
			best = player;
			bestdist = dist;
		}
	}

	return best;
}

mwx_ph_hide_node( radius, label )
{
	nodes = getnodesinradius( self.origin, radius, 0, 300 );
	if ( !isdefined( nodes ) || nodes.size == 0 )
		return undefined;

	node = self botnodepick( nodes, 1 + nodes.size * 0.15, label );
	if ( isdefined( node ) )
		return node;

	return nodes[randomint( nodes.size )];
}

// the node nearest to a guessed position, so the goal is on the navmesh
mwx_ph_goal_origin( origin )
{
	node = getclosestnodeinsight( origin );
	if ( isdefined( node ) )
		return node.origin;

	near = getnodesinradiussorted( origin, 512, 0 );
	if ( isdefined( near ) && near.size > 0 )
		return near[0].origin;

	return origin;
}

mwx_ph_log( line )
{
	print( line );
	logprint( line );
}
