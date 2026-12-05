// Z4 pilot: a transient gun spawns as a ground pickup and the host picks it up.
// The host spawns through the menu path, loses every weapon, then a `weapon_<gun>` item spawns in
// front of it. The harness presses USE on the client; the test polls getcurrentweapon and, after
// the pickup, switches to third person for a screenshot.
#include mwx\tests\_test;

debug_probe()
{
    items = getentarray("weapon_h2_m4_mp", "classname");
    p = undefined;
    foreach (q in level.players)
    {
        if (!isai(q))
        {
            p = q;
            break;
        }
    }
    if (!isdefined(p))
        return "no host";
    s = "items=" + items.size;
    if (items.size > 0)
        s = s + " dist=" + distance(p.origin, items[0].origin);
    s = s + " weapon=" + p getcurrentweapon();
    s = s + " has=" + p hasweapon("h2_m4_mp");
    return s;
}

main()
{
    test_step("spawn the listen host");
    player = test_spawn_host("allies", "class0");
    if (!isdefined(player))
    {
        test_assert(0, "a host spawned", "present", 0);
        test_done(0);
        return;
    }

    weapon = getdvar("mwx_test_weapon", "h2_m4") + "_mp";
    waited = 0;
    while (waited < 90 && game["state"] != "playing")
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    test_step("drop " + weapon + " as a ground item");
    player takeallweapons();
    wait 0.5;
    // four pickups around the host at eye height: whichever way the client looks, one is in view
    for (i = 0; i < 4; i++)
    {
        fwd = anglesToForward((0, 90 * i, 0));
        origin = player.origin + fwd * 40;
        origin[2] = player.origin[2] + 55;
        item = spawn("weapon_" + weapon, origin);
        if (!isdefined(item))
            item = spawn(weapon, origin);
    }
    wait 1;
    test_log("PICKUP READY " + weapon);
    test_assert(!player hasweapon(weapon), "no weapon before the pickup", "0", player hasweapon(weapon));

    // the harness presses USE (F) on the client
    waited = 0;
    while (waited < 90)
    {
        wait 0.5;
        waited = waited + 0.5;
        if (player hasweapon(weapon))
        {
            test_log("PICKED UP after " + waited + " s");
            test_assert(1, "host picked the gun up", weapon, "has");
            player switchtoweaponimmediate(weapon);
            wait 1;
            test_assert(player getcurrentweapon() == weapon, "current weapon is the pickup", weapon, player getcurrentweapon());
            test_step("third person");
            player setclientdvar("cg_thirdperson", "1");
            test_log("THIRD PERSON");
            wait 12;
            player setclientdvar("cg_thirdperson", "0");
            test_done(1);
            return;
        }
    }

    test_log("NOT PICKED UP");
    test_assert(0, "host picked the gun up", weapon, "none");
    test_done(0);
}
