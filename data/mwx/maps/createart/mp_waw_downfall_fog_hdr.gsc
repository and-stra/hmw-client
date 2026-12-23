// mp_waw_downfall_fog_hdr: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_downfall" );
	ent.startdist = 759.379;
	ent.halfwaydist = 1703.382;
	ent.red = 0.49;
	ent.green = 0.56;
	ent.blue = 0.6;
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
