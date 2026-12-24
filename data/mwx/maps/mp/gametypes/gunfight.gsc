// MWX: Gunfight for H1/HMW.
//
// Port of the MW2019 Gunfight rules (sources: reports\PARALLEL-3-rules.md, section 1):
//   * 2v2 (the server's team size), one life per round, no respawn, no health regen.
//   * round time 40 s, first team to 6 round wins takes the match, spawn sides swap every 2 rounds.
//   * all four players get the same random loadout; it changes every 2 rounds.
//   * round ends by elimination, or - when the clock runs out with both teams alive - by the
//     overtime flag: it spawns at the map centre (or the dom flag nearest to it), 10 s window,
//     3 s capture. If nobody captures it the team with the higher combined health wins the round,
//     an exact health tie is a draw.
//   * no killstreaks, no weapon drops, no class choice.
//
// Engine mechanics used (H1): one-life rounds are H1's own round model (numlives 1 + winlimit);
// a round end is _gamelogic::endgame(winner, reason), which restarts the map for the next round.
// The round clock is scr_gunfight_timelimit (minutes, 0.6667 = 40 s).
//
// Every rule value is a dvar (scr_gunfight_*), defaults below.

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_class;
#include maps\mp\gametypes\_mwx_modes;

#define GF_ROUNDTIME 0.6667
#define GF_WINLIMIT 6
#define GF_ROUNDSWITCH 2
#define GF_OVERTIME 10
#define GF_CAPTURETIME 3
#define GF_RADIUS 170
#define GF_LOADOUTROUNDS 2
#define GF_MAXAREA 12000000

main()
{
    if (getdvar("mapname") == "mp_background")
        return;

    maps\mp\gametypes\_globallogic::init();
    maps\mp\gametypes\_callbacksetup::setupcallbacks();
    maps\mp\gametypes\_globallogic::setupcallbacks();

    // DAY5-MODES (23 Dec 2026): these five were read only in the else branch below, so with match
    // rules data (the normal case, initializematchrules()) level.gf_loadoutrounds stayed undefined
    // and gfensureloadout() divided by it in onstartgametype(): the thread died before the loadout
    // and the flag origin were set (gunfight test: "a loadout was picked: got none", overtime flag
    // 0). Read them before the branch so both paths have them.
    level.gf_roundtime = getdvarfloat("scr_gunfight_roundtime", GF_ROUNDTIME);
    if (level.gf_roundtime <= 0)
        level.gf_roundtime = GF_ROUNDTIME;

    level.gf_overtime = getdvarfloat("scr_gunfight_overtime", GF_OVERTIME);
    if (level.gf_overtime <= 0)
        level.gf_overtime = GF_OVERTIME;

    level.gf_capturetime = getdvarfloat("scr_gunfight_capturetime", GF_CAPTURETIME);
    if (level.gf_capturetime <= 0)
        level.gf_capturetime = GF_CAPTURETIME;

    level.gf_radius = getdvarfloat("scr_gunfight_flagradius", GF_RADIUS);
    if (level.gf_radius <= 0)
        level.gf_radius = GF_RADIUS;

    level.gf_loadoutrounds = getdvarint("scr_gunfight_loadoutrounds", GF_LOADOUTROUNDS);
    if (level.gf_loadoutrounds <= 0)
        level.gf_loadoutrounds = GF_LOADOUTROUNDS;

    if (isusingmatchrulesdata())
    {
        level.initializematchrules = ::initializematchrules;
        [[level.initializematchrules]]();
        level thread maps\mp\_utility::reinitializematchrulesonmigration();
    }
    else
    {
        maps\mp\_utility::registertimelimitdvar(level.gametype, level.gf_roundtime);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 0);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, GF_WINLIMIT);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 1);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        maps\mp\_utility::registerroundswitchdvar(level.gametype, GF_ROUNDSWITCH, 0, 9);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    // dynamic dvars: the engine drops them again after the match, so the next gametype gets its
    // own values back without a reset table (same trick as HMW's gun.gsc for scr_game_hardpoints)
    setdynamicdvar("scr_game_hardpoints", 0);
    setdynamicdvar("scr_" + level.gametype + "_numlives", 1);
    setdynamicdvar("scr_player_healthregen", 0);

    // F3: MW2019 Gunfight is played on small arenas. scr_gunfight_allmaps 1 (default) allows every
    // map; 0 warns on maps whose playable extent is larger than scr_gunfight_maxarea (the small map
    // list is in reports\PARALLEL-3-rules.md and data\mwx\playlists\gunfight.txt).
    level.gf_allmaps = getdvarint("scr_gunfight_allmaps", 1);
    level.gf_maxarea = getdvarfloat("scr_gunfight_maxarea", GF_MAXAREA);
    if (level.gf_maxarea <= 0)
        level.gf_maxarea = GF_MAXAREA;

    level.teambased = 1;
    level.objectivebased = 1;
    level.classicgamemode = 1;
    level.doprematch = 1;
    level.blockweapondrops = 1;
    level.quickmessagetoall = 1;
    level.usestartspawns = 1; // H1's name (gun.gsc: level.usestartspawns); the round has no respawns
    seteraroles();
    level.bypassclasschoicefunc = ::gfclass;
    level.onstartgametype = ::onstartgametype;
    level.onspawnplayer = ::onspawnplayer;
    level.getspawnpoint = ::getspawnpoint;
    level.ontimelimit = ::ontimelimit;
    level.ondeadevent = ::ondeadevent;
    level.onplayerkilled = ::onplayerkilled;

    if (level.matchrules_damagemultiplier || level.matchrules_vampirism)
        level.modifyplayerdamage = maps\mp\gametypes\_damage::gamemodemodifyplayerdamage;

    game["dialog"]["gametype"] = "arena";
    game["strings"]["overtime_hint"] = &"MP_FIRST_BLOOD";
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata(1);

    // H1's menu time limit is the match length; a Gunfight round is 40 s, so the round clock stays
    // the mode's own dvar instead of the match rule (the match ends on 6 round wins, not on time)
    roundtime = getdvarfloat("scr_gunfight_roundtime", GF_ROUNDTIME);
    if (roundtime <= 0)
        roundtime = GF_ROUNDTIME;
    setdvar("scr_gunfight_timelimit", roundtime);
    maps\mp\_utility::registertimelimitdvar("gunfight", roundtime);

    setdynamicdvar("scr_gunfight_winlimit", GF_WINLIMIT);
    maps\mp\_utility::registerwinlimitdvar("gunfight", GF_WINLIMIT);
    setdynamicdvar("scr_gunfight_roundlimit", 0);
    maps\mp\_utility::registerroundlimitdvar("gunfight", 0);
    setdynamicdvar("scr_gunfight_numlives", 1);
    maps\mp\_utility::registernumlivesdvar("gunfight", 1);
    setdynamicdvar("scr_gunfight_halftime", 0);
    maps\mp\_utility::registerhalftimedvar("gunfight", 0);
    setdynamicdvar("scr_gunfight_roundswitch", GF_ROUNDSWITCH);
    maps\mp\_utility::registerroundswitchdvar("gunfight", GF_ROUNDSWITCH, 0, 9);
    setdynamicdvar("scr_game_hardpoints", 0);
    maps\mp\_utility::setoverridewatchdvar("scorelimit", 0);
}

onstartgametype()
{
    setclientnamemode("auto_change");

    if (!isdefined(game["switchedsides"]))
        game["switchedsides"] = 0;

    if (game["switchedsides"])
    {
        oldattackers = game["attackers"];
        game["attackers"] = game["defenders"];
        game["defenders"] = oldattackers;
    }

    maps\mp\_utility::setobjectivetext("allies", &"OBJECTIVES_GUNFIGHT");
    maps\mp\_utility::setobjectivetext("axis", &"OBJECTIVES_GUNFIGHT");

    if (level.splitscreen)
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_GUNFIGHT");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_GUNFIGHT");
    }
    else
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_GUNFIGHT_SCORE");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_GUNFIGHT_SCORE");
    }

    maps\mp\_utility::setobjectivehinttext("allies", &"OBJECTIVES_GUNFIGHT_HINT");
    maps\mp\_utility::setobjectivehinttext("axis", &"OBJECTIVES_GUNFIGHT_HINT");

    initspawns();
    allowed[0] = level.gametype;
    maps\mp\gametypes\_gameobjects::main(allowed);

    gfsetloadouts();
    gfensureloadout();

    // F3: the map size check (warning only; the client has no per-mode map playlist)
    extent = mwxmodes_extent();
    level.gf_area = extent[0] * extent[1];
    level.gf_smallmap = level.gf_area <= level.gf_maxarea;

    if (!level.gf_allmaps && !level.gf_smallmap)
        iPrintLnBold(&"MWX_GUNFIGHT_BIGMAP");

    level.gf_flagorigin = gfchooseflagorigin();
    precachemodel(level.gf_flagmodel);

    level thread gfhud();
    level thread gfloadoutreveal();
    level thread gfroundwatch();
}

initspawns()
{
    // tiered per-map sides (start spawns -> tdm spawns -> ctf bases -> bounds), see _mwx_modes.gsc
    mwxmodes_init();

    level.spawnmins = level.mwxmodes_bounds["mins"];
    level.spawnmaxs = level.mwxmodes_bounds["maxs"];
    level.mapcenter = level.mwxmodes_mapcentre;
    setmapcenter(level.mapcenter);
}

// both sides keep their own side of the map for the whole round (Gunfight has no respawns)
getspawnpoint()
{
    if (game["switchedsides"])
        team = maps\mp\_utility::getotherteam(self.pers["team"]);
    else
        team = self.pers["team"];

    spawnpoint = mwxmodes_spawnpoint(team);

    maps\mp\gametypes\_spawnlogic::recon_set_spawnpoint(spawnpoint);
    return spawnpoint;
}

// --- loadout ---------------------------------------------------------------------------------

// the shared loadout pool. Era hmw has no list and keeps today's pool: MW2-era weapons that HMW's
// own gun game already ships (h2_*), one primary + one secondary per loadout. An era with guns
// (ERA-CONTRACT: mwx_era_guns "primary" / "secondary") builds its loadouts from that era's own
// guns, refs as labels.
gfsetloadouts()
{
    level.gf_loadouts = [];

    primaries = scripts\mp\mwx_era_gunsets::mwx_era_guns("primary");
    secondaries = scripts\mp\mwx_era_gunsets::mwx_era_guns("secondary");

    if (isdefined(primaries) && primaries.size > 0)
    {
        count = primaries.size;
        if (isdefined(secondaries) && secondaries.size > 0 && secondaries.size < count)
            count = secondaries.size;

        for (i = 0; i < count; i++)
        {
            secondary = "none";
            if (isdefined(secondaries) && secondaries.size > 0)
                secondary = secondaries[i % secondaries.size];

            gfloadout(primaries[i], primaries[i], secondary, secondary);
        }

        return;
    }

    gfloadout("h2_masada_mp", "M4A1", "h2_m9_mp", "M9");
    gfloadout("h2_ak74u_mp", "AK-74u", "h2_colt45_mp", "M1911");
    gfloadout("h2_m16_mp", "M16A4", "h2_deserteagle_mp", "Desert Eagle");
    gfloadout("h2_scar_mp", "SCAR-H", "h2_m9_mp", "M9");
    gfloadout("h2_mp5k_mp", "MP5K", "h2_colt45_mp", "M1911");
    gfloadout("h2_p90_mp", "P90", "h2_m9_mp", "M9");
    gfloadout("h2_m240_mp", "M240", "h2_deserteagle_mp", "Desert Eagle");
    gfloadout("h2_wa2000_mp", "WA2000", "h2_colt45_mp", "M1911");
    gfloadout("h2_spas12_mp", "SPAS-12", "h2_deserteagle_mp", "Desert Eagle");
    gfloadout("h2_fal_mp", "FAL", "h2_m9_mp", "M9");
    gfloadout("h2_kriss_mp", "Kriss Vector", "h2_colt45_mp", "M1911");
    gfloadout("h2_mg4_mp", "MG4", "h2_deserteagle_mp", "Desert Eagle");
    gfloadout("h2_fn2000_mp", "FN2000", "h2_m9_mp", "M9");
    gfloadout("h2_cheytac_mp", "CheyTac M200", "h2_colt45_mp", "M1911");
    gfloadout("h2_m40a3_mp", "M40A3", "h2_deserteagle_mp", "Desert Eagle");
    gfloadout("h2_model1887_mp", "Model 1887", "h2_m9_mp", "M9");
}

gfloadout(primary, primaryname, secondary, secondaryname)
{
    entry = [];
    entry["primary"] = primary;
    entry["primaryname"] = primaryname;
    entry["secondary"] = secondary;
    entry["secondaryname"] = secondaryname;
    level.gf_loadouts[level.gf_loadouts.size] = entry;
}

// ERA-CONTRACT E5b: the mode's melee weapon, class ref and flag model are roles of the era
seteraroles()
{
    level.gf_melee = gunfightera("gunfight_melee", "h1_meleeshovel_mp");
    level.gf_classref = gunfightera("gunfight_class", "h1_ak47");
    level.gf_flagmodel = gunfightera("gunfight_flag", "h1_flag_mp_domination_default");
}

// the era's answer; `fallback` only for the mode's own defaults when the era has no value (the mode
// is then hidden and never started, the fallback keeps a forced start playable)
gunfightera(role, fallback)
{
    value = scripts\mp\mwx_era::role(role);

    if (!isdefined(value))
    {
        print("[gunfight] era " + scripts\mp\mwx_era::name() + ": no " + role + ", using " + fallback);
        return fallback;
    }

    return value;
}

// one loadout per N rounds, shared by all four players (game[] survives the between-round restart)
gfensureloadout()
{
    // DAY5-MODES (23 Dec 2026): guard the two inputs; an undefined level.gf_loadoutrounds made the
    // division below end the caller in onstartgametype() (see main())
    if (!isdefined(level.gf_loadoutrounds) || level.gf_loadoutrounds <= 0)
        level.gf_loadoutrounds = GF_LOADOUTROUNDS;
    if (!isdefined(level.gf_loadouts) || level.gf_loadouts.size == 0)
        gfsetloadouts();

    rounds = 0;
    if (isdefined(game["roundsPlayed"]))
        rounds = game["roundsPlayed"];

    index = int(rounds / level.gf_loadoutrounds);

    if (isdefined(game["gf_loadout"]) && isdefined(game["gf_loadout_index"]) && game["gf_loadout_index"] == index)
        return;

    game["gf_loadout_index"] = index;
    game["gf_loadout"] = level.gf_loadouts[randomint(level.gf_loadouts.size)];
}

gfclass()
{
    self.pers["class"] = "gamemode";
    self.pers["lastClass"] = "";
    self.pers["gamemodeLoadout"] = maps\mp\gametypes\_class::getemptyloadout();
    self.class = self.pers["class"];
    self.lastclass = self.pers["lastClass"];
}

onspawnplayer()
{
    self thread gfspawnfinished();
}

gfspawnfinished()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    self waittill("spawned_player");
    thread gfgiveloadout();
}

gfgiveloadout()
{
    if (!isdefined(game["gf_loadout"]))
        return;

    primary = game["gf_loadout"]["primary"];
    secondary = game["gf_loadout"]["secondary"];

    // a weapon that is not in the zone yet has to be streamed in first (H1 gun.gsc does the same)
    while (!self loadweapons(primary))
        waitframe();
    while (!self loadweapons(secondary))
        waitframe();

    self takeallweapons();
    self giveweapon(primary);
    self giveweapon(secondary);
    // MW2019 Gunfight has a melee attack; the empty class loadout has none. An era that answers
    // "none" for the melee weapon plays without one.
    if (level.gf_melee != "none")
        self giveweapon(level.gf_melee);
    self switchtoweapon(primary);
    self setspawnweapon(primary);
    self givestartammo(primary);
    self givestartammo(secondary);

    self.pers["gamemodeLoadout"] = maps\mp\gametypes\_class::getemptyloadout();
    self.pers["gamemodeLoadout"]["loadoutPrimary"] = level.gf_classref; // class ref only, the engine weapon is set above
    self.gf_primary = primary;
}

// round start splash: the shared loadout (MW2019 shows it before the round starts)
gfloadoutreveal()
{
    level endon("game_ended");

    maps\mp\_utility::gameflagwait("prematch_done");

    if (!isdefined(game["gf_loadout"]))
        return;

    round = 1;
    if (isdefined(game["roundsPlayed"]))
        round = game["roundsPlayed"] + 1;

    iPrintLnBold("ROUND " + round + " - " + game["gf_loadout"]["primaryname"] + " + " + game["gf_loadout"]["secondaryname"]);

    foreach (player in level.players)
    {
        if (!isdefined(player))
            continue;
        player playlocalsound("mp_war_objective_taken");
    }
}

// --- round flow ------------------------------------------------------------------------------

// elimination: H1 calls this when a team has no alive players and no lives left
ondeadevent(team)
{
    if (maps\mp\_utility::is_true(level.gameending))
        return;

    if (team == "all")
    {
        level thread gfatroundend("tie");
        return;
    }

    if (team == game["attackers"])
        winner = game["defenders"];
    else if (team == game["defenders"])
        winner = game["attackers"];
    else
        winner = "allies";

    level thread gfatroundend(winner);
}

// guard for the between-round window: the engine's own ondeadevent fires once per team state
gfroundwatch()
{
    level endon("game_ended");
    maps\mp\_utility::gameflagwait("prematch_done");

    for (;;)
    {
        wait 0.5;

        if (maps\mp\_utility::is_true(level.gameending) || level.ingraceperiod)
            continue;
        if (!isdefined(level.hasspawned) || !isdefined(level.alivecount) || !isdefined(level.livescount))
            continue;
        if (level.hasspawned["allies"] + level.hasspawned["axis"] < 2)
            continue;

        if (level.alivecount["allies"] <= 0 && level.livescount["allies"] <= 0 && level.alivecount["axis"] > 0)
        {
            level thread gfatroundend("axis");
            return;
        }

        if (level.alivecount["axis"] <= 0 && level.livescount["axis"] <= 0 && level.alivecount["allies"] > 0)
        {
            level thread gfatroundend("allies");
            return;
        }
    }
}

gfatroundend(winner)
{
    level endon("game_ended");

    if (maps\mp\_utility::is_true(level.gameending))
        return;

    level.gameending = 1;
    level.finalkillcam_winner = winner;

    if (isdefined(level.gf_flag))
    {
        level.gf_flag delete();
        level.gf_flag = undefined;
    }

    maps\mp\gametypes\_hostmigration::waitlongdurationwithhostmigrationpause(2);

    reason = "time_limit_reached";
    if (winner == "allies" || winner == "axis")
        reason = game["end_reason"][gfotherteam(winner) + "_eliminated"];

    thread maps\mp\gametypes\_gamelogic::endgame(winner, reason);
}

gfotherteam(team)
{
    if (team == "allies")
        return "axis";
    return "allies";
}

// --- overtime flag ---------------------------------------------------------------------------

ontimelimit()
{
    if (isdefined(level.gf_ot_started) && level.gf_ot_started)
        return;

    // the round clock is at zero: stop H1's checktimelimit from ending the match and run overtime
    level.timelimitoverride = 1;
    setgameendtime(0);
    level.gf_ot_started = 1;

    if (!gfbothteamsalive())
    {
        level thread gfatroundend(gfhealthwinner());
        return;
    }

    level thread gfspawnflag();
}

gfbothteamsalive()
{
    allies = 0;
    axis = 0;

    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        if (player.team == "allies")
            allies++;
        else if (player.team == "axis")
            axis++;
    }

    return allies > 0 && axis > 0;
}

// the dom flag nearest to the map centre, else the centre itself (per-map data comes from the
// map's own entities - no hand-placed coordinates)
gfchooseflagorigin()
{
    origin = level.mwxmodes_mapcentre;

    flags = getentarray("flag_primary", "targetname");
    if (isdefined(flags) && flags.size > 0)
    {
        best = undefined;
        bestdist = undefined;

        foreach (flag in flags)
        {
            dist = distancesquared(flag.origin, level.mwxmodes_mapcentre);
            if (!isdefined(bestdist) || dist < bestdist)
            {
                best = flag;
                bestdist = dist;
            }
        }

        if (isdefined(best))
        {
            // a parked dom flag outside the map is not the overtime spot
            if (mwxmodes_isinside(best.origin))
                origin = best.origin;
        }
    }

    return mwxmodes_ground(origin);
}

gfspawnflag()
{
    level endon("game_ended");

    if (isdefined(level.gf_flag))
        return;

    level.gf_flag = spawn("script_model", level.gf_flagorigin);
    if (level.gf_flagmodel != "none")
        level.gf_flag setmodel(level.gf_flagmodel);
    level.gf_flag.angles = (0, 0, 0);

    level.gf_flag_progress = 0;
    level.gf_flag_team = "none";

    iPrintLnBold(&"MWX_GUNFIGHT_OT_FLAG");
    maps\mp\_utility::playsoundonplayers("mp_war_objective_taken", "allies");
    maps\mp\_utility::playsoundonplayers("mp_war_objective_taken", "axis");

    level notify("gf_overtime");

    level thread gfotwatch();
}

gfotwatch()
{
    level endon("game_ended");

    waittime = 0;
    captured = 0;

    for (;;)
    {
        wait 0.5;
        waittime = waittime + 0.5;

        if (maps\mp\_utility::is_true(level.gameending))
            return;

        if (!isdefined(level.gf_flag))
            return;

        allies = 0;
        axis = 0;

        foreach (player in level.players)
        {
            if (!isdefined(player.team) || !isalive(player))
                continue;
            if (distancesquared(player.origin, level.gf_flagorigin) > level.gf_radius * level.gf_radius)
                continue;

            if (player.team == "allies")
                allies++;
            else if (player.team == "axis")
                axis++;
        }

        contesting = "none";
        if (allies > 0 && axis == 0)
            contesting = "allies";
        else if (axis > 0 && allies == 0)
            contesting = "axis";

        if (contesting == "none")
        {
            level.gf_flag_progress = 0;
            level.gf_flag_team = "none";
            continue;
        }

        if (level.gf_flag_team != contesting)
        {
            level.gf_flag_team = contesting;
            level.gf_flag_progress = 0;
        }

        level.gf_flag_progress = level.gf_flag_progress + 0.5;

        if (level.gf_flag_progress >= level.gf_capturetime)
        {
            captured = 1;
            level thread gfatroundend(contesting);
            return;
        }

        // 10 s overtime window, then the health tiebreak (MW2019: highest combined health)
        if (waittime >= level.gf_overtime)
        {
            level thread gfatroundend(gfhealthwinner());
            return;
        }
    }
}

// highest combined health of the living players; an exact tie is a draw
gfhealthwinner()
{
    allies = 0;
    axis = 0;

    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        if (player.team == "allies")
            allies = allies + player.health;
        else if (player.team == "axis")
            axis = axis + player.health;
    }

    if (allies > axis)
        return "allies";
    if (axis > allies)
        return "axis";

    return "tie";
}

// --- HUD -------------------------------------------------------------------------------------

// MW2019 layout (NIGHT2-MODES 23 Dec): round score top centre, the two players of each team as a
// name + health bar block flanking it (allies left, axis right, names facing the score), overtime
// banner under the score and "MATCH POINT" when a team is one round from the win. Cards are server
// HUD elements, so they are replicated like every other mode's HUD (H1 has no per-client mode HUD
// hook for us).
gfhud()
{
    level endon("game_ended");

    level.gf_hud_score = gfmaketext("TOPCENTER", 0, 64, 1.6, "center");
    level.gf_hud_score.label = "0 - 0";

    level.gf_hud_banner = gfmaketext("TOPCENTER", 0, 100, 1.2, "center");
    level.gf_hud_banner.label = "";
    level.gf_hud_banner.alpha = 0;

    level.gf_cards = [];

    for (;;)
    {
        allies = [];
        axis = [];

        foreach (player in level.players)
        {
            if (!isdefined(player.team))
                continue;
            if (player.team == "allies")
                allies[allies.size] = player;
            else if (player.team == "axis")
                axis[axis.size] = player;
        }

        gfupdatehudteam("allies", allies, 1);
        gfupdatehudteam("axis", axis, 2);

        allieswon = 0;
        axiswon = 0;
        if (isdefined(game["roundsWon"]))
        {
            allieswon = game["roundsWon"]["allies"];
            axiswon = game["roundsWon"]["axis"];
        }
        level.gf_hud_score.label = allieswon + " - " + axiswon;

        if (isdefined(level.gf_ot_started) && level.gf_ot_started && !maps\mp\_utility::is_true(level.gameending))
        {
            level.gf_hud_banner.alpha = 1;
            level.gf_hud_banner.label = &"MWX_GUNFIGHT_OT";
        }
        else if (gfmatchpoint(allieswon, axiswon))
        {
            // MW2019 shows MATCH POINT for the team that can close the match this round; the mod is
            // English only, so the label is a plain string (a localize key would need a client build)
            level.gf_hud_banner.alpha = 1;
            level.gf_hud_banner.label = "MATCH POINT";
        }
        else
        {
            level.gf_hud_banner.alpha = 0;
        }

        wait 0.25;
    }
}

gfmatchpoint(allieswon, axiswon)
{
    winlimit = getdvarint("scr_gunfight_winlimit", GF_WINLIMIT);
    if (winlimit <= 1)
        return 0;
    return allieswon == winlimit - 1 || axiswon == winlimit - 1;
}

gfupdatehudteam(team, players, side)
{
    if (!isdefined(level.gf_cards[team]))
        level.gf_cards[team] = [];

    for (i = 0; i < players.size; i++)
    {
        player = players[i];

        if (!isdefined(level.gf_cards[team][i]))
            level.gf_cards[team][i] = gfcreatecard(team, side, i);

        card = level.gf_cards[team][i];
        card.name.label = player.name;

        if (isalive(player))
        {
            maxhealth = 100;
            if (isdefined(player.maxhealth) && player.maxhealth > 0)
                maxhealth = player.maxhealth;

            card.bar.frac = player.health / maxhealth;
            card.bar.alpha = 1;
            card.name.alpha = 1;
        }
        else
        {
            card.bar.frac = 0;
            card.bar.alpha = 0.4;
            card.name.alpha = 0.4;
        }
    }

    // cards of players that left are hidden
    for (i = players.size; i < level.gf_cards[team].size; i++)
    {
        if (!isdefined(level.gf_cards[team][i]))
            continue;
        level.gf_cards[team][i].name.alpha = 0;
        level.gf_cards[team][i].bar.alpha = 0;
    }
}

gfcreatecard(team, side, index)
{
    card = spawnstruct();

    // MW2019 (NIGHT2-MODES): the two blocks sit at the top, flanking the round score, names facing
    // it - allies right-aligned left of the score, axis left-aligned right of it.
    x = -150;
    y = 46 + index * 34;
    align = "TOPRIGHT";
    alignx = "right";
    color = (0.35, 0.65, 1);

    if (side == 2)
    {
        x = 150;
        align = "TOPLEFT";
        alignx = "left";
        color = (1, 0.45, 0.35);
    }

    card.name = gfmaketext(align, x, y, 1.1, alignx);
    card.name.label = "";

    card.bar = maps\mp\gametypes\_hud_util::createserverbar(color, 120, 5);
    card.bar maps\mp\gametypes\_hud_util::setpoint(align, undefined, x, y + 14);
    card.bar.frac = 1;

    return card;
}

gfmaketext(align, x, y, scale, alignx)
{
    elem = maps\mp\gametypes\_hud_util::createserverfontstring("default", scale);
    elem maps\mp\gametypes\_hud_util::setpoint(align, undefined, x, y);
    if (isdefined(alignx))
        elem.alignx = alignx;
    else
        elem.alignx = "left";
    elem.aligny = "middle";
    elem.horzalign = "center_adjustable";
    elem.vertalign = "top_adjustable";
    elem.archived = 1;
    elem.hidewheninmenu = 0;
    elem.glowalpha = 0.4;
    elem.alpha = 1;
    return elem;
}

// --- kills / misc ----------------------------------------------------------------------------

onplayerkilled(einflictor, attacker, idamage, smeansofdeath, sweapon, vdir, shitloc, psoffsettime, deathanimduration, killid)
{
    level notify("gf_player_killed", self, attacker);
}

// test hooks (phase B): spawn the overtime flag and end the round without the clock
mwxgunfightovertime()
{
    level thread gfspawnflag();
}

mwxgunfightendround(winner)
{
    if (!isdefined(winner))
        winner = "allies";
    level thread gfatroundend(winner);
}
