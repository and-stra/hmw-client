// MWX test: Mad Props with bots (DAY3-MODES, 23 Dec 2026).
//
// Same hodgepodge 9 with scr_game_madprops 1: the props (defenders) hunt the soldiers. mwx_bots_ph.gsc
// sends a prop bot at the nearest soldier and lets the soldier side sweep towards a prop. The gate is
// a prop bot closing in on a soldier - the mode's own objective, done by the bot.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("mad props is on and our think installed");
    installed = 0;
    waited = 0;
    while (waited < 40 && !installed)
    {
        if (isdefined(level.mwx_ph_bots))
            installed = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(installed, "the mwx ph bot think installed", "1", installed);
    test_assert(isdefined(level.madpropsmode) && level.madpropsmode == 1, "mad props mode", "1",
        isdefined(level.madpropsmode) ? level.madpropsmode : "undefined");

    test_step("a bot prop and a bot soldier");
    props = 0;
    soldiers = 0;
    waited = 0;
    while (waited < 60 && (props == 0 || soldiers == 0))
    {
        props = test_count_props();
        soldiers = test_count_soldiers();
        wait 1;
        waited = waited + 1;
    }
    test_log("bot props " + props + ", bot soldiers " + soldiers);
    test_assert(props > 0, "a bot got a prop model", ">0", props);
    test_assert(soldiers > 0, "a bot is a soldier", ">0", soldiers);

    test_step("a prop bot closes in on a soldier");
    near = 0;
    waited = 0;
    while (waited < 150 && !near)
    {
        near = test_props_near_soldiers(400);
        wait 1;
        waited = waited + 1;
    }
    test_log("prop bots within 400 of a soldier: " + near);
    test_assert(near > 0, "a prop bot reached a soldier", ">0", near);

    test_done(1);
}

test_count_props()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (isdefined(player.prop) && isdefined(player.prop.model))
            n++;
    }
    return n;
}

test_count_soldiers()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (isdefined(player.prop))
            continue;
        if (!isdefined(player.team) || !isdefined(game["attackers"]))
            continue;
        if (player.team == game["attackers"])
            n++;
    }
    return n;
}

// prop bots within `radius` of any living soldier bot
test_props_near_soldiers(radius)
{
    n = 0;
    foreach (prop in level.players)
    {
        if (!isai(prop) || !isalive(prop) || !isdefined(prop.prop))
            continue;

        foreach (soldier in level.players)
        {
            if (!isai(soldier) || !isalive(soldier) || soldier == prop)
                continue;
            if (isdefined(soldier.prop))
                continue;
            if (!isdefined(soldier.team) || !isdefined(game["attackers"]) || soldier.team != game["attackers"])
                continue;

            if (distance(prop.origin, soldier.origin) <= radius)
            {
                n++;
                break;
            }
        }
    }
    return n;
}
