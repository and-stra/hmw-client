// MWX test: why did `era_mw2_perks` measure 0 damage? (v20 item 3)
//
// The perk test did `victim.health = 100; victim dodamage(30, victim.origin, attacker, attacker,
// "MOD_RIFLE_BULLET", "h1_m4_mp"); wait 0.05; taken = 100 - victim.health` and read 0 for every
// perk, so the measurement itself is broken (integration-8c-result.md). This probe tries the forms
// of the same call one after the other on the same victim and logs the health after each, so one run
// says which form works - the perk test is then fixed to that form, nothing is guessed.
//
// Forms:
//   A  attacker = the listen host, the weapon in its hand (as the perk test does)
//   B  attacker = the victim itself (self damage)
//   C  attacker undefined (environment damage, MOD_CRUSH)
//   D  a direct health write (proves the reading works at all)
//   E  A again but with the victim's health set 0.5 s BEFORE the hit (the spawn/health race)
//   F  A again on a victim that has been alive for 3 s (spawn protection, if any)

#include mwx\tests\_test;

probe_target()
{
    foreach (bot in level.players)
    {
        if (isdefined(bot) && isbot(bot) && isalive(bot))
            return bot;
    }

    return undefined;
}

probe_host()
{
    foreach (player in level.players)
    {
        if (isdefined(player) && !isbot(player) && isalive(player))
            return player;
    }

    return undefined;
}

// one form: reset, hit, wait, log the health the engine left
probe_form(host, victim, label, attacker, inflictor, mod, weapon)
{
    victim.health = 100;
    wait 0.05;
    victim dodamage(30, victim.origin, inflictor, attacker, mod, weapon);
    wait 0.1;

    health = victim.health;
    taken = 100 - health;
    test_log("form " + label + ": health " + health + " (taken " + taken + ") mod " + mod + " weapon " + weapon);
    victim.health = 100;
    return taken;
}

main()
{
    test_step("a host and a target bot");
    host = probe_host();
    victim = probe_target();
    if (!isdefined(victim))
    {
        test_assert(false, "a target bot is needed", "1", "0");
        return;
    }

    test_log("host " + (isdefined(host) ? "yes" : "NO") + ", victim " + victim.name +
        ", victim health " + victim.health + ", maxhealth " + victim.maxhealth);

    test_step("D: a direct health write (does the reading work?)");
    victim.health = 100;
    wait 0.05;
    victim.health = 70;
    wait 0.05;
    test_log("direct write: health " + victim.health + " (expected 70)");
    test_assert(abs(victim.health - 70) <= 1, "a direct health write is readable", 70, victim.health);

    test_step("A: dodamage from the host with a real weapon");
    if (isdefined(host))
    {
        taken = probe_form(host, victim, "A host+weapon", host, host, "MOD_RIFLE_BULLET", "h1_m4_mp");
        test_assert(taken > 0, "A deals damage", ">0", taken);
    }

    test_step("B: self damage");
    taken = probe_form(victim, victim, "B self", victim, victim, "MOD_RIFLE_BULLET", "h1_m4_mp");
    test_assert(taken > 0, "B deals damage", ">0", taken);

    test_step("C: environment damage (no attacker)");
    taken = probe_form(undefined, victim, "C env", undefined, undefined, "MOD_CRUSH", "none");
    test_assert(taken > 0, "C deals damage", ">0", taken);

    test_step("E: health set half a second before the hit");
    victim.health = 100;
    wait 0.5;
    victim dodamage(30, victim.origin, host, host, "MOD_RIFLE_BULLET", "h1_m4_mp");
    wait 0.1;
    test_log("form E: health " + victim.health + " (taken " + (100 - victim.health) + ")");
    victim.health = 100;

    test_step("F: a victim that has been alive for 3 s");
    wait 3;
    taken = probe_form(host, victim, "F settled", host, host, "MOD_RIFLE_BULLET", "h1_m4_mp");
    test_log("form F taken " + taken);

    test_step("what the era installs on the damage path");
    test_log("level.modifyplayerdamage defined: " + isdefined(level.modifyplayerdamage));
    test_log("level.damagecallbacks defined: " + isdefined(level.damagecallbacks));

    test_done(1);
}
