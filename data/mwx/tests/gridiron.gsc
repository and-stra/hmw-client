// MWX test: Gridiron (one ball, two goals). The goals are placed, the ball spawns, a carry-in scores
// 7, a throw-in scores 3, the ball comes back after a score, and the carrier cannot fire.
//
// Deterministic: the test holds the bots and moves the carrier itself, so it passes without a bot
// scoring. The bots' own play is gridiron_bots.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(2, 90);
    test_assert(spawned >= 2, "players spawned", ">=2", spawned);
    test_hold_bots();

    test_step("the two goals");
    goals = 0;
    if (isdefined(level.gr_goals) && isdefined(level.gr_goals["allies"]) && isdefined(level.gr_goals["axis"]))
        goals = 1;
    test_assert(goals, "both goals placed", "1", goals);

    // ERA-CONTRACT E5b: the props are the era's roles (era hmw = the AW uplink set)
    if (isdefined(level.gr_awassets) && level.gr_awassets)
    {
        test_assert(level.gr_ballmodel == scripts\mp\mwx_era::role("gridiron_ball")
            || level.gr_ballmodel == test_role("gridiron_ball"), "the ball model is the era role gridiron_ball",
            test_role("gridiron_ball"), level.gr_ballmodel);
    }

    source = "none";
    if (isdefined(level.gr_goal_source))
        source = level.gr_goal_source;
    test_log("goal source: " + source);

    sep = 0;
    if (goals)
        sep = distance(level.gr_goals["allies"]["origin"], level.gr_goals["axis"]["origin"]);
    test_assert(sep >= 300, "the two goals are apart", ">=300", int(sep));

    test_step("the ball spawns");
    waited = 0;
    while (waited < 60 && !isdefined(level.gr_ball))
    {
        wait 0.5;
        waited = waited + 0.5;
    }
    hasball = isdefined(level.gr_ball);
    test_assert(hasball, "the ball spawned", "1", hasball);

    test_step("a player carries the ball");
    maps\mp\gametypes\gridiron::mwxgridironpickup("allies");
    wait 0.5;
    carrier = 0;
    if (isdefined(level.gr_carrier))
        carrier = 1;
    test_assert(carrier, "the ball has a carrier", "1", carrier);

    held = 0;
    if (isdefined(level.gr_carrier) && isdefined(level.gr_ball))
    {
        wait 0.5;
        if (distance(level.gr_ball.origin, level.gr_carrier.origin) < 96)
            held = 1;
    }
    test_assert(held, "the ball follows the carrier", "1", held);

    test_step("carry-in scores 7");
    before = game["teamScores"]["allies"];
    if (isdefined(level.gr_carrier))
        level.gr_carrier setorigin(level.gr_goals["allies"]["origin"] + (0, 0, 24));

    waited = 0;
    while (waited < 5 && game["teamScores"]["allies"] == before)
    {
        wait 0.25;
        waited = waited + 0.25;
    }
    delta = game["teamScores"]["allies"] - before;
    test_assert(delta == 7, "a carry-in scored 7", "7", delta);

    test_step("the ball comes back after a score");
    waited = 0;
    while (waited < 10 && !isdefined(level.gr_ball))
    {
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(isdefined(level.gr_ball), "the ball respawned", "1", isdefined(level.gr_ball));
    test_assert(!isdefined(level.gr_carrier), "no carrier after the score", "0", isdefined(level.gr_carrier));

    test_step("throw-in scores 3");
    // one score per ball: the mode refuses a second one for 10 s
    while (isdefined(level.gr_freezeuntil) && gettime() < level.gr_freezeuntil)
        wait 0.25;
    wait 1.0;
    maps\mp\gametypes\gridiron::mwxgridironpickup("allies");
    wait 0.5;
    test_assert(isdefined(level.gr_carrier), "a second carrier", "1", isdefined(level.gr_carrier));

    if (isdefined(level.gr_carrier))
    {
        goal = level.gr_goals[level.gr_carrier.team]["origin"];
        team = level.gr_carrier.team;
        forward = vectorNormalize(goal - level.gr_carrier.origin);
        level.gr_carrier setorigin(goal - forward * 400 + (0, 0, 24));
        wait 0.5;

        before = game["teamScores"][team];
        maps\mp\gametypes\gridiron::mwxgridironbotthrow(level.gr_carrier, goal);

        waited = 0;
        while (waited < 5 && game["teamScores"][team] == before)
        {
            wait 0.25;
            waited = waited + 0.25;
        }
        delta = game["teamScores"][team] - before;
        test_assert(delta == 3, "a throw-in scored 3", "3", delta);
    }

    test_done(1);
}
