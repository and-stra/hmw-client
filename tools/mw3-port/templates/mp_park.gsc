// MW3 mp_park -> H1 map script (docs/subsystems/ports/mw3-maps.md section 5).
// Same shape as mp_hillside_ss: effects first, then H1's load script, then the compass.
// Remove the setupminimap line if mwx-logs\missing-assets.log reports the compass image.
main()
{
	maps\createfx\mp_park_fx::main();
	maps\mp\mp_park_fx::main();
	maps\mp\_load::main();
	maps\mp\_compass::setupminimap( "compass_map_mp_park" );
	game["attackers"] = "allies";
	game["defenders"] = "axis";
}
