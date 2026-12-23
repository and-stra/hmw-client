// mp_waw_drum_fog_hdr: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_drum" );
	ent.startdist = 260;
	ent.halfwaydist = 1289.508;
	ent.red = 0.80;
	ent.green = 0.80;
	ent.blue = 0.76;
	ent.maxopacity = 1;
	ent.transitiontime = 0;
	ent.sunfogenabled = 0;
	ent.hdrcolorintensity = 9.90;
	ent.sunred = 1;
	ent.sungreen = 0;
	ent.sunblue = 0;
}

setupfog()
{
}
