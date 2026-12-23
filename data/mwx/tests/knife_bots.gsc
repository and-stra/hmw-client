// MWX test: bots throw the throwing knife (BOT-BLOCK B1, 23 Dec 2026).
//
// AON gives every player a pistol with one bullet and the throwing knife as the lethal; bots never
// threw it (vanilla HMW behaviour, playtest 6 Dec). mwx_bots_lethal.gsc adds the rule and logs the
// first throw as `[mwx-knife] <map> <mode>: a bot threw the knife at <origin>`. This test waits for
// that, and also checks the knife left a bot's hands (ammo 0), so a log line alone cannot pass it.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("a bot threw the knife");
    threw = 0;
    waited = 0;
    while (waited < 150 && !threw)
    {
        if (isdefined(level.mwx_knife_first))
            threw = 1;
        wait 1;
        waited = waited + 1;
    }
    test_assert(threw, "a bot threw the knife", "1", threw);

    test_step("the knife left the bot's hands");
    empty = test_bots_without_knife();
    test_log("bots with an empty knife: " + empty);
    test_assert(empty > 0, "a bot spent its knife", ">0", empty);

    test_done(1);
}

test_bots_without_knife()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        lethal = player getlethalweapon();
        if (!isdefined(lethal) || !issubstr(lethal, "throwknife"))
            continue;
        if (player getweaponammoclip(lethal) <= 0 && player getweaponammostock(lethal) <= 0)
            n++;
    }
    return n;
}
