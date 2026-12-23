// MWX test: Slasher with bots (DAY3-MODES, 23 Dec 2026).
//
// Slasher sets level.bot_ignore_personality = 1, which stopped the stock bot_war_think before its
// first update: the slasher bot stood in its spawn and the survivors never walked the hide goals that
// _hodgepodge::botmmlogic() gives them. mwx_bots_slasher.gsc runs the personality update and sends the
// slasher at the nearest survivor. Gates: a survivor bot holds a hide goal, and the slasher bot
// (when the slasher is an AI) takes a seek goal and closes in.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("our slasher think is installed");
    installed = 0;
    waited = 0;
    while (waited < 40 && !installed)
    {
        if (isdefined(level.mwx_slasher_bots))
            installed = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(installed, "the mwx slasher bot think installed", "1", installed);

    test_step("the slasher is chosen");
    chosen = 0;
    waited = 0;
    while (waited < 120 && !chosen)
    {
        if (isdefined(level.slasher))
            chosen = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(chosen, "slasher chosen", "1", chosen);

    if (!chosen)
    {
        test_done(0);
        return;
    }

    test_step("a survivor bot walks a hide goal");
    hiding = 0;
    waited = 0;
    while (waited < 90 && !hiding)
    {
        hiding = test_survivors_with_goal();
        wait 1;
        waited = waited + 1;
    }
    test_log("survivor bots with a critical goal: " + hiding);
    test_assert(hiding > 0, "a survivor bot took the mode's hide goal", ">0", hiding);

    test_step("the slasher bot seeks the survivors");
    if (!isai(level.slasher))
    {
        test_log("the slasher is not a bot (" + level.slasher.name + "), the seek rule is not exercised");
        test_done(1);
        return;
    }

    seeks = 0;
    waited = 0;
    while (waited < 60 && !seeks)
    {
        if (isdefined(level.mwx_slasher_seeks) && level.mwx_slasher_seeks > 0)
            seeks = level.mwx_slasher_seeks;
        wait 1;
        waited = waited + 1;
    }
    test_log("slasher seek goals: " + (isdefined(level.mwx_slasher_seeks) ? level.mwx_slasher_seeks : "undefined"));
    test_assert(seeks > 0, "the slasher bot took a seek goal", ">0", seeks);

    test_step("the slasher bot closes in on a survivor");
    closed = 0;
    killed = 0;
    startsurvivors = test_survivor_count();
    waited = 0;
    while (waited < 150 && !closed && !killed)
    {
        if (test_slasher_distance() <= 600)
            closed = 1;
        if (test_survivor_count() < startsurvivors)
            killed = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("slasher distance to the nearest survivor: " + test_slasher_distance() +
        ", survivors " + startsurvivors + " -> " + test_survivor_count());
    test_assert(closed || killed, "the slasher bot reached a survivor", ">0", (closed || killed));

    test_done(1);
}

test_survivors_with_goal()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (!isdefined(level.slasher) || !isdefined(player.team))
            continue;
        if (player.team == level.slasher.team)
            continue;
        if (isdefined(player.isslasher) && player.isslasher)
            continue;

        // botmmlogic's hide goal is a "critical" script goal
        if (player botgetscriptgoaltype() == "critical")
            n++;
    }
    return n;
}

test_survivor_count()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        if (isdefined(level.slasher) && player.team == level.slasher.team)
            continue;
        n++;
    }
    return n;
}

test_slasher_distance()
{
    best = 99999;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player) || !isdefined(level.slasher))
            continue;
        if (player.team == level.slasher.team)
            continue;

        d = distance(level.slasher.origin, player.origin);
        if (d < best)
            best = d;
    }
    return best;
}
