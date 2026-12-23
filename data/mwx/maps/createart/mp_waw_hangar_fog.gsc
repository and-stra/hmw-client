// mp_waw_hangar_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_hangar" );
	ent.startdist = 878;
	ent.halfwaydist = 722.119;
	ent.red = 0.5;
	ent.green = 0.49;
	ent.blue = 0.5;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
