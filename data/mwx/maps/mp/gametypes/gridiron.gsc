// MWX: Gridiron for H1/HMW.
//
// Port of the WWII Gridiron rules (sources: reports\PARALLEL-3-rules.md, section 2a/2b):
//   * one ball, spawns at the centre of the map; carrier cannot shoot (only melee), it drops where
//     the carrier dies and anybody can take it.
//   * carrying the ball into the enemy goal scores 7, throwing it in scores 3.
//   * a ball nobody picks up returns to the centre after scr_gridiron_resettime (15 s); a ball that
//     leaves the map returns at once.
//   * team deathmatch respawns, 10 minutes, 50 points, no rounds.
//   * Uplink's exo parts are dropped: no dunking from boost height, no hovering hoop, no wall run.
//     The goal is a ground-level volume you can walk into.
//
// Inputs: melee (knife) throws the ball - H1 has no GSC fire callback for a weaponless player, and
// melee_fired is a real engine notify (maps\mp\gametypes\_weapons.gsc watchmeleeweapon). Aim at a
// teammate and the throw becomes a pass to him.
//
// Every rule value is a dvar (scr_gridiron_*), defaults below.

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_mwx_modes;

#define GR_TIMELIMIT 10
#define GR_SCORELIMIT 50
#define GR_CARRYSCORE 7
#define GR_THROWSCORE 3
#define GR_RESETTIME 15
#define GR_HALFTIME 1
#define GR_OVERTIME 3
#define GR_SCOREFREEZE 10
#define GR_PICKUPRADIUS 90
#define GR_CATCHRADIUS 70
#define GR_GOALRADIUS 220
#define GR_GOALHEIGHT 180
#define GR_GRAVITY 800
#define GR_THROWSPEED 900
#define GR_THROWUP 220
#define GR_PASSANGLE 0.94
#define GR_PASSDIST 1400
// ERA-CONTRACT E5b: the ball model, the goal models and the ball weapon are ROLES of the era
// (mwx_era::role gridiron_ball / gridiron_goal / gridiron_goal_friendly / gridiron_ballweapon).
// Era hmw answers today's values (prop_drone_sphere, me/vfx_effects_uplink_goal(_friendly),
// gamemode_ball). The stock substitute below is a stock MWR prop, used when the era has no value.

// AW Uplink presentation (dumped into the mwx_modes zone part by work\p3\dump-aw-ball.py)
#define GR_FX_TRAIL "vfx/trail/vfx_uplink_ball_trl"
#define GR_FX_IDLE "vfx/unique/vfx_uplink_ball_idle"
#define GR_FX_IMPACT "vfx/unique/vfx_uplink_ball_impact"
#define GR_FX_GOAL "vfx/unique/vfx_uplink_goal"
#define GR_FX_GOAL_FRIENDLY "vfx/unique/vfx_uplink_goal_friendly"
#define GR_FX_SCORE "vfx/unique/vfx_uplink_ball_score"
#define GR_SND_PICKUP "uplink_ball_pickup_plr"
#define GR_SND_THROW "mp_ul_ball_throw"
#define GR_SND_CATCH "mp_ul_ball_catch"
#define GR_SND_SCORE "uplink_goal_point"
#define GR_SND_RESET "uplink_ball_reset"
#define GR_SND_OOB "uplink_out_of_bounds"

// Stock substitutes (22 Dec): if the AW names do not resolve - the zone part missing, or a dvar that
// points at a name no zone has - every one of them would be a missing asset (precachemodel / loadfx
// log an error and the mode fails its "nothing missing" gate). The stock names below are the
// fallback: the H1 DOM flag model (common_core_mp, loaded on every map) and no carry weapon (the
// carrier's weapons are disabled instead). The six Uplink sound aliases ARE stock MWR
// (common_mp.zone), so the sounds need no substitute.
//
// NIGHT3-MODES (23 Dec 2026): 1 - the part now ships (tools\zone\stage-aw-uplink.py stages the 7
// models with their 10 surfaces and 31 materials into mwx_attachments, handoff\READY-NIGHT3-MODES-1.md
// has the build). The define and the zone part go together: reverting one without the other leaves
// the mode asking for names no zone has (or ignoring a zone that is there).
#define GR_AWASSETS 1
#define GR_BALLMODEL_STOCK "h1_flag_mp_domination_default"
#define GR_GOALMODEL_STOCK "h1_flag_mp_domination_default"
#define GR_BALLWEAPON_STOCK "none"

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
        maps\mp\_utility::registertimelimitdvar(level.gametype, GR_TIMELIMIT);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, GR_SCORELIMIT);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 0);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 0);
        maps\mp\_utility::registerhalftimedvar(level.gametype, GR_HALFTIME);
        maps\mp\_utility::setovertimelimitdvar(GR_OVERTIME);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    setdynamicdvar("scr_game_hardpoints", 0);
    setdynamicdvar("scr_" + level.gametype + "_numlives", 0);

    level.gr_carryscore = getdvarint("scr_gridiron_carryscore", GR_CARRYSCORE);
    level.gr_throwscore = getdvarint("scr_gridiron_throwscore", GR_THROWSCORE);
    level.gr_resettime = getdvarfloat("scr_gridiron_resettime", GR_RESETTIME);
    level.gr_pickupradius = getdvarfloat("scr_gridiron_pickupradius", GR_PICKUPRADIUS);
    level.gr_goalradius = getdvarfloat("scr_gridiron_goalradius", GR_GOALRADIUS);
    level.gr_goalheight = getdvarfloat("scr_gridiron_goalheight", GR_GOALHEIGHT);
    level.gr_throwspeed = getdvarfloat("scr_gridiron_throwspeed", GR_THROWSPEED);
    level.gr_throwup = getdvarfloat("scr_gridiron_throwup", GR_THROWUP);
    // AW presentation only when the mwx_modes part is loaded (GR_AWASSETS / scr_gridiron_awassets);
    // otherwise the stock substitutes, so nothing is missing at load on any map
    level.gr_awassets = getdvarint("scr_gridiron_awassets", GR_AWASSETS);

    level.gr_ballmodel = getdvar("scr_gridiron_ballmodel");
    level.gr_goalmodel = getdvar("scr_gridiron_goalmodel");
    level.gr_goalfriendly = getdvar("scr_gridiron_goalmodelfriendly");
    level.gr_ballweapon = getdvar("scr_gridiron_ballweapon");

    level.gr_snd_pickup = getdvar("scr_gridiron_snd_pickup");
    level.gr_snd_throw = getdvar("scr_gridiron_snd_throw");
    level.gr_snd_catch = getdvar("scr_gridiron_snd_catch");
    level.gr_snd_score = getdvar("scr_gridiron_snd_score");
    level.gr_snd_reset = getdvar("scr_gridiron_snd_reset");
    level.gr_snd_oob = getdvar("scr_gridiron_snd_oob");

    level.gr_goalminsep = getdvarfloat("scr_gridiron_goalminsep", 700);
    if (level.gr_goalminsep <= 0)
        level.gr_goalminsep = 700;

    level.gr_carrierarmor = getdvarfloat("scr_gridiron_carrierarmor", 0);
    if (level.gr_carrierarmor < 0)
        level.gr_carrierarmor = 0;

    if (!isdefined(level.gr_ballmodel) || level.gr_ballmodel == "")
        level.gr_ballmodel = level.gr_awassets ? grera("gridiron_ball", GR_BALLMODEL_STOCK) : GR_BALLMODEL_STOCK;

    if (!isdefined(level.gr_goalmodel) || level.gr_goalmodel == "")
        level.gr_goalmodel = level.gr_awassets ? grera("gridiron_goal", GR_GOALMODEL_STOCK) : GR_GOALMODEL_STOCK;

    if (!isdefined(level.gr_goalfriendly) || level.gr_goalfriendly == "")
        level.gr_goalfriendly = level.gr_awassets ? grera("gridiron_goal_friendly", GR_GOALMODEL_STOCK) : GR_GOALMODEL_STOCK;

    if (!isdefined(level.gr_ballweapon) || level.gr_ballweapon == "")
        level.gr_ballweapon = level.gr_awassets ? grera("gridiron_ballweapon", GR_BALLWEAPON_STOCK) : GR_BALLWEAPON_STOCK;

    // NIGHT3-MODES (23 Dec): one line the run can read instead of a gsc_eval (that path compiles an
    // _eval_N script per process and answered on 1 of 4 runs), so "did the AW set resolve" is in
    // the console: [mwx-gridiron] aw 1 ball prop_drone_sphere goal me/vfx_effects_uplink_goal
    line = "[mwx-gridiron] aw " + level.gr_awassets + " ball " + level.gr_ballmodel + " goal " + level.gr_goalmodel
        + " weapon " + level.gr_ballweapon;
    print(line);
    logprint(line);

    // the six Uplink sound aliases are stock MWR (common_mp.zone), so they need no zone part
    if (!isdefined(level.gr_snd_pickup) || level.gr_snd_pickup == "")
        level.gr_snd_pickup = GR_SND_PICKUP;

    if (!isdefined(level.gr_snd_throw) || level.gr_snd_throw == "")
        level.gr_snd_throw = GR_SND_THROW;

    if (!isdefined(level.gr_snd_catch) || level.gr_snd_catch == "")
        level.gr_snd_catch = GR_SND_CATCH;

    if (!isdefined(level.gr_snd_score) || level.gr_snd_score == "")
        level.gr_snd_score = GR_SND_SCORE;

    if (!isdefined(level.gr_snd_reset) || level.gr_snd_reset == "")
        level.gr_snd_reset = GR_SND_RESET;

    if (!isdefined(level.gr_snd_oob) || level.gr_snd_oob == "")
        level.gr_snd_oob = GR_SND_OOB;

    if (level.gr_resettime <= 0)
        level.gr_resettime = GR_RESETTIME;

    level.teambased = 1;
    level.objectivebased = 1;
    level.classicgamemode = 1;
    level.doprematch = 1;
    level.blockweapondrops = 1;
    level.onstartgametype = ::onstartgametype;
    level.onspawnplayer = ::onspawnplayer;
    level.getspawnpoint = ::getspawnpoint;
    level.onplayerkilled = ::onplayerkilled;
    level.ontimelimit = ::ontimelimit;
    level.onhalftime = ::onhalftime;

    if (level.matchrules_damagemultiplier || level.matchrules_vampirism)
        level.modifyplayerdamage = maps\mp\gametypes\_damage::gamemodemodifyplayerdamage;

    game["dialog"]["gametype"] = "ctf";
    game["strings"]["overtime_hint"] = &"MP_FIRST_BLOOD";
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata(1);

    setdynamicdvar("scr_gridiron_winlimit", 1);
    maps\mp\_utility::registerwinlimitdvar("gridiron", 1);
    setdynamicdvar("scr_gridiron_roundlimit", 0);
    maps\mp\_utility::registerroundlimitdvar("gridiron", 0);
    setdynamicdvar("scr_gridiron_numlives", 0);
    maps\mp\_utility::registernumlivesdvar("gridiron", 0);
    setdynamicdvar("scr_gridiron_halftime", GR_HALFTIME);
    maps\mp\_utility::registerhalftimedvar("gridiron", GR_HALFTIME);
    setdynamicdvar("scr_game_hardpoints", 0);
}

onstartgametype()
{
    setclientnamemode("auto_change");

    if (!isdefined(game["switchedsides"]))
        game["switchedsides"] = 0;

    // AW ball.gsc: every overtime half switches the sides, and overtime starts 0-0 (first score wins)
    if (maps\mp\_utility::isovertimetext(game["status"]))
        game["switchedsides"] = !game["switchedsides"];

    if (isdefined(game["status"]) && game["status"] == "overtime")
    {
        game["teamScores"]["allies"] = 0;
        setteamscore("allies", 0);
        game["teamScores"]["axis"] = 0;
        setteamscore("axis", 0);
    }

    if (game["switchedsides"])
    {
        oldattackers = game["attackers"];
        game["attackers"] = game["defenders"];
        game["defenders"] = oldattackers;
    }

    maps\mp\_utility::setobjectivetext("allies", &"OBJECTIVES_GRIDIRON");
    maps\mp\_utility::setobjectivetext("axis", &"OBJECTIVES_GRIDIRON");

    if (level.splitscreen)
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_GRIDIRON");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_GRIDIRON");
    }
    else
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_GRIDIRON_SCORE");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_GRIDIRON_SCORE");
    }

    maps\mp\_utility::setobjectivehinttext("allies", &"OBJECTIVES_GRIDIRON_HINT");
    maps\mp\_utility::setobjectivehinttext("axis", &"OBJECTIVES_GRIDIRON_HINT");

    initspawns();
    allowed[0] = level.gametype;
    maps\mp\gametypes\_gameobjects::main(allowed);

    // DAY4-MODES (23 Dec 2026): an AW name that no loaded zone has ends the caller
    // (precachemodel/setmodel -> "Could not find model"), and the uplink part is a separate zone.
    // With scr_gridiron_awassets 1 on a build without that part onstartgametype() died here, so no
    // goal and no ball were ever created (gridiron test 3/11, 23 Dec). The stock substitutes are in
    // common_core_mp on every map: precache them here, spawn with them, and let a thread of its own
    // try the AW model afterwards - if that name is missing only that thread ends.
    precachemodel(GR_BALLMODEL_STOCK);
    precachemodel(GR_GOALMODEL_STOCK);
    if (level.gr_awassets)
        level thread grprecacheaw();
    level thread grloadassets();
    grsetgoals();
    level thread grballwatch();
    level thread grresetwatch();
    level thread grhud();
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

onspawnplayer()
{
    self thread grspawnfinished();
}

grspawnfinished()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    self waittill("spawned_player");
}

// --- goals -----------------------------------------------------------------------------------
//
// F1 (user, 13 Dec): the goals are the map's BOMB SITES - they exist on every map and sit on the
// ground. One team attacks the site on the other team's side of the map.
//
// The sites come from the sab set (sab_bomb_allies / sab_bomb_axis). Where they come from the SD
// retag (mwx_mode_tags) both can sit on one side, so each site is classified by the team spawn side
// it is nearer to, and the widest pair that splits the two sides is used. If no pair splits them,
// the goals fall back to the two spawn sides (reported per map in reports\PARALLEL-3-mapdata.md).
// The volume is a ground-level cylinder, so it is reachable on foot (no Uplink hoop height).

// ERA-CONTRACT E5b: the era's answer for a role, `fallback` when it has none (the mode is then
// hidden in that era; the stock prop keeps a forced start working, never another era's gun)
grera(role, fallback)
{
    value = scripts\mp\mwx_era::role(role);

    if (!isdefined(value))
        return fallback;

    return value;
}

grsetgoals()
{
    mwxmodes_init();

    allies_side = mwxmodes_sideorigin("allies");
    axis_side = mwxmodes_sideorigin("axis");

    sites = [];
    foreach (site in getentarray("sab_bomb_allies", "targetname"))
        sites[sites.size] = site.origin;
    foreach (site in getentarray("sab_bomb_axis", "targetname"))
        sites[sites.size] = site.origin;

    // a map whose sab set never got the retag still has the SD bomb zones
    if (sites.size < 2)
    {
        foreach (zone in getentarray("bombzone", "targetname"))
            sites[sites.size] = zone.origin;
    }

    best = undefined;
    bestdist = 0;
    best_allies = undefined;
    best_axis = undefined;

    foreach (a in sites)
    {
        if (!mwxmodes_isinside(a))
            continue; // a parked entity outside the map is not a site

        // a site on the axis half is the goal the allies attack
        da = distancesquared(a, axis_side);
        dx = distancesquared(a, allies_side);

        if (da > dx)
            continue; // not on the axis side

        foreach (x in sites)
        {
            if (x == a)
                continue;
            if (distancesquared(x, allies_side) <= distancesquared(x, axis_side))
                continue; // not on the allies side

            dist = distancesquared(a, x);
            if (dist > bestdist)
            {
                bestdist = dist;
                best_allies = a;
                best_axis = x;
            }
        }
    }

    source = "bomb sites";
    if (!isdefined(best_allies) || sqrt(bestdist) < level.gr_goalminsep)
    {
        // last resort: the two spawn sides
        best_allies = allies_side;
        best_axis = axis_side;
        source = "spawn sides";
    }

    level.gr_goal_source = source;

    level.gr_goals = [];

    // after a side switch (halftime/overtime) the allies team spawns on the axis side, so the goal it
    // attacks is the site on the allies side; the same swap the spawn code does (getspawnpoint)
    if (isdefined(game["switchedsides"]) && game["switchedsides"])
    {
        level.gr_goals["allies"] = grmakegoal(grfindground(best_allies));
        level.gr_goals["axis"] = grmakegoal(grfindground(best_axis));
    }
    else
    {
        level.gr_goals["allies"] = grmakegoal(grfindground(best_axis));
        level.gr_goals["axis"] = grmakegoal(grfindground(best_allies));
    }

    // visible markers: both goals use AW's goal model (the per-client enemy/friendly swap is a
    // phase-B nicety; the friendly variant is precached for it)
    level.gr_goalmodels = [];
    level.gr_goalmodels[level.gr_goalmodels.size] = grspawnmodelat(level.gr_goals["allies"]["origin"], level.gr_goalmodel);
    level.gr_goalmodels[level.gr_goalmodels.size] = grspawnmodelat(level.gr_goals["axis"]["origin"], level.gr_goalmodel);

    grfx("goal", level.gr_goals["allies"]["origin"]);
    grfx("goal_friendly", level.gr_goals["axis"]["origin"]);
}

grspawnmodelat(pos, modelname)
{
    model = spawn("script_model", pos);
    model setmodel(GR_GOALMODEL_STOCK);
    model.angles = (0, 0, 0);
    if (isdefined(level.gr_awassets) && level.gr_awassets)
        level thread grtrymodel(model, modelname);
    return model;
}

// the ball starts where AW puts it (ball_start), else where the map's bomb model sits (the map
// centre in the bomb modes), else the map centre. Points outside the playable area (parked map
// entities such as an unused bomb model at -8320 8064) are rejected by the anchor test.
grballstart()
{
    ballstart = getent("ball_start", "targetname");
    if (isdefined(ballstart) && mwxmodes_isinside(ballstart.origin))
        return mwxmodes_ground(ballstart.origin);

    bomb = getent("sab_bomb", "targetname");
    if (isdefined(bomb) && mwxmodes_isinside(bomb.origin))
        return mwxmodes_ground(bomb.origin);

    return mwxmodes_reachable(level.mapcenter);
}

// ground trace: the goal must sit on the floor, not float
grfindground(pos)
{
    return mwxmodes_ground(pos);
}

grmakegoal(origin)
{
    goal = [];
    goal["origin"] = origin + (0, 0, 8);
    return goal;
}

grspawnmodel(pos)
{
    model = spawn("script_model", pos);
    model setmodel(GR_BALLMODEL_STOCK);
    model.angles = (0, 0, 0);
    if (isdefined(level.gr_awassets) && level.gr_awassets)
        level thread grtrymodel(model, level.gr_ballmodel);
    return model;
}

// The AW model of a goal or of the ball, on a thread of its own: setmodel() of a name that no loaded
// zone has ends the calling thread, and the entity then keeps the stock model it was spawned with.
grtrymodel(model, name)
{
    wait 0.05;
    if (!isdefined(model) || !isdefined(name) || name == "")
        return;
    model setmodel(name);
}

grprecacheaw()
{
    precachemodel(level.gr_ballmodel);
    precachemodel(level.gr_goalmodel);
    precachemodel(level.gr_goalfriendly);
}

// --- AW presentation -------------------------------------------------------------------------
//
// Asset names from AW's own Uplink (S1X-GSC\maps\mp\gametypes\ball.gsc): ball model
// prop_drone_sphere, goal models me/vfx_effects_uplink_goal(_friendly), the trail/idle/impact/score
// fx and the uplink_* sounds. They ship in the mwx_modes zone part (work\p3\stage\mwx_modes); until
// that part is loaded (level.gr_awassets 0) the fx are not loaded at all, because loadfx on a name
// no loaded zone has logs a missing-asset error, and every grfx call is a no-op.

grloadassets()
{
    level.gr_fx = [];

    if (!isdefined(level.gr_awassets) || !level.gr_awassets)
        return;

    level.gr_fx["trail"] = loadfx(GR_FX_TRAIL);
    level.gr_fx["idle"] = loadfx(GR_FX_IDLE);
    level.gr_fx["impact"] = loadfx(GR_FX_IMPACT);
    level.gr_fx["goal"] = loadfx(GR_FX_GOAL);
    level.gr_fx["goal_friendly"] = loadfx(GR_FX_GOAL_FRIENDLY);
    level.gr_fx["score"] = loadfx(GR_FX_SCORE);
}

grfx(name, pos)
{
    if (!isdefined(level.gr_fx) || !isdefined(level.gr_fx[name]) || !isdefined(pos))
        return;
    playfx(level.gr_fx[name], pos);
}

grfxontag(name, ent)
{
    if (!isdefined(level.gr_fx) || !isdefined(level.gr_fx[name]) || !isdefined(ent))
        return;
    playfxontag(level.gr_fx[name], ent, "tag_origin");
}

grstopfxontag(name, ent)
{
    if (!isdefined(level.gr_fx) || !isdefined(level.gr_fx[name]) || !isdefined(ent))
        return;
    stopfxontag(level.gr_fx[name], ent, "tag_origin");
}

grsound(name, pos)
{
    if (!isdefined(pos))
        return;
    playsoundatpos(pos, name);
}

grsoundlocal(player, name)
{
    if (!isdefined(player))
        return;
    player playlocalsound(name);
}

// --- ball ------------------------------------------------------------------------------------

grspawnball()
{
    if (isdefined(level.gr_ball))
    {
        level.gr_ball delete();
        level.gr_ball = undefined;
    }

    level.gr_ball = grspawnmodel(grballstart() + (0, 0, 40));
    level.gr_carrier = undefined;
    level.gr_loose = 1;
    level.gr_loosesince = gettime();
    level.gr_thrown = 0;
    level.gr_freezeuntil = 0;

    grfxontag("idle", level.gr_ball);
}

grballwatch()
{
    level endon("game_ended");
    maps\mp\_utility::gameflagwait("prematch_done");

    grspawnball();

    for (;;)
    {
        wait 0.1;

        if (!isdefined(level.gr_ball))
            continue;

        // carried: the carrier scores by walking into the enemy goal
        if (isdefined(level.gr_carrier))
        {
            grcarrierupdate();
            continue;
        }

        // loose: nearest living player inside the pickup radius takes it
        if (!isdefined(level.gr_loose) || !level.gr_loose)
            continue; // in the air (grlaunch) or scoring (grscore) - that code owns the ball

        best = undefined;
        bestdist = undefined;

        foreach (player in level.players)
        {
            if (!isdefined(player.team) || !isalive(player))
                continue;

            if (!grcanpickup(player))
                continue;

            dist = distancesquared(player.origin, level.gr_ball.origin);
            if (dist > level.gr_pickupradius * level.gr_pickupradius)
                continue;

            if (!isdefined(bestdist) || dist < bestdist)
            {
                best = player;
                bestdist = dist;
            }
        }

        if (isdefined(best))
            grpickup(best);
    }
}

grcarrierupdate()
{
    carrier = level.gr_carrier;

    if (!isdefined(carrier) || !isalive(carrier))
    {
        // the kill path drops the ball (onplayerkilled -> grdrop); this is the fallback when a death
        // arrives another way (environment, team switch), so the ball can never hang on a dead player
        if (isdefined(carrier) && isdefined(level.gr_ball))
            grdrop(carrier);
        else
            level.gr_carrier = undefined;
        return;
    }

    if (grgoaltouch(carrier.team, carrier.origin))
        grscore(carrier.team, level.gr_carryscore, carrier);
}

// AW's ball_can_pickup, reduced to what H1 has: a player who is in a killstreak, on a turret, a
// juggernaut, or who just dropped/threw the ball cannot take it back (500 ms, AW's
// ball_carrier_cleanup nopickuptime).
grcanpickup(player)
{
    if (isdefined(player.gr_nopickupuntil) && gettime() < player.gr_nopickupuntil)
        return 0;

    if (player isusingturret())
        return 0;

    if (maps\mp\_utility::isjuggernaut(player))
        return 0;

    return 1;
}

grpickup(player)
{
    level.gr_carrier = player;
    level.gr_loose = 0;
    level.gr_thrown = 0;
    level.gr_carrierteam = player.team;

    level.gr_ball unlink();
    level.gr_ball linkto(player, "tag_inhand", (0, 0, 0), (0, 0, 0));

    // carrier cannot shoot: AW's ball weapon is the viewmodel only (no ammo), melee throws
    grgivecarrierweapon(player);
    grsetcarrierarmor(player, 1);
    player notify("gr_pickup");

    grfxontag("trail", level.gr_ball);
    grsoundlocal(player, level.gr_snd_pickup);

    iPrintLnBold(&"MWX_GRIDIRON_HAS_BALL");
    maps\mp\_utility::playsoundonplayers("mp_war_objective_taken", player.team);
    level.gr_carriername = player.name;

    player thread grcarrierwatch();
}

// AW's carrier: the carry weapon in the hands, no weapon switch (H1 _gameobjects::giveobject does
// the same for the flag), the class loadout stays in the inventory and comes back on drop/throw.
grgivecarrierweapon(player)
{
    player.gr_prevweapon = player getcurrentprimaryweapon();

    if (!isdefined(level.gr_ballweapon) || level.gr_ballweapon == "none")
    {
        common_scripts\utility::_disableweapon();
        return;
    }

    while (!player loadweapons(level.gr_ballweapon))
        waitframe();

    player giveweapon(level.gr_ballweapon);
    player setweaponammoclip(level.gr_ballweapon, 0);
    player setweaponammostock(level.gr_ballweapon, 0);
    player switchtoweaponimmediate(level.gr_ballweapon);
    player disableweaponpickup();
    common_scripts\utility::_disableweaponswitch();
}

grreleasecarrier(player)
{
    if (!isdefined(player))
        return;

    player.gr_nopickupuntil = gettime() + 500;

    if (!isdefined(level.gr_ballweapon) || level.gr_ballweapon == "none")
    {
        common_scripts\utility::_enableweapon();
        return;
    }

    player enableweaponpickup();
    common_scripts\utility::_enableweaponswitch();

    if (player hasweapon(level.gr_ballweapon))
        player takeweapon(level.gr_ballweapon);

    if (isdefined(player.gr_prevweapon))
    {
        player switchtoweapon(player.gr_prevweapon);
        player.gr_prevweapon = undefined;
    }
}

grcarrierwatch()
{
    self endon("death");
    self endon("game_ended");
    level endon("game_ended");

    self thread grcarrierdisconnectwatch();

    self waittill("melee_fired");

    if (!isdefined(level.gr_carrier) || level.gr_carrier != self)
        return;

    grthrow(self);
}

// AW player_on_disconnect / ball_carrier_cleanup: a carrier who leaves drops the ball; the model
// cannot be attached to a gone player, so it goes home instead of hanging in the air
grcarrierdisconnectwatch()
{
    self endon("death");
    level endon("game_ended");

    self waittill("disconnect");

    if (isdefined(level.gr_carrier) && level.gr_carrier == self)
    {
        level.gr_carrier = undefined;
        grresetball();
    }
}

// melee = throw. Aiming at a teammate within GR_PASSANGLE turns it into a pass to him.
// aimpoint is for the bots (mwxgridironbotthrow): they cannot press a melee button from GSC.
grthrow(player, aimpoint)
{
    if (isdefined(aimpoint))
        forward = vectornormalize(aimpoint - (player.origin + (0, 0, 48)));
    else
        forward = anglesToForward(player.angles);

    origin = player.origin + forward * 24 + (0, 0, 48);

    target = grfindpasstarget(player, forward);

    level.gr_carrier = undefined;
    level.gr_loose = 0;
    level.gr_thrown = 1;
    level.gr_throwteam = player.team;

    grsetcarrierarmor(player, 0);

    level.gr_ball unlink();

    if (isdefined(target))
    {
        velocity = grvelocityto(origin, target.origin + (0, 0, 40));
        iPrintLnBold(&"MWX_GRIDIRON_PASS");
        grsoundlocal(player, level.gr_snd_catch);
    }
    else
    {
        velocity = forward * level.gr_throwspeed + (0, 0, level.gr_throwup);
        grsoundlocal(player, level.gr_snd_throw);
    }

    grreleasecarrier(player);

    level thread grlaunch(origin, velocity, player);
}

grfindpasstarget(player, forward)
{
    best = undefined;
    bestdot = GR_PASSANGLE;

    foreach (mate in level.players)
    {
        if (!isdefined(mate) || mate == player)
            continue;
        if (!isdefined(mate.team) || mate.team != player.team || !isalive(mate))
            continue;

        to = mate.origin - player.origin;
        if (length(to) > GR_PASSDIST)
            continue;

        dot = vectordot(vectorNormalize(to), forward);
        if (dot > bestdot)
        {
            best = mate;
            bestdot = dot;
        }
    }

    return best;
}

// ballistic velocity for a throw that lands on target (45 degree solve, flat arc)
grvelocityto(from, to)
{
    delta = to - from;
    flat = length((delta[0], delta[1], 0));
    speed = level.gr_throwspeed;

    if (flat <= 0)
        return (0, 0, level.gr_throwup);

    // time to cover the flat distance at the throw speed, then the vertical part that lands there
    time = flat / speed;
    vz = (delta[2] + 0.5 * GR_GRAVITY * time * time) / time;

    dir = vectorNormalize((delta[0], delta[1], 0));
    return dir * speed + (0, 0, vz);
}

// server-side ballistic arc (H1 script models are server entities; the client physics API is
// client-side only - physicslaunchclient - so the arc is integrated here and traced for collisions).
// AW's ball is a projectile any player can catch (pass complete) or intercept in the air.
grlaunch(origin, velocity, thrower)
{
    level endon("game_ended");

    if (!isdefined(level.gr_ball))
        return;

    level.gr_ball.origin = origin;

    pos = origin;
    vel = velocity;
    starttime = gettime();

    for (;;)
    {
        wait 0.05;

        if (!isdefined(level.gr_ball))
            return;

        if (gettime() - starttime > 8000)
            break;

        next = pos + vel * 0.05;
        vel = (vel[0], vel[1], vel[2] - GR_GRAVITY * 0.05);

        catch = grcatchcheck(next, thrower);
        if (isdefined(catch))
        {
            level.gr_ball.origin = next;
            grpickup(catch);
            return;
        }

        trace = bullettrace(pos, next, 0, level.gr_ball);

        if (isdefined(trace) && trace["fraction"] < 1)
        {
            next = trace["position"];
            level.gr_ball.origin = next;

            if (grgoaltouch(level.gr_throwteam, next))
            {
                grthrowscore(thrower);
                grthrownlanded();
                return;
            }

            grfx("impact", next);
            break;
        }

        level.gr_ball.origin = next;
        pos = next;

        if (grgoaltouch(level.gr_throwteam, next))
        {
            grthrowscore(thrower);
            grthrownlanded();
            return;
        }

        if (next[2] < level.mapcenter[2] - 2000)
        {
            // left the map: straight back to the centre
            grsound(level.gr_snd_oob, next);
            grresetball();
            return;
        }
    }

    // timeout: drop the ball on the floor under its last point instead of leaving it in the air
    if (isdefined(level.gr_ball))
    {
        down = bullettrace(level.gr_ball.origin, level.gr_ball.origin - (0, 0, 512), 0, level.gr_ball);
        if (isdefined(down) && down["fraction"] < 1)
            level.gr_ball.origin = down["position"] + (0, 0, 8);
    }

    // landed: loose again
    level.gr_loose = 1;
    level.gr_loosesince = gettime();
    level.gr_thrown = 0;

    if (isdefined(level.gr_ball))
        grfxontag("impact", level.gr_ball);
}

// a thrown ball inside the enemy goal scores the throw (3). When the score is refused (the per-ball
// freeze or the end of the match) the ball must still become loose, or it would hang in the goal.
grthrowscore(thrower)
{
    team = level.gr_throwteam;
    if (!isdefined(team) && isdefined(thrower))
        team = thrower.team;

    grscore(team, level.gr_throwscore, thrower);
}

grthrownlanded()
{
    if (isdefined(level.gr_carrier))
        return;

    if (isdefined(level.gr_loose) && level.gr_loose)
        return;

    if (!isdefined(level.gr_ball))
        return;

    level.gr_loose = 1;
    level.gr_loosesince = gettime();
    level.gr_thrown = 0;
}

// AW ball_physics_*: a ball in the air can be taken by any player who touches it (pass complete for
// the throwing team, interception for the other). The thrower cannot take his own throw back.
grcatchcheck(pos, thrower)
{
    best = undefined;
    bestdist = GR_CATCHRADIUS * GR_CATCHRADIUS;

    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player) || player == thrower)
            continue;

        if (!grcanpickup(player))
            continue;

        dist = distancesquared(player.origin + (0, 0, 48), pos);
        if (dist > bestdist)
            continue;

        best = player;
        bestdist = dist;
    }

    return best;
}

grdrop(carrier)
{
    if (isdefined(level.gr_ball))
    {
        level.gr_ball unlink();
        level.gr_ball.origin = carrier.origin + (0, 0, 8);
    }

    grsetcarrierarmor(carrier, 0);
    grreleasecarrier(carrier);
    grstopfxontag("trail", level.gr_ball);

    if (isdefined(level.gr_ball))
        grfxontag("idle", level.gr_ball);

    level.gr_carrier = undefined;
    level.gr_loose = 1;
    level.gr_loosesince = gettime();

    iPrintLnBold(&"MWX_GRIDIRON_BALL_DROPPED");
}

// carrier armour (WWII public play gives the carrier extra health; the number is not documented,
// so the default is 0 = off). H1 has no per-player speed, so a carrier speed modifier is not
// possible without a global dvar and stays out.
grsetcarrierarmor(player, on)
{
    if (level.gr_carrierarmor <= 0)
        return;

    if (on)
    {
        if (!isdefined(player.gr_basemaxhealth))
        {
            player.gr_basemaxhealth = player.maxhealth;
            player.maxhealth = player.gr_basemaxhealth + level.gr_carrierarmor;
            // NIGHT3-MODES (23 Dec): the client's builtin table has no `sethealth` - the gametype
            // script then fails to load ("couldn't determine function call type") and the match
            // never starts. A plain field write does the same thing here.
            player.health = player.maxhealth;
        }
    }
    else if (isdefined(player.gr_basemaxhealth))
    {
        player.maxhealth = player.gr_basemaxhealth;
        if (player.health > player.maxhealth)
            player.health = player.maxhealth;
        player.gr_basemaxhealth = undefined;
    }
}

grresetball()
{
    if (maps\mp\_utility::is_true(level.gameending))
        return;

    if (isdefined(level.gr_ball))
        grsound(level.gr_snd_reset, level.gr_ball.origin);

    grspawnball();
    iPrintLnBold(&"MWX_GRIDIRON_BALL_RESET");
}

grresetwatch()
{
    level endon("game_ended");

    for (;;)
    {
        wait 1;

        if (!isdefined(level.gr_ball) || isdefined(level.gr_carrier) || !isdefined(level.gr_loose) || !level.gr_loose)
            continue;

        if (gettime() - level.gr_loosesince >= level.gr_resettime * 1000)
            grresetball();
    }
}

// --- goals / score ---------------------------------------------------------------------------

grgoaltouch(team, pos)
{
    if (!isdefined(level.gr_goals) || !isdefined(level.gr_goals[team]))
        return 0;

    goal = level.gr_goals[team];
    dist2d = (goal["origin"][0] - pos[0]) * (goal["origin"][0] - pos[0]) + (goal["origin"][1] - pos[1]) * (goal["origin"][1] - pos[1]);

    if (dist2d > level.gr_goalradius * level.gr_goalradius)
        return 0;

    if (pos[2] < goal["origin"][2] - 64 || pos[2] > goal["origin"][2] + level.gr_goalheight)
        return 0;

    return 1;
}

grscore(team, points, scorer)
{
    if (maps\mp\_utility::is_true(level.gameending))
        return;

    if (isdefined(level.gr_scoring) && level.gr_scoring)
        return;

    // AW: one score per ball, 10 s of freeze after it (ball_touched_goal scorefrozenuntil)
    if (isdefined(level.gr_freezeuntil) && gettime() < level.gr_freezeuntil)
        return;

    level.gr_scoring = 1;
    level.gr_freezeuntil = gettime() + GR_SCOREFREEZE * 1000;

    if (isdefined(scorer) && isplayer(scorer))
        scorer.score = scorer.score + points;

    maps\mp\gametypes\_gamescore::giveteamscoreforobjective(team, points);

    iPrintLnBold(&"MWX_GRIDIRON_SCORE");
    maps\mp\_utility::playsoundonplayers("mp_enemy_obj_captured", team);

    if (isdefined(level.gr_goals) && isdefined(level.gr_goals[team]))
    {
        grfx("score", level.gr_goals[team]["origin"]);
        grsound(level.gr_snd_score, level.gr_goals[team]["origin"]);
        level thread grballingoal(level.gr_goals[team]["origin"]);
    }
    else
    {
        grspawnball();
    }

    level.gr_scoring = 0;

    // overtime: the first score decides the match (BALL-MODE-PLAN section 1)
    if (maps\mp\_utility::inovertime())
        level thread maps\mp\gametypes\_gamelogic::endgame(team, game["end_reason"]["score_limit_reached"]);
}

// AW ball_score_event: the ball flies into the goal, spins, rises out of sight, then goes home
grballingoal(goalorigin)
{
    level endon("game_ended");

    if (!isdefined(level.gr_ball))
    {
        grspawnball();
        return;
    }

    level.gr_carrier = undefined;
    level.gr_loose = 0;
    level.gr_loosesince = gettime();

    ball = level.gr_ball;
    ball unlink();
    ball moveTo(goalorigin + (0, 0, 40), 0.4, 0, 0.4);
    wait 0.4;
    ball rotatevelocity((1080, 1080, 0), 1.2, 1.2, 0);
    wait 1.2;
    ball movez(4000, 1.0, 0.1, 0);
    wait 1.0;

    grspawnball();
}

onplayerkilled(einflictor, attacker, idamage, smeansofdeath, sweapon, vdir, shitloc, psoffsettime, deathanimduration, killid)
{
    if (isdefined(level.gr_carrier) && level.gr_carrier == self)
        grdrop(self);
}

// --- time limit, halftime, overtime (AW ball.gsc: onhalftime/ontimelimit) ----------------------
//
// first half ends -> "halftime" (the map restarts with switchedsides); the second half's time limit
// decides the winner, a tie goes to a 3 minute overtime whose first score wins (BALL-MODE-PLAN §1).

onhalftime(reason)
{
    ontimelimit();
}

ontimelimit()
{
    level.finalkillcam_winner = "none";

    if (game["status"] == "halftime")
    {
        if (game["teamScores"]["axis"] > game["teamScores"]["allies"])
            level thread maps\mp\gametypes\_gamelogic::endgame("axis", game["end_reason"]["time_limit_reached"]);
        else if (game["teamScores"]["allies"] > game["teamScores"]["axis"])
            level thread maps\mp\gametypes\_gamelogic::endgame("allies", game["end_reason"]["time_limit_reached"]);
        else
            level thread maps\mp\gametypes\_gamelogic::endgame("overtime", game["end_reason"]["time_limit_reached"]);
        return;
    }

    if (maps\mp\_utility::inovertime())
    {
        if (game["teamScores"]["axis"] > game["teamScores"]["allies"])
            level thread maps\mp\gametypes\_gamelogic::endgame("axis", game["end_reason"]["time_limit_reached"]);
        else if (game["teamScores"]["allies"] > game["teamScores"]["axis"])
            level thread maps\mp\gametypes\_gamelogic::endgame("allies", game["end_reason"]["time_limit_reached"]);
        else
            level thread maps\mp\gametypes\_gamelogic::endgame("tie", game["end_reason"]["time_limit_reached"]);
        return;
    }

    level thread maps\mp\gametypes\_gamelogic::endgame("halftime", game["end_reason"]["time_limit_reached"]);
}

// --- HUD -------------------------------------------------------------------------------------

grhud()
{
    level endon("game_ended");

    level.gr_hud_label = grhudtext("TOPCENTER", 0, 64, 1.4);
    level.gr_hud_label.label = &"MWX_GRIDIRON_BALL";

    level.gr_hud_name = grhudtext("TOPCENTER", 0, 88, 1.4);
    level.gr_hud_name.label = "";

    level.gr_hud_hint = grhudtext("TOPCENTER", 0, 112, 1.0);
    level.gr_hud_hint.label = "";

    for (;;)
    {
        wait 0.25;

        if (isdefined(level.gr_carrier) && isalive(level.gr_carrier))
        {
            level.gr_hud_label.alpha = 1;
            level.gr_hud_name.alpha = 1;
            level.gr_hud_name.label = level.gr_carrier.name;
            level.gr_hud_hint.alpha = 1;
            level.gr_hud_hint.label = &"MWX_GRIDIRON_THROW_HINT";
        }
        else if (isdefined(level.gr_ball))
        {
            level.gr_hud_label.alpha = 1;
            level.gr_hud_label.label = &"MWX_GRIDIRON_BALL_LOOSE";
            level.gr_hud_name.alpha = 0;
            level.gr_hud_hint.alpha = 0;
        }
        else
        {
            level.gr_hud_label.alpha = 0;
            level.gr_hud_name.alpha = 0;
            level.gr_hud_hint.alpha = 0;
        }
    }
}

grhudtext(align, x, y, scale)
{
    elem = maps\mp\gametypes\_hud_util::createserverfontstring("default", scale);
    elem maps\mp\gametypes\_hud_util::setpoint(align, undefined, x, y);
    elem.alignx = "center";
    elem.aligny = "middle";
    elem.horzalign = "center_adjustable";
    elem.vertalign = "top_adjustable";
    elem.archived = 1;
    elem.hidewheninmenu = 0;
    elem.glowalpha = 0.4;
    elem.alpha = 1;
    return elem;
}

// --- bots ------------------------------------------------------------------------------------
//
// The bot think lives in data\mwx\scripts\mp\mwx_bots_gridiron.gsc (installed through
// level.bot_funcs["gametype_think"], the way H1's own _bots_gametype_* scripts work): it reads
// level.gr_ball / level.gr_carrier / level.gr_goals from here and throws through mwxgridironbotthrow.

// test hooks (phase B)
mwxgridironball(pos)
{
    if (!isdefined(pos))
        pos = level.mapcenter + (0, 0, 40);
    level.gr_ball.origin = pos;
}

// bots: the bot think aims the throw (bots cannot press a melee button through GSC)
mwxgridironbotthrow(player, aimpoint)
{
    if (!isdefined(player) || !isdefined(level.gr_carrier) || level.gr_carrier != player)
        return 0;

    grthrow(player, aimpoint);
    return 1;
}

mwxgridironpickup(team)
{
    foreach (player in level.players)
    {
        if (!isdefined(player) || !isalive(player))
            continue;
        if (isdefined(team) && player.team != team)
            continue;
        grpickup(player);
        return;
    }
}

mwxgridironscore(team, points)
{
    if (!isdefined(team))
        team = "allies";
    if (!isdefined(points))
        points = level.gr_carryscore;
    grscore(team, points, undefined);
}
