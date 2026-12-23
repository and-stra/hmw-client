// mp_waw_shrine_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_shrine" );
	ent.startdist = 0;
	ent.halfwaydist = 3786.114;
	ent.red = 0.552;
	ent.green = 0.682;
	ent.blue = 0.71;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
