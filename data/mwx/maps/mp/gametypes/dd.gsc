// MWX: Demolition (MW2's mode) for H1/HMW - era mw2 only.
//
// Port of H1's own maps\mp\gametypes\dd.gsc (MWR ships Demolition; the script is in patch_common_mp)
// with the two things that script needs and our maps do not have:
//   * bombs(): H1's dd wants `dd_bombzone` gameobjects plus `dd_bombzone_clip` entities. The MW2
//     maps (HMW's own ports, the maps era mw2 plays) carry the S&D sites instead: targetname
//     "bombzone" with script_label _a/_b and the trigger chain common_sd_sr.gsc uses. This file
//     takes dd_bombzone when a map has them (the MW3/AW ports) and the sd sites otherwise, and
//     creates the defuse object the way common_sd_sr.gsc does (proven on these maps).
//   * initspawns()/getspawnpoint(): H1's dd wants mp_dd_spawn* spawn points with script_noteworthy
//     attacker/defender. No MW2 map has them; the sd start spawns and the tdm spawns are used
//     instead, as our own srescue.gsc does.
// Everything else - both sites must be destroyed, +2 minutes after the first, unlimited respawns,
// the sides change once, first to two destroyed rounds - is dd's own rule set (MW2's).
//
// Bots: maps\mp\bots\_bots_gametype_dd.gsc is H1's own demolition think (attack, defend, plant,
// defuse) and scripts\mp\mwx_bots_objectives.gsc installs it for gametype dd.
//
// Why this file overrides H1's: the client loads a loose mwx/maps/mp/gametypes/dd.gsc before the
// zone's scriptfile (gsc\script_loading.cpp find_script), and the mode is only offered in era mw2
// (eras\modes.json), so era hmw and era mwr never start it.

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;

#define DD_TIMELIMIT 3      // minutes per side
#define DD_ROUNDSWITCH 1    // sides change once
#define DD_WINLIMIT 2       // first team to two destroyed rounds
#define DD_ADDTIME 2        // minutes added when the first site goes up
#define DD_BOMBTIMER 45     // seconds of fuse

main()
{
    if (getdvar("mapname") == "mp_background")
        return;

    maps\mp\gametypes\_globallogic::init();
    maps\mp\gametypes\_callbacksetup::setupcallbacks();
    maps\mp\gametypes\_globallogic::setupcallbacks();

    if (isusingmatchrulesdata())
    {
        level.initializematchrules = ::initializematchrules;
        [[level.initializematchrules]]();
        level thread maps\mp\_utility::reinitializematchrulesonmigration();
    }
    else
    {
        maps\mp\_utility::registerroundswitchdvar(level.gametype, DD_ROUNDSWITCH, 0, 9);
        maps\mp\_utility::registertimelimitdvar(level.gametype, DD_TIMELIMIT);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 3);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, DD_WINLIMIT);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 0);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    maps\mp\_utility::setovertimelimitdvar(3);
    level.objectivebased = 1;
    level.teambased = 1;
    level.classicgamemode = 1;
    level.doprematch = 1;
    level.allowlatecomers = 0;
    level.onprecachegametype = ::onprecachegametype;
    level.onstartgametype = ::onstartgametype;
    level.getspawnpoint = ::getspawnpoint;
    level.onspawnplayer = ::onspawnplayer;
    level.ondeadevent = ::ondeadevent;
    level.ontimelimit = ::ontimelimit;
    level.onnormaldeath = ::onnormaldeath;

    if (level.matchrules_damagemultiplier || level.matchrules_vampirism)
        level.modifyplayerdamage = maps\mp\gametypes\_damage::gamemodemodifyplayerdamage;

    level.dd = 1;
    level.bombsplanted = 0;
    level.ddbombmodel = [];

    setdynamicdvar("scr_game_hardpoints", 0);
    setbombtimerdvar();
    setuibombtimer("_a", 0);
    setuibombtimer("_b", 0);

    // the same dialog bank sd uses (proven in our own modes; H1's "dmo_intro" is the MWR intro)
    game["dialog"]["gametype"] = "searchanddestroy";
    game["dialog"]["offense_obj"] = "obj_destroy";
    game["dialog"]["defense_obj"] = "obj_defend";
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata();

    setdynamicdvar("scr_dd_roundswitch", DD_ROUNDSWITCH);
    maps\mp\_utility::registerroundswitchdvar("dd", DD_ROUNDSWITCH, 0, 9);
    setdynamicdvar("scr_dd_timelimit", DD_TIMELIMIT);
    maps\mp\_utility::registertimelimitdvar("dd", DD_TIMELIMIT);
    setdynamicdvar("scr_dd_roundlimit", 3);
    maps\mp\_utility::registerroundlimitdvar("dd", 3);
    setdynamicdvar("scr_dd_winlimit", DD_WINLIMIT);
    maps\mp\_utility::registerwinlimitdvar("dd", DD_WINLIMIT);
    setdynamicdvar("scr_dd_numlives", 0);
    maps\mp\_utility::registernumlivesdvar("dd", 0);
    setdynamicdvar("scr_dd_halftime", 0);
    maps\mp\_utility::registerhalftimedvar("dd", 0);
    setdynamicdvar("scr_game_hardpoints", 0);
    maps\mp\_utility::setoverridewatchdvar("scorelimit", 0);
}

onprecachegametype()
{
    maps\mp\gametypes\common_bomb_gameobject::onprecachegametype();
}

onstartgametype()
{
    if (!isdefined(game["switchedsides"]))
        game["switchedsides"] = 0;

    if (game["switchedsides"])
    {
        oldattackers = game["attackers"];
        game["attackers"] = game["defenders"];
        game["defenders"] = oldattackers;
    }

    level.usestartspawns = 1;
    setclientnamemode("manual_change");

    maps\mp\gametypes\common_bomb_gameobject::loadbombfx();
    maps\mp\_utility::setobjectivetext(game["attackers"], &"OBJECTIVES_DD_ATTACKER");
    maps\mp\_utility::setobjectivetext(game["defenders"], &"OBJECTIVES_DD_DEFENDER");

    if (level.splitscreen)
    {
        maps\mp\_utility::setobjectivescoretext(game["attackers"], &"OBJECTIVES_DD_ATTACKER");
        maps\mp\_utility::setobjectivescoretext(game["defenders"], &"OBJECTIVES_DD_DEFENDER");
    }
    else
    {
        maps\mp\_utility::setobjectivescoretext(game["attackers"], &"OBJECTIVES_DD_ATTACKER_SCORE");
        maps\mp\_utility::setobjectivescoretext(game["defenders"], &"OBJECTIVES_DD_DEFENDER_SCORE");
    }

    maps\mp\_utility::setobjectivehinttext("allies", &"OBJECTIVES_DD_ATTACKER_HINT");
    maps\mp\_utility::setobjectivehinttext("axis", &"OBJECTIVES_DD_ATTACKER_HINT");

    initspawns();
    thread updategametypedvars();
    thread waittoprocess();

    allowed[0] = "dd";
    allowed[1] = "bombzone";
    allowed[2] = "dd_bombzone";
    allowed[3] = "blocker";
    maps\mp\gametypes\_gameobjects::main(allowed);

    thread bombs();
}

// srescue.gsc's spawn setup: the sd start spawns (attacker/defender) and the map's tdm spawns.
// dd's own mp_dd_spawn* set exists on no MW2 map.
initspawns()
{
    level.spawnmins = (0, 0, 0);
    level.spawnmaxs = (0, 0, 0);
    maps\mp\gametypes\_spawnlogic::addstartspawnpoints("mp_sd_spawn_attacker");
    maps\mp\gametypes\_spawnlogic::addstartspawnpoints("mp_sd_spawn_defender");
    maps\mp\gametypes\_spawnlogic::addspawnpoints("allies", "mp_tdm_spawn");
    maps\mp\gametypes\_spawnlogic::addspawnpoints("axis", "mp_tdm_spawn");
    level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter(level.spawnmins, level.spawnmaxs);
    setmapcenter(level.mapcenter);
    level.aplanted = 0;
    level.bplanted = 0;
}

waittoprocess()
{
    level endon("game_ended");

    for (;;)
    {
        if (level.ingraceperiod == 0)
            break;

        wait 0.05;
    }

    level.usestartspawns = 0;
}

getspawnpoint()
{
    team = self.pers["team"];

    if (level.usestartspawns)
    {
        if (team == game["attackers"])
            spawnpoints = maps\mp\gametypes\_spawnlogic::getspawnpointarray("mp_sd_spawn_attacker");
        else
            spawnpoints = maps\mp\gametypes\_spawnlogic::getspawnpointarray("mp_sd_spawn_defender");

        spawnpoint = maps\mp\gametypes\_spawnlogic::getspawnpoint_random(spawnpoints);
    }
    else
    {
        spawnpoints = maps\mp\gametypes\_spawnlogic::getteamspawnpoints(team);
        spawnpoint = maps\mp\gametypes\_spawnscoring::getspawnpoint_awayfromenemies(spawnpoints, team);
    }

    maps\mp\gametypes\_spawnlogic::recon_set_spawnpoint(spawnpoint);
    return spawnpoint;
}

onspawnplayer()
{
    // in demolition every attacker carries the bomb (nobody has to pick it up)
    if (self.pers["team"] == game["attackers"])
        self.isbombcarrier = 1;
    else
        self.isbombcarrier = 0;

    self.isplanting = 0;
    self.isdefusing = 0;

    self setclientomnvar("ui_carrying_bomb", self.isbombcarrier);
    maps\mp\_utility::setextrascore0(0);

    if (isdefined(self.pers["plants"]))
        maps\mp\_utility::setextrascore0(self.pers["plants"]);

    maps\mp\_utility::setextrascore1(0);

    if (isdefined(self.pers["defuses"]))
        maps\mp\_utility::setextrascore1(self.pers["defuses"]);

    level notify("spawned_player");
}

dd_endgame(team, reason)
{
    if (team == "tie")
        level.finalkillcam_winner = "none";
    else
        level.finalkillcam_winner = team;

    thread maps\mp\gametypes\_gamelogic::endgame(team, reason);
}

// unlimited respawns: a team without a living player is not an end, only the sites and the clock are
ondeadevent(team)
{
    return;
}

// H1's signature: (victim, attacker, weapon) - the damage callbacks run on the damaged entity
onnormaldeath(victim, attacker, weapon)
{
    if (game["state"] == "postgame" && (victim.team == game["defenders"] || !level.bombplanted))
        attacker.finalkill = 1;

    if (victim.isplanting || victim.isdefusing)
    {
        attacker thread maps\mp\_events::defendobjectiveevent(victim, weapon);

        if (victim.isplanting)
            attacker maps\mp\gametypes\_missions::processchallenge("ch_" + level.gametype + "_interrupt");

        if (victim.isdefusing)
            attacker maps\mp\gametypes\_missions::processchallenge("ch_" + level.gametype + "_protector");
    }
}

ontimelimit()
{
    if (maps\mp\_utility::inovertime())
        dd_endgame("tie", game["end_reason"]["time_limit_reached"]);
    else
        dd_endgame(game["defenders"], game["end_reason"]["time_limit_reached"]);
}

updategametypedvars()
{
    level.planttime = maps\mp\_utility::dvarfloatvalue("planttime", 5, 0, 20);
    level.defusetime = maps\mp\_utility::dvarfloatvalue("defusetime", 5, 0, 20);
    level.bombtimer = maps\mp\_utility::dvarintvalue("bombtimer", DD_BOMBTIMER, 1, 300);
    level.ddtimetoadd = DD_ADDTIME;
    level.silentplant = maps\mp\_utility::dvarintvalue("silentplant", 0, 0, 1);
}

// --- the sites ------------------------------------------------------------------------------

// The map's two bomb sites. The sd sites (targetname "bombzone", script_label _a/_b) come first:
// every MW2 map carries them with the trigger chain common_sd_sr.gsc uses (checked in the entity
// lump of all 26 maps, 25 Dec). H1's dd_bombzone gameobjects are the fallback for a map that has
// no sd sites.
mwx_dd_zones()
{
    zones = [];
    sd = getentarray("bombzone", "targetname");

    if (isdefined(sd))
    {
        foreach (zone in sd)
        {
            if (!isdefined(zone.script_label))
                continue;

            if (zone.script_label == "_a" || zone.script_label == "_b")
                zones[zones.size] = zone;
        }
    }

    if (zones.size > 0)
        return zones;

    dd = getentarray("dd_bombzone", "targetname");

    if (isdefined(dd))
    {
        foreach (zone in dd)
        {
            if (!isdefined(zone.script_label))
                continue;

            if (zone.script_label == "_a" || zone.script_label == "_b")
                zones[zones.size] = zone;
        }
    }

    return zones;
}

// The defuse trigger of an sd site: the zone's target entity's own target (common_sd_sr.gsc's chain).
mwx_dd_defusetrig(zone)
{
    if (!isdefined(zone.target))
        return undefined;

    trigs = getentarray(zone.target, "targetname");

    if (!isdefined(trigs) || trigs.size == 0)
        return undefined;

    if (!isdefined(trigs[0].target))
        return undefined;

    return getent(trigs[0].target, "targetname");
}

bombs()
{
    waittillframeend;
    level.bombplanted = 0;
    level.bombdefused = 0;
    level.bombexploded = 0;
    level.bombzones = [];
    level.mwx_dd_defusetrigs = [];

    zones = mwx_dd_zones();

    mwx_dd_log("[mwx-dd] " + getdvar("mapname") + ": " + zones.size + " site(s)");

    level.mwx_dd_defusetrigs = [];
    level.mwx_dd_zoneobjects = [];
    level.mwx_dd_defuseobjects = [];

    foreach (zone in zones)
    {
        label = zone.script_label;
        trig = mwx_dd_defusetrig(zone);

        if (isdefined(trig))
        {
            // sd's chain: the trigger is parked far below until a site is planted
            level.mwx_dd_defusetrigs[label] = trig;
            trig.origin = trig.origin + (0, 0, -10000);
            trig.label = label;
            trig usetriggertouchcheckstance(1);
        }

        obj = maps\mp\gametypes\common_bomb_gameobject::createbombzoneobject(game["defenders"], "enemy", "any", zone, undefined, 1);
        obj.onbeginuse = ::onbeginuse;
        obj.onenduse = ::onenduse;
        obj.onuse = ::onuseobject;
        obj.oncantuse = ::oncantuse;
        level.mwx_dd_zoneobjects[label] = obj;

        if (game["defenders"] == "allies")
            maps\mp\_utility::setmlgicons(obj, "waypoint_esports_sab_target_axis");
        else
            maps\mp\_utility::setmlgicons(obj, "waypoint_esports_sab_target_allies");

        level.bombzones[level.bombzones.size] = obj;
    }

    if (level.bombzones.size == 0)
        mwx_dd_log("[mwx-dd] " + getdvar("mapname") + ": no bomb site - the mode cannot be played here");
}

mwx_dd_log(text)
{
    level.mwx_dd_log = text;

    if (getdvarint("mwx_modes_debug", 0) != 0)
        println(text);
}

// the callbacks get the player; self is the use object (H1's convention, see dd.gsc / common_sd_sr.gsc)
onuseobject(player)
{
    team = player.pers["team"];

    if (!maps\mp\gametypes\_gameobjects::isfriendlyteam(team))
    {
        player maps\mp\gametypes\common_bomb_gameobject::onplayerplantbomb(0, team, level.otherteam[team]);

        if (game["defenders"] == "allies")
            maps\mp\_utility::setmlgicons(self, "waypoint_esports_sab_planted_axis");
        else
            maps\mp\_utility::setmlgicons(self, "waypoint_esports_sab_planted_allies");

        level thread bombplanted(self, player);
    }
    else
    {
        player maps\mp\gametypes\common_bomb_gameobject::onplayerdefusebomb("defuse", team, level.otherteam[team]);

        if (game["defenders"] == "allies")
            maps\mp\_utility::setmlgicons(self, "waypoint_esports_sab_target_axis");
        else
            maps\mp\_utility::setmlgicons(self, "waypoint_esports_sab_target_allies");

        level thread bombdefused(self);
    }
}

onbeginuse(player)
{
    if (maps\mp\gametypes\_gameobjects::isfriendlyteam(player.pers["team"]))
    {
        model = player getclosestbombmodel();
        maps\mp\gametypes\common_bomb_gameobject::onbegindefusebomb(player, model);
    }
    else
    {
        maps\mp\gametypes\common_bomb_gameobject::onbeginplantbomb(player);
    }
}

getclosestbombmodel()
{
    best = 9000000;
    found = undefined;

    if (isdefined(level.ddbombmodel))
    {
        foreach (model in level.ddbombmodel)
        {
            if (!isdefined(model))
                continue;

            dist = distancesquared(self.origin, model.origin);

            if (dist < best)
            {
                best = dist;
                found = model;
            }
        }
    }

    return found;
}

// dd's own signature: the second argument is the player, the third the cancel flag
onenduse(arg0, player, cancelled)
{
    finished = isdefined(player) && player.isdefusing && !cancelled;
    maps\mp\gametypes\common_bomb_gameobject::onendusebomb(player, finished);
}

oncantuse(player)
{
    player iprintlnbold(&"MP_BOMBSITE_IN_USE");
}

onreset() {}

bombplanted(zone, player)
{
    zone endon("defused");
    level.bombsplanted = level.bombsplanted + 1;
    winningteam = player.team;
    label = zone.label;
    setbombtimerdvar();
    level.bombplanted = 1;

    if (label == "_a")
        level.aplanted = 1;
    else
        level.bplanted = 1;

    dropbombmodel(zone, label);

    // the site's own object stops being usable; the defuse object takes over (sd's chain)
    zone maps\mp\gametypes\_gameobjects::allowuse("none");
    zone maps\mp\gametypes\_gameobjects::setvisibleteam("none");
    mwx_dd_make_defuseobject(zone, label);

    zone maps\mp\gametypes\common_bomb_gameobject::onbombplanted(level.ddbombmodel[label].origin + (0, 0, 1));
    zone bombtimerwait(zone);
    maps\mp\_utility::setmlgicons(zone, undefined);
    zone.tickingobject maps\mp\gametypes\common_bomb_gameobject::stoptickingsound();
    level.bombsplanted = level.bombsplanted - 1;

    if (label == "_a")
        level.aplanted = 0;
    else
        level.bplanted = 0;

    zone restarttimer();
    setbombtimerdvar();
    setuibombtimer(label, 0);

    if (level.gameended)
        return;

    level notify("bomb_exploded" + label);
    level.bombexploded = level.bombexploded + 1;
    where = zone.curorigin;

    if (isdefined(level.ddbombmodel[label]))
        level.ddbombmodel[label] delete();

    zone maps\mp\gametypes\common_bomb_gameobject::onbombexploded(where, 200, player);
    zone maps\mp\gametypes\_gameobjects::disableobject();

    // the first site of two adds time, the second ends the round
    added = 0;

    if (level.bombexploded < 2 && level.ddtimetoadd > 0)
    {
        limit = maps\mp\_utility::gettimelimit();

        if (limit > 0)
        {
            maps\mp\_utility::setoverridewatchdvar("timelimit", maps\mp\_utility::getwatcheddvar("timelimit") + level.ddtimetoadd);

            foreach (victim in level.players)
                victim maps\mp\gametypes\_hud_message::splashnotify("time_added");

            added = 1;
        }
    }

    both = level.bombexploded > 1;
    wait 2;

    if (both)
        dd_endgame(winningteam, game["end_reason"]["target_destroyed"]);
    else if (added)
        maps\mp\_utility::teamplayercardsplash("callout_time_added", player, 1, 1);
}

// sd's onbombplanted tail: a defuse object on the site's own trigger, at the bomb model
mwx_dd_make_defuseobject(zone, label)
{
    trig = undefined;

    if (isdefined(level.mwx_dd_defusetrigs[label]))
        trig = level.mwx_dd_defusetrigs[label];

    if (!isdefined(trig))
        return;

    if (!isdefined(level.ddbombmodel[label]))
        return;

    trig.origin = level.ddbombmodel[label].origin;
    empty = [];
    obj = maps\mp\gametypes\_gameobjects::createuseobject(game["defenders"], trig, empty, (0, 0, 32));
    obj.label = label;
    obj maps\mp\gametypes\common_bomb_gameobject::setupzonefordefusing(1);
    obj.onbeginuse = ::onbeginuse;
    obj.onenduse = ::onenduse;
    obj.onuse = ::onusedefuseobject;
    obj.nousebar = 1;
    obj.id = "defuseObject";
    obj.bombplantedon = 1;
    level.mwx_dd_defuseobjects[label] = obj;
}

onusedefuseobject(player)
{
    player maps\mp\gametypes\common_bomb_gameobject::onplayerdefusebomb("defuse", game["defenders"], game["attackers"]);

    if (game["defenders"] == "allies")
        maps\mp\_utility::setmlgicons(self, "waypoint_esports_sab_target_axis");
    else
        maps\mp\_utility::setmlgicons(self, "waypoint_esports_sab_target_allies");

    level thread bombdefused(self);
}

setbombtimerdvar()
{
    if (level.bombsplanted == 1)
        setomnvar("ui_bomb_timer", 2);
    else if (level.bombsplanted == 2)
        setomnvar("ui_bomb_timer", 3);
    else
        setomnvar("ui_bomb_timer", 0);
}

dropbombmodel(zone, label)
{
    trace = bullettrace(zone.origin + (0, 0, 20), zone.origin - (0, 0, 2000), 0, zone);
    yaw = randomfloat(360);
    dir = (cos(yaw), sin(yaw), 0);
    dir = vectornormalize(dir - trace["normal"] * vectordot(dir, trace["normal"]));
    angles = vectortoangles(dir);
    level.ddbombmodel[label] = spawn("script_model", trace["position"]);
    level.ddbombmodel[label].angles = angles;
    level.ddbombmodel[label] setmodel("wpn_h1_briefcase_bomb_npc");
}

restarttimer()
{
    if (level.bombsplanted <= 0)
    {
        maps\mp\gametypes\_gamelogic::resumetimer();
        level.timepaused = gettime() - level.timepausestart;
        level.timelimitoverride = 0;
    }
}

bombtimerwait(zone)
{
    level endon("game_ended");
    level endon("bomb_defused" + zone.label);

    zone.waittime = level.bombtimer;
    level thread update_ui_timers(zone);

    while (zone.waittime >= 0)
    {
        zone.waittime--;

        if (zone.waittime >= 0)
            wait 1;

        maps\mp\gametypes\_hostmigration::waittillhostmigrationdone();
    }
}

update_ui_timers(zone)
{
    level endon("game_ended");
    level endon("disconnect");
    level endon("bomb_defused" + zone.label);
    level endon("bomb_exploded" + zone.label);
    endtime = zone.waittime * 1000 + gettime();
    setuibombtimer(zone.label, endtime);
    level waittill("host_migration_begin");
    paused = maps\mp\gametypes\_hostmigration::waittillhostmigrationdone();

    if (paused > 0)
        setuibombtimer(zone.label, endtime + paused);
}

bombdefused(used)
{
    label = used.label;
    used.bombplantedon = 0;
    used notify("defused");

    if (isdefined(used.tickingobject))
        used.tickingobject maps\mp\gametypes\common_bomb_gameobject::stoptickingsound();

    level.bombsplanted = level.bombsplanted - 1;
    used restarttimer();
    setbombtimerdvar();
    setuibombtimer(label, 0);
    level notify("bomb_defused" + label);

    if (isdefined(level.ddbombmodel[label]))
        level.ddbombmodel[label] delete();

    if (isdefined(level.mwx_dd_defuseobjects[label]))
    {
        level.mwx_dd_defuseobjects[label] delete();
        level.mwx_dd_defuseobjects[label] = undefined;
    }

    if (isdefined(level.mwx_dd_defusetrigs[label]))
    {
        trig = level.mwx_dd_defusetrigs[label];
        trig.origin = trig.origin + (0, 0, -10000);
    }

    zone = undefined;

    if (isdefined(level.mwx_dd_zoneobjects[label]))
        zone = level.mwx_dd_zoneobjects[label];

    if (isdefined(zone))
    {
        zone maps\mp\gametypes\_gameobjects::allowuse("enemy");
        zone maps\mp\gametypes\_gameobjects::setvisibleteam("enemy");
        zone maps\mp\gametypes\_gameobjects::setusetime(level.planttime);
        zone maps\mp\gametypes\common_bomb_gameobject::resetbombzone(undefined, "enemy", "any", 1);
    }
}

setuibombtimer(label, endtime)
{
    if (label == "_a")
        setomnvar("ui_bomb_timer_endtime", endtime);
    else
        setomnvar("ui_bomb_timer_endtime_2", endtime);
}
