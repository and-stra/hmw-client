// MWX: Sticks and Stones, a built-in gametype (native port; the old mods/sticksandstones PoC is
// archived under _migration\archive\mwx-debug\backups\sticksandstones-mod).
// Rules from Black Ops 2 maps/mp/gametypes/sas.gsc (COD-GSC-Source/BO2-GSC), FFA structure from H1 dm.gsc:
// - crossbow (Advanced Warfare's iw5_exocrossbow, owned by hmw_aw_weapons.ff / the AW port) as the primary
// - a melee weapon instead of BO's ballistic knife (HMW has none)
// - the throwing knife replaces the tomahawk: a throwing knife kill bankrupts the victim (score 0)
// - a suicide bankrupts the player too
// - one point per kill, no score limit, 10 minutes, highest score wins
// If the AW zone is missing, sas falls back to a sniper and logs a warning; the AW weapons are then
// also hidden in Create-a-Class (C4).

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_class;

// ERA-CONTRACT E5b: the crossbow, the melee weapon, the throwing knife and the pistol are ROLES
// of the era (mwx_era::role). Era hmw answers today's values (iw5_exocrossbow_mp, h2_hatchet,
// iw9_throwknife_mp, h2_m21_mp, h2_usp). An era with sas_crossbow "none" (MW2: the user's rule,
// throwing knife + pistol with little ammo) plays the mode without a crossbow; an era without the
// throwing knife or the melee weapon hides the mode (MWR has neither, ERA-SPLIT E5b).
#define SAS_TIMELIMIT 10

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
        maps\mp\_utility::registertimelimitdvar(level.gametype, SAS_TIMELIMIT);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 1);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 0);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    setdynamicdvar("scr_game_hardpoints", 0); // no killstreaks

    seteraroles();

    if (getdvar("sas_weapon") == "")
        setdvar("sas_weapon", level.sas_crossbow);

    // AW's crossbow (maps\mp\_exocrossbow in AW): the bolt sticks, blinks and explodes after 1.5 s. The explosion
    // and its damage come from the weapon (timedDetonation, explosionRadius); the blinking light, the warning
    // sound and the explosion effect were AW script, ported below. Both effects are in hmw_aw_weapons.ff (AW loaded the same two).
    // An era without a crossbow (role "none") needs neither effect.
    if (level.sas_crossbow != "none")
    {
        level.sas_bolt_blink_fx = loadfx("vfx/lights/light_beacon_crossbow");
        level.sas_bolt_explode_fx = loadfx("vfx/explosion/frag_grenade_default");
    }

    setspecialloadouts();

    level.teambased = 0;
    level.classicgamemode = 1;
    level.doprematch = 1;
    level.killstreakrewards = 0;
    level.onstartgametype = ::onstartgametype;
    level.onspawnplayer = ::onspawnplayer;
    level.getspawnpoint = ::getspawnpoint;
    level.onplayerkilled = ::onplayerkilled;
    level.onplayerscore = ::onplayerscore;
    level.bypassclasschoicefunc = ::sasclass;
    level.assists_disabled = 1;

    setteammode("ffa");
    game["dialog"]["gametype"] = "freeforall";
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata(1);

    setdynamicdvar("scr_sas_winlimit", 1);
    maps\mp\_utility::registerwinlimitdvar("sas", 1);
    setdynamicdvar("scr_sas_roundlimit", 1);
    maps\mp\_utility::registerroundlimitdvar("sas", 1);
    setdynamicdvar("scr_sas_halftime", 0);
    maps\mp\_utility::registerhalftimedvar("sas", 0);
    maps\mp\_utility::registernumlivesdvar("sas", 0);
    setdynamicdvar("scr_game_hardpoints", 0);

    // no score limit: highest score at the time limit wins
    maps\mp\_utility::setoverridewatchdvar("scorelimit", 0);
}

onstartgametype()
{
    setclientnamemode("auto_change");

    maps\mp\_utility::setobjectivetext("allies", &"OBJECTIVES_SAS");
    maps\mp\_utility::setobjectivetext("axis", &"OBJECTIVES_SAS");
    maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_SAS_SCORE");
    maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_SAS_SCORE");
    maps\mp\_utility::setobjectivehinttext("allies", &"OBJECTIVES_SAS_HINT");
    maps\mp\_utility::setobjectivehinttext("axis", &"OBJECTIVES_SAS_HINT");

    level.spawnmins = (0, 0, 0);
    level.spawnmaxs = (0, 0, 0);
    maps\mp\gametypes\_spawnlogic::addspawnpoints("allies", "mp_dm_spawn");
    maps\mp\gametypes\_spawnlogic::addspawnpoints("axis", "mp_dm_spawn");
    level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter(level.spawnmins, level.spawnmaxs);
    setmapcenter(level.mapcenter);

    allowed[0] = level.gametype;
    maps\mp\gametypes\_gameobjects::main(allowed);

    level.quickmessagetoall = 1;
    level.blockweapondrops = 1;
}

getspawnpoint()
{
    if (level.ingraceperiod)
        spawnpoint = maps\mp\gametypes\_spawnlogic::getstartspawnffa(self.pers["team"]);
    else
    {
        spawnpoints = maps\mp\gametypes\_spawnlogic::getteamspawnpoints(self.pers["team"]);
        spawnpoint = maps\mp\gametypes\_spawnscoring::getspawnpoint_freeforall(spawnpoints);
    }

    maps\mp\gametypes\_spawnlogic::recon_set_spawnpoint(spawnpoint);
    return spawnpoint;
}

sasclass()
{
    self.pers["class"] = "gamemode";
    self.pers["lastClass"] = "";
    self.pers["gamemodeLoadout"] = level.sas_loadout;
    self.class = self.pers["class"];
    self.lastclass = self.pers["lastClass"];
}

onspawnplayer()
{
    self.pers["gamemodeLoadout"] = level.sas_loadout;
    self thread sasspawnfinished();
}

// BO2 sas.gsc onspawnplayerunified: crossbow (3 + 3), ballistic knife, tomahawk (1), knife
sasspawnfinished()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    self waittill("spawned_player");

    crossbow = getdvar("sas_weapon");
    melee = maps\mp\gametypes\_class::buildweaponname(level.sas_melee, "none", "none", "none", []);

    self takeallweapons();

    // no crossbow in this era: the pistol is the primary (MW2: throwing knife + pistol with little
    // ammo + melee weapon, the user's decision in ERA-SPLIT E5b)
    if (crossbow == "none" || crossbow == "")
    {
        crossbow = maps\mp\gametypes\_class::buildweaponname(level.sas_pistol, "none", "none", "none", []);
        self giveweapon(crossbow);
        self setweaponammoclip(crossbow, weaponclipsize(crossbow));
        self setweaponammostock(crossbow, 0);
    }
    else
    {
        self giveweapon(crossbow);
    }

    // the crossbow comes from hmw_aw_weapons.ff (AW port, C1); without it, play with a sniper
    // instead of being unarmed
    if (!self hasweapon(crossbow))
    {
        if (!isdefined(level.sas_warned))
        {
            level.sas_warned = 1;
            print("[sas] weapon " + crossbow + " not available, using " + level.sas_fallback);
        }
        crossbow = level.sas_fallback;
        self giveweapon(crossbow);
    }
    self giveweapon(melee);

    if (level.sas_throwing != "none")
    {
        self giveweapon(level.sas_throwing);
        self setlethalweapon(level.sas_throwing);
        self setweaponammoclip(level.sas_throwing, 1);
    }

    if (level.sas_crossbow != "none")
    {
        self setweaponammoclip(crossbow, weaponclipsize(crossbow));
        self setweaponammostock(crossbow, 6);
    }

    self setspawnweapon(crossbow);
    self switchtoweapon(crossbow);

    if (isbot(self))
        self botsetflag("encourage_grenade_use", 1);

    if (level.sas_crossbow != "none")
        self thread sasmonitorbolts();
}

sasmonitorbolts()
{
    self notify("sas_monitor_bolts");
    self endon("sas_monitor_bolts");
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    for (;;)
    {
        self waittill("missile_fire", bolt, weapon);
        if (isdefined(bolt) && isdefined(weapon) && issubstr(weapon, "exocrossbow"))
            bolt thread sasboltthink(self);
    }
}

sasboltthink(owner)
{
    self endon("death");
    self waittill("missile_stuck", stuckto);

    // blinking light + warning sound while the fuse runs (AW _exocrossbow::sticky_fx)
    fx_origin = spawn("script_model", self.origin);
    fx_origin setmodel("tag_origin");
    fx_origin.angles = self.angles;
    fx_origin linkto(self);
    self thread sasboltexplodefx(fx_origin);

    wait 0.1;
    if (isdefined(level.sas_bolt_blink_fx))
        playfxontag(level.sas_bolt_blink_fx, fx_origin, "tag_origin");
    self playsound("exocrossbow_warning");
}

// the bolt entity is removed when the weapon explodes it: play the explosion effect where it was
sasboltexplodefx(fx_origin)
{
    position = self.origin;
    while (isdefined(self))
    {
        position = self.origin;
        wait 0.05;
    }

    if (isdefined(fx_origin))
        fx_origin delete();

    if (isdefined(level.sas_bolt_explode_fx))
        playfx(level.sas_bolt_explode_fx, position);
}

onplayerkilled(einflictor, attacker, idamage, smeansofdeath, sweapon, vdir, shitloc, psoffsettime, deathanimduration, lifeid)
{
    // suicide or world death: bankrupt yourself (BO2 sas.gsc)
    if (!isdefined(attacker) || !isplayer(attacker) || attacker == self)
    {
        self thread bankrupt();
        return;
    }

    if (isdefined(sweapon) && sweapon == level.sas_throwing)
    {
        self thread bankrupt();
        attacker thread maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SAS_BANKRUPT_ENEMY");
        attacker playlocalsound("mp_war_objective_taken");
    }
}

bankrupt()
{
    if (self.pers["score"] > 0)
        maps\mp\gametypes\_gamescore::_setplayerscore(self, 0);

    self thread maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SAS_BANKRUPTED");
    self playlocalsound("mp_enemy_obj_captured");
}

// FFA scoring as in dm.gsc: one point per kill
onplayerscore(event, player, victim)
{
    value = maps\mp\gametypes\_rank::getscoreinfovalue(event);
    player maps\mp\_utility::setextrascore0(player.extrascore0 + value);
    player maps\mp\gametypes\_gamescore::updatescorestatsffa(player, value);

    if (event == "kill")
        return 1;

    return 0;
}

// the real weapons are given in sasspawnfinished; this only skips the class menu
setspecialloadouts()
{
    level.sas_loadout = maps\mp\gametypes\_class::getemptyloadout();
    level.sas_loadout["loadoutPrimary"] = level.sas_pistol;
    level.sas_loadout["loadoutSecondary"] = "none";
    level.sas_loadout["loadoutEquipment"] = "specialty_null";
    level.sas_loadout["loadoutOffhand"] = "none";
    level.sas_loadout["loadoutMelee"] = "none";
}

// ERA-CONTRACT E5b: the mode's fixed items are roles of the era; a missing throwing weapon or
// melee weapon means the mode is hidden in that era (MWR: no crossbow, no throwing knife)
seteraroles()
{
    level.sas_crossbow = sasera("sas_crossbow");
    level.sas_melee = sasera("sas_melee");
    level.sas_throwing = sasera("sas_throwing");
    level.sas_fallback = sasera("sas_fallback");
    level.sas_pistol = sasera("sas_pistol");

    if (level.sas_melee == "none" || level.sas_throwing == "none")
    {
        print("[sas] era " + scripts\mp\mwx_era::name() + ": no melee weapon or no throwing weapon, the mode is hidden in this era");
    }
}

// the era's answer, "none" when the era has none - never a gun of another era
sasera(role)
{
    value = scripts\mp\mwx_era::role(role);

    if (!isdefined(value))
        return "none";

    return value;
}
