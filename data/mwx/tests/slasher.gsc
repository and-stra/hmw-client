// MWX test: Slasher (hodgepodge mode 2 on top of war.gsc, see data/mwx/scripts/mp/mwx_hodgepodge.gsc).
//
// Checks: one life, exactly one slasher, survivor bots may fire (the MWX fix), the last survivor
// gets the slasher powers, and the match ends when all survivors are dead.

#include mwx\tests\_test;

first_alive(team, ignore)
{
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || player.team != team || !isalive(player))
            continue;

        if (isdefined(ignore) && player == ignore)
            continue;

        return player;
    }

    return undefined;
}

log_state(label)
{
    allies = 0;
    axis = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player.team))
            continue;

        if (player.team == "allies")
            allies++;
        else if (player.team == "axis")
            axis++;
    }

    ended = 0;
    if (isdefined(level.gameended) && level.gameended)
        ended = 1;

    winner = "undef";
    if (isdefined(level.finalkillcam_winner))
        winner = level.finalkillcam_winner;

    alliesScore = "undef";
    axisScore = "undef";
    if (isdefined(level.mm_teamscores))
    {
        alliesScore = level.mm_teamscores["allies"];
        axisScore = level.mm_teamscores["axis"];
    }

    test_log("state " + label + ": gameended=" + ended + " allies=" + allies + " axis=" + axis +
        " scoreA=" + alliesScore + " scoreX=" + axisScore + " winner=" + winner);
}

main()
{
    test_step("wait for the slasher");

    waited = 0;
    while (waited < 120 && !isdefined(level.slasher))
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    chosen = 0;
    if (isdefined(level.slasher))
        chosen = 1;

    if (!test_assert(chosen, "slasher chosen", "1", chosen))
    {
        test_done(0);
        return;
    }

    slasher = level.slasher;

    // the full weapon names, built the same way _hodgepodge::switchtostartweapon builds them (the bare
    // refs are no weapon names; the kill log showed the Colt as h2_colt45_mp)
    shovel = maps\mp\gametypes\_class::buildweaponname("h1_meleeshovel");
    colt = maps\mp\gametypes\_class::buildweaponname("h1_colt45");
    test_log("slasher weapons: " + shovel + ", " + colt);

    test_step("rules");

    // M4: the party ref is the gametype in the engine/console and in GSC; the mode itself comes from
    // scr_game_hodgepodgeMode (H1 has no name-based builtin table, so getdvar cannot be rewritten -
    // see docs/autonomous-milestones.md / the report).
    test_assert(getdvar("g_gametype") == "slasher", "GSC sees the party gametype", "slasher", getdvar("g_gametype"));
    test_assert(getdvarint("scr_game_hodgepodgeMode") == 2, "hodgepodge mode 2", "2",
        getdvarint("scr_game_hodgepodgeMode"));

    test_assert(slasher.team == "axis", "slasher is on axis", "axis", slasher.team);
    test_assert(level.mm_teamscores["axis"] == 1, "exactly one slasher", "1", level.mm_teamscores["axis"]);
    test_assert(level.mm_teamscores["allies"] >= 2, "survivors", ">=2", level.mm_teamscores["allies"]);
    test_assert(getdvarint("scr_war_numlives") == 1, "one life", "1", getdvarint("scr_war_numlives"));
    test_assert(isdefined(slasher.isslasher) && slasher.isslasher == 1, "slasher flag", "1",
        isdefined(slasher.isslasher) ? slasher.isslasher : "undefined");
    test_assert(slasher hasweapon(shovel), "slasher has the shovel", "h1_meleeshovel", "checked");

    test_step("survivor loadout");

    survivor = first_alive("allies");
    test_assert(isdefined(survivor), "a living survivor", "player", isdefined(survivor) ? survivor.name : "none");

    if (isdefined(survivor))
    {
        waited = 0;
        while (waited < 10 && !(survivor hasweapon(colt)))
        {
            wait 0.25;
            waited = waited + 0.25;
        }
        test_assert(survivor hasweapon(colt), "survivor has the colt", "h1_colt45", "checked");
    }

    // MWX fix: onmmspawnplayer turns firing off for every bot; slasher_botfire turns it back on for
    // survivors and records mwx_botfire (no direct allowfire query in GSC)
    botfire = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || player.team != "allies" || !isbot(player))
            continue;

        if (isdefined(player.mwx_botfire) && player.mwx_botfire)
            botfire++;
    }
    test_assert(botfire > 0, "survivor bots may fire (MWX fix)", ">0", botfire);

    test_step("last survivor gets the slasher powers");

    // the slasher is a bot too and can kill a survivor between the test's kills (the "one survivor
    // left" check got 0 in the 2026-11-24 full run); hold the bots for the elimination phase
    test_hold_bots();

    // the MWX kill handler recounts the living survivors, so the final survivor is detected after
    // every kill (the stock counter stayed too high)
    // 6 Dec playtest: dead survivors respawned. The lobby rule numlives 0 (tests.json sets it)
    // overrode the mode's one life; slasher_force_one_life() must win. Kill one survivor and make
    // sure it is still dead after the war respawn delay.
    test_assert(maps\mp\_utility::getgametypenumlives() == 1, "gametype numlives", "1",
        maps\mp\_utility::getgametypenumlives());
    firstvictim = first_alive("allies");
    if (isdefined(firstvictim) && test_alive_on_team("allies") > 2)
    {
        test_kill(firstvictim, slasher, shovel);
        wait 7;
        respawned = 0;
        if (isalive(firstvictim))
            respawned = 1;
        test_assert(!respawned, "dead survivor stays dead", "0", respawned);
    }

    tries = 0;
    while (test_alive_on_team("allies") > 1 && tries < 10)
    {
        victim = first_alive("allies");
        if (!isdefined(victim))
            break;

        test_kill(victim, slasher, shovel);
        tries++;

        // give the mode a moment to process the kill, but do not wait the full 3 s once only one
        // survivor is left: the mode then gives that survivor the slasher powers and it can kill
        // the slasher before the test's final kill (the "slasher won: allies" flake)
        waited = 0;
        while (waited < 3 && test_alive_on_team("allies") > 1)
        {
            wait 0.25;
            waited = waited + 0.25;
        }
    }
    log_state("after elimination loop");

    lastsurvivor = first_alive("allies");
    alivecount = test_alive_on_team("allies");
    test_assert(alivecount == 1, "one survivor left", "1", alivecount);

    if (isdefined(lastsurvivor))
    {
        waited = 0;
        while (waited < 15 && !(isdefined(lastsurvivor.isslasher) && lastsurvivor.isslasher == 1))
        {
            // slashersettings() turns firing back on for the new slasher; keep it held so it cannot
            // kill the original slasher while the test waits for the powers
            lastsurvivor.ignoreall = 1;
            lastsurvivor allowfire(0);
            wait 0.05;
            waited = waited + 0.05;
        }

        powered = 0;
        if (isdefined(lastsurvivor.isslasher) && lastsurvivor.isslasher == 1)
            powered = 1;
        test_assert(powered, "last survivor got the slasher powers", "1", powered);

        // slashersettings() -> switchtostartweapon("axis") gives the shovel on the next frame
        waited = 0;
        while (waited < 5 && !(lastsurvivor hasweapon(shovel)))
        {
            lastsurvivor.ignoreall = 1;
            lastsurvivor allowfire(0);
            wait 0.1;
            waited = waited + 0.1;
        }

        test_assert(lastsurvivor hasweapon(shovel), "last survivor has the shovel",
            "h1_meleeshovel", "checked");

        // one more hold after the power flag, then let the state settle for a moment
        lastsurvivor.ignoreall = 1;
        lastsurvivor allowfire(0);
        wait 0.5;
        log_state("after powers");
    }

    test_step("all survivors dead -> slasher wins");
    log_state("before final kill");

    if (isdefined(lastsurvivor))
    {
        test_log("victim " + lastsurvivor.name + " team=" + lastsurvivor.team + " isslasher=" +
            (isdefined(lastsurvivor.isslasher) ? lastsurvivor.isslasher : "undef") + " / attacker " +
            slasher.name + " team=" + slasher.team);
        test_kill(lastsurvivor, slasher, shovel);
    }

    waited = 0;
    while (waited < 20 && !level.gameended)
    {
        wait 0.25;
        waited = waited + 0.25;
    }

    ended = 0;
    if (level.gameended)
        ended = 1;
    test_assert(ended, "game ended", "1", ended);
    log_state("after game end");

    // endgame runs in a thread: give the winner a moment after level.gameended (the flake was
    // reading "?"/"none" right after the event)
    waited = 0;
    while (waited < 10 && (!isdefined(level.finalkillcam_winner) || level.finalkillcam_winner == "none"))
    {
        wait 0.25;
        waited = waited + 0.25;
    }

    winner = "?";
    if (isdefined(level.finalkillcam_winner))
        winner = level.finalkillcam_winner;
    log_state("after winner wait");
    test_assert(winner == "axis", "slasher won", "axis", winner);

    test_release_bots();
    test_done(1);
}
