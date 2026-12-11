// MW3 mp_aground_ss -> H1 map script (docs/guides/mw3-maps.md section 5).
// Same shape as mp_hillside_ss: MW3-only helpers are dropped, effects first, then H1's load
// script (spawn logic, gametype start), then the compass. Remove the setupminimap line if the
// compass image is missing (check mwx-logs\missing-assets.log).
main()
{
	maps\createfx\mp_aground_ss_fx::main();
	maps\mp\mp_aground_ss_fx::main();
	maps\mp\_load::main();
	maps\mp\_compass::setupminimap( "compass_map_mp_aground_ss" );
	game["attackers"] = "allies";
	game["defenders"] = "axis";
}