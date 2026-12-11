// MW3 mp_hillside_ss -> H1 map script (docs/guides/mw3-maps.md section 5).
// The MW3 original (decompiled) calls MW3-only helpers; this keeps the effects and the vision,
// starts H1's load script and sets the compass. Order matters: effects, load, compass.
// The compass material compass_map_mp_hillside_ss does not exist yet (no compass image in the MW3
// zone); remove the setupminimap line if the missing image spams the log.
main()
{
	maps\createfx\mp_hillside_ss_fx::main();
	maps\mp\mp_hillside_ss_fx::main();
	maps\mp\mp_hillside_ss_bots::setup();
	maps\mp\_load::main();
	maps\mp\mp_hillside_ss_bots::override_wander();
	maps\mp\_compass::setupminimap( "compass_map_mp_hillside_ss" );
	game["attackers"] = "allies";
	game["defenders"] = "axis";
}

