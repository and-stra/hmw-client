// MWX game mode test helpers (see docs/testing.md).
//
// Test scripts #include this file and report through mwx_event(); the MCP bridge collects the
// events and builds the summary (passed / failed / failures).

mwx_test_escape(value)
{
    if (!isdefined(value))
        return "";

    text = "" + value;
    result = "";

    for (index = 0; index < text.size; index++)
    {
        character = getsubstr(text, index, index + 1);
        if (character == "\"" || character == "\\")
            result = result + "\\" + character;
        else if (character == "\n" || character == "\r" || character == "\t")
            result = result + " ";
        else
            result = result + character;
    }

    return result;
}

test_step(name)
{
    mwx_event("test_step", "{\"step\":\"" + mwx_test_escape(name) + "\"}", "test");
    mwx_test_log("step: " + name);
}

test_log(text)
{
    mwx_test_log("" + text);
}

// asks the test runner (MCP run_test / tools) to run a console command on this server, e.g.
// test_command("spawnBot 1") for a late joiner. The runner watches the event stream.
test_command(command)
{
    mwx_event("test_action", "{\"command\":\"" + mwx_test_escape(command) + "\"}", "test");
    mwx_test_log("command: " + command);
}

test_assert(condition, name, expected, actual)
{
    ok = 0;
    if (isdefined(condition) && condition)
        ok = 1;

    mwx_event("test_assert", "{\"ok\":" + ok +
        ",\"name\":\"" + mwx_test_escape(name) +
        "\",\"expected\":\"" + mwx_test_escape(expected) +
        "\",\"actual\":\"" + mwx_test_escape(actual) + "\"}", "test");

    mwx_test_log((ok ? "PASS " : "FAIL ") + name + " (expected " + expected + ", got " + actual + ")");
    return ok;
}

test_done(ok)
{
    mwx_event("test_done", "{\"ok\":" + (ok ? 1 : 0) + "}", "test");
    mwx_test_log("done");
}

// ---- shared helpers ---------------------------------------------------------------------------

test_has_perk(player, perk)
{
    if (isdefined(player.perks[perk]) && player.perks[perk])
        return 1;

    return 0;
}

// ---- era roles (ERA-CONTRACT E5b) -------------------------------------------------------------
// A test names the ROLE a mode uses, never the gun of one era: era hmw answers today's gun, era mwr
// and era mw2 their own. "none" = this era has no such item and the mode works without it.

test_role(role)
{
    ref = scripts\mp\mwx_era::role(role);
    if (!isdefined(ref))
        return "none";
    return ref;
}

// the full engine name of the weapon the player carries for `role` ("none" when it has none)
test_role_weapon(player, role)
{
    ref = test_role(role);
    if (ref == "none")
        return "none";

    foreach (weapon in player getweaponslistall())
    {
        if (issubstr(weapon, ref))
            return weapon;
    }

    return "none";
}

test_player_names()
{
    names = [];
    foreach (player in level.players)
        names[names.size] = player.name;

    return names;
}

test_contains_name(names, name)
{
    foreach (entry in names)
    {
        if (entry == name)
            return 1;
    }

    return 0;
}

// first player on `team` whose name is not in `names` (a late joiner)
test_find_new_player(names, team)
{
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || player.team != team)
            continue;

        if (!test_contains_name(names, player.name))
            return player;
    }

    return undefined;
}

// waits until at least `count` players are on a team (spawned into the match)
test_wait_players(count, timeout)
{
    waited = 0;
    while (waited < timeout)
    {
        players = 0;
        foreach (player in level.players)
        {
            if (isdefined(player.team) && (player.team == "allies" || player.team == "axis") && isalive(player))
                players++;
        }

        if (players >= count)
            return players;

        wait 0.5;
        waited = waited + 0.5;
    }

    return 0;
}

// QUEUE-19: a listen host stays a spectator because nothing answers the team + class menus. Do what
// the menus do, in order: join a team (_menus::setteam -> addtoteam + waitforclassselect), then send
// the class select the UI sends (`luinotifyserver "class_select", <class>`) - istestclient() (the
// -mwx-test client) then takes the class name as-is and setteam spawns. Returns the host or undefined.
// main() runs on the level entity, so the host is the first non-bot player (a listen client).
test_find_host()
{
    foreach (player in level.players)
    {
        if (!isdefined(player) || isbot(player))
            continue;

        return player;
    }

    return undefined;
}

test_spawn_host(team, class)
{
    // the test script runs at map start, before the client is in level.players
    host = undefined;
    waited = 0;
    while (!isdefined(host) && waited < 30)
    {
        host = test_find_host();
        if (!isdefined(host))
        {
            wait 0.25;
            waited = waited + 0.25;
        }
    }

    if (!isdefined(host))
        return undefined;

    if (!isdefined(team))
        team = "allies";
    if (!isdefined(class))
        class = "class0";

    if (!isdefined(host.pers["team"]) || host.pers["team"] == "spectator" || !isdefined(host.pers["class"]))
    {
        host thread maps\mp\gametypes\_menus::setteam(team);
        wait 0.5;
        host notify("luinotifyserver", "class_select", class);
    }

    // the team/class menus are LUI popups; the menu scripts close them by clearing this omnvar
    // (_menus::watchforclasschange does the same after a class select)
    host setclientomnvar("ui_options_menu", 0);
    host setclientomnvar("ui_team_selected", team == "axis" ? 1 : 2);

    waited = 0;
    while (waited < 30)
    {
        if (isalive(host) && isdefined(host.team) && (host.team == "allies" || host.team == "axis"))
            return host;

        wait 0.25;
        waited = waited + 0.25;
    }

    return undefined;
}

test_alive_on_team(team)
{
    count = 0;
    foreach (player in level.players)
    {
        if (isdefined(player.team) && player.team == team && isalive(player))
            count++;
    }

    return count;
}

// Bots kill each other between the test's own kills, which makes survivor/lives counts flaky
// (slasher "one survivor left" got 0, oic ended with 2 alive). Hold every bot's targeting/firing
// for a phase that counts players; the test's own kills use dodamage and still work.
test_hold_bots()
{
    level.mwx_test_held = [];

    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isbot(player))
            continue;

        player.ignoreall = 1;
        player allowfire(0);
        level.mwx_test_held[level.mwx_test_held.size] = player;
    }
}

test_release_bots()
{
    if (!isdefined(level.mwx_test_held))
        return;

    foreach (player in level.mwx_test_held)
    {
        if (!isdefined(player))
            continue;

        player.ignoreall = 0;
        player allowfire(1);
    }

    level.mwx_test_held = undefined;
}

// kills `victim` and attributes the kill to `attacker` (the third dodamage argument; a two argument
// dodamage credits the world instead)
test_kill(victim, attacker, weapon)
{
    if (!isdefined(attacker))
        attacker = victim;

    victim dodamage(1000, victim.origin, attacker, attacker, "MOD_RIFLE_BULLET", weapon);
}
