// MWX test: a mode an era hides cannot be started (ERA-CONTRACT E5b, MODES).
//
// Since the one-list rule (25 Dec) the modes are the same for every era and the only hidden mode
// left is Demolition in era hmw (the user's rule: era hmw stays exactly as it was). tests.json runs
// this with gametype "dd" and mwx_era "hmw": the C++ side must have replaced the gametype with war
// and said why, and the ref must have no gametype table row, so the menu, the vote and the rotation
// cannot offer it. The mode's items are not the reason here (the mode asks for no role), which is
// exactly what the one-list rule removed.

#include mwx\tests\_test;

main()
{
    test_step("era and mode");

    era = scripts\mp\mwx_era::name();
    test_assert(era == "hmw", "the era is hmw", "hmw", era);
    test_assert(scripts\mp\mwx_era::mode_state("dd") == "hidden", "Demolition is hidden in era hmw",
        "hidden", scripts\mp\mwx_era::mode_state("dd"));
    // the modes that were hidden per era before the one-list rule are visible everywhere now
    test_assert(scripts\mp\mwx_era::mode_state("aon") != "hidden", "All or Nothing is not hidden",
        "not hidden", scripts\mp\mwx_era::mode_state("aon"));

    test_step("the start");

    // the gametype dvar the map was started with must have been rewritten to war
    gametype = getdvar("g_gametype");
    test_assert(gametype == "war", "a hidden mode cannot be started by dvar", "war", gametype);

    test_step("the menu side");

    // the ref is not offered: the C++ dropped it from the whitelist and the table
    name = tablelookup("mp\gametypesTable.csv", 0, "dd", 1);
    test_assert(!isdefined(name) || name == "", "the hidden ref has no gametype table row", "", name);

    test_done(1);
}
