// MWX test: Hunted with bots (DAY-MODES, 23 Dec 2026). The gate of the mode: the crate has to come
// from the mode's own drop timer, and a bot has to walk to it and take the weapon - that is what
// hubotwatch() (hunted.gsc:525) is for. The test never drops a crate itself and never moves a bot.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 150);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("the bots are in the match");
    bots = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player) || !isdefined(player.team) || !isalive(player) || !isbot(player))
            continue;
        if (player.team == "allies" || player.team == "axis")
            bots++;
    }
    test_assert(bots >= 2, "bots in the match", ">=2", bots);

    test_step("the bots start without a crate weapon");
    primed = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player) || !isdefined(player.team) || !isalive(player) || !isbot(player))
            continue;
        if (isdefined(player.hu_hasprimary) && player.hu_hasprimary)
            primed++;
    }
    // not a gate: a run that starts late can already have had its first crate taken
    test_log("bots with a crate weapon at start: " + primed + "/" + bots);

    test_step("the mode drops the first crate on its own");
    waited = 0;
    while (waited < 40 && (!isdefined(level.hu_crates) || level.hu_crates.size == 0))
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    crates = 0;
    if (isdefined(level.hu_crates))
        crates = level.hu_crates.size;
    test_assert(crates > 0, "a crate dropped", ">0", crates);

    spot = undefined;
    if (crates > 0 && isdefined(level.hu_crates[0]))
        spot = level.hu_crates[0].origin;
    test_log("crate at " + spot + " after " + waited + " s");

    test_step("a bot walks to it and takes the weapon");
    got = 0;
    taker = undefined;
    waited = 0;
    while (waited < 120 && !got)
    {
        foreach (player in level.players)
        {
            if (!isdefined(player) || !isdefined(player.team) || !isalive(player) || !isbot(player))
                continue;
            if (isdefined(player.hu_hasprimary) && player.hu_hasprimary)
            {
                got = 1;
                taker = player;
                break;
            }
        }

        wait 0.5;
        waited = waited + 0.5;
    }

    weapon = "none";
    if (isdefined(taker) && isdefined(taker.hu_primary))
        weapon = taker.hu_primary;
    test_log("bot " + (isdefined(taker) ? taker.name : "none") + " took " + weapon + " after " + waited + " s");
    test_assert(got, "a bot took a crate weapon", "1", got);
    test_assert(weapon != "none" && weapon != "h2_m9", "the crate weapon is not the pistol", "a crate weapon",
        weapon);

    test_done(1);
}
