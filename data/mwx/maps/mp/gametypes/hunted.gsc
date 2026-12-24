// MWX: Hunted for H1/HMW.
//
// Port of the vanilla Hunted rules. Two shipped versions exist (sources: reports\PARALLEL-3-rules.md,
// section 3): Ghosts' "Hunted" (IW6 maps\mp\gametypes\sotf.gsc, 65 kills, crate drop timer, one
// magazine) and Black Ops 3's "Hunted" (BO3 mp\gametypes\hun.gsc, pistol + throwing knife, weapon
// crates from the supply drop). Both agree on the core: a pistol with one magazine and throwing
// knives, and weapons that only come from timed drops.
//
// Values used here (each one a dvar):
//   * team deathmatch, 65 kills, 10 minutes (Ghosts sotf.gsc registerScoreLimitDvar 65)
//   * start: pistol with one magazine (no reserve ammo) + throwing knife
//   * a weapon crate every scr_hunted_droptimer seconds (Ghosts matchrules crateDropTimer; IW6
//     script default 30), scr_hunted_crateuses weapons per crate (IW6 default 6), the crate lives
//     scr_hunted_cratelife seconds (IW6 CONST_CRATE_LIFE 60)
//   * a weapon from a crate carries one magazine only (Ghosts/BO3: setweaponammostock 0)
//   * drop points are generated from the map's own AI nodes inside the playable bounds, the first
//     drop is at the map centre (Ghosts sotf.gsc getCenterPoint for the first crate)
//
// The crate model is HMW's care package model (com_plasticcase_*, precached by HMW's own airdrop
// script, so it is in a common zone on every map).

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_class;
#include maps\mp\gametypes\_mwx_modes;

#define HU_SCORELIMIT 65
#define HU_TIMELIMIT 10
#define HU_DROPTIMER 30
#define HU_CRATELIFE 60
#define HU_CRATEUSES 6
#define HU_PICKUPRADIUS 110
#define HU_FIRSTDROP 5
// ERA-CONTRACT E5b: pistol, throwing knife, melee weapon and crate are ROLES of the era
// (mwx_era::role); the crate weapon pool is the era's own guns (mwx_era_guns "primary").
// Era hmw answers today's values, so nothing changes there.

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
        maps\mp\_utility::registertimelimitdvar(level.gametype, HU_TIMELIMIT);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, HU_SCORELIMIT);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 1);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 0);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        maps\mp\_utility::registerroundswitchdvar(level.gametype, 0, 0, 9);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    setdynamicdvar("scr_game_hardpoints", 0);
    setdynamicdvar("scr_" + level.gametype + "_numlives", 0);

    level.hu_droptimer = getdvarfloat("scr_hunted_droptimer", HU_DROPTIMER);
    if (level.hu_droptimer <= 0)
        level.hu_droptimer = HU_DROPTIMER;

    level.hu_cratelife = getdvarfloat("scr_hunted_cratelife", HU_CRATELIFE);
    if (level.hu_cratelife <= 0)
        level.hu_cratelife = HU_CRATELIFE;

    level.hu_crateuses = getdvarint("scr_hunted_crateuses", HU_CRATEUSES);
    if (level.hu_crateuses <= 0)
        level.hu_crateuses = HU_CRATEUSES;

    level.hu_firstdrop = getdvarfloat("scr_hunted_firstdrop", HU_FIRSTDROP);
    if (level.hu_firstdrop <= 0)
        level.hu_firstdrop = HU_FIRSTDROP;

    level.hu_pickupradius = getdvarfloat("scr_hunted_pickupradius", HU_PICKUPRADIUS);
    if (level.hu_pickupradius <= 0)
        level.hu_pickupradius = HU_PICKUPRADIUS;

    level.hu_cratemodel = getdvar("scr_hunted_cratemodel");
    if (!isdefined(level.hu_cratemodel) || level.hu_cratemodel == "")
        level.hu_cratemodel = scripts\mp\mwx_era::role("hunted_crate");

    // ERA-CONTRACT E5b: no crate in this era = the mode is hidden in it (the menu/vote/rotation
    // skip it); started anyway, the drop is skipped and one line says why
    if (!isdefined(level.hu_cratemodel) || level.hu_cratemodel == "none")
    {
        print("[hunted] era " + scripts\mp\mwx_era::name() + ": no crate (role hunted_crate), the mode is hidden in this era");
        level.hu_cratemodel = "none";
    }

    level.teambased = 1;
    level.classicgamemode = 1;
    level.doprematch = 1;
    level.blockweapondrops = 1;
    level.bypassclasschoicefunc = ::huclass;
    level.onstartgametype = ::onstartgametype;
    level.onspawnplayer = ::onspawnplayer;
    level.getspawnpoint = ::getspawnpoint;
    level.onnormaldeath = ::onnormaldeath;

    if (level.matchrules_damagemultiplier || level.matchrules_vampirism)
        level.modifyplayerdamage = maps\mp\gametypes\_damage::gamemodemodifyplayerdamage;

    game["dialog"]["gametype"] = "team_deathmtch";
    game["strings"]["overtime_hint"] = &"MP_FIRST_BLOOD";
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata(1);

    setdynamicdvar("scr_hunted_roundswitch", 0);
    maps\mp\_utility::registerroundswitchdvar("hunted", 0, 0, 9);
    setdynamicdvar("scr_hunted_roundlimit", 1);
    maps\mp\_utility::registerroundlimitdvar("hunted", 1);
    setdynamicdvar("scr_hunted_winlimit", 1);
    maps\mp\_utility::registerwinlimitdvar("hunted", 1);
    setdynamicdvar("scr_hunted_halftime", 0);
    maps\mp\_utility::registerhalftimedvar("hunted", 0);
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

    maps\mp\_utility::setobjectivetext("allies", &"OBJECTIVES_HUNTED");
    maps\mp\_utility::setobjectivetext("axis", &"OBJECTIVES_HUNTED");

    if (level.splitscreen)
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_HUNTED");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_HUNTED");
    }
    else
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_HUNTED_SCORE");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_HUNTED_SCORE");
    }

    maps\mp\_utility::setobjectivehinttext("allies", &"OBJECTIVES_HUNTED_HINT");
    maps\mp\_utility::setobjectivehinttext("axis", &"OBJECTIVES_HUNTED_HINT");

    initspawns();
    allowed[0] = level.gametype;
    maps\mp\gametypes\_gameobjects::main(allowed);

    precachemodel(level.hu_cratemodel);

    level.hu_crates = [];

    husetloadout();
    husetweapons();
    huntedinitspots();

    level thread hudropper();
    level thread huhud();
    level thread hubotwatch();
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

// --- start loadout ---------------------------------------------------------------------------

husetloadout()
{
    level.hu_loadout = maps\mp\gametypes\_class::getemptyloadout();
    level.hu_loadout["loadoutPrimary"] = huera("hunted_pistol");
    level.hu_loadout["loadoutSecondary"] = "none";
    level.hu_loadout["loadoutEquipment"] = "specialty_null";
    level.hu_loadout["loadoutOffhand"] = "none";
    // the melee slot needs a melee weapon (an iw9 throwing knife there has no melee anims); the
    // throwing knife is given as an extra weapon on spawn instead
    level.hu_loadout["loadoutMelee"] = huera("hunted_melee");
}

// ERA-CONTRACT E5b: the era's answer for a role, "none" (item left out) when it has none
huera(role)
{
    value = scripts\mp\mwx_era::role(role);

    if (!isdefined(value))
    {
        print("[hunted] era " + scripts\mp\mwx_era::name() + ": no " + role + ", the item is left out");
        return "none";
    }

    return value;
}

huclass()
{
    self.pers["class"] = "gamemode";
    self.pers["lastClass"] = "";
    self.pers["gamemodeLoadout"] = level.hu_loadout;
    self.class = self.pers["class"];
    self.lastclass = self.pers["lastClass"];
}

// the crate weapon pool: the era's own guns (mwx_era_guns "primary"); era hmw has no list, so the
// mode keeps the h2_* pool it always had (the same weapons the CAC and HMW's gun game ship)
husetweapons()
{
    level.hu_weapons = [];

    list = scripts\mp\mwx_era_gunsets::mwx_era_guns("primary");
    if (isdefined(list))
    {
        foreach (weapon in list)
            huweapon(weapon);
        return;
    }

    huweapon("h2_masada_mp");
    huweapon("h2_ak74u_mp");
    huweapon("h2_m16_mp");
    huweapon("h2_scar_mp");
    huweapon("h2_mp5k_mp");
    huweapon("h2_p90_mp");
    huweapon("h2_m240_mp");
    huweapon("h2_wa2000_mp");
    huweapon("h2_spas12_mp");
    huweapon("h2_fal_mp");
    huweapon("h2_kriss_mp");
    huweapon("h2_mg4_mp");
    huweapon("h2_fn2000_mp");
    huweapon("h2_cheytac_mp");
    huweapon("h2_m40a3_mp");
    huweapon("h2_model1887_mp");
    huweapon("h2_barrett_mp");
    huweapon("h2_uzi_mp");
}

huweapon(weapon)
{
    level.hu_weapons[level.hu_weapons.size] = weapon;
}

// DAY5-MODES (23 Dec 2026): the crate path had no line of its own, so a dead crate thread left
// nothing behind; logprint also lands in hmw-mod\logs\games_mp.log
mwxhuntedlog(line)
{
    print("[mwx-hunted] " + line);
    logprint("[mwx-hunted] " + line);
}

onspawnplayer()
{
    self.pers["gamemodeLoadout"] = level.hu_loadout;
    self thread huspawnfinished();
}

huspawnfinished()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    self waittill("spawned_player");

    // pistol with one magazine: keep the loaded clip, no reserve ammo (Ghosts/BO3)
    weapon = self getcurrentweapon();
    if (isdefined(weapon) && weapon != "none")
        self setweaponammostock(weapon, 0);

    self.hu_primary = weapon;
    self.hu_hasprimary = 0;

    // BO3 Hunted's kit: pistol, the combat knife (melee slot) and a throwing knife (era role)
    level.hu_knife = huera("hunted_knife");
    if (level.hu_knife != "none" && !self hasweapon(level.hu_knife))
    {
        while (!self loadweapons(level.hu_knife))
            waitframe();
        self giveweapon(level.hu_knife);
    }

    // bots only throw offhands (the knife) when encouraged (same as All or Nothing)
    if (isbot(self))
        self botsetflag("encourage_grenade_use", 1);
}

// --- drop spots ------------------------------------------------------------------------------
//
// Generated, never hand-placed: AI nodes inside the playable bounds and on the floor, with the
// team spawn points as the fallback when a map has no nodes (HMW's MW3/AW ports always do).

huntedinitspots()
{
    level.hu_spots = [];

    nodes = getallnodes();

    if (isdefined(nodes))
    {
        bound = (level.spawnmaxs - level.mapcenter) * 0.8;

        foreach (node in nodes)
        {
            if (!isdefined(node.origin))
                continue;
            if (!huinsidebounds(node.origin, bound))
                continue;
            if (!huonground(node.origin))
                continue;

            level.hu_spots[level.hu_spots.size] = node.origin;
        }
    }

    if (level.hu_spots.size == 0)
    {
        // no AI nodes (AW maps ship none): the map's own spawn points, its CTF bases, else the centre
        foreach (spawnpoint in level.mwxmodes_spawns)
            level.hu_spots[level.hu_spots.size] = spawnpoint.origin;

        foreach (team in ["allies", "axis"])
        {
            foreach (zone in level.mwxmodes_ctf[team])
                level.hu_spots[level.hu_spots.size] = zone.origin;
        }
    }

    if (level.hu_spots.size == 0)
        level.hu_spots[0] = level.mapcenter;
}

huinsidebounds(origin, bound)
{
    if (origin[0] > level.mapcenter[0] + bound[0] || origin[0] < level.mapcenter[0] - bound[0])
        return 0;
    if (origin[1] > level.mapcenter[1] + bound[1] || origin[1] < level.mapcenter[1] - bound[1])
        return 0;
    return 1;
}

// a node is usable if there is floor within 48 units below it (no rooftops with no way down)
huonground(origin)
{
    trace = bullettrace(origin + (0, 0, 16), origin - (0, 0, 64), 0, undefined);

    if (!isdefined(trace) || trace["fraction"] >= 1)
        return 0;

    if (origin[2] - trace["position"][2] > 48)
        return 0;

    return 1;
}

// --- crates ----------------------------------------------------------------------------------

hudropper()
{
    level endon("game_ended");
    maps\mp\_utility::gameflagwait("prematch_done");

    level.hu_nextdrop = gettime() + level.hu_firstdrop * 1000;

    wait level.hu_firstdrop;

    // first drop at the map centre (Ghosts sotf.gsc), then random generated spots
    level thread hudropcrate(level.mapcenter + (0, 0, 16));

    for (;;)
    {
        level.hu_nextdrop = gettime() + level.hu_droptimer * 1000;
        wait level.hu_droptimer;

        pos = level.hu_spots[randomint(level.hu_spots.size)];
        level thread hudropcrate(pos);
    }
}

hudropcrate(pos)
{
    level endon("game_ended");

    // DAY5-MODES (23 Dec 2026): the crate test failed with 0 crates on mp_dome and nothing was
    // logged, so every step that can end this thread now leaves a line: the list is made when it is
    // missing, the crate is registered before the model is set (a bad model name would otherwise
    // leave nothing to see), and the position falls back to the map bounds centre.
    if (!isdefined(level.hu_crates))
        level.hu_crates = [];

    if (!isdefined(pos))
        pos = level.mwxmodes_mapcentre + (0, 0, 16);

    // land the crate on the floor under the drop point
    trace = bullettrace(pos + (0, 0, 64), pos - (0, 0, 512), 0, undefined);
    if (isdefined(trace) && trace["fraction"] < 1)
        pos = trace["position"];

    crate = spawn("script_model", pos);
    level.hu_crates[level.hu_crates.size] = crate;
    mwxhuntedlog("crate " + level.hu_crates.size + " at " + pos + " model " + level.hu_cratemodel);

    crate setmodel(level.hu_cratemodel);
    crate.angles = (0, 0, randomint(360));

    iPrintLnBold(&"MWX_HUNTED_DROP");
    maps\mp\_utility::playsoundonplayers("mp_war_objective_taken", "allies");
    maps\mp\_utility::playsoundonplayers("mp_war_objective_taken", "axis");

    level notify("hunted_crate", crate);

    start = gettime();
    uses = level.hu_crateuses;

    while (uses > 0 && gettime() - start < level.hu_cratelife * 1000)
    {
        wait 0.5;

        if (maps\mp\_utility::is_true(level.gameending))
            break;

        foreach (player in level.players)
        {
            if (!isdefined(player) || !isalive(player))
                continue;
            if (distancesquared(player.origin, crate.origin) > level.hu_pickupradius * level.hu_pickupradius)
                continue;
            if (isdefined(player.hu_usetime) && gettime() - player.hu_usetime < 1500)
                continue;

            player.hu_usetime = gettime();
            hugivecrateweapon(player);
            uses--;

            if (uses <= 0)
                break;
        }
    }

    if (isdefined(crate))
        crate delete();

    huremovecrate(crate);
}

huremovecrate(crate)
{
    if (!isdefined(level.hu_crates))
        return;

    for (i = 0; i < level.hu_crates.size; i++)
    {
        if (level.hu_crates[i] != crate)
            continue;
        level.hu_crates[i] = undefined;
        return;
    }
}

hugivecrateweapon(player, weapon)
{
    if (!isdefined(weapon))
        weapon = level.hu_weapons[randomint(level.hu_weapons.size)];

    while (!player loadweapons(weapon))
        waitframe();

    if (isdefined(player.hu_primary) && player.hu_primary != "none" && player hasweapon(player.hu_primary))
        player takeweapon(player.hu_primary);

    player giveweapon(weapon);
    player setweaponammostock(weapon, 0);
    player switchtoweapon(weapon);

    player.hu_primary = weapon;
    player.hu_hasprimary = 1;

    player playlocalsound("mp_war_objective_taken");
}

// --- scoring ---------------------------------------------------------------------------------
// team deathmatch scoring exactly like H1's war.gsc (the engine's score limit then ends the match)

onnormaldeath(victim, attacker, inflictor)
{
    if (!isdefined(attacker) || !isplayer(attacker) || attacker == victim)
        return;
    if (!isdefined(attacker.team) || !isdefined(victim.team) || attacker.team == victim.team)
        return;

    maps\mp\gametypes\_gamescore::giveteamscoreforobjective(attacker.team, 1);
}

// --- HUD -------------------------------------------------------------------------------------

huhud()
{
    level endon("game_ended");

    level.hu_hud_drop = huhudtext("TOPCENTER", 0, 64, 1.2);
    level.hu_hud_drop.label = &"MWX_HUNTED_NEXT_DROP";

    level.hu_hud_timer = huhudtext("TOPCENTER", 0, 88, 1.6);
    level.hu_hud_timer.label = "";

    for (;;)
    {
        wait 0.25;

        if (!isdefined(level.hu_nextdrop))
        {
            level.hu_hud_timer.label = "";
            continue;
        }

        remaining = int((level.hu_nextdrop - gettime()) / 1000);
        if (remaining < 0)
            remaining = 0;

        level.hu_hud_timer.label = remaining + "s";
    }
}

huhudtext(align, x, y, scale)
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
// Bots that still only carry the pistol go for the nearest crate, everybody else fights normally
// (the engine's TDM behaviour), so drops are contested like in Ghosts/BO3.

hubotwatch()
{
    level endon("game_ended");
    maps\mp\_utility::gameflagwait("prematch_done");

    for (;;)
    {
        wait 0.5;

        if (maps\mp\_utility::is_true(level.gameending))
            continue;

        crate = hubestcrate();

        foreach (player in level.players)
        {
            if (!isdefined(player) || !isplayer(player) || !isbot(player))
                continue;
            if (!isdefined(player.team) || !isalive(player))
                continue;

            if (isdefined(crate) && !player.hu_hasprimary)
                player botsetscriptgoal(crate.origin, 0, "critical");
            else
                player botclearscriptgoal();
        }
    }
}

hubestcrate()
{
    if (!isdefined(level.hu_crates))
        return undefined;

    foreach (crate in level.hu_crates)
    {
        if (!isdefined(crate))
            continue;
        return crate;
    }

    return undefined;
}

// test hooks (phase B)
mwxhunteddrop()
{
    level thread hudropcrate(level.mapcenter + (0, 0, 16));
}

mwxhuntedgive(weapon)
{
    if (!isdefined(weapon))
        weapon = level.hu_weapons[randomint(level.hu_weapons.size)];
    hugivecrateweapon(self, weapon);
}
