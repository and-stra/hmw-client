// mp_waw_castle_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_castle" );
	ent.startdist = 814.911;
	ent.halfwaydist = 2738.677;
	ent.red = 0.657198;
	ent.green = 0.657198;
	ent.blue = 0.657198;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
