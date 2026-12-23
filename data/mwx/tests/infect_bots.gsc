// MWX test: Infected with bots (BOT-BLOCK B3, 23 Dec 2026).
//
// The mode is ours and H1 has no bot script for it: before mwx_bots_infect.gsc every bot kept the
// war think, so an infected (no gun) walked into fights and never chased a survivor - nobody got
// infected and the axis score stayed 0. This test lets the mode do the work: the first infected is
// chosen by the gametype, then a bot has to infect a survivor (axis team grows) or a team has to
// score. The test never moves a player and never kills anyone itself.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("our infect think is installed");
    installed = 0;
    waited = 0;
    while (waited < 30 && !installed)
    {
        if (isdefined(level.bot_funcs) && isdefined(level.bot_funcs["gametype_think"]))
            installed = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(installed, "gametype_think is installed", "1", installed);

    test_step("the gametype picks the first infected");
    first = 0;
    waited = 0;
    while (waited < 60 && !first)
    {
        if (isdefined(level.infect_chosefirstinfected) && level.infect_chosefirstinfected)
            first = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(first, "first infected chosen", "1", first);

    axisbefore = test_count_team("axis");
    test_log("axis at start " + axisbefore + " of " + test_count_players());

    test_step("a bot infects a survivor (the axis team grows)");
    grew = 0;
    waited = 0;
    while (waited < 150 && !grew)
    {
        if (test_count_team("axis") > axisbefore)
            grew = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("axis now " + test_count_team("axis") + " of " + test_count_players());
    test_assert(grew, "a survivor became infected", ">0", test_count_team("axis") - axisbefore);

    test_step("the mode scores");
    scored = 0;
    waited = 0;
    while (waited < 60 && !scored)
    {
        if (game["teamScores"]["allies"] > 0 || game["teamScores"]["axis"] > 0)
            scored = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("allies " + game["teamScores"]["allies"] + ", axis " + game["teamScores"]["axis"]);
    test_assert(scored, "a team scored", ">0", game["teamScores"]["allies"] + game["teamScores"]["axis"]);

    test_done(1);
}

test_count_team(team)
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || player.team != team)
            continue;
        n++;
    }
    return n;
}

test_count_players()
{
    n = 0;
    foreach (player in level.players)
        n++;
    return n;
}
