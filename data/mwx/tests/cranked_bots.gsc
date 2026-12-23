// MWX test: Cranked with bots (BOT-BLOCK, 23 Dec 2026).
//
// The mode puts a 30 s fuse on whoever kills; when it runs out the player explodes, and a kill resets
// it. mwx_bots_cranked.gsc makes a bot run at the nearest enemy while the fuse is short. This test
// checks the two things that can be observed without touching a player: a bot gets cranked at all
// (the mechanic applies to bots) and the mode scores.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("our cranked think is installed");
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

    test_step("a bot gets cranked");
    cranked = 0;
    waited = 0;
    while (waited < 150 && !cranked)
    {
        cranked = test_cranked_bots();
        wait 1;
        waited = waited + 1;
    }
    test_log("bots cranked now " + test_cranked_bots());
    test_assert(cranked > 0, "a bot was cranked", ">0", cranked);

    test_step("the mode scores");
    scored = 0;
    waited = 0;
    while (waited < 120 && !scored)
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

test_cranked_bots()
{
    n = 0;
    foreach (player in level.players)
    {
        if (isai(player) && isalive(player) && isdefined(player.cranked))
            n++;
    }
    return n;
}
