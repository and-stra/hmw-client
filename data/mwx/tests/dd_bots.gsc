// MWX test: Demolition (dd) with bots (DAY3-MODES, 23 Dec 2026).
//
// H1 ships maps\mp\bots\_bots_gametype_dd.gsc, but _bots.gsc::setup_callbacks() puts the war think
// back after it, so bots never planted. mwx_bots_objectives.gsc runs dd's main() once (bombzone
// targets + the director) and keeps bot_dd_think installed. Gates: the map carries its two bomb
// zones, and a bot plants the bomb (level.aplanted/level.bplanted, set by dd.gsc's bombplanted()).
//
// Map note: dd needs dd_bombzone gameobjects and mp_dd_spawn* spawns. The MW3/AW ports carry both
// (mp_village: 15 dd_bombzone, 35 mp_dd_spawn*); the WaW ports carry neither, so this test uses a
// port map, not a WaW one.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("our dd think is installed");
    installed = 0;
    waited = 0;
    while (waited < 60 && !installed)
    {
        if (isdefined(level.mwx_dd_bots))
            installed = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(installed, "the mwx dd bot think installed", "1", installed);

    test_step("the map has its two bomb zones");
    zones = -1;
    if (isdefined(level.bombzones))
        zones = level.bombzones.size;
    test_log("bombzones " + zones);
    // the test starts again every round, and a site that was blown up is gone from the list
    test_assert(zones >= 1, "bomb zones", ">=1", zones);

    test_step("bots spawn at the dd spawn points");
    test_log("attackers " + test_alive_on_team(game["attackers"]) + ", defenders " +
        test_alive_on_team(game["defenders"]));

    test_step("a bot plants the bomb");
    planted = 0;
    waited = 0;
    while (waited < 360 && !planted)
    {
        if (isdefined(level.bombplanted) && level.bombplanted)
            planted = 1;
        if (isdefined(level.aplanted) && level.aplanted)
            planted = 1;
        if (isdefined(level.bplanted) && level.bplanted)
            planted = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("planted a " + (isdefined(level.aplanted) ? level.aplanted : "?") + " b " +
        (isdefined(level.bplanted) ? level.bplanted : "?"));
    test_assert(planted, "a bomb was planted", "1", planted);

    test_done(1);
}
