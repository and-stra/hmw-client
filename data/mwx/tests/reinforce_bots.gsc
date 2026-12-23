// MWX test: Reinforce with bots (BOT-BLOCK, 23 Dec 2026).
//
// One neutral flag at the map centre; taking it respawns your dead teammates, and a wipe wins the
// round. Bots ignored it before mwx_bots_reinforce.gsc. The gate is the flag itself: it has to change
// hands (level.rf_owner becomes a team), which only happens when somebody stands in it.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("our reinforce think is installed");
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

    test_step("the neutral flag is up");
    flag = 0;
    waited = 0;
    while (waited < 90 && !flag)
    {
        if (isdefined(level.rf_flag))
            flag = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(flag, "the reinforce flag spawned", "1", flag);

    test_step("a bot takes the flag");
    owner = "neutral";
    waited = 0;
    while (waited < 150 && owner == "neutral")
    {
        if (isdefined(level.rf_owner))
            owner = level.rf_owner;
        wait 1;
        waited = waited + 1;
    }
    test_log("flag owner " + owner);
    test_assert(owner != "neutral", "the flag changed hands", "a team", owner);

    test_done(1);
}
