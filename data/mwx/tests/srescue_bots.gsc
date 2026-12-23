// MWX test: Search & Rescue with bots (BOT-BLOCK, 23 Dec 2026).
//
// A killed player drops a tag for 25 s; a teammate who reaches it revives him in the same round. Bots
// let their teammates stay dead before mwx_bots_srescue.gsc. The gate: a tag has to drop, and then a
// bot has to revive someone (the gametype notifies `sr_tag_revived`).

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("our srescue think is installed");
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

    test_step("a tag drops");
    dropped = 0;
    waited = 0;
    while (waited < 150 && !dropped)
    {
        if (test_tag_count() > 0)
            dropped = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("tags on the ground now " + test_tag_count());
    test_assert(dropped, "a tag dropped", ">0", test_tag_count());

    test_step("a bot revives a teammate");
    revived = 0;
    level.mwx_test_revived = 0;
    level thread test_watch_revive();
    waited = 0;
    while (waited < 150 && !revived)
    {
        if (level.mwx_test_revived > 0)
            revived = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("revives seen " + level.mwx_test_revived);
    test_assert(revived, "a bot revived a teammate", ">0", level.mwx_test_revived);

    test_done(1);
}

test_watch_revive()
{
    level endon("game_ended");
    level waittill("sr_tag_revived");
    level.mwx_test_revived = level.mwx_test_revived + 1;
}

test_tag_count()
{
    n = 0;
    if (isdefined(level.sr_tags))
    {
        foreach (guid, data in level.sr_tags)
        {
            if (isdefined(data) && isdefined(data.tag))
                n++;
        }
    }
    return n;
}
