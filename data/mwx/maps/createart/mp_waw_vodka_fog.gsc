// mp_waw_vodka_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_vodka" );
	ent.startdist = 450;
	ent.halfwaydist = 1363.917;
	ent.red = 0.432;
	ent.green = 0.492;
	ent.blue = 0.459;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
