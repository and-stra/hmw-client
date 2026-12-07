// MWX test: spawn the listen host through the team/class menus and hold it (REPLY-CLEANUP-4 item 2).
//
// The team-select and class-select menus are LUI popups; a script cannot click them, but the menu
// scripts close them when `_menus::setteam` runs and the class_select notify arrives (the same
// sequence the other tests use). This entry exists so an ad-hoc run (F2 kill popup, F10 AON hint,
// ST-1 100 gun loads) gets a spawned player without the harness clicking.
//
// dvars:
//   mwx_test_team   "allies" (default) | "axis"
//   mwx_test_class  "class0" (default) | "class1" | ...
#include mwx\tests\_test;

main()
{
    team = getdvar("mwx_test_team", "allies");
    class = getdvar("mwx_test_class", "class0");

    test_step("spawn the listen host (" + team + "/" + class + ")");
    host = test_spawn_host(team, class);
    test_assert(isdefined(host), "a host spawned", "defined", isdefined(host));
    if (!isdefined(host))
        return;

    logprint("mwx spawn: " + host.name + " on " + host.team + " class " + class);
    test_step("host is up: " + host.name);
    test_done();
}
