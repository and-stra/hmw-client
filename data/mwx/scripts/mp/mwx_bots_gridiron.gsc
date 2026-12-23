// MWX: Gridiron bots (NIGHT-MODES step 3, 22 Dec 2026).
//
// Port of AW's maps\mp\bots\_bots_gametype_ball.gsc (S1X-GSC dump) onto H1's bot framework:
// role director (maps\mp\bots\_bots_gametype_common: bot_gametype_attacker_defender_ai_director_update,
// bot_gametype_initialize_attacker_defender_role), script goals (botsetscriptgoal), protect/guard
// (maps\mp\bots\_bots_strategy::bot_protect_point / bot_guard_player).
//
// The gametype keeps one ball (level.gr_ball), its carrier (level.gr_carrier) and the two goals
// (level.gr_goals[team] = the goal that team scores in), so the think reads those.
//
// States, per AW:
//   ball at rest / loose   attacker -> go get it; defender -> guard the ball if it is near our goal,
//                          else protect our goal
//   I carry it             run it in; pass to a teammate who is closer to the goal; throw at the goal
//                          when it is in sight and I am hurt (throw = 3, carry-in = 7)
//   a teammate carries     attacker -> escort (guard the carrier); defender -> protect our goal
//   the enemy carries      attacker -> cut the carrier off on his path to our goal; defender ->
//                          protect our goal
// Bots throw through the gametype (mwxgridironbotthrow), not through a melee button: the bot press
// buttons H1 knows are "use"/"jump", and the throw in our port is a scripted arc.
//
// Rotation-safe: the gametype always places two goals (bomb sites, else the two spawn sides), and
// every goal origin is snapped to a path node here, so a map without sab sites still has goals.
//
// Installed from scripts/mp init() (runs before the gametype main()).

init()
{
    mapname = getdvar( "mapname" );
    if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
        return;

    if ( getdvar( "g_gametype" ) != "gridiron" )
        return;

    level thread mwx_gridiron_bots_install();
}

mwx_gridiron_bots_install()
{
    level endon( "game_ended" );

    while ( !isdefined( level.bot_funcs ) )
        wait 0.5;

    maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
    maps\mp\_utility::gameflagwait( "prematch_done" );
    wait 1.0;

    // the think reads the goals the gametype placed (bomb sites or the two spawn sides)
    while ( !isdefined( level.gr_goals ) || !isdefined( level.gr_goals["allies"] ) || !isdefined( level.gr_goals["axis"] ) )
        wait 0.5;

    level.bot_gametype_attacker_limit_for_team = ::mwx_gridiron_attacker_limit;
    level.bot_gametype_defender_limit_for_team = ::mwx_gridiron_defender_limit;
    level.bot_gametype_allied_attackers_for_team = ::mwx_gridiron_attackers_for_team;
    level.bot_gametype_allied_defenders_for_team = ::mwx_gridiron_defenders_for_team;

    // 2/3 attackers, 1/3 defenders, rebalanced every second (AW bot_ball_*_limit_for_team)
    level thread maps\mp\bots\_bots_gametype_common::bot_gametype_attacker_defender_ai_director_update();

    level thread mwx_gridiron_think_watch();

    mwx_gridiron_log( "[mwx-gridiron] " + getdvar( "mapname" ) + ": bot think installed, goals " + level.gr_goals["allies"]["origin"] + " / " + level.gr_goals["axis"]["origin"] );
}

// _bots.gsc::setup_callbacks() runs later and puts bot_war_think back, and a bot starts its think
// once per life, so re-install the callbacks and start the think on every bot that does not have it.
mwx_gridiron_think_watch()
{
    level endon( "game_ended" );

    for ( ;; )
    {
        wait 1.0;

        if ( !isdefined( level.bot_funcs ) )
            continue;

        level.bot_funcs["gametype_think"] = ::mwx_gridiron_think;

        foreach ( player in level.players )
        {
            if ( !isai( player ) || !isalive( player ) )
                continue;

            if ( !isdefined( player.mwx_gridiron_think ) )
                player thread mwx_gridiron_start_think();
        }
    }
}

mwx_gridiron_start_think()
{
    self.mwx_gridiron_think = 1;
    self thread mwx_gridiron_clear_on_death();
    self notify( "bot_war_think" );
    self thread[[level.bot_funcs["gametype_think"]]]();
}

mwx_gridiron_clear_on_death()
{
    self endon( "disconnect" );
    self waittill( "death" );
    self.mwx_gridiron_think = undefined;
}

// --- role director hooks (one argument each, as the director calls them) ----------------------

mwx_gridiron_attacker_limit( team )
{
    n = maps\mp\bots\_bots_gametype_common::bot_gametype_get_num_players_on_team( team );
    if ( n <= 1 )
        return n;

    limit = int( n * 0.67 + 0.5 );
    if ( limit < 1 )
        limit = 1;
    if ( limit > n - 1 )
        limit = n - 1; // leave one defender
    return limit;
}

mwx_gridiron_defender_limit( team )
{
    n = maps\mp\bots\_bots_gametype_common::bot_gametype_get_num_players_on_team( team );
    return n - mwx_gridiron_attacker_limit( team );
}

mwx_gridiron_attackers_for_team( team )
{
    if ( !isdefined( level.gr_goals ) || !isdefined( level.gr_goals[team] ) )
        return [];

    return maps\mp\bots\_bots_gametype_common::bot_gametype_get_allied_attackers_for_team( team, level.gr_goals[team]["origin"], mwx_gridiron_protect_radius() );
}

mwx_gridiron_defenders_for_team( team )
{
    if ( !isdefined( level.gr_goals ) || !isdefined( level.gr_goals[team] ) )
        return [];

    return maps\mp\bots\_bots_gametype_common::bot_gametype_get_allied_defenders_for_team( team, level.gr_goals[team]["origin"], mwx_gridiron_protect_radius() );
}

// AW get_ball_goal_protect_radius(): sab uses 600 on H1 maps, AW caps at 800
mwx_gridiron_protect_radius()
{
    return 600;
}

// --- the think ---------------------------------------------------------------------------------

mwx_gridiron_think()
{
    self notify( "mwx_gridiron_think" );
    self endon( "mwx_gridiron_think" );
    self endon( "death" );
    self endon( "disconnect" );
    level endon( "game_ended" );
    self endon( "owner_disconnect" );

    self botsetflag( "separation", 0 );
    self botsetflag( "grenade_objectives", 1 );

    for ( ;; )
    {
        wait 0.25;

        if ( !isdefined( self.team ) )
            continue;

        if ( !isdefined( level.gr_goals ) || !isdefined( level.gr_goals[self.team] ) )
            continue;

        // the role director clears the role when it moves a bot
        if ( !isdefined( self.role ) )
            maps\mp\bots\_bots_gametype_common::bot_gametype_initialize_attacker_defender_role();

        attackgoal = level.gr_goals[self.team]["origin"];                              // we score there
        defendgoal = level.gr_goals[maps\mp\_utility::getotherteam( self.team )]["origin"]; // they score there

        if ( isdefined( level.gr_carrier ) && level.gr_carrier == self )
        {
            mwx_gridiron_carry( self, attackgoal );
            continue;
        }

        if ( isdefined( level.gr_carrier ) && isalive( level.gr_carrier ) )
        {
            if ( level.gr_carrier.team == self.team )
                mwx_gridiron_escort( self, level.gr_carrier, attackgoal, defendgoal );
            else
                mwx_gridiron_chase( self, level.gr_carrier, defendgoal );
            continue;
        }

        if ( isdefined( level.gr_ball ) )
        {
            mwx_gridiron_fetch( self, level.gr_ball, defendgoal );
            continue;
        }

        mwx_gridiron_defend( self, defendgoal );
    }
}

// I have the ball: pass to a teammate who is clearly closer to the goal, else run it in, and throw
// at the goal when it is in sight and I am hurt (AW monitor_pass_throw: throw when health < 100).
mwx_gridiron_carry( player, attackgoal )
{
    player botsetflag( "force_sprint", 1 );

    mate = mwx_gridiron_passtarget( player, attackgoal );
    if ( isdefined( mate ) )
    {
        maps\mp\gametypes\gridiron::mwxgridironbotthrow( player, mate.origin + ( 0, 0, 40 ) );
        return;
    }

    dist = distance( player.origin, attackgoal );
    if ( dist < 800 && player.health < player.maxhealth && mwx_gridiron_cansee( player, attackgoal ) )
    {
        maps\mp\gametypes\gridiron::mwxgridironbotthrow( player, attackgoal );
        return;
    }

    player botsetscriptgoal( mwx_gridiron_node( attackgoal ), 24, "critical" );
}

// a teammate carries: attack alongside him towards the goal, defend if the director made me a defender
mwx_gridiron_escort( player, carrier, attackgoal, defendgoal )
{
    if ( player.role == "defender" )
    {
        mwx_gridiron_defend( player, defendgoal );
        return;
    }

    if ( maps\mp\bots\_bots_util::bot_is_guarding_player( carrier ) )
        return;

    player botclearscriptgoal();
    maps\mp\bots\_bots_strategy::bot_guard_player( carrier, 400 );
}

// the enemy carries: attackers cut him off on his way to our goal (AW predicts a node on the path),
// defenders protect our goal
mwx_gridiron_chase( player, carrier, defendgoal )
{
    if ( player.role == "defender" )
    {
        mwx_gridiron_defend( player, defendgoal );
        return;
    }

    if ( maps\mp\bots\_bots_util::bot_is_protecting() )
        maps\mp\bots\_bots_strategy::bot_defend_stop();

    spot = undefined;
    path = getnodesonpath( carrier.origin, defendgoal );
    if ( isdefined( path ) && path.size > 1 )
        spot = path[int( path.size * 0.5 )].origin;

    if ( !isdefined( spot ) )
        spot = carrier.origin;

    player botsetscriptgoal( spot, 16, "guard" );
}

// loose ball: attackers go for it; defenders take a ball that landed near our goal, else hold the goal
mwx_gridiron_fetch( player, ball, defendgoal )
{
    if ( player.role == "defender" )
    {
        if ( distancesquared( ball.origin, defendgoal ) < mwx_gridiron_protect_radius() * mwx_gridiron_protect_radius() )
        {
            player botsetscriptgoal( ball.origin, 16, "guard" );
            return;
        }

        mwx_gridiron_defend( player, defendgoal );
        return;
    }

    if ( maps\mp\bots\_bots_util::bot_is_protecting() )
        maps\mp\bots\_bots_strategy::bot_defend_stop();

    player botsetscriptgoal( ball.origin, 16, "guard" );
}

mwx_gridiron_defend( player, defendgoal )
{
    if ( maps\mp\bots\_bots_util::bot_is_protecting() && maps\mp\bots\_bots_util::bot_is_defending_point( defendgoal ) )
        return;

    player botclearscriptgoal();
    params = [];
    params["score_flags"] = "strict_los";
    maps\mp\bots\_bots_strategy::bot_protect_point( mwx_gridiron_node( defendgoal ), mwx_gridiron_protect_radius(), params );
}

// the teammate to pass to: same team, in sight, at most 1400 away and at least 300 closer to the goal
mwx_gridiron_passtarget( player, attackgoal )
{
    best = undefined;
    bestdist = distance( player.origin, attackgoal );

    foreach ( mate in level.players )
    {
        if ( !isdefined( mate ) || mate == player || !isalive( mate ) )
            continue;
        if ( !isdefined( mate.team ) || mate.team != player.team )
            continue;

        d = distance( mate.origin, attackgoal );
        if ( d > bestdist - 300 )
            continue;
        if ( distance( player.origin, mate.origin ) > 1400 )
            continue;
        if ( !mwx_gridiron_cansee( player, mate.origin + ( 0, 0, 40 ) ) )
            continue;

        best = mate;
        bestdist = d;
    }

    return best;
}

mwx_gridiron_cansee( player, point )
{
    start = player.origin + ( 0, 0, 48 );
    trace = bullettrace( start, point, 0, player );
    return trace["fraction"] >= 1;
}

// goal origins come from bomb sites or spawn sides; a bot goal needs a path node it can stand on
mwx_gridiron_node( origin )
{
    node = getclosestnodeinsight( origin );
    if ( isdefined( node ) )
        return node.origin;

    near = getnodesinradiussorted( origin, 512, 0 );
    if ( isdefined( near ) && near.size > 0 )
        return near[0].origin;

    return origin;
}

// print() for the live console, logprint() so the line also lands in hmw-mod\logs\games_mp.log
mwx_gridiron_log( line )
{
    print( line );
    logprint( line );
}
