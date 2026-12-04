// MWX test: hold one weapon for screenshots (QUEUE-19 shot work, not a real assertion test).
//
// The listen host spawns, takes every weapon away, gets mwx_test_weapon and switches to it; the
// script then stays in the match long enough for the harness to take a first-person and a
// third-person screenshot. dvars:
//   mwx_test_weapon   full weapon name, default h1_meleejun6_mp
//   mwx_test_third    "1" = switch cg_thirdperson on after the first-person shot window

#include mwx\tests\_test;

shot_first_player()
{
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;

        return player;
    }

    return undefined;
}

main()
{
    test_step("wait for the spawned player");
    spawned = test_wait_players(1, 90);
    test_assert(spawned >= 1, "a player spawned", ">=1", spawned);

    player = shot_first_player();
    test_assert(isdefined(player), "a player to hold the weapon", "present", isdefined(player));
    if (!isdefined(player))
    {
        test_done(0);
        return;
    }

    weapon = getdvar("mwx_test_weapon", "h1_meleejun6_mp");
    test_step("give " + weapon);
    player takeallweapons();
    wait 0.2;
    player giveweapon(weapon);
    wait 0.2;
    player switchtoweaponimmediate(weapon);
    wait 1;

    has = player hasweapon(weapon);
    test_assert(has, "the weapon is in hand", "1", has);
    test_log("SHOT READY " + weapon);

    // window for the first-person screenshot
    wait 18;

    if (getdvar("mwx_test_third", "1") == "1")
    {
        test_step("third person");
        player setclientdvar("cg_thirdperson", "1");
        test_log("SHOT THIRD");
        wait 18;
        player setclientdvar("cg_thirdperson", "0");
    }

    test_done(1);
}