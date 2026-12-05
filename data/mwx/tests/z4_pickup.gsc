// Z4 pilot: pickup + 3rd-person path for a transient gun.
// The listen host spawns through the menu path (test_spawn_host), holds the gun (3rd-person world
// model while it is in hand), drops it with droptoground, steps away and back, and the current
// weapon is read back after the pickup touch.
#include mwx\tests\_test;

main()
{
    test_step("spawn the listen host");
    player = test_spawn_host("allies", "class0");

    if (!isdefined(player))
    {
        // a dedicated server (run_test) has no client: use whatever alive player there is
        test_step("wait for the spawned player");
        spawned = test_wait_players(1, 90);
        test_assert(spawned >= 1, "a player spawned", ">=1", spawned);
        foreach (p in level.players)
        {
            if (isdefined(p.team) && isalive(p))
            {
                player = p;
                break;
            }
        }
    }

    test_assert(isdefined(player), "a player to hold the weapon", "present", isdefined(player));
    if (!isdefined(player))
    {
        test_done(0);
        return;
    }

    weapon = getdvar("mwx_test_weapon", "h2_m4");
    full = weapon + "_mp";

    waited = 0;
    while (waited < 90 && game["state"] != "playing")
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    test_step("give " + full);
    player takeallweapons();
    wait 0.2;
    player giveweapon(full);
    wait 0.2;
    player switchtoweaponimmediate(full);
    wait 1;
    test_assert(player getcurrentweapon() == full, "host holds the gun (3rd person)", full, player getcurrentweapon());

    drop_origin = player.origin;
    test_step("drop the gun");
    player droptoground(full);
    wait 2;
    test_assert(!player hasweapon(full), "gun dropped", "0", player hasweapon(full));

    test_step("pick the gun up");
    player setorigin(drop_origin + (12, 0, 0));
    wait 0.5;
    player setorigin(drop_origin);
    wait 2;
    current = player getcurrentweapon();
    test_log("current after the pickup: " + current);
    test_assert(current == full, "host picked the gun up", full, current);
    test_done(1);
}