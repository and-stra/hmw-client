// MWX test: the corpse of a killed player (v15 item 3 - "bodies vanish on the MW3 ports").
//
// H1 makes a corpse with `self cloneplayer(...)` in maps\mp\gametypes\_damage.gsc, and that clone
// copies the player's 3P model, i.e. the costume body the table gave him. This test kills five
// players and records, per corpse: the model the player had, the corpse entity, the corpse's own
// model, and whether it is still there three seconds later. It does not judge the look - the event
// log is the evidence, run it on mp_radar (Modern Warfare 3 Outpost) and on mp_crash (stock MWR).

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(5, 120);
    test_assert(spawned >= 5, "players spawned", ">=5", spawned);

    test_step("collect 5 victims");
    victims = [];
    foreach (player in level.players)
    {
        if (victims.size >= 5)
            continue;
        if (!isdefined(player.team) || (player.team != "allies" && player.team != "axis"))
            continue;
        if (!isalive(player))
            continue;
        victims[victims.size] = player;
    }
    test_assert(victims.size >= 5, "5 victims", ">=5", victims.size);

    test_step("kill them and watch the corpse");
    bodies = [];
    for (index = 0; index < victims.size; index++)
    {
        victim = victims[index];
        before = victim.model;
        test_kill(victim, victim, "h1_ak47_mp");
        wait 0.6;

        body = undefined;
        if (isdefined(victim.body))
            body = victim.body;

        model = "";
        if (isdefined(body))
            model = body.model;

        bodies[index] = body;
        test_log("corpse " + index + ": player model " + before + ", corpse " +
            (isdefined(body) ? "yes" : "NO") + ", corpse model " + model);
        test_assert(isdefined(body), "corpse exists", "1", isdefined(body));
        test_assert(model != "", "corpse has a model", "not empty", model);
    }

    test_step("three seconds later");
    wait 3;
    present = 0;
    for (index = 0; index < bodies.size; index++)
    {
        body = bodies[index];
        here = 0;
        model = "";
        if (isdefined(body))
        {
            here = 1;
            model = body.model;
            present++;
        }
        gone = "there";
        if (!here)
            gone = "GONE";

        test_log("after 3 s corpse " + index + ": " + gone + " model " + model);
    }

    test_assert(present == bodies.size, "every corpse is still there after 3 s",
        "" + bodies.size, present);
    test_done(1);
}
