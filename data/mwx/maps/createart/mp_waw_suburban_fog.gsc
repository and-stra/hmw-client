// mp_waw_suburban_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_suburban" );
	ent.startdist = 178;
	ent.halfwaydist = 1426.367;
	ent.red = 0.623;
	ent.green = 0.620;
	ent.blue = 0.508;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
