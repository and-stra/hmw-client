// mp_waw_outskirts_fog_hdr: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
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
	ent.hdrcolorintensity = 10.57;
	ent.sunred = 1;
	ent.sungreen = 0;
	ent.sunblue = 0;
}

setupfog()
{
}
