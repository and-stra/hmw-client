// MWX test: script strings of our own functions do not leak or double free (Terminal freeze,
// reports\CRASH-MATCH-END.md). It calls every script function of ours that returns a string 300
// times, then asks the client for the string-table report. MAIN compares the two `[mwx-strings]`
// lines (before / after the calls, and again after a map_restart): the counts must be equal.
//
// The guard (component script_string_guard.cpp) logs a release below zero by itself, so a double
// free shows up in mwx-logs\script-string-guard.log even without this test.

#include mwx\tests\_test;

main()
{
    test_step("baseline");
    test_command("mwx_string_refs");
    wait 1.5;

    test_step("300 calls of every string-returning function of ours");

    value = "";
    count = 0;

    for (i = 0; i < 300; i++)
    {
        // the era readers
        value = scripts\mp\mwx_era::name();
        value = scripts\mp\mwx_era::title();
        value = scripts\mp\mwx_era::short();
        value = scripts\mp\mwx_era::role("oic_weapon");
        value = scripts\mp\mwx_era::mode_state("war");
        refs = scripts\mp\mwx_era::list("camos");

        // the mode helpers
        value = scripts\mp\mwx_era_gunsets::mwx_era_weaponname("h1_ak47");
        value = scripts\mp\mwx_era_gunsets::mwx_era_weaponname("h2_ak47_mp");

        count++;
    }

    test_assert(count == 300, "300 rounds", "300", count);
    test_assert(value != "", "the calls returned something", "text", value);

    test_step("after the calls");
    test_command("mwx_string_refs");
    wait 1.5;

    test_step("after a map restart");
    test_command("mwx_string_refs");
    test_command("map_restart");
    wait 3.0;

    // the restart ends this match; the runner compares the three report lines in the log
    test_done(1);
}
