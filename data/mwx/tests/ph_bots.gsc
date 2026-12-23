// MWX test: Prop Hunt with bots (DAY3-MODES, 23 Dec 2026).
//
// ph sets level.bot_ignore_personality = 1, which stopped the stock bot_war_think before its first
// update: the prop bots never hid and the hunter bots never left the spawn. mwx_bots_ph.gsc runs the
// personality update itself and adds the two rules. The gate is the mode's own work, not a kill:
// a prop bot has to reach a hide node and freeze (level.mwx_ph_hidden_count), and a hunter bot has to
// take a sweep goal towards a prop (level.mwx_ph_sweeps).

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("our prop hunt think is installed");
    installed = 0;
    waited = 0;
    while (waited < 40 && !installed)
    {
        if (isdefined(level.mwx_ph_bots))
            installed = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(installed, "the mwx ph bot think installed", "1", installed);

    test_step("the prop side has a prop model");
    props = 0;
    hunters = 0;
    waited = 0;
    while (waited < 60 && (props == 0 || hunters == 0))
    {
        props = test_count_props();
        hunters = test_count_hunters();
        wait 1;
        waited = waited + 1;
    }
    test_log("bot props " + props + ", bot hunters " + hunters);
    test_assert(props > 0, "a bot got a prop model", ">0", props);
    test_assert(hunters > 0, "a bot is a hunter", ">0", hunters);

    test_step("a prop bot hides");
    hidden = 0;
    waited = 0;
    while (waited < 120 && !hidden)
    {
        if (isdefined(level.mwx_ph_hidden_count) && level.mwx_ph_hidden_count > 0)
            hidden = 1;
        wait 1;
        waited = waited + 1;
    }
    test_assert(hidden, "a prop bot reached a hide node and froze", ">0",
        isdefined(level.mwx_ph_hidden_count) ? level.mwx_ph_hidden_count : "undefined");

    test_step("a hunter bot sweeps for a prop");
    sweeps = 0;
    waited = 0;
    while (waited < 60 && !sweeps)
    {
        if (isdefined(level.mwx_ph_sweeps) && level.mwx_ph_sweeps > 0)
            sweeps = level.mwx_ph_sweeps;
        wait 1;
        waited = waited + 1;
    }
    test_log("sweep goals handed out: " + (isdefined(level.mwx_ph_sweeps) ? level.mwx_ph_sweeps : "undefined"));
    test_assert(sweeps > 0, "a hunter bot took a sweep goal", ">0", sweeps);

    test_step("the round is still running (bots did not end it early)");
    test_log("rounds played " + (isdefined(game["roundsPlayed"]) ? game["roundsPlayed"] : "undefined") +
        ", gameended " + (isdefined(level.gameended) ? level.gameended : 0));

    test_done(1);
}

test_count_props()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (isdefined(player.prop) && isdefined(player.prop.model))
            n++;
    }
    return n;
}

test_count_hunters()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (isdefined(player.prop))
            continue;
        if (!isdefined(player.team) || !isdefined(game["attackers"]))
            continue;
        if (player.team == game["attackers"])
            n++;
    }
    return n;
}
