// MWX test: hardpoint zones on a WaW port (NIGHT2-MODES, 23 Dec 2026).
//
// The WaW maps carry no map script of ours, so mwx_mode_tags() never runs there: the maps ship
// WaW's own HQ set (7 hq_hardpoint radios, each inside its own radiotrigger brush) and no
// hp_zone_center at all. hp's zone list therefore has to be built by mwx_hp_aw.gsc: without it
// hardpointmainloop() had nothing to activate and the team score stayed 0 on every WaW map.
//
// This test only checks the structure (zones built from the radios, radios kept, triggers present);
// whether the bots then capture is the e2e loop's job (reports\NIGHT\modes).

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(2, 90);
    test_assert(spawned >= 2, "players spawned", ">=2", spawned);
    test_hold_bots();

    test_step("hp has a zone list");
    waited = 0;
    while (waited < 60 && !isdefined(level.all_hp_zones))
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    zones = -1;
    if (isdefined(level.all_hp_zones))
        zones = level.all_hp_zones.size;
    test_assert(zones > 0, "level.all_hp_zones built", ">0", zones);

    listed = -1;
    if (isdefined(level.zones))
        listed = level.zones.size;
    test_log("zones " + listed + ", hp zones " + zones);

    // NIGHT3-MODES (23 Dec): hp has no level.radios (that array is koth's, filled by koth's own
    // setupradios) - the old assertion read it and failed on every hp run. What hp needs is the
    // radios the map ships, still tagged and still paired with a trigger, which is what the zone
    // list was built from.
    test_step("the radios survived the cleanup");
    radios = -1;
    radioents = getentarray("hq_hardpoint", "targetname");
    if (isdefined(radioents))
        radios = radioents.size;
    test_assert(radios > 0, "hq radios exist", ">0", radios);

    tagged = 0;
    paired = 0;
    trigs = getentarray("radiotrigger", "targetname");
    if (isdefined(radioents))
    {
        foreach (radio in radioents)
        {
            if (isdefined(trigs))
            {
                foreach (trig in trigs)
                {
                    if (radio istouching(trig))
                        paired++;
                }
            }
            if (isdefined(radio.script_gameobjectname) && issubstr(radio.script_gameobjectname, "hp"))
                tagged++;
        }
    }
    test_assert(paired > 0, "radios paired with a trigger", ">0", paired);
    test_assert(tagged > 0, "radios tagged for hp", ">0", tagged);
    test_log("paired " + paired + "/" + radios + ", tagged " + tagged + "/" + radios);

    test_step("a zone is where a player can stand");
    origin = undefined;
    if (isdefined(level.all_hp_zones) && level.all_hp_zones.size > 0)
        origin = level.all_hp_zones[0].origin;
    test_assert(isdefined(origin), "the first zone has an origin", "1", isdefined(origin));
    if (isdefined(origin))
        test_log("first zone at " + origin);

    test_done(1);
}
