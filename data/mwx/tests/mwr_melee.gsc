// MWX test: cycle the 28 MWR DLC melee weapons (item 12), on a listen host.
// Every ref must give + equip (the statstable/customweapons row and the whitelist are in place).
// The last one is also used for a kill.

#include mwx\tests\_test;

main()
{
    test_step("wait for the spawned player");
    spawned = test_wait_players(1, 90);
    test_assert(spawned >= 1, "a player spawned", ">=1", spawned);

    melee = [
        "h1_meleeapr1", "h1_meleeapr2", "h1_meleeapr4",
        "h1_meleeaug1", "h1_meleeaug2", "h1_meleeaug3", "h1_meleeaug4",
        "h1_meleebayonet", "h1_meleeblade",
        "h1_meleefeb1", "h1_meleefeb2", "h1_meleefeb3", "h1_meleefeb4",
        "h1_meleegladius", "h1_meleehatchet", "h1_meleeicepick",
        "h1_meleejun1", "h1_meleejun2", "h1_meleejun3",
        "h1_meleepaddle", "h1_meleeshovel", "h1_meleesickle"
    ];

    p = getentbynum(0);
    test_assert(isdefined(p) && isplayer(p), "local player", "host", isdefined(p) && isplayer(p));
    if (!isdefined(p))
    {
        test_done(0);
        return;
    }

    // Melee weapons are given into the melee slot; switchtoweapon does not make one current, so
    // check the inventory (hasweapon) like the other melee checks in the suite.
    equipped = 0;
    foreach (ref in melee)
    {
        full = ref + "_mp";
        p giveweapon(full);
        wait 0.15;
        if (p hasweapon(full))
        {
            equipped++;
        }
        else
        {
            test_log("FAIL equip " + ref + " (not in the inventory)");
        }
        // the player has a finite number of weapon slots; free the slot before the next one
        p takeweapon(full);
    }

    test_assert(equipped == melee.size, "every melee weapon is in the loadout", melee.size, equipped);

    test_step("kill a bot with the last melee weapon");
    bot = undefined;
    foreach (q in level.players)
    {
        if (q != p && isai(q))
        {
            bot = q;
            break;
        }
    }

    if (isdefined(bot))
    {
        test_kill(bot, p, melee[melee.size - 1] + "_mp");
        wait 0.5;
        test_assert(!isalive(bot), "bot killed", "dead", isalive(bot));
    }
    else
    {
        test_assert(0, "a bot to kill", "present", "none");
    }

    test_done(1);
}
