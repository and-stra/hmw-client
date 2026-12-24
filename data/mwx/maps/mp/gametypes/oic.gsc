// MWX: One in the Chamber for H1/HMW.
// Port of IW5 maps/mp/gametypes/oic.gsc (Plutonium IW5 GSC dump, refs/iw5-scripts) to H1 + HMW:
// FFA structure from H1 dm.gsc, fixed HMW loadout (colt anaconda, 1 round), 3 lives, H1 HUD.
// IW5 match rules data (oicData), gun attachments and the survivor/elimination score events are
// removed; a kill now gives one round to the killer's revolver (IW5 giveammo logic).

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_class;

// ERA-CONTRACT E5b: the revolver is a ROLE of the era (mwx_era::role "oic_weapon"), not this
// mode's own name. Era hmw answers today's value (h2_coltanaconda).
#define OIC_TIMELIMIT 10
#define OIC_NUMLIVES 3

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
        maps\mp\_utility::registertimelimitdvar(level.gametype, OIC_TIMELIMIT);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 1);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
        // the watched dvar is read by registernumlivesdvar, so set it first
        setdynamicdvar("scr_oic_numlives", OIC_NUMLIVES);
        maps\mp\_utility::registernumlivesdvar(level.gametype, OIC_NUMLIVES);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    setdynamicdvar("scr_player_maxhealth", 100);
    setdynamicdvar("scr_game_onlyheadshots", 0);
    setdynamicdvar("scr_game_hardpoints", 0); // no killstreaks

    seteraroles();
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
    level.bypassclasschoicefunc = ::oicclass;
    level.assists_disabled = 1;

    // P16: one hit must kill at once. The revolver's own damage numbers are H1's (MWR) and a hit
    // on a limb left the victim wounded - several playtests. IW5/BO2 One in the Chamber make every
    // hit lethal in the damage callback instead of trusting the weapon (BO2 oic.gsc
    // onplayerdamage: `idamage = self.maxhealth + 1`). H1's hook for that is
    // level.modifyplayerdamage (maps\mp\gametypes\_damage.gsc calls it after perks); the old code
    // only installed the matchrules version (damage multiplier/vampirism), which OiC never sets.
    level.modifyplayerdamage = ::oicmodifyplayerdamage;

    setteammode("ffa");
    game["dialog"]["gametype"] = "freeforall";
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata(1);

    setdynamicdvar("scr_oic_winlimit", 1);
    maps\mp\_utility::registerwinlimitdvar("oic", 1);
    setdynamicdvar("scr_oic_roundlimit", 1);
    maps\mp\_utility::registerroundlimitdvar("oic", 1);
    setdynamicdvar("scr_oic_halftime", 0);
    maps\mp\_utility::registerhalftimedvar("oic", 0);

    // 3 lives: set the dvar before the watched dvar is registered

    setdynamicdvar("scr_player_maxhealth", 100);
    setdynamicdvar("scr_game_onlyheadshots", 0);
    setdynamicdvar("scr_game_hardpoints", 0);

    // no score limit (win by elimination or most kills at the time limit)
    maps\mp\_utility::setoverridewatchdvar("scorelimit", 0);
}

onstartgametype()
{
    setclientnamemode("auto_change");

    maps\mp\_utility::setobjectivetext("allies", &"OBJECTIVES_OIC");
    maps\mp\_utility::setobjectivetext("axis", &"OBJECTIVES_OIC");

    if (level.splitscreen)
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_OIC");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_OIC");
    }
    else
    {
        maps\mp\_utility::setobjectivescoretext("allies", &"OBJECTIVES_OIC_SCORE");
        maps\mp\_utility::setobjectivescoretext("axis", &"OBJECTIVES_OIC_SCORE");
    }

    maps\mp\_utility::setobjectivehinttext("allies", &"OBJECTIVES_OIC_HINT");
    maps\mp\_utility::setobjectivehinttext("axis", &"OBJECTIVES_OIC_HINT");

    initspawns();

    allowed[0] = level.gametype;
    maps\mp\gametypes\_gameobjects::main(allowed);

    level.quickmessagetoall = 1;
    level.blockweapondrops = 1;
}

initspawns()
{
    level.spawnmins = (0, 0, 0);
    level.spawnmaxs = (0, 0, 0);
    maps\mp\gametypes\_spawnlogic::addspawnpoints("allies", "mp_dm_spawn");
    maps\mp\gametypes\_spawnlogic::addspawnpoints("axis", "mp_dm_spawn");
    level.mapcenter = maps\mp\gametypes\_spawnlogic::findboxcenter(level.spawnmins, level.spawnmaxs);
    setmapcenter(level.mapcenter);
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

// no class choice: everyone gets the gamemode loadout
oicclass()
{
    self.pers["class"] = "gamemode";
    self.pers["lastClass"] = "";
    self.pers["gamemodeLoadout"] = level.oic_loadout;
    self.class = self.pers["class"];
    self.lastclass = self.pers["lastClass"];
}

// P16: every hit kills. maps\mp\gametypes\_damage.gsc calls this after the perks and returns the
// result as the damage. BACKLOG-24DEC "oic with real hits": `victim.maxhealth + 1` left a victim
// alive when his health was above maxhealth (armour perk, last stand, a damage-mod gametype), and an
// undefined maxhealth made the whole damage call fail - a fixed large value on top of the victim's
// own health kills through all of that.
oicmodifyplayerdamage(victim, attacker, damage, mod, weapon, dir, point, hitloc)
{
    if (!isdefined(victim) || !isplayer(victim))
        return damage;

    // a hit from another player (a self-inflicted grenade already kills, leave it alone)
    if (!isdefined(attacker) || !isplayer(attacker) || attacker == victim)
        return damage;

    health = victim.maxhealth;

    if (!isdefined(health) || health <= 0)
        health = victim.health;

    if (!isdefined(health) || health <= 0)
        health = 100;

    return health + 1000;
}

onspawnplayer()
{
    self.pers["gamemodeLoadout"] = level.oic_loadout;
    self thread oicspawnfinished();
}

oicspawnfinished()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    // _playerlogic notifies spawned_player right after _class::applyloadout
    self waittill("spawned_player");

    // an era without a revolver hides the mode, but never let a start without it carry a weapon
    if (level.oic_weapon == "none")
    {
        self takeallweapons();
        return;
    }

    // The class loadout (level.oic_loadout, loadoutPrimary = the era's revolver ref) already gave the
    // revolver in _class::applyloadout. Take that weapon instead of building a second name: the old
    // buildweaponname(..., "none", [], ...) call passed strings/an array where getloadout passes the
    // camo and reticle ints, so the name could differ from the class weapon - and the viewmodel
    // follows the class weapon, which is why the pistol sat displaced in the hand.
    weapon = self getcurrentweapon();

    if (!isdefined(weapon) || weapon == "none" || weapon == "")
        weapon = self getcurrentprimaryweapon();

    if (!isdefined(weapon) || weapon == "none" || weapon == "")
    {
        // fallback: build it exactly as getloadout does (ints, not "none"/[])
        weapon = maps\mp\gametypes\_class::buildweaponname(level.oic_weapon, "none", "none", 0, 0, 0);

        if (!isdefined(weapon) || weapon == "none" || weapon == "")
        {
            self takeallweapons();
            return;
        }

        self giveweapon(weapon);
        self switchtoweapon(weapon);
    }

    self.oic_weapon = weapon;
    self setspawnweapon(weapon);
    self setweaponammoclip(weapon, 1);
    self setweaponammostock(weapon, 0);

    // the class weapon and the held weapon are the same name now (see the comment above)
    self.loadoutprimary = level.oic_weapon;

    self thread oicliveshud();
    self thread oichint();
}

// P16: the mode hint disappeared too early. H1 shows the objective hint once when the prematch
// ends and keeps it for 4 s (_hud_message::notifymessage, the default duration) - too short for the
// only explanation of the mode. Repeat it for 8 s on every spawn after the first of the match,
// which also covers a late joiner and every new round.
oichint()
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    // the first spawn of the match: H1's prematchperiod already showed it
    if (!isdefined(level.oic_hint_shown))
    {
        level.oic_hint_shown = 1;
        return;
    }

    hint = maps\mp\_utility::getobjectivehinttext(self.pers["team"]);
    if (!isdefined(hint))
        return;

    self maps\mp\gametypes\_hud_message::oldnotifymessage(undefined, hint, undefined, undefined, undefined, 8);
}

// any kill (gun, knife, equipment) gives the killer one round
onplayerkilled(einflictor, attacker, idamage, smeansofdeath, sweapon, vdir, shitloc, psoffsettime, deathanimduration, lifeid)
{
    if (!isdefined(attacker) || !isplayer(attacker) || attacker == self)
        return;

    attacker thread oicgiveammo();
}

oicgiveammo()
{
    if (!isdefined(self) || !isdefined(self.oic_weapon) || !self hasweapon(self.oic_weapon))
        return;

    weapon = self.oic_weapon;

    level endon("game_ended");
    self endon("death");
    self endon("disconnect");

    clip = self getweaponammoclip(weapon);
    stock = self getweaponammostock(weapon);
    maxclip = weaponclipsize(weapon);

    // IW5 oic.gsc giveammo(): clip first, the rest to the stock
    total = clip + stock + 1;

    if (total > maxclip)
    {
        clip = maxclip;
        stock = total - maxclip;
    }
    else
    {
        clip = total;
        stock = 0;
    }

    self setweaponammoclip(weapon, clip);
    self setweaponammostock(weapon, stock);

    self playlocalsound("wpn_ammo_pickup_plr");
}

oicliveshud()
{
    self endon("disconnect");

    if (isdefined(self.oic_liveshud))
        self.oic_liveshud maps\mp\gametypes\_hud_util::destroyelem();

    self.oic_liveshud = self maps\mp\gametypes\_hud_util::createfontstring("objective", 1.2);
    // P16: the top-centre score bar of the HUD carries the game-mode emblem in its middle, and at
    // y=52 the emblem covered the LIVES line. Below the bar (which is ~100 px tall, team_scores.lua
    // heightOffset 58 + 20, background 100) and below the hint block (y=94 plus its text), so the
    // line stays readable and clear of both.
    self.oic_liveshud maps\mp\gametypes\_hud_util::setpoint("TOPCENTER", "TOPCENTER", 0, 160);
    self.oic_liveshud.alignx = "center";
    self.oic_liveshud.aligny = "middle";
    self.oic_liveshud.horzalign = "center_adjustable";
    self.oic_liveshud.vertalign = "top_adjustable";
    self.oic_liveshud.archived = 0;
    self.oic_liveshud.hidewheninmenu = 1;
    self.oic_liveshud.glowalpha = 0.5;
    self.oic_liveshud.alpha = 1;

    // pers["lives"] was already decremented for this spawn, so +1 = lives including this one
    lives = self.pers["lives"] + 1;

    switch (lives)
    {
        case 1:
            self.oic_liveshud.label = &"MWX_OIC_LIVES_1";
            break;
        case 2:
            self.oic_liveshud.label = &"MWX_OIC_LIVES_2";
            break;
        default:
            self.oic_liveshud.label = &"MWX_OIC_LIVES_3";
            break;
    }

    while (!level.gameended && isalive(self) && isdefined(self.oic_liveshud))
        wait 0.5;

    if (isdefined(self.oic_liveshud))
    {
        self.oic_liveshud maps\mp\gametypes\_hud_util::destroyelem();
        self.oic_liveshud = undefined;
    }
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

setspecialloadouts()
{
    level.oic_loadout = maps\mp\gametypes\_class::getemptyloadout();
    level.oic_loadout["loadoutPrimary"] = level.oic_weapon;
    level.oic_loadout["loadoutSecondary"] = "none";
    level.oic_loadout["loadoutEquipment"] = "specialty_null";
    level.oic_loadout["loadoutOffhand"] = "none";
    level.oic_loadout["loadoutMelee"] = "none";
}

// ERA-CONTRACT E5b: the era answers which revolver the mode uses. A missing answer = the mode is
// hidden in this era; if it is started anyway, the player gets no weapon instead of a gun of
// another era, and one line says why.
seteraroles()
{
    level.oic_weapon = scripts\mp\mwx_era::role("oic_weapon");

    if (!isdefined(level.oic_weapon))
    {
        print("[oic] era " + scripts\mp\mwx_era::name() + ": no revolver (role oic_weapon), the mode is hidden in this era");
        level.oic_weapon = "none";
    }
}
