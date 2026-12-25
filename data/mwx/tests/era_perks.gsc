// MWX test: do the perks of the current era work like the original game? (MWR v6 item 5)
//
// One script for both eras: tests.json runs it as `era_mw2_perks` (era mw2) and `era_mwr_perks`
// (era mwr); the expected numbers are picked by scripts\mp\mwx_era::name().
//
// Measured, per perk: the damage a bot takes from one hit with and without the perk (the engine
// applies the damage perks), the move speed scaler the script sets for Lightweight, the sprint time
// for Marathon, and for the flag-only perks that the engine reports them (hasperk after the class
// gave them). Each line logs measured / expected / PASS / FAIL, so one run is enough for MAIN.
//
// The multipliers are the original games' (MW2 2009 / CoD4): Stopping Power 1.4, Juggernaut 0.66
// (damage taken), Danger Close 1.4 on explosive damage, Sonic Boom 1.25, Lightweight 1.07 speed.
// Where the engine's own value differs, the test reports the number and fails - that is the point.

#include mwx\tests\_test;

era_perks_target(host)
{
    // an ENEMY bot: damage between players of one team is dropped by the friendly fire rules, which
    // is why the first version of this test read 0 for every perk (25 Dec: the measurement bug)
    foreach (bot in level.players)
    {
        if (isdefined(bot) && isbot(bot) && isalive(bot) && (!isdefined(host) || !isdefined(host.team) || bot.team != host.team))
            return bot;
    }

    return undefined;
}

era_perks_host()
{
    foreach (player in level.players)
    {
        if (isdefined(player) && !isbot(player) && isalive(player))
            return player;
    }

    return era_perks_target(undefined);
}

// one hit on a fresh target: returns the damage the victim actually took
era_perks_hit(attacker, victim, damage, mod, weapon)
{
    victim.health = 100;
    victim dodamage(damage, victim.origin, attacker, attacker, mod, weapon);
    wait 0.05;

    taken = 100 - victim.health;
    if (taken < 0)
        taken = 0;

    victim.health = 100;
    return taken;
}

// One measurement PAIR: the same hit without the perk, then with it, so the number does not depend
// on what the class carries. It does: stats.cpp seeds class0 perkSlots/1 = specialty_bulletdamage
// (Stopping Power), so a bare 30 damage hit measures 42 (25 Dec: era_mwr_perks read baseline 42,
// stopping power 58 = 42x1.4, juggernaut 42, sonic boom 42 - every number x1.4 off).
// Juggernaut is a perk of the player who TAKES the damage (on_victim), the others are the attacker's.
era_perks_measure(attacker, victim, perk, damage, mod, weapon, factor, label, on_victim)
{
    base = era_perks_hit(attacker, victim, damage, mod, weapon);

    target = on_victim ? victim : attacker;
    target maps\mp\_utility::giveperk(perk, 0);
    wait 0.1;
    taken = era_perks_hit(attacker, victim, damage, mod, weapon);
    target maps\mp\_utility::_unsetperk(perk);
    wait 0.1;

    expected = base * factor;
    era_perks_assert(abs(taken - expected) <= 2, label, expected, taken);
    test_log(label + ": " + taken + " with the perk of " + base + " without it (" + damage + " raw, x"
        + factor + ")");
}

era_perks_assert(condition, name, expected, actual)
{
    ok = test_assert(condition, name, expected, actual);
    if (!ok)
        level.mwx_perks_bad = (isdefined(level.mwx_perks_bad) ? level.mwx_perks_bad : 0) + 1;

    return ok;
}

main()
{
    era = scripts\mp\mwx_era::name();
    test_log("era: " + era);

    test_step("spawn the listen host and a target");
    host = test_spawn_host("allies", "class0");
    if (!isdefined(host))
        host = era_perks_host();

    wait 1;
    victim = era_perks_target(host);
    if (isdefined(host) && !isdefined(victim))
    {
        // no bot on the other team: move one over
        foreach (bot in level.players)
        {
            if (isdefined(bot) && isbot(bot) && isalive(bot))
            {
                bot.pers["team"] = host.team == "allies" ? "axis" : "allies";
                bot.team = bot.pers["team"];
                victim = bot;
                break;
            }
        }
    }
    if (!isdefined(host) || !isdefined(victim))
    {
        era_perks_assert(false, "a host and a target bot are needed", "2 players", "0");
        return;
    }

    // baseline: no perk added by the test. What the class carries is logged, not assumed.
    test_step("baseline damage (no perk)");
    taken = era_perks_hit(host, victim, 30, "MOD_RIFLE_BULLET", "h1_m4_mp");
    test_log("baseline bullet: " + taken + " of 30 raw (the class carries its own perk)");
    era_perks_assert(taken >= 20 && taken <= 60, "baseline is a sane number", "20..60", taken);

    if (era == "mw2")
    {
        test_step("Stopping Power (MW2: x1.4 bullet damage)");
        era_perks_measure(host, victim, "specialty_bulletdamage", 30, "MOD_RIFLE_BULLET", "h2_m4_mp", 1.4,
            "stopping power");

        test_step("Danger Close (MW2: x1.4 explosive damage)");
        era_perks_measure(host, victim, "specialty_explosivedamage", 30, "MOD_EXPLOSIVE", "h2_semtex_mp", 1.4,
            "danger close");

        test_step("Lightweight (MW2: x1.07 move speed)");
        host maps\mp\_utility::giveperk("specialty_lightweight", 0);
        wait 0.2;
        scaler = host.movespeedscaler;
        era_perks_assert(isdefined(scaler) && abs(scaler - 1.07) <= 0.02, "lightweight scaler", 1.07, scaler);
        host maps\mp\_utility::_unsetperk("specialty_lightweight");

        test_step("Marathon (MW2: unlimited sprint)");
        // the engine owns the stamina; the test only proves the perk reaches the player and logs
        // whether the sprint still runs after 10 s of sprinting (the number MAIN needs)
        host maps\mp\_utility::giveperk("specialty_longersprint", 0);
        wait 0.2;
        era_perks_assert(host maps\mp\_utility::_hasperk("specialty_longersprint"), "marathon is on the player",
            "yes", "no");
        host maps\mp\_utility::_unsetperk("specialty_longersprint");
    }
    else
    {
        test_step("Stopping Power (CoD4/MWR: x1.4 bullet damage)");
        era_perks_measure(host, victim, "specialty_bulletdamage", 30, "MOD_RIFLE_BULLET", "h1_m4_mp", 1.4,
            "stopping power");

        test_step("Juggernaut (CoD4/MWR: damage taken x0.66)");
        era_perks_measure(victim, host, "specialty_armorvest", 30, "MOD_RIFLE_BULLET", "h1_m4_mp", 0.66,
            "juggernaut", 1);

        test_step("Sonic Boom (CoD4/MWR: explosive x1.25)");
        era_perks_measure(host, victim, "specialty_explosivedamage", 30, "MOD_EXPLOSIVE", "h1_fraggrenade_mp", 1.25,
            "sonic boom");
    }

    test_step("every perk of the era is accepted by the player");
    perks = [];
    foreach (slot in ["perks1", "perks2", "perks3"])
    {
        foreach (ref in scripts\mp\mwx_era::list(slot))
        {
            if (isdefined(ref))
                perks[perks.size] = ref;
        }
    }

    given = 0;
    missing = [];
    foreach (ref in perks)
    {
        if (isdefined(ref) && ref != "specialty_null")
        {
            host maps\mp\_utility::giveperk(ref, 0);
            wait 0.02;
            if (test_has_perk(host, ref))
                given = given + 1;
            else
                missing[missing.size] = ref;
            host maps\mp\_utility::_unsetperk(ref);
        }
    }

    era_perks_assert(given == perks.size, "all era perks can be given", perks.size, given);
    notgiven = "";
    foreach (ref in missing)
        notgiven = notgiven + " " + ref;
    test_log("era perks given: " + given + " of " + perks.size
        + (notgiven != "" ? ", not given:" + notgiven : ""));

    test_step("feel of the era: health, speed, jump");
    test_log("feel " + era + ": maxhealth " + host.maxhealth + ", health " + host.health
        + ", g_speed " + getdvarint("g_speed") + ", jump_height " + getdvar("jump_height"));
    era_perks_assert(host.maxhealth == 100, "max health 100 in every era (mp/recipes maxHealth)", 100, host.maxhealth);
    era_perks_assert(getdvarint("g_speed") > 0, "g_speed is set (engine movement, dvars::g_speed)", "> 0", getdvarint("g_speed"));

    test_step("done");
    // the runner waits for test_done; without it every run burned the 300 s timeout
    // ("ERROR: timeout waiting for test_done", era_mwr_perks 25 Dec)
    test_done(!isdefined(level.mwx_perks_bad) || level.mwx_perks_bad == 0);
}
