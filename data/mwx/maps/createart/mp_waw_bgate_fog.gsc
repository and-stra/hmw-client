// mp_waw_bgate_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_bgate" );
	ent.startdist = 1100;
	ent.halfwaydist = 582.953;
	ent.red = 0.49;
	ent.green = 0.55;
	ent.blue = 0.567;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
