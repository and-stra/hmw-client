// MWX probe: the survival agent's hands in a running match (25 Dec 2026).
//
// Loaded with the level in a -mwx-test run when the dvar `mwx_test` names it
// (`+set mwx_test survhelp`), then called through the debug RPC
//   g.py rpc 2 gsc_eval '{"call": "mwx/tests/survhelp::state"}'
// The runtime gsc_eval compile is unreliable (backlog: runtime gsc_eval load), so every probe here is
// a plain function of this file with no arguments: arguments arrive through the dvars mwx_probe_*.
// main() is empty: this is not a test, nothing asserts.

#include maps\mp\gametypes\_mwx_modes;
#include scripts\mp\survival_enemy;

main()
{
}

// the mode's state, one line
state()
{
    s = level.mwx_surv;

    if (!isdefined(s))
        return "no mwx_surv, gametype " + level.gametype;

    h = level.players[0];

    if (!isdefined(h))
        return "state=" + s.state + " wave=" + s.wave + " no player";

    return "backend=" + s.backend + " state=" + s.state + " wave=" + s.wave + " timer=" + s.timer
        + " kills=" + s.kills + " spawned=" + s.spawned + " alive=" + mwx_surv_count_alive()
        + " stations=" + s.stations.size + " team=" + h.pers["team"] + " hp=" + h.health
        + " money=" + maps\mp\gametypes\survival::mwx_surv_money(h);
}

// every player: number, name, team, bot, alive, health, money, origin
players()
{
    text = "";

    foreach (p in level.players)
    {
        if (!isdefined(p))
            continue;

        money = -1;
        if (isdefined(level.mwx_surv))
            money = maps\mp\gametypes\survival::mwx_surv_money(p);

        text = text + p getentitynumber() + " " + p.name + " team=" + p.pers["team"] + " bot=" + isbot(p)
            + " alive=" + isalive(p) + " hp=" + p.health + " money=" + money + " at " + p.origin
            + " spawned=" + (isdefined(p.hasspawned) ? p.hasspawned : 0) + "~";
    }

    return text;
}

// the enemies: number, alive, health, weapon, distance to player 0
list()
{
    h = level.players[0];
    text = "";
    n = 0;

    foreach (e in level.agentarray)
    {
        if (!isdefined(e.isactive) || !e.isactive)
            continue;

        n++;
        text = text + e getentitynumber() + " alive=" + isalive(e) + " hp=" + e.health + " team=" + e.team
            + " model=" + e.model + " " + e getcurrentweapon() + " d=" + int(distance(e.origin, h.origin))
            + " at " + e.origin + "~";
    }

    return "agents=" + n + "~" + text;
}

// the three stations: key, open, origin, distance to player 0, ground under it
stations()
{
    h = level.players[0];
    text = "";

    foreach (st in level.mwx_surv.stations)
    {
        o = st["origin"];
        text = text + st["key"] + " open=" + st["open"] + " at " + o + " d=" + int(distance(o, h.origin))
            + " ground=" + bullettracepassed(o + (0, 0, 64), o - (0, 0, 512), 0, undefined)
            + " inside=" + maps\mp\gametypes\_mwx_modes::mwxmodes_isinside(o) + "~";
    }

    return text;
}

// spawn mwx_probe_count enemies of the type in mwx_probe_type (survival_data.gsc's names)
spawn_type()
{
    type = getdvar("mwx_probe_type");
    count = getdvarint("mwx_probe_count");

    if (count < 1)
        count = 1;

    n = 0;

    for (i = 0; i < count; i++)
    {
        e = mwx_surv_spawn(type, maps\mp\gametypes\survival::mwx_surv_spawn_origin(), (0, randomint(360), 0),
            maps\mp\gametypes\survival::mwx_surv_enemy_team(), 1.0);

        if (isdefined(e))
            n++;
        else
            break;

        wait 0.5;
    }

    return type + ": spawned " + n + " of " + count + ", alive=" + mwx_surv_count_alive();
}

// open a station's shop for player 0 (mwx_probe_key = weapons|equipment|support)
shop_open()
{
    key = getdvar("mwx_probe_key");
    st = maps\mp\gametypes\survival::mwx_surv_station(key);

    if (!isdefined(st))
        return "no station " + key;

    maps\mp\gametypes\survival::mwx_surv_shop_open(st, level.players[0]);

    return "shop " + key + " open=" + getdvar("mwx_shop_open") + " items=" + level.mwx_surv.shopitems.size
        + " money=" + maps\mp\gametypes\survival::mwx_surv_money(level.players[0])
        + " title=" + getdvar("mwx_shop_title") + " list=" + getdvar("mwx_shop_items");
}

// the answer the Lua popup gives (mwx_probe_buy = a ref of the list)
shop_buy()
{
    setdvar("mwx_shop_buy", getdvar("mwx_probe_buy"));
    wait 0.5;

    h = level.players[0];

    return "money=" + maps\mp\gametypes\survival::mwx_surv_money(h) + " open=" + getdvar("mwx_shop_open")
        + " weapon=" + h getcurrentweapon() + " has=" + h hasweapon(getdvar("mwx_probe_buy"));
}

// mwx_probe_money: set player 0's money
set_money()
{
    h = level.players[0];
    level.mwx_surv.money[h getentitynumber()] = getdvarint("mwx_probe_money");
    return "money=" + maps\mp\gametypes\survival::mwx_surv_money(h);
}

// mwx_probe_damage: hit player 0 (last stand / revive probe)
hurt()
{
    h = level.players[0];
    h dodamage(getdvarint("mwx_probe_damage"), h.origin + (0, 0, 40), level.agentarray[0], level.agentarray[0],
        "MOD_RIFLE_BULLET");

    return "hp=" + h.health + " inlaststand=" + (isdefined(h.inlaststand) ? h.inlaststand : 0);
}

// who is down, who is in last stand, where the revive markers are
downed()
{
    text = "";

    foreach (p in level.players)
    {
        if (!isdefined(p) || isbot(p))
            continue;

        id = p getentitynumber();
        text = text + p.name + " alive=" + isalive(p) + " laststand=" + (isdefined(p.inlaststand) ? p.inlaststand : 0)
            + " down=" + (isdefined(level.mwx_surv.down[id]) ? level.mwx_surv.down[id] : 0)
            + " marker=" + isdefined(level.mwx_surv.downmarker[id])
            + " selfrevive=" + maps\mp\gametypes\survival::mwx_surv_selfrevives(p) + "~";
    }

    return text;
}

// kill every living enemy (the wave clear)
kill_all()
{
    h = level.players[0];
    n = 0;

    foreach (e in level.agentarray)
    {
        if (isdefined(e.isactive) && e.isactive && isalive(e))
        {
            e dodamage(5000, e.origin + (0, 0, 40), h, h, "MOD_RIFLE_BULLET", h getcurrentweapon());
            n++;
        }
    }

    return "killed " + n;
}

// the enemy types and the shop stock of the running era (the shop follows it)
era_shop()
{
    text = "";
    guns = scripts\mp\mwx_era_gunsets::mwx_era_guns("primary");

    foreach (g in guns)
        text = text + g + " ";

    return "era=" + getdvar("mwx_era") + " primary=" + guns.size + ": " + text
        + " | easy=" + scripts\mp\mwx_era::role("survival_weapon_easy")
        + " jug=" + scripts\mp\mwx_era::role("survival_weapon_juggernaut");
}

// the map: name, the players' side, the enemy side, the enemy spawn points
mapinfo()
{
    points = maps\mp\gametypes\_spawnlogic::getteamspawnpoints(maps\mp\gametypes\survival::mwx_surv_enemy_team());
    count = 0;

    if (isdefined(points))
        count = points.size;

    return "map=" + getdvar("mapname") + " allies=" + game["allies"] + " axis=" + game["axis"]
        + " human=" + maps\mp\gametypes\survival::mwx_surv_human_team()
        + " enemy=" + maps\mp\gametypes\survival::mwx_surv_enemy_team()
        + " enemyspawns=" + count + " centre=" + level.mwxmodes_mapcentre;
}
