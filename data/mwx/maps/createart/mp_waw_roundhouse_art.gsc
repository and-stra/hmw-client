// mp_waw_roundhouse_art: WaW's fog, set the way H1's multiplayer maps do it (mp_crash_art.gsc).
main()
{
	level.tweakfile = 1;
	if ( isusinghdr() )
	{
		maps\createart\mp_waw_roundhouse_fog_hdr::main();
	}
	else
	{
		maps\createart\mp_waw_roundhouse_fog::main();
	}
	visionsetnaked( "mp_waw_roundhouse", 0 );
	level thread applyfog();
}

applyfog()
{
	for ( i = 0; i < 3; i++ )
	{
		wait 0.5;
		common_scripts\utility::set_fog_to_ent_values( level.vision_set_fog["mp_waw_roundhouse"], 0 );
	}
}
