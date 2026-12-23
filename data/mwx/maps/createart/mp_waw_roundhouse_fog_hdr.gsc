// mp_waw_roundhouse_fog_hdr: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_roundhouse" );
	ent.startdist = 512;
	ent.halfwaydist = 3316.000;
	ent.red = .47;
	ent.green = 0.52;
	ent.blue = 0.47;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
	ent.hdrcolorintensity = 12.00;
	ent.sunred = 1;
	ent.sungreen = 0;
	ent.sunblue = 0;
}

setupfog()
{
}
