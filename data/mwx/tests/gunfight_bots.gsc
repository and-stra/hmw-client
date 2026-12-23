// MWX test: Gunfight with bots (DAY-MODES, 23 Dec 2026). The gate of the mode: the bots play the
// round on their own - they spawn with the loadout the mode picked for the round, and they shoot
// each other (a bot killing a bot, not a kill the test caused).
//
// tests.json sets 8 bots (4v4) and scr_gunfight_roundtime 5: with a 2v2 the first kill can wipe a
// team, and a round end restarts the map (_gamelogic::endgame), which would kill this thread. The
// 2v2 rules themselves are covered by tests\gunfight.gsc; the last assertion checks the round did
// not restart under the test.

#include mwx\tests\_test;

main()
{
    level.mwx_test_map = getdvar("mapname");

    test_step("wait for spawned players");
    spawned = test_wait_players(4, 150);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("the bots are in the round");
    bots = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player) || !isdefined(player.team) || !isalive(player) || !isbot(player))
            continue;
        if (player.team == "allies" || player.team == "axis")
            bots++;
    }
    test_assert(bots >= 2, "bots in the round", ">=2", bots);

    test_step("the mode gave every bot the shared loadout");
    loadout = "none";
    if (isdefined(game["gf_loadout"]) && isdefined(game["gf_loadout"]["primary"]))
        loadout = game["gf_loadout"]["primary"];
    test_assert(loadout != "none", "a loadout was picked", "a weapon", loadout);

    // count both every pass: more bots can still be spawning while this runs (spawnBot 8)
    armed = 0;
    waited = 0;
    while (waited < 30)
    {
        bots = 0;
        armed = 0;
        foreach (player in level.players)
        {
            if (!isdefined(player) || !isdefined(player.team) || !isalive(player) || !isbot(player))
                continue;
            if (player.team != "allies" && player.team != "axis")
                continue;
            bots++;
            if (loadout != "none" && player hasweapon(loadout))
                armed++;
        }

        if (armed >= bots && bots > 0)
            break;

        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(armed == bots, "every bot carries the shared primary", bots, armed);

    test_step("the bots fight");
    level.gf_test_botkills = 0;
    level.gf_test_kills = 0;
    level thread mwxgfbotkillwatch();

    waited = 0;
    while (waited < 120 && !isdefined(level.gf_test_botkill))
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    botkills = 0;
    if (isdefined(level.gf_test_botkills))
        botkills = level.gf_test_botkills;
    test_log("bot kills " + botkills + " of " + level.gf_test_kills + " in " + waited + " s");
    test_assert(botkills > 0, "a bot killed another bot", ">0", botkills);
    test_assert(getdvar("mapname") == level.mwx_test_map, "the round did not restart", level.mwx_test_map,
        getdvar("mapname"));

    test_done(1);
}

// gunfight's onplayerkilled notifies level with (victim, attacker) - see gunfight.gsc:796
mwxgfbotkillwatch()
{
    level endon("game_ended");

    for (;;)
    {
        level waittill("gf_player_killed", victim, attacker);
        level.gf_test_kills = level.gf_test_kills + 1;

        if (!isdefined(attacker) || !isbot(attacker))
            continue;
        if (!isdefined(victim) || !isbot(victim))
            continue;

        level.gf_test_botkills = level.gf_test_botkills + 1;
        level.gf_test_botkill = 1;
    }
}
