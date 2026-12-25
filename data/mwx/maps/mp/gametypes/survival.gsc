// MWX survival mode (24 Dec 2026, MODES). Waves, money, the three stations, last stand + revive.
//
// Rules and numbers: F:\refs\source\h2-survival-mod (read-only reference; see survival_data.gsc for
// exactly what comes from it and the note that it states no licence). Enemies: survival_enemy.gsc
// (agents when the client gives slots, bots otherwise). Nothing of the reference's assets is used.
//
// Needs dvar mwx_survival 1; without it the same gametype plays as Team Deathmatch (never a dead
// server). Backend: mwx_survival_backend (bots | agents), default bots until the agent probe passes.
//
// November faults (docs\survival-spike.md in origin/archive/survival) that are fixed here and in the
// client: 1) getmaxagents() was 0 - gamemodes.cpp sets scr_survival_maxagents = "24" before the map
// load; 2) the wave loop waited for a clear it never saw - the clear check counts the enemies the
// mode spawned, not level.players; 3) the old bot fallback could take the human for an enemy - the
// spawn waits for a bot that was not there before (survival_enemy.gsc).

#include maps\mp\_utility;
#include maps\mp\gametypes\_hud_util;
#include maps\mp\gametypes\_mwx_modes;
#include scripts\mp\survival_data;
#include scripts\mp\survival_agents;
#include scripts\mp\survival_enemy;
#include scripts\mp\survival_chopper;

main()
{
    if (getdvar("mapname") == "mp_background")
        return;

    // the stock gametype setup every mode does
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
        maps\mp\_utility::registertimelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 1);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 0);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        // the mode decides when the match ends (the wave loop), not a 60 minute clock
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    setdynamicdvar("scr_game_hardpoints", 0); // no killstreak rewards from kills
    setdynamicdvar("scr_player_maxhealth", 100);

    level.teambased = 1;
    level.classicgamemode = 1;
    level.getspawnpoint = maps\mp\gametypes\war::getspawnpoint;
    level.onstartgametype = maps\mp\gametypes\war::onstartgametype;
    game["dialog"]["gametype"] = "team_deathmtch";

    // a fresh match: the HUD and the shop dvars of the previous one must not leak in
    setdvar("mwx_surv_hud", "");
    setdvar("mwx_surv_money_0", "");
    setdvar("mwx_surv_money_1", "");
    setdvar("mwx_shop_open", "0");
    setdvar("mwx_shop_open_client", "0");
    setdvar("mwx_shop_buy", "");

    if (getdvar("mwx_survival") != "1")
    {
        // no difference for a normal match: war keeps its own death handling
        print("[survival] mwx_survival is not 1 - running as Team Deathmatch");
        return;
    }

    mwx_surv_chopper_precache();
    mwx_surv_dogs_precache();
    mwx_surv_armies_precache();
    mwx_surv_fx_precache();

    // the strings the use prompts and the shop show: a localized string that is not precached with
    // the level reaches the hint as its raw key (lane 2, Crash: the station prompt read
    // "MWX_SURV_USE"). The client overrides the text (gamemodes.cpp); precachestring registers it.
    precachestring(&"MWX_SURV_USE");
    precachestring(&"MWX_SURV_REVIVE");
    precachestring(&"MWX_SURV_STATION_WEAPONS");
    precachestring(&"MWX_SURV_STATION_EQUIPMENT");
    precachestring(&"MWX_SURV_STATION_SUPPORT");
    precachestring(&"MWX_SURV_STATION_LOCKED");
    precachestring(&"MWX_SURV_SHOP_OPEN");
    precachestring(&"MWX_SURV_SHOP_EMPTY");
    precachestring(&"MWX_SURV_SHOP_NOMONEY");
    precachestring(&"MWX_SURV_SHOP_BOUGHT");
    precachestring(&"MWX_SURV_SHOP_HAVE");
    precachestring(&"MWX_SURV_SHARE_SENT");
    precachestring(&"MWX_SURV_SHARE_RECEIVED");
    precachestring(&"MWX_SURV_ARMOR");
    precachestring(&"MWX_SURV_REVIVED");
    precachestring(&"MWX_SURV_REVIVED_SELF");
    precachestring(&"MWX_SURV_CHOPPER_DOWN");
    // the HUD's own phrases (the client registers them: gamemodes.cpp localized_strings::override)
    precachestring(&"MWX_SURV_WAVE_TITLE");
    precachestring(&"MWX_SURV_ENEMIES_LEFT");
    precachestring(&"MWX_SURV_ENEMY_LEFT");
    precachestring(&"MWX_SURV_NEXT_WAVE");
    precachestring(&"MWX_SURV_GET_READY");
    precachestring(&"MWX_SURV_CLEARED");
    precachestring(&"MWX_SURV_OVER");
    precachestring(&"MWX_SURV_ARMOUR");
    precachestring(&"MWX_SURV_PARTNER_DOWN");

    // the mode's own hooks, only while it runs: money per kill, and the killing blow of a human with
    // a living partner becomes the engine's downed state (last stand)
    level.onnormaldeath = ::mwx_surv_normaldeath;
    level.modifyplayerdamage = ::mwx_surv_modifydamage;
    // the team menu never opens in Survival (the gametype table's team choice column is 0): the engine
    // asks level.autoassign instead, so every player - the host and a second, split-screen one -
    // goes to the map's ally army without a team screen
    level.autoassign = ::mwx_surv_autoassign;
    // an agent's death is not a player death, so onnormaldeath never sees it: the agent type's own
    // on_killed pays the killer through this hook (survival_agents.gsc)
    level.mwx_surv_on_agent_killed = ::mwx_surv_agent_killed_money;
    // a dead player waits for the revive window instead of the stock respawn (mwx_surv_down)
    level.onrespawndelay = ::mwx_surv_respawndelay;

    level.mwx_surv = spawnstruct();
    level.mwx_surv.enemies = [];
    level.mwx_surv.kills = 0;
    level.mwx_surv.wave = 0;
    level.mwx_surv.money = [];
    level.mwx_surv.down = [];
    level.mwx_surv.downsince = [];
    level.mwx_surv.revived = [];
    level.mwx_surv.state = "wait";
    level.mwx_surv.timer = 0;
    level.mwx_surv.summary = "";
    level.mwx_surv.placeholder = [];
    level.mwx_surv.stations = [];
    level.mwx_surv.shopbuy = "";
    level.mwx_surv.downmarker = [];
    level.mwx_surv.downuntil = [];
    level.mwx_surv.inlaststand = [];
    level.mwx_surv.inlaststandpoint = [];
    level.mwx_surv.selfrevive = [];
    level.mwx_surv.revived_ok = [];
    level.mwx_surv.wavecount = 0;
    level.mwx_surv.spawned = 0;
    // the wave reward's per-player counters (survival_data.gsc: mwx_surv_wave_reward)
    level.mwx_surv.playerkills = [];
    level.mwx_surv.damagetaken = [];
    level.mwx_surv.wavestart = 0;
    level.mwx_surv.last_kill = undefined;
    level.mwx_surv.shopplayer = undefined;
    level.mwx_surv.shopstation = "";
    level.mwx_surv.shopitems = [];
    level.mwx_surv.backend = getdvar("mwx_survival_backend");
    if (level.mwx_surv.backend == "" || level.mwx_surv.backend == "agents")
        level.mwx_surv.backend = "auto"; // agents first, the bots are the fallback

    // the use prompt at the stations (dm.gsc sets it too; it is the stock MP quick-message flag)
    level.quickmessagetoall = 1;
    level.mwx_surv.revive_time = getdvarfloat("scr_survival_revive_time", 25);
    if (level.mwx_surv.revive_time <= 0)
        level.mwx_surv.revive_time = 25;

    if (getdvar("scr_survival_test") == "1")
    {
        // a test drives the mode itself (stations, shop, spawns); the wave loop stays off
        level.mwx_surv.state = "test";
        level thread mwx_surv_test_setup();
        return;
    }

    level thread mwx_surv_main();
}

// the parts a test needs without the wave loop
// agents first, bots as the fallback - chosen by itself at mode start. The probe runs in its own
// thread and the mode waits for its answer at most 10 s: a script error inside the engine's agent
// framework (maps\mp\agents\_agents::main) kills that thread, and without this the whole mode thread
// died with it (lane 2: state stayed "wait" forever, no HUD, no waves).
mwx_surv_choose_backend()
{
    wanted = level.mwx_surv.backend;

    if (wanted == "bots")
    {
        level.mwx_surv.backend = "bots";
        print("[survival] backend: bots (forced by mwx_survival_backend)");
        return;
    }

    level thread scripts\mp\survival_agents::mwx_surv_agents_probe();

    waited = 0;

    while (!isdefined(level.mwx_surv.agents_probe_done) && waited < 10)
    {
        wait 0.25;
        waited = waited + 0.25;
    }

    if (mwx_surv_agents_ready())
    {
        level.mwx_surv.backend = "agents";
        print("[survival] backend: agents (" + level.agentarray.size + " slots)");
        return;
    }

    level.mwx_surv.backend = "bots";

    if (!isdefined(level.mwx_surv.agents_probe_done))
        print("[survival] backend: bots (the agent probe did not answer in 10 s)");
    else
        print("[survival] backend: bots (the agent path is not available)");
}

mwx_surv_test_setup()
{
    level endon("game_ended");

    while (mwx_surv_humans().size == 0)
        wait 0.5;

    mwx_surv_choose_backend();
    mwx_surv_stations_init();
    level thread mwx_surv_shop_watch();   // its own thread: it loops forever
    mwx_surv_hud();
}

initializematchrules()
{
    maps\mp\_utility::setcommonrulesfrommatchrulesdata(1);

    setdynamicdvar("scr_survival_roundswitch", 0);
    maps\mp\_utility::registerroundswitchdvar(level.gametype, 0, 0, 9);
    setdynamicdvar("scr_survival_roundlimit", 1);
    maps\mp\_utility::registerroundlimitdvar(level.gametype, 1);
    setdynamicdvar("scr_survival_winlimit", 1);
    maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
    setdynamicdvar("scr_survival_halftime", 0);
    maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
    setdynamicdvar("scr_player_maxhealth", 100);

    // the wave manager decides when the match ends, not a score limit
    maps\mp\_utility::setoverridewatchdvar("scorelimit", 0);
}

// the human players only: level.players holds the bots too
mwx_surv_humans()
{
    humans = [];

    foreach (player in level.players)
    {
        if (!isdefined(player) || isbot(player))
            continue;

        humans[humans.size] = player;
    }

    return humans;
}

// the engine's team assignment for a player who joined without the team menu (_playerlogic calls
// level.autoassign when _utility::allowteamchoice() is 0). Survival has one side for humans: the map's
// ally army. Both players of a split screen end up on it.
mwx_surv_autoassign()
{
    self thread maps\mp\gametypes\_menus::setteam(mwx_surv_human_team());
}

mwx_surv_money(player)
{
    id = player getentitynumber();

    if (!isdefined(level.mwx_surv.money[id]))
        level.mwx_surv.money[id] = 500;

    return level.mwx_surv.money[id];
}

mwx_surv_addmoney(player, amount)
{
    id = player getentitynumber();
    level.mwx_surv.money[id] = mwx_surv_money(player) + amount;
}

mwx_surv_spend(player, amount)
{
    id = player getentitynumber();

    if (mwx_surv_money(player) < amount)
        return 0;

    level.mwx_surv.money[id] = mwx_surv_money(player) - amount;
    return 1;
}

// a kill of a player by a player: the killer gets the money (the bots backend)
mwx_surv_normaldeath(victim, attacker, inflictor)
{
    if (!isdefined(level.mwx_surv))
        return;

    if (isdefined(attacker) && isplayer(attacker) && attacker != victim && !isbot(attacker))
        mwx_surv_pay_kill(attacker, victim);

    // last stand: a human death is a revive window while a partner is up
    if (isdefined(victim) && isplayer(victim) && !isbot(victim))
        victim thread mwx_surv_down(victim);
}

// the type's own money (the reference's xp column: 100 for an easy soldier, 500 for a juggernaut,
// 600 for a chopper) to the human who killed an enemy; the enemy pays once, whichever backend's
// death path runs
mwx_surv_pay_kill(attacker, enemy)
{
    if (!isdefined(attacker) || !isplayer(attacker) || isbot(attacker))
        return;

    if (isdefined(enemy) && isdefined(enemy.mwx_surv_paid))
        return;

    if (isdefined(enemy))
        enemy.mwx_surv_paid = 1;

    money = 125;

    if (isdefined(enemy) && isdefined(enemy.mwx_surv_type))
        money = mwx_surv_kill_money(enemy.mwx_surv_type);

    mwx_surv_addmoney(attacker, money);

    id = attacker getentitynumber();
    if (!isdefined(level.mwx_surv.playerkills[id]))
        level.mwx_surv.playerkills[id] = 0;
    level.mwx_surv.playerkills[id]++;

    // an agent is no player, so the engine counts no kill for it: the scoreboard and the popup
    attacker maps\mp\_utility::incpersstat("kills", 1);
    attacker.kills = attacker maps\mp\_utility::getpersstat("kills");
    attacker thread maps\mp\gametypes\_rank::xppointspopup("kill", money);
    attacker playlocalsound(mwx_surv_sound_alias("kill"));
}

// the agent type's on_killed (survival_agents.gsc) calls this: an agent is not a player, so the
// engine never runs onnormaldeath for its death and the money would never arrive
mwx_surv_agent_killed_money(enemy, attacker)
{
    mwx_surv_pay_kill(attacker, enemy);
}

// --- last stand + revive ------------------------------------------------------------------------

// A human whose killing blow lands while a partner is up goes down instead of dying. The engine's own
// downed state is the horde path of _damage.gsc: startlaststand() (prone) plus the
// callbackplayerlaststand() that follows it there, which is what sets health 1, gives the pistol,
// shows the bleed-out bar and starts the 10 s timer. startlaststand() alone left the player standing
// with his own health and no bleed-out. A second lethal hit, no partner or a suicide kills as usual.
mwx_surv_modifydamage(victim, attacker, damage, mod, weapon, dir, point, hitloc)
{
    if (!isdefined(victim) || !isplayer(victim) || isbot(victim))
        return damage;

    if (!isdefined(level.mwx_surv))
        return damage;

    id = victim getentitynumber();

    // the wave reward's damage-taken part (the reference: 2 points per damage off a 400 cap)
    if (damage > 0 && isdefined(level.mwx_surv.damagetaken))
    {
        if (!isdefined(level.mwx_surv.damagetaken[id]))
            level.mwx_surv.damagetaken[id] = 0;

        level.mwx_surv.damagetaken[id] = level.mwx_surv.damagetaken[id] + damage;
    }

    // down already: he cannot be shot again, the bleed-out timer or the revive decides
    if (isdefined(victim.inlaststand) && victim.inlaststand)
        return 0;

    // three seconds to get away after a revive
    if (isdefined(victim.mwx_surv_shielduntil) && gettime() < victim.mwx_surv_shielduntil)
        return 0;

    // the first waves' soldiers hit softer (their guns are the era's own, up to double shotguns)
    if (isdefined(attacker) && isdefined(attacker.mwx_surv_spawn_as))
    {
        if (attacker.mwx_surv_spawn_as == "easy")
            damage = int(damage * 0.35) + 1;
        else if (attacker.mwx_surv_spawn_as == "regular" || attacker.mwx_surv_spawn_as == "martyrdom")
            damage = int(damage * 0.6) + 1;
    }

    if (damage < victim.health)
        return damage;

    // a suicide or a world kill is no last stand
    if (!isdefined(attacker) || attacker == victim)
        return damage;

    // alone: the self-revive (MW3: one to start with, more at the support station)
    self_revive = 0;

    if (!mwx_surv_partner_up(victim))
    {
        if (mwx_surv_selfrevives(victim) < 1)
            return damage;

        self_revive = 1;
        victim.mwx_surv_selfreviving = 1;
    }

    level.mwx_surv.inlaststand[id] = 1;
    mwx_surv_save_weapons(victim);
    victim startlaststand();

    // the engine's own last-stand setup (its callback runs with the victim as self here, the same
    // way _damage.gsc:334 calls it after startlaststand). It refuses headshots and explosions
    // (maydolaststand -> suicide), and here every lethal hit is a last stand: the body, a bullet.
    victim [[level.callbackplayerlaststand]](attacker, attacker, damage, "MOD_RIFLE_BULLET", weapon, dir, "torso_upper", 0, 0);

    // the partner revives at the body (the engine draws the bleed-out bar itself)
    if (!self_revive)
        level.mwx_surv.inlaststandpoint[id] = mwx_surv_revive_point(victim, victim.origin);

    victim playlocalsound(mwx_surv_sound_alias("last_stand"));

    if (self_revive)
    {
        level.mwx_surv.selfrevive[id] = mwx_surv_selfrevives(victim) - 1;
        victim thread mwx_surv_selfrevive_run(victim);
        print("[survival] " + victim.name + " is in last stand (self-revive)");
    }
    else
        print("[survival] " + victim.name + " is in last stand (partner up)");

    return 0;
}

// how many times this player can get up on his own (one to start with)
mwx_surv_selfrevives(player)
{
    id = player getentitynumber();

    if (!isdefined(level.mwx_surv.selfrevive[id]))
        level.mwx_surv.selfrevive[id] = 1;

    return level.mwx_surv.selfrevive[id];
}

mwx_surv_selfrevive_run(player)
{
    level endon("game_ended");
    player endon("disconnect");
    player endon("revive");
    wait 6.0;   // shorter than the engine's 10 s bleed-out
    player.mwx_surv_selfreviving = 0;

    if (!isalive(player))
        return;

    print("[survival] " + player.name + " used the self-revive, " + mwx_surv_selfrevives(player) + " left");

    // its own thread: the stock revive notifies "revive", which ends this one before the health is back
    player thread mwx_surv_getup(player);
}

// out of the last stand: the stock revive (perk, stance, health), then what he carried
mwx_surv_getup(player)
{
    id = player getentitynumber();
    player.mwx_surv_selfreviving = 0;
    player.mwx_surv_shielduntil = gettime() + 3000;
    player.inlaststand = 0;
    player.laststand = undefined;
    level.mwx_surv.inlaststand[id] = 0;
    mwx_surv_restore_weapons(player);
    mwx_surv_remove_marker(level.mwx_surv.inlaststandpoint[id]);
    level.mwx_surv.inlaststandpoint[id] = undefined;
    player maps\mp\gametypes\_playerlogic::laststandrespawnplayer();
}

// the engine's last stand takes every gun but a pistol: what the player bought comes back with the
// revive (the engine has no memory of it)
mwx_surv_save_weapons(player)
{
    saved = [];

    foreach (weapon in player getweaponslistprimaries())
    {
        entry = [];
        entry["name"] = weapon;
        entry["clip"] = player getweaponammoclip(weapon);
        entry["stock"] = player getweaponammostock(weapon);
        saved[saved.size] = entry;
    }

    player.mwx_surv_weapons = saved;
}

mwx_surv_restore_weapons(player)
{
    if (!isdefined(player.mwx_surv_weapons) || player.mwx_surv_weapons.size == 0)
        return;

    player takeallweapons();

    foreach (entry in player.mwx_surv_weapons)
    {
        player giveweapon(entry["name"]);
        player setweaponammoclip(entry["name"], entry["clip"]);
        player setweaponammostock(entry["name"], entry["stock"]);
    }

    player enableoffhandweapons();
    player switchtoweapon(player.mwx_surv_weapons[0]["name"]);
    player.mwx_surv_weapons = undefined;
}

mwx_surv_remove_marker(marker)
{
    if (!isdefined(marker))
        return;

    if (isdefined(marker.mwx_surv_trigger))
        marker.mwx_surv_trigger delete();

    marker delete();
}

// a marker + a use entity at a downed player, so a partner can revive him (last stand or the window)
mwx_surv_revive_point(player, origin)
{
    tagmodel = scripts\mp\mwx_era::role("mugger_tag");
    if (!isdefined(tagmodel) || tagmodel == "none")
        tagmodel = "tag_origin";

    marker = spawn("script_model", origin);
    marker setmodel(tagmodel);
    marker.angles = (0, 0, 0);

    // H1's own use entity (the ammo cache of _load.gsc, the last-stand revive of _damage.gsc): a
    // script_model with tag_origin made usable - a spawned trigger_use has no bounds and no prompt
    trigger = spawn("script_model", origin + (0, 0, 24));
    trigger setmodel("tag_origin");
    trigger makeusable();
    trigger setCursorHint("HINT_NOICON");
    trigger sethintstring(&"MWX_SURV_REVIVE");
    trigger thread mwx_surv_revive_watch(player, trigger);

    marker.mwx_surv_trigger = trigger;
    return marker;
}

mwx_surv_revive_watch(player, trigger)
{
    level endon("game_ended");
    trigger endon("delete");

    for (;;)
    {
        trigger waittill("trigger", user);

        if (!isdefined(user) || isbot(user) || user == player)
            continue;

        if (mwx_surv_tryrevive(user, player))
        {
            if (isdefined(trigger))
                trigger delete();
            return;
        }
    }
}

// a human who is in the match: spawned and not a spectator (a late joiner is a spectator until his
// first spawn, and must not count as down or as a partner)
mwx_surv_active(player)
{
    if (!isdefined(player) || !isplayer(player) || isbot(player))
        return 0;

    if (!isdefined(player.hasspawned) || !player.hasspawned)
        return 0;

    if (isdefined(player.pers["team"]) && player.pers["team"] == "spectator")
        return 0;

    return 1;
}

mwx_surv_active_humans()
{
    active = [];

    foreach (player in mwx_surv_humans())
    {
        if (mwx_surv_active(player))
            active[active.size] = player;
    }

    return active;
}

// any other human standing (not down, not dead)?
mwx_surv_partner_up(player)
{
    foreach (other in mwx_surv_active_humans())
    {
        if (other == player)
            continue;

        id = other getentitynumber();

        if (!isalive(other))
            continue;

        if (isdefined(other.inlaststand) && other.inlaststand)
            continue;

        if (isdefined(level.mwx_surv.down[id]) && level.mwx_surv.down[id])
            continue;

        return 1;
    }

    return 0;
}

// the engine's respawn delay for this death: a solo player gets the normal respawn, two players get
// the revive window (mwx_surv_down) so the partner can reach him
mwx_surv_respawndelay()
{
    if (!isdefined(level.mwx_surv))
        return 5;

    if (mwx_surv_active_humans().size <= 1)
        return 5;

    return level.mwx_surv.revive_time;
}

// A dead player gets a revive window: the partner can revive him at his body (use). Both down at
// the same time = defeat. A revived player is respawned at once (force_spawn); a window that runs
// out ends in the engine's own respawn, which the delay above timed to this window.
mwx_surv_down(player)
{
    level endon("game_ended");
    player endon("disconnect");

    id = player getentitynumber();

    mwx_surv_remove_marker(level.mwx_surv.inlaststandpoint[id]);
    level.mwx_surv.inlaststandpoint[id] = undefined;

    // a stale marker of a window that ended without a revive (or a re-used entity number)
    if (isdefined(level.mwx_surv.downmarker[id]))
    {
        if (isdefined(level.mwx_surv.downmarker[id].mwx_surv_trigger))
            level.mwx_surv.downmarker[id].mwx_surv_trigger delete();

        level.mwx_surv.downmarker[id] delete();
    }

    level.mwx_surv.down[id] = 1;
    level.mwx_surv.downsince[id] = gettime();
    // gettime() is milliseconds, revive_time is seconds
    level.mwx_surv.downuntil[id] = gettime() + level.mwx_surv.revive_time * 1000;
    level.mwx_surv.revived[id] = 0;
    // the last stand of this life ended with the death; the next life starts with a fresh save
    level.mwx_surv.inlaststand[id] = 0;

    // the body: a marker and a use entity, so a partner sees and can reach him
    level.mwx_surv.downmarker[id] = mwx_surv_revive_point(player, player.origin);

    mwx_surv_hud();

    while (gettime() < level.mwx_surv.downuntil[id])
    {
        if (level.mwx_surv.revived[id])
            break;
        wait 0.5;
    }

    if (isdefined(level.mwx_surv.downmarker[id]))
    {
        if (isdefined(level.mwx_surv.downmarker[id].mwx_surv_trigger))
            level.mwx_surv.downmarker[id].mwx_surv_trigger delete();

        level.mwx_surv.downmarker[id] delete();
    }

    level.mwx_surv.downmarker[id] = undefined;
    level.mwx_surv.down[id] = 0;
    level.mwx_surv.revived[id] = 0;
    level.mwx_surv.revived_ok[id] = 0;

    mwx_surv_hud();
}

// the partner stands at the body and presses use
mwx_surv_tryrevive(player, downed)
{
    if (!isdefined(downed) || !isplayer(downed) || isbot(downed) || player == downed)
        return 0;

    id = downed getentitynumber();

    // a player who is DOWN in the engine's last stand (alive, prone, bleeding out)
    if (isalive(downed) && isdefined(downed.inlaststand) && downed.inlaststand)
    {
        mwx_surv_getup(downed);

        player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_REVIVED");
        downed maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_REVIVED_SELF");
        mwx_surv_addmoney(player, 100);
        print("[survival] " + player.name + " revived " + downed.name + " from last stand");
        return 1;
    }

    if (!isdefined(level.mwx_surv.down[id]) || !level.mwx_surv.down[id])
        return 0;

    if (level.mwx_surv.revived[id])
        return 0;

    level.mwx_surv.revived[id] = 1;
    level.mwx_surv.revived_ok[id] = 1;
    level.mwx_surv.down[id] = 0;

    player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_REVIVED");
    downed maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_REVIVED_SELF");

    // the respawn waits for the revive window (mwx_surv_respawndelay): cut it short
    downed notify("force_spawn");

    // the money reward for the reviver
    mwx_surv_addmoney(player, 100);
    player playlocalsound(mwx_surv_sound_alias("revive"));
    print("[survival] " + player.name + " revived " + downed.name);
    return 1;
}

// every human in the match is down: dead (revive window or waiting for the respawn) or in last stand
// (alive, prone, bleeding out) - two players down at the same time is the mode's defeat. A human who
// never spawned (a late joiner still a spectator) does not count.
mwx_surv_all_down()
{
    count = 0;
    down = 0;

    foreach (player in mwx_surv_active_humans())
    {
        count++;
        id = player getentitynumber();

        if (!isalive(player))
        {
            down++;
            continue;
        }

        // down, but getting up on his own
        if (isdefined(player.mwx_surv_selfreviving) && player.mwx_surv_selfreviving)
            continue;

        if (isdefined(player.inlaststand) && player.inlaststand)
        {
            down++;
            continue;
        }

        if (isdefined(level.mwx_surv.down[id]) && level.mwx_surv.down[id])
            down++;
    }

    return count > 0 && down == count;
}

// --- the wave loop ------------------------------------------------------------------------------

// the match end shows the final killcam unless the winner of it is "none" (HMW and MWR alike)
mwx_surv_no_final_killcam()
{
    level waittill("game_ended");
    level.finalkillcam_winner = "none";
    waittillframeend;
    level.finalkillcam_winner = "none";
}

mwx_surv_main()
{
    level endon("game_ended");

    while (mwx_surv_active_humans().size == 0)
        wait 0.5;

    // the match countdown freezes the players: the first wave waits for its end
    maps\mp\_utility::gameflagwait("prematch_done");

    mwx_surv_choose_backend();

    // no killcam in Survival (MW3 has none): an enemy is no player, its calling card is white blocks
    level.killcam = 0;
    setdvar("scr_game_allowkillcam", "0");
    level thread mwx_surv_no_final_killcam();

    // DECISION-FACTIONS: the armies are the MAP's, never the era's - the players hold the map's
    // allies, the enemies its axis army (the bodies come from the army layer, survival_agents.gsc)
    print("[survival] map " + getdvar("mapname") + ": players " + game["allies"] + ", enemies " + game["axis"]);

    mwx_surv_stations_init();
    level thread mwx_surv_shop_watch();   // its own thread: it loops forever
    level thread mwx_surv_hud_loop();

    // the reference's CONST_WAVE_START_TIMEOUT: the first wave starts a few seconds into the match
    wait getdvarfloat("mwx_surv_first_wave_delay", 5);

    waves = mwx_surv_waves();
    level.mwx_surv.wavecount = waves.size;

    // endless (MW3): the authored waves 1-15, then mwx_surv_wave() loops the last row with one more
    // enemy per group every other wave and mwx_surv_health_scale() makes them tougher
    start_wave = getdvarint("mwx_surv_startwave", 1);

    if (start_wave < 1)
        start_wave = 1;

    // a match that starts later starts with the stations the earlier waves opened
    mwx_surv_unlock_until(start_wave);

    for (wave = start_wave; ; wave++)
    {
        current = mwx_surv_wave(wave);
        scale = mwx_surv_scale(wave);

        level.mwx_surv.wave = wave;
        level.mwx_surv.state = "wave";
        level.mwx_surv.timer = 0;
        level.mwx_surv.summary = "";
        level.mwx_surv.placeholder = [];

        // the wave's own performance window (the reward's damage, kills and time)
        mwx_surv_wave_reset();
        level.mwx_surv.revive_time = mwx_surv_revive_time(wave);

        // past the authored waves the HUD has no total to show ("WAVE 16", not "WAVE 16 / 15")
        if (wave > waves.size)
            level.mwx_surv.wavecount = 0;

        mwx_surv_hud();
        mwx_surv_sound("wave_start");

        extra = mwx_surv_active_humans().size - 1;
        if (extra < 0)
            extra = 0;

        spawned = 0;
        enemy_team = mwx_surv_enemy_team();

        foreach (group in current[0])
        {
            type = group[0];
            count = group[1] + extra;

            for (i = 0; i < count; i++)
            {
                origin = mwx_surv_spawn_origin();
                e = mwx_surv_spawn(type, origin, (0, randomint(360), 0), enemy_team, scale);

                if (isdefined(e))
                {
                    mwx_surv_set_goal(e, mwx_surv_nearest_player(e.origin));
                    spawned++;
                }

                // a spawn point needs a moment to be free again
                wait 0.4;
            }

            // the wave summary names a placeholder type instead of pretending it exists
            resolved = mwx_surv_spawn_type(type);
            if (resolved[1])
                level.mwx_surv.placeholder[level.mwx_surv.placeholder.size] = type;
        }

        level.mwx_surv.spawned = spawned;
        mwx_surv_hud();

        // the wave runs until every enemy it spawned is dead (November fault 2)
        while (mwx_surv_count_alive() > 0)
        {
            wait 1.0;
            mwx_surv_police();
            mwx_surv_hud();

            if (mwx_surv_all_down())
            {
                mwx_surv_end("defeat");
                return;
            }
        }

        level.mwx_surv.summary = mwx_surv_summary(wave, spawned);
        level.mwx_surv.state = "cleared";
        mwx_surv_hud();
        mwx_surv_sound("wave_cleared");

        // the wave's reward (the reference's reward_calculation) and its station unlock
        mwx_surv_wave_reward_all(wave);
        mwx_surv_unlock_station(current[1]);
        wait 4.0;

        level.mwx_surv.state = "break";
        level.mwx_surv.summary = "";
        level.mwx_surv.timer = getdvarint("mwx_surv_break", 30);

        while (level.mwx_surv.timer > 0)
        {
            mwx_surv_hud();
            wait 1.0;
            level.mwx_surv.timer--;
        }
    }
}

// one of H1's own sound aliases for every human (survival_data.gsc mwx_surv_sound_alias: the
// aliases H1's scripts play, so they are in the zones a match already loads; the mode never names an
// asset of its own)
mwx_surv_sound(event)
{
    alias = mwx_surv_sound_alias(event);

    if (alias == "")
        return;

    foreach (player in mwx_surv_active_humans())
        player playlocalsound(alias);
}

mwx_surv_summary(wave, spawned)
{
    text = "WAVE " + wave + " CLEARED - " + spawned + " ENEMIES";

    if (level.mwx_surv.placeholder.size > 0)
    {
        // no "|" in a field of the HUD string: the Lua splits on it
        text = text + " / ";
        foreach (type in level.mwx_surv.placeholder)
            text = text + type + " (placeholder) ";
    }

    return text;
}

// --- the wave reward -----------------------------------------------------------------------------

// a wave's own performance window: the damage taken, the kills and the time it took
mwx_surv_wave_reset()
{
    level.mwx_surv.wavestart = gettime();

    foreach (player in mwx_surv_active_humans())
    {
        id = player getentitynumber();
        level.mwx_surv.playerkills[id] = 0;
        level.mwx_surv.damagetaken[id] = 0;
    }
}

// the reference's reward_calculation at the wave's end: wave bonus, kills, time under 90 s and the
// damage taken (survival_data.gsc). Headshots and accuracy are not measured (0).
mwx_surv_wave_reward_all(wave)
{
    coop = mwx_surv_active_humans().size > 1;
    seconds = int((gettime() - level.mwx_surv.wavestart) / 1000);

    foreach (player in mwx_surv_active_humans())
    {
        id = player getentitynumber();
        kills = 0;
        damage = 0;

        if (isdefined(level.mwx_surv.playerkills[id]))
            kills = level.mwx_surv.playerkills[id];

        if (isdefined(level.mwx_surv.damagetaken[id]))
            damage = level.mwx_surv.damagetaken[id];

        money = mwx_surv_wave_reward(coop, wave, kills, 0, 0, damage, seconds);
        mwx_surv_addmoney(player, money);

        if (!isdefined(level.mwx_surv.reward))
            level.mwx_surv.reward = [];
        level.mwx_surv.reward[id] = money;

        print("[survival] wave " + wave + " reward for " + player.name + ": " + money
            + " (" + kills + " kills, " + damage + " damage taken, " + seconds + " s)");
    }

    mwx_surv_hud();
}

// nobody stands still: no progress for 5 s = new goal, 15 s = respawn somewhere else (logged)
mwx_surv_police()
{
    state = mwx_surv_enemies();

    foreach (e in state.enemies)
    {
        if (!mwx_surv_alive(e))
            continue;

        if (!isdefined(e.mwx_surv_last_origin))
        {
            e.mwx_surv_last_origin = e.origin;
            e.mwx_surv_stuck = 0;
            continue;
        }

        if (distance(e.origin, e.mwx_surv_last_origin) < 32)
        {
            e.mwx_surv_stuck++;
        }
        else
        {
            e.mwx_surv_stuck = 0;
            e.mwx_surv_last_origin = e.origin;
        }

        // the think's goal: the nearest LIVING player, renewed every second (two players split the
        // enemies between them by distance)
        mwx_surv_set_goal(e, mwx_surv_nearest_player(e.origin));

        if (e.mwx_surv_stuck == 5)
        {
            print("[survival] enemy stuck 5 s, new goal");
        }

        if (e.mwx_surv_stuck >= 15)
        {
            e setorigin(mwx_surv_spawn_origin());
            e.mwx_surv_stuck = 0;
            e.mwx_surv_last_origin = e.origin;
            mwx_surv_set_goal(e, mwx_surv_nearest_player(e.origin));
            print("[survival] enemy stuck 15 s, respawned elsewhere");
        }
    }
}

// the team the humans are on (allies when nobody has spawned yet) and the team the enemies get
mwx_surv_human_team()
{
    foreach (player in mwx_surv_active_humans())
    {
        if (isdefined(player.pers["team"]) && player.pers["team"] != "spectator")
            return player.pers["team"];
    }

    return "allies";
}

mwx_surv_enemy_team()
{
    if (mwx_surv_human_team() == "axis")
        return "allies";

    return "axis";
}

// one of the enemy side's own spawn points, at least 800 units from every living player (the agents'
// first spawn is H1's own choice; this is for the bot backend and for an enemy that is stuck)
mwx_surv_spawn_origin()
{
    points = maps\mp\gametypes\_spawnlogic::getteamspawnpoints(mwx_surv_enemy_team());
    best = undefined;
    best_distance = -1;

    if (!isdefined(points) || points.size == 0)
        return mwxmodes_reachable(mwxmodes_sideorigin(mwx_surv_enemy_team()));

    for (attempt = 0; attempt < 12; attempt++)
    {
        candidate = points[randomint(points.size)].origin;
        nearest = mwx_surv_nearest_player(candidate);

        if (!isdefined(nearest))
            return candidate;

        d = distance(nearest.origin, candidate);
        if (d >= 800)
            return candidate;

        if (d > best_distance)
        {
            best_distance = d;
            best = candidate;
        }
    }

    return best;
}

mwx_surv_nearest_player(origin)
{
    best = undefined;
    best_distance = 999999;

    foreach (player in mwx_surv_humans())
    {
        if (!isdefined(player) || !isalive(player))
            continue;

        d = distance(origin, player.origin);

        if (d < best_distance)
        {
            best_distance = d;
            best = player;
        }
    }

    return best;
}

// --- the three stations -------------------------------------------------------------------------

// One crate per station at the humans' side: a mapper's survival_station_<key> entity wins, else a
// point 200/0/-200 units along the side, ground-traced (mwxmodes_reachable). The use prompt is H1's
// own use entity (script_model + tag_origin + makeusable), the same one the ammo cache and the
// engine's last-stand revive use: a spawned trigger_use has no bounds and never fires.
mwx_surv_stations_init()
{
    level.mwx_surv.stations = [];

    mwxmodes_init();
    side = mwxmodes_sideorigin(mwx_surv_human_team());
    forward = level.mwxmodes_mapcentre - side;

    if (distance(forward, (0, 0, 0)) < 1)
        forward = (1, 0, 0);
    else
        forward = vectornormalize(forward);

    right = (forward[1], -forward[0], 0);

    keys = mwx_surv_stations();
    index = 0;

    foreach (station in keys)
    {
        key = station[0];
        placed = getentarray("survival_station_" + key, "targetname");
        origin = undefined;

        if (isdefined(placed) && placed.size > 0)
        {
            origin = placed[0].origin;
        }
        else
        {
            offset = (index - 1) * 220;
            origin = mwxmodes_reachable(side + right * offset - forward * 160);
        }

        model = scripts\mp\mwx_era::role("survival_station");
        // the stock generic military case (the same model the MWR Dropzone crate uses)
        if (!isdefined(model) || model == "none")
            model = "com_plasticcase_green_big";

        crate = spawn("script_model", origin);
        crate setmodel(model);
        crate.angles = (0, 0, 0);

        // the use entity: one per station, for both players (H1's usable script_model pattern)
        trigger = spawn("script_model", origin + (0, 0, 20));
        trigger setmodel("tag_origin");
        trigger makeusable();
        trigger setCursorHint("HINT_NOICON");
        trigger sethintstring(&"MWX_SURV_USE");
        trigger thread mwx_surv_station_watch(key, station[1], station[2], trigger);

        entry = [];
        entry["key"] = key;
        entry["name"] = station[1];
        entry["unlock"] = station[2];
        entry["origin"] = origin;
        entry["crate"] = crate;
        entry["trigger"] = trigger;
        entry["open"] = 0;
        level.mwx_surv.stations[level.mwx_surv.stations.size] = entry;

        index++;
    }

    print("[survival] " + level.mwx_surv.stations.size + " stations placed");
}

mwx_surv_unlock_station(key)
{
    if (!isdefined(key) || key == "")
        return;

    // GSC arrays are values: a foreach copy keeps nothing, the entry itself has to be written
    for (i = 0; i < level.mwx_surv.stations.size; i++)
    {
        if (level.mwx_surv.stations[i]["key"] == key && !level.mwx_surv.stations[i]["open"])
        {
            level.mwx_surv.stations[i]["open"] = 1;
            print("[survival] station " + key + " opened (end of wave " + level.mwx_surv.wave + ")");
        }
    }

    mwx_surv_hud();
}

// a match that starts at a later wave (mwx_surv_startwave) starts with every station the waves
// before it opened: the CSV's unlock is the wave whose END opens a station
mwx_surv_unlock_until(wave)
{
    foreach (station in mwx_surv_stations())
    {
        if (station[2] < wave)
            mwx_surv_unlock_station(station[0]);
    }
}

mwx_surv_station(key)
{
    foreach (station in level.mwx_surv.stations)
    {
        if (station["key"] == key)
            return station;
    }

    return undefined;
}

mwx_surv_station_watch(key, namekey, unlock, trigger)
{
    level endon("game_ended");

    for (;;)
    {
        trigger waittill("trigger", player);

        if (!isdefined(player) || isbot(player))
            continue;

        station = mwx_surv_station(key);

        if (!isdefined(station) || !station["open"])
        {
            player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_STATION_LOCKED");
            continue;
        }

        // a downed partner at the crate: the use revives him (last stand)
        if (mwx_surv_tryrevive(player, mwx_surv_nearest_downed(player)))
            continue;

        mwx_surv_shop_open(station, player);
    }
}

mwx_surv_nearest_downed(player)
{
    best = undefined;
    best_distance = 999999;

    foreach (other in mwx_surv_humans())
    {
        if (!isdefined(other) || other == player)
            continue;

        id = other getentitynumber();

        if (!isdefined(level.mwx_surv.down[id]) || !level.mwx_surv.down[id])
            continue;

        d = distance(player.origin, other.origin);

        if (d < best_distance && d < 200)
        {
            best_distance = d;
            best = other;
        }
    }

    return best;
}

// --- the shop -----------------------------------------------------------------------------------

// The items of a station for the current era, in the reference's own order and at its own prices:
// the weapons station = an ammo refill + the era's guns by class; the equipment station = the
// reference's equipment armory; the air support station = its two killstreaks, the two friendly
// squads, its three perks and the credit share button. The Lua popup draws what GSC writes into
// mwx_shop_items and answers with mwx_shop_buy.
mwx_surv_shop_open(station, player)
{
    items = [];
    key = station["key"];

    if (key == "weapons")
    {
        // the reference's first armory row is the ammo refill (750)
        items[items.size] = ["ammo", mwx_surv_item_price("ammo"), "ammo"];

        // the price class is the era table's own weapon class
        foreach (slot in ["primary", "secondary"])
        {
            foreach (klass in scripts\mp\mwx_era_gunsets::mwx_era_gun_classes())
            {
                if (klass == "melee")
                    continue;

                refs = scripts\mp\mwx_era::list("guns_" + slot + "_" + klass);

                if (!isdefined(refs))
                    continue;

                foreach (ref in refs)
                    items[items.size] = [ref, mwx_surv_class_price(klass), "weapon"];
            }
        }
    }
    else if (key == "equipment")
    {
        // the reference's equipment armory, each item through the era's role for it (survival_data)
        foreach (entry in mwx_surv_equipment_items())
        {
            item = entry[0];
            role = entry[1];
            kind = entry[2];

            // an item the era (or the MP exe) has no ref for is not sold here
            if (role != "")
            {
                ref = scripts\mp\mwx_era::role(role);

                if (!isdefined(ref) || ref == "none" || ref == "")
                    continue;
            }

            // the self-revive is bought once (the reference: one to start with, more at the station)
            if (kind == "revive" && mwx_surv_selfrevives(player) >= 1)
                continue;

            items[items.size] = [item, mwx_surv_item_price(item), kind];
        }
    }
    else
    {
        // the air support station: killstreaks, friendly squads, perks and the credit share
        foreach (entry in mwx_surv_support_items())
        {
            item = entry[0];
            role = entry[1];
            kind = entry[2];

            if (role != "")
            {
                ref = scripts\mp\mwx_era::role(role);

                if (!isdefined(ref) || ref == "none" || ref == "")
                    continue;
            }

            items[items.size] = [item, mwx_surv_item_price(item), kind];
        }

        // the reference's credit share: 500 to the partner (CREDIT_SHARE_INCREMENT)
        if (mwx_surv_active_humans().size > 1)
            items[items.size] = ["share", mwx_surv_share_amount(), "share"];
    }

    if (items.size == 0)
    {
        player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHOP_EMPTY");
        return;
    }

    level.mwx_surv.shopbuy = "";
    level.mwx_surv.shopplayer = player;
    level.mwx_surv.shopstation = key;
    level.mwx_surv.shopitems = items;

    // the Lua popup: state + the list as one string "ref|price|kind;..."
    text = "";

    foreach (item in items)
    {
        if (text != "")
            text = text + ";";

        text = text + item[0] + "|" + item[1] + "|" + item[2];
    }

    setdvar("mwx_shop_items", text);
    setdvar("mwx_shop_title", station["name"]);
    setdvar("mwx_shop_money", mwx_surv_money(player));

    // which split-screen half opened it: the popup belongs on that controller. -1 = not a local split
    // screen (the two players of a split screen are two clients here, each with its own HUD root)
    half = -1;

    if (player issplitscreenplayer())
        half = 1;

    if (player issplitscreenplayerprimary())
        half = 0;

    setdvar("mwx_shop_player", half);

    setdvar("mwx_shop_open", 1);
    player playlocalsound(mwx_surv_sound_alias("share"));

    // two clients: only the client of the player who used the station opens the popup (a global
    // dvar opened it on both screens and the other player was stuck in a menu he did not ask for);
    // split screen stays one client and mwx_shop_player picks the half
    mwx_surv_shop_client_dvars(player);

    player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHOP_OPEN");

    // if the popup never answers (a Lua that could not build), the shop closes itself
    level thread mwx_surv_shop_timeout(player);
}

// "1" for the shopper's client, "0" for the others (and on close)
mwx_surv_shop_client_dvars(shopper)
{
    foreach (other in mwx_surv_active_humans())
    {
        if (isdefined(shopper) && other == shopper)
            other setclientdvar("mwx_shop_open_client", "1");
        else
            other setclientdvar("mwx_shop_open_client", "0");
    }
}

mwx_surv_shop_close()
{
    setdvar("mwx_shop_open", 0);
    setdvar("mwx_shop_buy", "");
    mwx_surv_shop_client_dvars(undefined);
}

mwx_surv_shop_timeout(player)
{
    level endon("game_ended");
    wait 30.0;

    if (getdvar("mwx_shop_open") == "1")
    {
        mwx_surv_shop_close();
        print("[survival] shop closed after 30 s without an answer");
    }
}

mwx_surv_class_price(klass)
{
    switch (klass)
    {
    case "pistol": return mwx_surv_price("pistol");
    case "smg": return mwx_surv_price("smg");
    case "shotgun": return mwx_surv_price("shotgun");
    case "sniper":
    case "marksman": return mwx_surv_price("sniper");
    case "lmg":
    case "heavy": return mwx_surv_price("lmg");
    case "launcher":
    case "special": return mwx_surv_price("launcher");
    }

    return mwx_surv_price("assault");
}

mwx_surv_weapon_price(weapon)
{
    // the class is in the name (h1_/h2_ refs follow the era tables): the price classes of MW3
    if (issubstr(weapon, "pistol") || issubstr(weapon, "usp") || issubstr(weapon, "beretta")
        || issubstr(weapon, "colt45") || issubstr(weapon, "deserteagle") || issubstr(weapon, "glock")
        || issubstr(weapon, "m9") || issubstr(weapon, "coltanaconda") || issubstr(weapon, "janpst"))
        return mwx_surv_price("pistol");

    if (issubstr(weapon, "smg") || issubstr(weapon, "mp5") || issubstr(weapon, "uzi")
        || issubstr(weapon, "p90") || issubstr(weapon, "kriss") || issubstr(weapon, "ak74u")
        || issubstr(weapon, "ump45") || issubstr(weapon, "skorpion") || issubstr(weapon, "mac10"))
        return mwx_surv_price("smg");

    if (issubstr(weapon, "sniper") || issubstr(weapon, "m40a3") || issubstr(weapon, "m21")
        || issubstr(weapon, "wa2000") || issubstr(weapon, "barrett") || issubstr(weapon, "cheytac")
        || issubstr(weapon, "dragunov") || issubstr(weapon, "remington700") || issubstr(weapon, "r700"))
        return mwx_surv_price("sniper");

    if (issubstr(weapon, "lmg") || issubstr(weapon, "m240") || issubstr(weapon, "mg4")
        || issubstr(weapon, "rpd") || issubstr(weapon, "sa80") || issubstr(weapon, "m60")
        || issubstr(weapon, "saw") || issubstr(weapon, "lmg"))
        return mwx_surv_price("lmg");

    if (issubstr(weapon, "shotgun") || issubstr(weapon, "spas") || issubstr(weapon, "aa12")
        || issubstr(weapon, "striker") || issubstr(weapon, "ranger") || issubstr(weapon, "m1014")
        || issubstr(weapon, "winchester") || issubstr(weapon, "model1887"))
        return mwx_surv_price("shotgun");

    if (issubstr(weapon, "rpg") || issubstr(weapon, "launcher") || issubstr(weapon, "at4"))
        return mwx_surv_price("launcher");

    return mwx_surv_price("assault");
}

// era hmw: the CAC's own equipment is the shop stock (the era has no list)
mwx_surv_default_equipment()
{
    return [ "h1_fraggrenade", "h1_flashgrenade", "h1_smokegrenade", "h1_c4", "h1_claymore" ];
}

// era hmw: the CAC's own guns are the shop stock (the era has no list)
mwx_surv_default_guns()
{
    return [ "h2_masada", "h2_ak47", "h2_m4", "h2_scar", "h2_m16", "h2_mp5k", "h2_ump45",
        "h2_p90", "h2_spas12", "h2_m40a3", "h2_wa2000", "h2_barrett", "h2_m240", "h2_mg4",
        "h2_m9", "h2_usp", "h2_deserteagle", "h2_colt45" ];
}

// the shop answers through the dvar mwx_shop_buy (the Lua popup sets it)
mwx_surv_shop_watch()
{
    level endon("game_ended");

    for (;;)
    {
        wait 0.1;

        buy = getdvar("mwx_shop_buy");

        if (buy == "")
            continue;

        mwx_surv_shop_close();

        player = level.mwx_surv.shopplayer;

        if (!isdefined(player) || !isplayer(player))
            continue;

        mwx_surv_buy(player, buy);
    }
}

mwx_surv_buy(player, ref)
{
    items = level.mwx_surv.shopitems;
    chosen = undefined;

    foreach (item in items)
    {
        if (item[0] == ref)
            chosen = item;
    }

    if (!isdefined(chosen))
        return;

    price = chosen[1];
    kind = chosen[2];

    // a purchase the player cannot use is refused before the money leaves (the reference's armory
    // checks can_give first: armour while armoured, a sentry over the limit)
    if (!mwx_surv_can_give(player, ref, kind))
    {
        player playlocalsound(mwx_surv_sound_alias("no_money"));
        player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHOP_HAVE");
        return;
    }

    // the credit share is the one item that moves money between the two players, not a purchase
    if (kind == "share")
    {
        mwx_surv_share_credits(player);
        player playlocalsound(mwx_surv_sound_alias("share"));
        setdvar("mwx_shop_money", mwx_surv_money(player));
        mwx_surv_hud();
        return;
    }

    if (!mwx_surv_spend(player, price))
    {
        player playlocalsound(mwx_surv_sound_alias("no_money"));
        player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHOP_NOMONEY");
        return;
    }

    if (kind == "weapon")
    {
        weapon = scripts\mp\mwx_era_gunsets::mwx_era_weaponname(ref);
        while (!player loadweapons(weapon))
            waitframe();

        player giveweapon(weapon);
        player switchtoweapon(weapon);
        player setweaponammoclip(weapon, weaponclipsize(weapon));
        player setweaponammostock(weapon, weaponclipsize(weapon) * 3);
    }
    else if (kind == "lethal")
    {
        weapon = scripts\mp\mwx_era_gunsets::mwx_era_weaponname(ref);
        player setlethalweapon(weapon);
        player giveweapon(weapon);
        player givemaxammo(weapon);
    }
    else if (kind == "tactical")
    {
        weapon = scripts\mp\mwx_era_gunsets::mwx_era_weaponname(ref);
        player settacticalweapon(weapon);
        player giveweapon(weapon);
        player givemaxammo(weapon);
    }
    else if (kind == "armor")
    {
        // the reference's body armour is 100 points on top of the 100 health
        player.maxhealth = 200;
        player.health = 200;
        player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_ARMOR");
    }
    else if (kind == "revive")
    {
        level.mwx_surv.selfrevive[player getentitynumber()] = 1;
    }
    else if (kind == "ammo")
    {
        weapon = player getcurrentweapon();
        player setweaponammoclip(weapon, weaponclipsize(weapon));
        player setweaponammostock(weapon, weaponclipsize(weapon) * 3);
    }
    else if (kind == "missile" || kind == "airstrike" || kind == "sentry")
    {
        // an H1 killstreak through the engine's own hardpoint path (the streak ref the era answers)
        streak = "";

        if (kind == "sentry")
            streak = scripts\mp\mwx_era::role("survival_airsupport_sentry");
        else if (kind == "missile")
            streak = scripts\mp\mwx_era::role("survival_airsupport_missile");
        else
            streak = scripts\mp\mwx_era::role("survival_airsupport_airstrike");

        if (isdefined(streak) && streak != "" && streak != "none")
        {
            player thread maps\mp\gametypes\_hardpoints::givehardpoint(streak, 1);
            print("[survival] " + player.name + " bought " + kind + " (" + streak + ")");
        }
    }
    else if (kind == "ally_delta" || kind == "ally_riot")
    {
        count = mwx_surv_ally_count(kind);
        type = "friendly_support_delta";

        if (kind == "ally_riot")
            type = "friendly_support_riotshield";

        level thread mwx_surv_spawn_squad(player, type, count);
        print("[survival] " + player.name + " bought " + count + " " + type);
    }
    else if (kind == "perk")
    {
        perk = scripts\mp\mwx_era::role("survival_perk_fastreload");

        if (ref == "specialty_bulletaccuracy")
            perk = scripts\mp\mwx_era::role("survival_perk_steadyaim");
        else if (ref == "specialty_longersprint")
            perk = scripts\mp\mwx_era::role("survival_perk_longersprint");

        if (isdefined(perk) && perk != "" && perk != "none")
        {
            // an extra perk goes on after the spawn (AGENTS.md: giveperk(perk, 0) after spawn)
            player giveperk(perk, 0);
            print("[survival] " + player.name + " bought the perk " + perk);
        }
    }

    player playlocalsound(mwx_surv_sound_alias("purchase"));
    player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHOP_BOUGHT");
    setdvar("mwx_shop_money", mwx_surv_money(player));
    mwx_surv_hud();
}

// the reference's armory asks can_give before it takes the money: armour while already armoured, a
// sentry over the limit, a weapon the player already carries
mwx_surv_can_give(player, ref, kind)
{
    if (kind == "armor")
    {
        if (player.maxhealth > 100)
            return 0;
    }
    else if (kind == "sentry")
    {
        limit = mwx_surv_item_max("sentry");

        if (limit > 0 && mwx_surv_sentries(player) >= limit)
            return 0;
    }

    return 1;
}

// the sentries this player has standing (the streak spawns them as sentry entities)
mwx_surv_sentries(player)
{
    count = 0;
    sentries = getentarray("sentry", "classname");

    if (!isdefined(sentries))
        return 0;

    foreach (sentry in sentries)
    {
        if (isdefined(sentry.owner) && sentry.owner == player)
            count++;
    }

    return count;
}

// the reference's credit share: 500 from the buyer to the other player, and the receiver gets 10%
// more than the giver pays (CREDIT_SHARE_BONUS)
mwx_surv_share_credits(player)
{
    amount = mwx_surv_share_amount();

    if (mwx_surv_money(player) < amount)
    {
        player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHOP_NOMONEY");
        return;
    }

    partner = undefined;

    foreach (other in mwx_surv_active_humans())
    {
        if (other != player)
        {
            partner = other;
            break;
        }
    }

    if (!isdefined(partner))
        return;

    mwx_surv_spend(player, amount);
    mwx_surv_addmoney(partner, int(amount * (1 + mwx_surv_share_bonus())));
    partner maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHARE_RECEIVED");
    player maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_SHARE_SENT");
    print("[survival] " + player.name + " shared " + amount + " with " + partner.name);
}

// --- HUD (the Lua draws it; no iprintln) ---------------------------------------------------------

mwx_surv_hud()
{
    state = level.mwx_surv.state;
    wave = level.mwx_surv.wave;
    total = level.mwx_surv.wavecount;

    if (!isdefined(total))
        total = 0;

    // the wave's own clock (the reference's SO_SURVIVAL_WAVE_TIME / SO_SURVIVAL_SURVIVE_TIME)
    elapsed = 0;

    if (state == "wave" && isdefined(level.mwx_surv.wavestart) && level.mwx_surv.wavestart > 0)
        elapsed = int((gettime() - level.mwx_surv.wavestart) / 1000);

    // "state|wave|total|enemies|timer|summary|elapsed"
    text = state + "|" + wave + "|" + total + "|" + mwx_surv_count_alive() + "|" + level.mwx_surv.timer
        + "|" + level.mwx_surv.summary + "|" + elapsed;

    setdvar("mwx_surv_hud", text);

    // one money dvar per split-screen half (the client number is the half) ...
    index = 0;

    foreach (player in mwx_surv_humans())
    {
        if (index > 1)
            break;

        setdvar("mwx_surv_money_" + index, mwx_surv_money(player));
        index++;
    }

    // ... and one per client: this splitscreen runs two clients, each with its own HUD root and the
    // same index 0, so the shared dvar above would show player 1's money on both screens. The same
    // per-client dvars carry the wave's reward, the armour and whether the partner is down.
    foreach (player in mwx_surv_active_humans())
    {
        if (!isdefined(player.pers["team"]) || player.pers["team"] == "spectator")
            continue;

        id = player getentitynumber();

        player setclientdvar("mwx_surv_money", mwx_surv_money(player));

        if (isdefined(level.mwx_surv.reward) && isdefined(level.mwx_surv.reward[id]))
            player setclientdvar("mwx_surv_reward", level.mwx_surv.reward[id]);
        else
            player setclientdvar("mwx_surv_reward", 0);

        if (isdefined(player.maxhealth) && player.maxhealth > 100)
            player setclientdvar("mwx_surv_armor", int(player.health));
        else
            player setclientdvar("mwx_surv_armor", 0);

        if (mwx_surv_partner_down(player))
            player setclientdvar("mwx_surv_partnerdown", 1);
        else
            player setclientdvar("mwx_surv_partnerdown", 0);
    }
}

// is another human down (the reference's partner revive prompt)?
mwx_surv_partner_down(player)
{
    foreach (other in mwx_surv_active_humans())
    {
        if (other == player)
            continue;

        id = other getentitynumber();

        if (isalive(other) && isdefined(other.inlaststand) && other.inlaststand)
            return 1;

        if (isdefined(level.mwx_surv.down[id]) && level.mwx_surv.down[id])
            return 1;
    }

    return 0;
}

mwx_surv_hud_loop()
{
    level endon("game_ended");

    for (;;)
    {
        mwx_surv_hud();

        // both players down is the defeat in every state, not only while enemies are alive (a
        // martyrdom grenade in the break killed the pair and the wave loop never looked again)
        if (level.mwx_surv.state == "wave" || level.mwx_surv.state == "cleared"
            || level.mwx_surv.state == "break")
        {
            if (mwx_surv_all_down())
            {
                mwx_surv_end("defeat");
                return;
            }
        }

        wait 1.0;
    }
}

// --- end ----------------------------------------------------------------------------------------

mwx_surv_end(result)
{
    // the wave loop and the HUD loop can both see the defeat: the first one wins
    if (level.mwx_surv.state == "end")
        return;

    level.mwx_surv.state = "end";
    text = "DEFEAT";
    if (result == "victory")
        text = "VICTORY";

    level.mwx_surv.summary = text + " - WAVE " + level.mwx_surv.wave + ", "
        + level.mwx_surv.kills + " KILLS";
    mwx_surv_hud();

    if (result == "victory")
        mwx_surv_sound("victory");
    else
        mwx_surv_sound("defeat");

    // teardown: no shop and no stale HUD in the next match
    setdvar("mwx_shop_open", "0");
    setdvar("mwx_shop_open_client", "0");
    setdvar("mwx_shop_buy", "");

    wait 5.0;

    winner = "allies";
    level thread maps\mp\gametypes\_gamelogic::endgame(winner, game["end_reason"]["game_ended"]);
}
