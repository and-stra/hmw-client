// mp_waw_makin_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_makin" );
	ent.startdist = 700;
	ent.halfwaydist = 2366.668;
	ent.red = 0.115;
	ent.green = 0.123;
	ent.blue = 0.141;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
