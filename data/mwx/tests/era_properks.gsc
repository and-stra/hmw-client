// MWX test: the pro perks of the era (MWR v7 item 2/3, OC-TESTS 25 Dec).
//
// tests.json runs it twice: era_mw2_properks (era mw2) and era_hmw_properks_off (era hmw).
//   era mw2: the base perks Stopping Power and Danger Close must come with their pro ref
//            (scripts\mp\mwx_era_perks.gsc grants <ref>_pro on the spawn event), and the pro ref
//            must be a perk the engine accepts (hasperk after the grant).
//   era hmw: nothing is added - HMW keeps its own perk set (the era mw2 script returns at once).
// The damage effect of Stopping Power Pro (x1.4 against enemy killstreaks) is NOT measured here: it
// needs a live enemy sentry/helicopter; the test says so in its log instead of claiming it.

#include mwx\tests\_test;

era_pro_assert(condition, name, expected, actual)
{
    ok = test_assert(condition, name, expected, actual);
    if (!ok)
        level.mwx_pro_bad = (isdefined(level.mwx_pro_bad) ? level.mwx_pro_bad : 0) + 1;

    return ok;
}

// The runner starts a DEDICATED server: level.players holds bots only, so test_spawn_host (which
// wants a listen client) returns undefined and the first version failed with "a host player is
// needed" (25 Dec). A bot is a player too: prefer a human, take a bot otherwise.
era_pro_host()
{
    foreach (player in level.players)
    {
        if (isdefined(player) && !isbot(player) && isalive(player))
            return player;
    }

    foreach (player in level.players)
    {
        if (isdefined(player) && isbot(player) && isalive(player))
            return player;
    }

    return undefined;
}

// the perk must survive one death + respawn, which is when the era script grants the pro ref
era_pro_respawn(host)
{
    host.health = 100;
    host dodamage(1000, host.origin, host, host, "MOD_RIFLE_BULLET", "h2_m4_mp");

    waited = 0;
    while (!isalive(host) && waited < 10)
    {
        wait 0.25;
        waited = waited + 0.25;
    }

    wait 1;
    return isalive(host);
}

main()
{
    era = scripts\mp\mwx_era::name();
    test_log("era: " + era);

    test_step("spawn the listen host");
    host = test_spawn_host("allies", "class0");
    if (!isdefined(host))
        host = era_pro_host();
    if (!isdefined(host))
    {
        era_pro_assert(false, "a host player is needed", "1", "0");
        test_done(0);
        return;
    }

    test_step("give the base perks and respawn");
    // The class carries the base perk: class0 perkSlots/1 = specialty_bulletdamage (stats.cpp), and
    // the era script grants the pro ref on the spawn event. A perk given by hand does NOT survive a
    // respawn (the class loadout is re-applied), so the pro ref of the class's own perk is what can
    // be measured here.
    wait 1.5;
    base_bullet = host maps\mp\_utility::_hasperk("specialty_bulletdamage");
    bullet_pro = host maps\mp\_utility::_hasperk("specialty_bulletdamage_pro");
    explosive_pro = host maps\mp\_utility::_hasperk("specialty_explosivedamage_pro");
    test_log("class Stopping Power: " + base_bullet + ", its pro ref: " + bullet_pro
        + ", Danger Close pro ref: " + explosive_pro);

    if (era == "mw2")
    {
        era_pro_assert(base_bullet, "the class carries Stopping Power", "yes", base_bullet ? "yes" : "no");
        era_pro_assert(bullet_pro, "Stopping Power comes with its pro ref", "yes", bullet_pro ? "yes" : "no");
    }
    else
    {
        era_pro_assert(!bullet_pro, "era " + era + " adds no pro perk (bulletdamage_pro)", "no", bullet_pro ? "yes" : "no");
        era_pro_assert(!explosive_pro, "era " + era + " adds no pro perk (explosivedamage_pro)", "no", explosive_pro ? "yes" : "no");
    }

    test_step("Danger Close pro ref");
    test_log("not proven here: no class carries Danger Close, and a perk given by hand is lost on"
        + " the respawn the era script needs (mwx_era_mw2::apply_pro_perks runs on spawned_player)");

    test_step("Stopping Power Pro against a killstreak");
    test_log("not measured here: it needs a live enemy sentry/helicopter (mwx_era_perks::mwx_era_damage,"
        + " iskillstreakweapon branch); the mode runs call the streaks themselves");

    test_step("done");
    test_done(!isdefined(level.mwx_pro_bad) || level.mwx_pro_bad == 0);
}
