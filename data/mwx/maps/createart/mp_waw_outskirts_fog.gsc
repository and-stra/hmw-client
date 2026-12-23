// mp_waw_outskirts_fog: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_outskirts" );
	ent.startdist = 757.425;
	ent.halfwaydist = 19538.035;
	ent.red = 0.74903;
	ent.green = 0.74903;
	ent.blue = 0.74903;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
}

setupfog()
{
}
