// MWX test: koth radios on a WaW port (NIGHT2-MODES, 23 Dec 2026).
//
// koth needs >= 2 hq_hardpoint radios, each inside its own radiotrigger, and the radios must survive
// _gameobjects::main() - it keeps only the entities whose script_gameobjectname names the running
// gametype, and the WaW maps ship them with "hq" only. Nothing tagged them there because the WaW
// ports have no map script of ours (mwx_mode_tags() does it for the AW/MW3 ports), so the hill the
// gametype paired was deleted after the pairing and the team score stayed 0.
// mwx_bots_objectives.gsc tags them from scripts/mp init; this test checks that it happened and that
// the pairing is complete.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(2, 90);
    test_assert(spawned >= 2, "players spawned", ">=2", spawned);
    test_hold_bots();

    test_step("koth has radios");
    waited = 0;
    while (waited < 60 && !isdefined(level.radios))
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    radios = -1;
    if (isdefined(level.radios))
        radios = level.radios.size;
    test_assert(radios >= 2, "koth radios", ">=2", radios);

    test_step("every radio has its trigger and the gametype tag");
    paired = 0;
    tagged = 0;
    if (isdefined(level.radios))
    {
        foreach (radio in level.radios)
        {
            if (isdefined(radio.trig))
                paired++;
            if (isdefined(radio.script_gameobjectname) && issubstr(radio.script_gameobjectname, "koth"))
                tagged++;
        }
    }
    test_assert(paired == radios, "every radio paired with a trigger", radios, paired);
    test_assert(tagged == radios, "every radio tagged for koth", radios, tagged);
    test_log("radios " + radios + ", paired " + paired + ", tagged " + tagged);

    test_done(1);
}
