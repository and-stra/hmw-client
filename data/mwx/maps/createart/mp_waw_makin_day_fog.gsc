// mp_waw_makin_day_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_makin_day" );
	ent.startdist = 2869;
	ent.halfwaydist = 670.960;
	ent.red = 0.52;
	ent.green = 0.54;
	ent.blue = 0.52;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
