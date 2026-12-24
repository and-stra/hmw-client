// MWX test: a mode the era hides cannot be started (ERA-CONTRACT E5b, MODES).
// tests.json runs this with gametype "aon" and mwx_era "mwr" - AON is hidden in MWR (no throwing
// knife). The C++ side must have replaced the gametype with war and said why, and the mode's role
// must have no value, so the mode script cannot hand out a gun of another era.

#include mwx\tests\_test;

main()
{
    test_step("era and mode");

    era = scripts\mp\mwx_era::name();
    test_assert(era == "mwr", "the era is mwr", "mwr", era);
    test_assert(scripts\mp\mwx_era::mode_state("aon") == "hidden", "All or Nothing is hidden in MWR",
        "hidden", scripts\mp\mwx_era::mode_state("aon"));
    test_assert(!isdefined(scripts\mp\mwx_era::role("aon_lethal")), "no throwing knife for the mode",
        "undefined", "defined");

    test_step("the start");

    // the gametype dvar the map was started with must have been rewritten to war
    gametype = getdvar("g_gametype");
    test_assert(gametype == "war", "a hidden mode cannot be started by dvar", "war", gametype);

    test_step("the menu side");

    // the ref is not offered: the C++ dropped it from the whitelist and the table
    name = tablelookup("mp\gametypesTable.csv", 0, "aon", 1);
    test_assert(!isdefined(name) || name == "", "the hidden ref has no gametype table row", "", name);

    test_done(1);
}
