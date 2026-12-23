// mp_waw_kneedeep_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_kneedeep" );
	ent.startdist = 600;
	ent.halfwaydist = 374.879;
	ent.red = 0.25;
	ent.green = 0.28;
	ent.blue = 0.29;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
