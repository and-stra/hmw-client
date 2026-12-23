// MWX test: Arena with bots (BOT-BLOCK, 23 Dec 2026).
//
// A neutral flag appears at the map centre (scr_arena_flagtime, 15 s here) and holding it for 3 s wins
// the round. Bots ignored it before mwx_bots_arena.gsc. This test lets the mode do the work: the flag
// has to appear, a bot has to be near it, and a round has to be won.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("our arena think is installed");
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

    test_step("the neutral flag appears");
    flag = 0;
    waited = 0;
    while (waited < 120 && !flag)
    {
        if (isdefined(level.ar_flag))
            flag = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(flag, "the arena flag spawned", "1", flag);

    test_step("a bot goes to the flag");
    near = 0;
    waited = 0;
    while (waited < 60 && !near)
    {
        near = test_bots_near_flag();
        wait 1;
        waited = waited + 1;
    }
    test_log("bots within 400 of the flag: " + test_bots_near_flag());
    test_assert(near > 0, "a bot reached the flag", ">0", near);

    test_step("the round is won");
    won = 0;
    waited = 0;
    while (waited < 90 && !won)
    {
        if (game["teamScores"]["allies"] > 0 || game["teamScores"]["axis"] > 0)
            won = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("allies " + game["teamScores"]["allies"] + ", axis " + game["teamScores"]["axis"]);
    test_assert(won, "a team scored", ">0", game["teamScores"]["allies"] + game["teamScores"]["axis"]);

    test_done(1);
}

test_bots_near_flag()
{
    n = 0;
    if (!isdefined(level.ar_flagorigin))
        return 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (distance(player.origin, level.ar_flagorigin) <= 400)
            n++;
    }
    return n;
}
