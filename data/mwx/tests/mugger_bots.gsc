// MWX test: Mugger with bots (BOT-BLOCK, 23 Dec 2026).
//
// The score is the tags: a killed player drops one, whoever walks within 90 units banks it
// (player.mugger_banked). Bots only killed before mwx_bots_mugger.gsc - the CLEAN matrix run scored
// 15, kills only, and mugger.gsc itself carries "test hook: bots do not walk to tags on their own".
// This test lets the mode do the work: a tag has to drop and a BOT has to bank it.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("our mugger think is installed");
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

    test_step("a bot banks a tag");
    banked = 0;
    waited = 0;
    while (waited < 150 && !banked)
    {
        banked = test_bots_banked();
        wait 1;
        waited = waited + 1;
    }
    test_log("bots with banked tags " + banked);
    test_assert(banked > 0, "a bot banked a tag", ">0", banked);

    test_done(1);
}

test_tag_count()
{
    n = 0;
    if (isdefined(level.mugger_tags))
    {
        foreach (guid, data in level.mugger_tags)
        {
            if (isdefined(data) && isdefined(data.tag))
                n++;
        }
    }
    return n;
}

test_bots_banked()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player))
            continue;
        if (isdefined(player.mugger_banked) && player.mugger_banked > 0)
            n++;
    }
    return n;
}
