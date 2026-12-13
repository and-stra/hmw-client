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

#define GR_TIMELIMIT 10
#define GR_SCORELIMIT 50
#define GR_CARRYSCORE 7
#define GR_THROWSCORE 3
#define GR_RESETTIME 15
#define GR_PICKUPRADIUS 90
#define GR_GOALRADIUS 220
#define GR_GOALHEIGHT 180
#define GR_GRAVITY 800
#define GR_THROWSPEED 900
#define GR_THROWUP 220
#define GR_PASSANGLE 0.94
#define GR_PASSDIST 1400
#define GR_BALLMODEL "h1_flag_mp_domination_default"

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
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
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
    level.gr_ballmodel = getdvar("scr_gridiron_ballmodel");

    level.gr_carrierarmor = getdvarfloat("scr_gridiron_carrierarmor", 0);
    if (level.gr_carrierarmor < 0)
        level.gr_carrierarmor = 0;

    if (!isdefined(level.gr_ballmodel) || level.gr_ballmodel == "")
        level.gr_ballmodel = GR_BALLMODEL;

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
    setdynamicdvar("scr_gridiron_halftime", 0);
    maps\mp\_utility::registerhalftimedvar("gridiron", 0);
    setdynamicdvar("scr_game_hardpoints", 0);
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

    precachemodel(level.gr_ballmodel);
    grsetgoals();

    level thread grballwatch();
    level thread grresetwatch();
    level thread grhud();
    level thread grbotwatch();
}

initspawns()
{
    level.spawnmins = (0, 0, 0);
    level.spawnmaxs = (0, 0, 0);
    maps\mp\gametypes\_spawnlogic::addstartspawnpoints("mp_tdm_spawn_allies_start");
    maps\mp\gametypes\_spawnlogic::addstartspawnpoints("mp_tdm_spawn_axis_start");
    maps\mp\gametypes\_spawnlogic::addspawnpoints("allies", "mp_tdm_spawn");
    maps\mp\gametypes\_spawnlogic::addspawnpoints("axis", "mp_tdm_spawn");
    level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter(level.spawnmins, level.spawnmaxs);
    setmapcenter(level.mapcenter);
}

getspawnpoint()
{
    if (game["switchedsides"])
        team = maps\mp\_utility::getotherteam(self.pers["team"]);
    else
        team = self.pers["team"];

    if (level.ingraceperiod)
    {
        spawnpoints = maps\mp\gametypes\_spawnlogic::getspawnpointarray("mp_tdm_spawn_" + team + "_start");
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
// Generated from the map's own team start spawns (no hand-placed coordinates): a team attacks the
// goal that sits at the other team's spawn side. The volume is a ground-level cylinder, so it is
// reachable on foot (no Uplink hoop height).

grsetgoals()
{
    alliesstart = grspawncenter("mp_tdm_spawn_allies_start");
    axisstart = grspawncenter("mp_tdm_spawn_axis_start");

    if (!isdefined(alliesstart) || !isdefined(axisstart))
    {
        alliesstart = level.mapcenter + (0, -400, 0);
        axisstart = level.mapcenter + (0, 400, 0);
    }

    level.gr_goals = spawnStruct();
    level.gr_goals["allies"] = grmakegoal(axisstart);
    level.gr_goals["axis"] = grmakegoal(alliesstart);

    // visible markers (the same common model as the ball, the flag is the only round-ish common prop)
    level.gr_goalmodels = [];
    level.gr_goalmodels[level.gr_goalmodels.size] = grspawnmodel(level.gr_goals["allies"]["origin"]);
    level.gr_goalmodels[level.gr_goalmodels.size] = grspawnmodel(level.gr_goals["axis"]["origin"]);
}

grspawncenter(targetname)
{
    spawnpoints = getentarray(targetname, "targetname");

    if (!isdefined(spawnpoints) || spawnpoints.size == 0)
        return undefined;

    total = (0, 0, 0);
    foreach (spawnpoint in spawnpoints)
        total = total + spawnpoint.origin;

    center = total / spawnpoints.size;
    return grfindground(center);
}

// ground trace: the goal must sit on the floor, not float
grfindground(pos)
{
    trace = bullettrace(pos + (0, 0, 128), pos - (0, 0, 512), 0, undefined);

    if (!isdefined(trace))
        return pos;

    return trace["position"];
}

grmakegoal(origin)
{
    goal = spawnStruct();
    goal["origin"] = origin + (0, 0, 8);
    return goal;
}

grspawnmodel(pos)
{
    model = spawn("script_model", pos);
    model setmodel(level.gr_ballmodel);
    model.angles = (0, 0, 0);
    return model;
}

// --- ball ------------------------------------------------------------------------------------

grspawnball()
{
    if (isdefined(level.gr_ball))
    {
        level.gr_ball delete();
        level.gr_ball = undefined;
    }

    level.gr_ball = grspawnmodel(level.mapcenter + (0, 0, 40));
    level.gr_carrier = undefined;
    level.gr_loose = 1;
    level.gr_loosesince = gettime();
    level.gr_thrown = 0;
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
        best = undefined;
        bestdist = undefined;

        foreach (player in level.players)
        {
            if (!isdefined(player.team) || !isalive(player))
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
        level.gr_carrier = undefined;
        return;
    }

    if (grgoaltouch(carrier.team, carrier.origin))
        grscore(carrier.team, level.gr_carryscore, carrier);
}

grpickup(player)
{
    level.gr_carrier = player;
    level.gr_loose = 0;
    level.gr_thrown = 0;

    level.gr_ball unlink();
    level.gr_ball linkto(player, "tag_inhand", (0, 0, 0), (0, 0, 0));

    // carrier cannot shoot: no weapons at all, melee only (WWII Gridiron)
    player takeallweapons();
    grsetcarrierarmor(player, 1);
    player notify("gr_pickup");

    iPrintLnBold(&"MWX_GRIDIRON_HAS_BALL");
    maps\mp\_utility::playsoundonplayers("mp_war_objective_taken", player.team);
    level.gr_carriername = player.name;

    player thread grcarrierwatch();
}

grcarrierwatch()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    for (;;)
    {
        self waittill("melee_fired");

        if (!isdefined(level.gr_carrier) || level.gr_carrier != self)
            return;

        grthrow(self);
        return;
    }
}

// melee = throw. Aiming at a teammate within GR_PASSANGLE turns it into a pass to him.
grthrow(player)
{
    origin = player.origin + anglesToForward(player.angles) * 24 + (0, 0, 48);
    forward = anglesToForward(player.angles);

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
    }
    else
    {
        velocity = forward * level.gr_throwspeed + (0, 0, level.gr_throwup);
    }

    level thread grlaunch(origin, velocity);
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
// client-side only - physicslaunchclient - so the arc is integrated here and traced for collisions)
grlaunch(origin, velocity)
{
    level endon("game_ended");

    level.gr_ball setorigin(origin);

    pos = origin;
    vel = velocity;
    starttime = gettime();

    for (;;)
    {
        wait 0.05;

        if (gettime() - starttime > 8000)
            break;

        next = pos + vel * 0.05;
        vel = (vel[0], vel[1], vel[2] - GR_GRAVITY * 0.05);

        trace = bullettrace(pos, next, 0, level.gr_ball);

        if (isdefined(trace) && trace["fraction"] < 1)
        {
            next = trace["position"];
            level.gr_ball setorigin(next);

            if (grgoaltouch(level.gr_throwteam, next))
                return;

            break;
        }

        level.gr_ball setorigin(next);
        pos = next;

        if (grgoaltouch(level.gr_throwteam, next))
            return;

        if (next[2] < level.mapcenter[2] - 2000)
        {
            // left the map: straight back to the centre
            grresetball();
            return;
        }
    }

    // landed: loose again
    level.gr_loose = 1;
    level.gr_loosesince = gettime();
    level.gr_thrown = 0;
}

grdrop(carrier)
{
    if (isdefined(level.gr_ball))
    {
        level.gr_ball unlink();
        level.gr_ball setorigin(carrier.origin + (0, 0, 8));
    }

    grsetcarrierarmor(carrier, 0);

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
            player sethealth(player.maxhealth);
        }
    }
    else if (isdefined(player.gr_basemaxhealth))
    {
        player.maxhealth = player.gr_basemaxhealth;
        if (player.health > player.maxhealth)
            player sethealth(player.maxhealth);
        player.gr_basemaxhealth = undefined;
    }
}

grresetball()
{
    if (maps\mp\_utility::is_true(level.gameending))
        return;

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

    level.gr_scoring = 1;

    if (isdefined(scorer) && isplayer(scorer))
        scorer.score = scorer.score + points;

    maps\mp\gametypes\_gamescore::giveteamscoreforobjective(team, points);

    iPrintLnBold(&"MWX_GRIDIRON_SCORE");
    maps\mp\_utility::playsoundonplayers("mp_enemy_obj_captured", team);

    grspawnball();
    level.gr_scoring = 0;
}

onplayerkilled(einflictor, attacker, idamage, smeansofdeath, sweapon, vdir, shitloc, psoffsettime, deathanimduration, killid)
{
    if (isdefined(level.gr_carrier) && level.gr_carrier == self)
        grdrop(self);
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
    elem setpoint(align, undefined, x, y);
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
// H1 bots take script goals through the engine's botsetscriptgoal (used by H1's own
// _bots_gametype_* scripts): loose ball -> go get it, carrier -> walk into the enemy goal,
// enemy carrier -> chase him, teammate carrier -> push to the goal and offer a pass lane.

grbotwatch()
{
    level endon("game_ended");
    maps\mp\_utility::gameflagwait("prematch_done");

    for (;;)
    {
        wait 0.5;

        if (maps\mp\_utility::is_true(level.gameending))
            continue;

        foreach (player in level.players)
        {
            if (!isdefined(player) || !isplayer(player) || !isbot(player))
                continue;
            if (!isdefined(player.team) || !isalive(player))
                continue;

            goal = grbotgoal(player);

            if (!isdefined(goal))
            {
                player botclearscriptgoal();
                continue;
            }

            player botsetscriptgoal(goal, 0, "critical");
        }
    }
}

grbotgoal(player)
{
    if (!isdefined(level.gr_goals) || !isdefined(level.gr_goals[player.team]))
        return undefined;

    enemygoal = level.gr_goals[player.team]["origin"];

    if (isdefined(level.gr_carrier) && level.gr_carrier == player)
        return enemygoal;

    if (isdefined(level.gr_carrier) && isalive(level.gr_carrier))
    {
        if (level.gr_carrier.team == player.team)
        {
            // support the carrier: move up towards the goal, keeping a pass lane
            return level.gr_goals[player.team]["origin"];
        }

        // intercept the enemy carrier
        return level.gr_carrier.origin;
    }

    if (isdefined(level.gr_ball))
        return level.gr_ball.origin;

    return enemygoal;
}

// test hooks (phase B)
mwxgridironball(pos)
{
    if (!isdefined(pos))
        pos = level.mapcenter + (0, 0, 40);
    level.gr_ball setorigin(pos);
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
