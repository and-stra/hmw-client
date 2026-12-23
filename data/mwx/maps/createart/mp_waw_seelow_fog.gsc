// mp_waw_seelow_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_seelow" );
	ent.startdist = 0;
	ent.halfwaydist = 4998.269;
	ent.red = 0.72;
	ent.green = 0.76;
	ent.blue = 0.96;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
