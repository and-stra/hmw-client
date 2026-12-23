// MWX test: Gridiron with bots. The bots must fetch the ball, carry it and score on their own - the
// gate of the mode (a team score > 0 without the test touching the ball).

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("bots install the gridiron think");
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

    test_step("a bot takes the ball");
    carried = 0;
    waited = 0;
    while (waited < 90 && !carried)
    {
        if (isdefined(level.gr_carrier) && isbot(level.gr_carrier))
            carried = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(carried, "a bot carried the ball", "1", carried);

    test_step("the bots score");
    scored = 0;
    waited = 0;
    while (waited < 180 && !scored)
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
