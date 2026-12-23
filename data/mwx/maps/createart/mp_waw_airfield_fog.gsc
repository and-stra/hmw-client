// mp_waw_airfield_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_airfield" );
	ent.startdist = 400;
	ent.halfwaydist = 1556.802;
	ent.red = 0.50;
	ent.green = 0.49;
	ent.blue = 0.421;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
