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
    // the bots keep their weapons: with fire off both teams stand on the flag and it stays contested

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

    // a round can end by elimination before anyone reaches the flag, so watch several rounds; the wins
    // are game["roundsWon"], the mode has no team score of its own
    test_step("a bot goes to the flag and a round is won");
    near = 0;
    won = 0;
    waited = 0;
    while (waited < 240 && (!near || !won))
    {
        if (isdefined(level.ar_flag) && test_bots_near_flag() > 0)
            near = 1;
        if (game["roundsWon"]["allies"] + game["roundsWon"]["axis"] > 0)
            won = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_log("rounds won allies " + game["roundsWon"]["allies"] + ", axis " + game["roundsWon"]["axis"]);
    test_assert(near, "a bot reached the flag", "1", near);
    test_assert(won, "a round was won", "1", won);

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
