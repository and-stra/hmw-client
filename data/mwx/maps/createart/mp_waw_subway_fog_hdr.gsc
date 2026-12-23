// mp_waw_subway_fog_hdr: WaW's own fog values in H1's multiplayer form (tools\waw-port\gen-waw-scripts.py).
main()
{
	ent = maps\mp\_art::create_vision_set_fog( "mp_waw_subway" );
	ent.startdist = 500;
	ent.halfwaydist = 847.475;
	ent.red = 0.48;
	ent.green = 0.46;
	ent.blue = 0.42;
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
