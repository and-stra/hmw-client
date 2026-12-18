main()
{
    maps\mp\mp_spark_precache::main();
    maps\createart\mp_spark_art::main();
    maps\mp\mp_spark_fx::main();
    mwx_mode_tags();
    maps\mp\_load::main();

    maps\mp\mp_spark_lighting::main();
    maps\mp\mp_spark_aud::main();
    maps\mp\_compass::setupminimap( "compass_map_mp_spark" );
    game["attackers"] = "allies";
    game["defenders"] = "axis";
    level thread animatefusioncore();
    level thread animateassemblyarms();
    level thread animaterobotline();
    level thread animatehangingexos();
    level thread fixcarepackagelinkingtofans();

    if ( level.nextgen )
    {
        level thread vistadroppods();
        level thread spinfans();

        if ( level.gametype == "ball" )
            level thread uplinkballvisionset();
    }

    level.missileitemclipdelay = 0;
    level thread patchclip();
}

animatefusioncore()
{
    var_0 = [ "fusion_core_spin" ];
    var_1 = [ "fusion_core_spin" ];
    var_2 = getent( "fusion_core", "targetname" );

    if ( isdefined( var_2 ) )
        maps\mp\_audio::scriptmodelplayanimwithnotify_uniquename( var_2, "mp_spark_fusion_core_spin", "aud_fusion_core_notify", var_0, var_1, "fusionCore_end_01", "fusionCore_end_02", "fusionCore_end_03" );
}

animateassemblyarms()
{
    var_0 = getent( "robot_anim_node", "targetname" );

    if ( !isdefined( var_0 ) )
        return;

    if ( !isdefined( var_0.angles ) )
        var_0.angles = ( 0, 0, 0 );

    var_1 = getentarray( "lab_assembly_robot_arm_02_scaled_anim", "targetname" );

    for ( var_2 = 0; var_2 < var_1.size; var_2++ )
        var_1[var_2] scriptmodelplayanimdeltamotionfrompos( "mp_spark_assembly_arm_0" + ( var_2 + 1 ), var_0.origin, var_0.angles, "nothing" );

    var_3 = getentarray( "spk_exolab_track_exo_hanger2", "targetname" );

    for ( var_2 = 0; var_2 < var_3.size; var_2++ )
        var_3[var_2] scriptmodelplayanimdeltamotionfrompos( "mp_spark_assembly_exo_0" + ( var_2 + 1 ), var_0.origin, var_0.angles, "nothing" );
}

animaterobotline()
{
    var_0 = getent( "assembly_line_node", "targetname" );

    if ( !isdefined( var_0 ) )
        return;

    if ( !isdefined( var_0.angles ) )
        var_0.angles = ( 0, 0, 0 );

    var_1 = getentarray( "spk_exolab_track_robot_hanger", "targetname" );

    for ( var_2 = 0; var_2 < var_1.size; var_2++ )
        var_1[var_2] scriptmodelplayanimdeltamotionfrompos( "mp_spark_robot_line_0" + ( var_2 + 1 ), var_0.origin, var_0.angles, "nothing" );
}

animatehangingexos()
{
    var_0 = getent( "assembly_line_node", "targetname" );

    if ( !isdefined( var_0 ) )
        return;

    if ( !isdefined( var_0.angles ) )
        var_0.angles = ( 0, 0, 0 );

    var_1 = getentarray( "spk_exolab_track_exo_hanger", "targetname" );

    if ( var_1.size < 3 )
        return;

    var_1[0] scriptmodelplayanimdeltamotionfrompos( "mp_spark_exo_line_01", var_0.origin, var_0.angles, "nothing" );
    var_1[1] scriptmodelplayanimdeltamotionfrompos( "mp_spark_exo_line_03", var_0.origin, var_0.angles, "nothing" );
    var_1[2] scriptmodelplayanimdeltamotionfrompos( "mp_spark_exo_line_05", var_0.origin, var_0.angles, "nothing" );
    var_1 = getentarray( "spk_exolab_track_hanger", "targetname" );

    if ( var_1.size < 2 )
        return;

    var_1[0] scriptmodelplayanimdeltamotionfrompos( "mp_spark_exo_line_02", var_0.origin, var_0.angles, "nothing" );
    var_1[1] scriptmodelplayanimdeltamotionfrompos( "mp_spark_exo_line_04", var_0.origin, var_0.angles, "nothing" );
}

vistadroppods()
{
    var_0 = 24000;
    var_1 = 1;
    var_2 = 4;
    var_3 = 15;
    level.sparkdroppods = getentarray( "vistaMissilePods", "targetname" );
    level.sparkdroplocations = getentarray( "vistaMissileSpawn", "targetname" );
    level.sparkdroplocationindex = 0;

    if ( level.sparkdroplocations.size == 0 )
        return;

    if ( level.sparkdroppods.size == 0 )
    {
        for ( var_4 = 0; var_4 < 4; var_4++ )
        {
            var_5 = spawn( "script_model", ( 0, 0, -10000 ) );
            var_5 setmodel( "spk_vehicle_mil_drop_pod" );
            level.sparkdroppods[level.sparkdroppods.size] = var_5;
        }
    }

    foreach ( var_7 in level.sparkdroplocations )
    {
        var_8 = getent( var_7.target, "targetname" );
        var_7.end = var_8.origin;
        var_9 = vectornormalize( var_7.origin - var_8.origin );
        var_7.start = var_8.origin + var_9 * var_0;
        var_7.startangles = vectortoangles( var_9 ) + ( 270, 0, 0 );
    }

    wait 1;
    level.sparkdroplocations = common_scripts\utility::array_randomize( level.sparkdroplocations );

    for ( var_4 = 0; var_4 < level.sparkdroppods.size; var_4++ )
    {
        var_11 = level.sparkdroppods[var_4];
        level thread firepod( var_11 );
        var_12 = randomfloatrange( var_1, var_2 );
        wait( var_12 );
    }

    for (;;)
    {
        level waittill( "podComplete", var_11 );
        var_13 = var_3 + var_1;
        var_14 = var_3 + var_2;
        var_12 = randomfloatrange( var_13, var_14 );
        level thread firepod( var_11, var_12 );
    }
}

firepod( var_0, var_1 )
{
    var_2 = 8;

    if ( isdefined( var_1 ) )
        wait( var_1 );

    playfxontag( common_scripts\utility::getfx( "mp_spark_drop_pod" ), var_0, "tag_fx" );
    var_0 playloopsound( "incoming_ambient_pods_lp" );

    if ( level.sparkdroplocationindex >= level.sparkdroplocations.size )
    {
        level.sparkdroplocations = common_scripts\utility::array_randomize( level.sparkdroplocations );
        level.sparkdroplocationindex = 0;
    }

    var_3 = level.sparkdroplocations[level.sparkdroplocationindex];
    level.sparkdroplocationindex++;
    var_0 dontinterpolate();
    var_0.origin = var_3.start;
    var_0.angles = var_3.startangles;
    var_0 moveto( var_3.end, var_2, var_2, 0 );
    wait( var_2 );
    killfxontag( common_scripts\utility::getfx( "mp_spark_drop_pod" ), var_0, "tag_fx" );
    var_0 stoploopsound();
    playfx( common_scripts\utility::getfx( "mp_spark_drop_pod_impact" ), var_3.end );
    level notify( "podComplete", var_0 );
}

spinfans()
{
    var_0 = getentarray( "spk_wall_fan_blade_rotate_fast_01", "targetname" );

    foreach ( var_2 in var_0 )
        var_2 thread fan1spin();
}

fan1spin()
{
    if ( !isdefined( self ) )
        return;

    var_0 = 500;
    var_1 = 20000;

    for (;;)
    {
        self rotatevelocity( ( var_0, 0, 0 ), var_1 );
        wait( var_1 );
    }
}

fixcarepackagelinkingtofans()
{
    common_scripts\utility::array_thread( getentarray( "com_wall_fan_blade_rotate_slow", "targetname" ), ::fannocontents );
    common_scripts\utility::array_thread( getentarray( "com_wall_fan_blade_rotate", "targetname" ), ::fannocontents );
    common_scripts\utility::array_thread( getentarray( "com_wall_fan_blade_rotate_fast", "targetname" ), ::fannocontents );
    common_scripts\utility::array_thread( getentarray( "spk_wall_fan_blade_rotate_fast_01", "targetname" ), ::fannocontents );
}

fannocontents()
{
    self setcontents( 0 );
}

uplinkballvisionset()
{
    for (;;)
    {
        level waittill( "connected", var_0 );
        var_0 thread playerhandleuplinkvisionset();
    }
}

playerhandleuplinkvisionset()
{
    self endon( "disconnect" );

    for (;;)
    {
        var_0 = self getcurrentprimaryweapon();

        if ( isdefined( var_0 ) )
        {
            if ( issubstr( var_0, "iw5_carrydrone" ) )
            {
                self setclienttriggervisionset( "mp_spark_uplink_inview", 0.3 );
                self lightsetoverrideenableforplayer( "mp_spark_uplink_inview", 0.3 );
            }
            else
            {
                self setclienttriggervisionset( "", 0.5 );
                self lightsetoverrideenableforplayer( 0.5 );
            }
        }

        waitframe();
    }
}

patchclip()
{
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( -63, 165, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( 212, 129, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( 493, 125, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( 819, 216, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( 819, 1082, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( 496, 1170, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( 209, 1168, 896 ), ( 90, 0, 0 ) );
    maps\mp\_utility::spawnpatchclip( "patchclip_vehicle_16_64_64", ( -57, 1128, 896 ), ( 90, 0, 0 ) );
}

// MWX: retag the AW mode entities to the names H1's gametypes look up (Q6, A2).
//
// AW labels its objectives with `script_gameobjectname`:
//   dom onslaught | sd | sab | hp | ctf | gtnw | twar_zone
// H1's gametypes use targetnames instead. Most AW names already match H1's:
//   sab_bomb / sab_bomb_allies / sab_bomb_axis / sab_bomb_defuse_*  (H1 sab.gsc)
//   hp_zone_trigger / hp_zone_trigger_augmented / hp_zone_center    (H1 hp.gsc)
//   sd_bomb / sd_bomb_pickup_trig / bombzone                        (H1 sd)
//   twar_zone                                                       (H1 war)
// Two modes need help, and only for their own gametype (the same entities feed SD on this map):
//   dom  - H1's dom.gsc does getEntArray("flag_primary", "targetname") (>= 2, unique script_label).
//          Every AW map already ships 3 flag_primary (some also a flag_primary_augmented twin for
//          onslaught), so rename only when the map has no usable flag set of its own.
//   sab  - H1's sab.gsc wants `sab_bomb` (a script_model for the carry visuals),
//          `sab_bomb_pickup_trig`, the two `sab_bomb_allies`/`sab_bomb_axis` plant zones and the
//          `sab_bomb_defuse_*` spots. The 13 AW maps without `sab` entities ship the SD set instead
//          (AW-MODES-SURVEY), so SD's bomb model and two bombzone triggers are reused, with the
//          defuse origins spawned on top of them and a pickup trigger added when the map has none.
// koth is not a rename: H1's koth wants `hq_hardpoint` radios plus `radiotrigger` triggers touching
// them, which AW does not carry for most maps - the radios are spawned at the map's hp zone centres.
//
// Run it from the map script before `_load::main()` (the gametype is set up there).

mwx_mode_tags()
{
	gametype = getdvar( "g_gametype" );

	// H1 seeds level.globalvariable before a gametype starts; on the ported maps it is undefined and
	// hp's onstartgametype writes level.globalvariable[0] first (L8/L19 crash at Scr_EvalVariableField).
	// AW-LAST: only hp and koth get the seed. Every other gametype (ph included) keeps the level state
	// it had before aw-last, where level.globalvariable is undefined - the ph crash on mp_greenband
	// that appeared once this helper landed in every map script is the same VM class (0x50a11f).
	if ( gametype == "hp" || gametype == "koth" )
	{
		if ( !isdefined( level.globalvariable ) )
		{
			level.globalvariable = [];
		}
		// L21: hp's onstartgametype hands level.globalvariable to _gameobjects::main() as the
		// keep list, and fills [0] only for the H1/IW4 map names. On a port the list stayed
		// empty, so main() deleted every tagged entity - including the map's `hq_hardpoint`
		// radios (tagged "hq"). setupzones() then died on the empty array, level.zones and
		// level.zone stayed undefined and getspawnpoint_hardpoint() errored inside
		// avoidspawninzone (undefined zone), so spawnplayer() never finished: every player sat
		// at the intermission origin. H1's hp sets "hp" here; the radios carry "hp" from the
		// retag below, so they survive the cleanup.
		if ( gametype == "hp" && !isdefined( level.globalvariable[0] ) )
		{
			level.globalvariable[0] = "hp";
		}
		// L21: hp's setupgametype() only assigns level.getspawnpoint for the map names in its
		// is_not_h1_map()/ish1map() switches; a port is in neither list, so it keeps
		// _globallogic's ::blank. The selector then returns undefined, spawnplayer() dies on
		// `var_2.origin` and every player - host and bots - stays at the map's
		// mp_global_intermission origin (weapons/HUD come up, nobody moves). The ports ship
		// mp_tdm_spawn and no mp_hp_spawn, which is exactly what the IW4 selector reads.
		if ( gametype == "hp" )
		{
			level thread mwx_hp_spawnpoint();
		}
	}

	if ( gametype == "dom" )
	{
		flags = getentarray( "flag_primary", "targetname" );
		if ( !isdefined( flags ) || flags.size < 2 )
		{
			points = getentarray( "dom onslaught", "script_gameobjectname" );
			if ( isdefined( points ) )
			{
				foreach ( point in points )
				{
					point.targetname = "flag_primary";
				}
			}
		}
	}

	// H1's _gameobjects::main() keeps only the entities whose script_gameobjectname lists the
	// gametype; MW3 ships the hq_hardpoint radios with "hq" only, so hp/koth read deleted entities
	// (L19). Add the running gametype to the radios before the gametype starts.
	if ( gametype == "hp" || gametype == "koth" )
	{
		radios = getentarray( "hq_hardpoint", "targetname" );
		if ( isdefined( radios ) )
		{
			foreach ( radio in radios )
			{
				name = radio.script_gameobjectname;
				if ( !isdefined( name ) )
				{
					name = "";
				}
				if ( !issubstr( name, gametype ) )
				{
					radio.script_gameobjectname = name + " " + gametype;
				}
			}
		}
	}
	// koth: H1's koth.gsc setupradios() wants >= 2 `hq_hardpoint` radios, each inside exactly one
	// `radiotrigger`, else it calls error() + abortlevel() and the match never starts (the client
	// waits forever - AW-FIX-2-2's "koth hang"). AW ships one radio per map (mp_dam 5, mp_prison 7)
	// or none, and `istouching` needs a brush trigger, so a map with fewer than 2 radios reuses the
	// AW hp zone brushes: a `hp_zone_trigger` becomes a `radiotrigger` and gets a radio spawned on
	// its floor (the AW hp zones are the map's own objective spots). hp reads hq_hardpoint on these
	// maps, not hp_zone_trigger, so the rename only matters inside a koth match.
	// The radio/trigger pairing is verified afterwards (exactly one trigger per radio) and a pair
	// that fails is undone, because one radio touching two triggers is also a setupradios error.
	if ( gametype == "koth" )
	{
		mapname = getdvar( "mapname" );
		radios = getentarray( "hq_hardpoint", "targetname" );
		// CF3-OBJ: 13 AW maps ship one prefab `hq_hardpoint` + `radiotrigger` far outside the
		// playable map (-8507 9342.5 30, >10k units from every hp zone centre; mp_dam/mp_prison
		// real radios sit <200 from one). It has no path node and no player can reach it, yet
		// koth counts it as a radio, bots log `no path node near radio_0` and koth rotates to it.
		// Drop radios far from the map's own hp zones before counting/spawning.
		if ( isdefined( radios ) && radios.size > 0 )
		{
			centres = getentarray( "hp_zone_center", "targetname" );
			if ( isdefined( centres ) && centres.size > 0 )
			{
				alltrigs = getentarray( "radiotrigger", "targetname" );
				keep = [];
				foreach ( radio in radios )
				{
					dummy = 1;
					foreach ( centre in centres )
					{
						if ( distance( radio.origin, centre.origin ) < 4096 )
						{
							dummy = 0;
						}
					}
					if ( dummy )
					{
						if ( isdefined( alltrigs ) )
						{
							foreach ( rtrig in alltrigs )
							{
								if ( radio istouching( rtrig ) )
								{
									rtrig delete();
								}
							}
						}
						radio delete();
					}
					else
					{
						keep[keep.size] = radio;
					}
				}
				radios = keep;
			}
		}
		count = 0;
		model = "";
		if ( isdefined( radios ) )
		{
			count = radios.size;
			if ( count > 0 && isdefined( radios[0].model ) )
			{
				// the map's own radio prop (no assumption about the name; the map ships it)
				model = radios[0].model;
			}
		}
		if ( count < 2 )
		{
			if ( model == "" )
			{
				// no radio on the map: a prop the client always loads (stock set: common_mp),
				// never a model-less radio (players would only see the waypoint)
				model = "com_plasticcase_beige_big";
			}
			trigs = getentarray( "hp_zone_trigger", "targetname" );
			if ( isdefined( trigs ) )
			{
				// koth reads radio.target (getentarray of the visuals it hides/shows); a
				// model-less script_model is harmless there, so one shared visual is enough.
				visual = spawn( "script_model", ( 0, 0, 0 ) );
				visual.targetname = "mwx_hq_visual";

				used = [];
				centres = getentarray( "hp_zone_center", "targetname" );
				foreach ( trig in trigs )
				{
					// CF3-KOTH: AW hp zones on exo-only rooftops/cliffs have no H1 path; a koth
					// radio spawned there cannot be walked to (climate_3 2/5, perplex_1 3/5,
					// sector17 4/5). Match each hp trigger to its nearest hp_zone_center and skip
					// the zones the hp path already marks unreachable, plus stray prefab triggers
					// with no centre near them (fracture's (0,0,0), greenband's 4799 2314). The
					// nearest-centre radius is 256: legitimate triggers on AW maps sit <= 243 out
					// (lair's 289 trigger is a duplicate that still leaves four usable radios).
					if ( isdefined( centres ) )
					{
						near = undefined;
						neard = 1000000;
						foreach ( centre in centres )
						{
							d = distance( trig.origin, centre.origin );
							if ( d < neard )
							{
								neard = d;
								near = centre;
							}
						}
						if ( !isdefined( near ) || neard > 256 || mwx_koth_zone_bad( mapname, near.origin ) )
						{
							continue;
						}
					}
					busy = 0;
					// a trigger that already holds a radio, or sits next to a chosen one, is
					// left alone: overlapping brushes make one radio touch two triggers
					if ( isdefined( radios ) )
					{
						foreach ( radio in radios )
						{
							if ( radio istouching( trig ) || distance( radio.origin, trig.origin ) < 256 )
							{
								busy = 1;
							}
						}
					}
					foreach ( other in used )
					{
						if ( distance( other.origin, trig.origin ) < 512 )
						{
							busy = 1;
						}
					}
					if ( busy )
					{
						continue;
					}

					trig.targetname = "radiotrigger";

					// the brush origin is the volume centre: trace down to the floor so the radio
					// stands on the ground instead of floating
					origin = trig.origin;
					trace = bulletTrace( origin, origin + ( 0, 0, -512 ), 0, undefined );
					if ( isdefined( trace ) && trace["fraction"] < 1 )
					{
						origin = trace["position"] + ( 0, 0, 2 );
					}

					radio = spawn( "script_model", origin );
					radio.targetname = "hq_hardpoint";
					radio.target = "mwx_hq_visual";
					radio setmodel( model );
					trig.mwxradio = radio;
					used[used.size] = trig;

					// no script_gameobjectname: _gameobjects::main() only deletes tagged
					// entities, so the spawned set survives the gametype's cleanup.
				}

				// verify: every spawned radio inside exactly one of the renamed triggers, and no
				// map radio inside one of them; undo the pairs that break that (setupradios would
				// report "touching more than one" / "not inside any" and abort the level)
				foreach ( trig in used )
				{
					radio = trig.mwxradio;
					hits = 0;
					foreach ( other in used )
					{
						if ( radio istouching( other ) )
						{
							hits++;
						}
					}
					if ( hits != 1 )
					{
						radio setorigin( trig.origin );
						hits = 0;
						foreach ( other in used )
						{
							if ( radio istouching( other ) )
							{
								hits++;
							}
						}
					}
					if ( hits != 1 )
					{
						radio delete();
						trig.targetname = "hp_zone_trigger";
					}
				}
				if ( isdefined( radios ) )
				{
					foreach ( radio in radios )
					{
						foreach ( trig in used )
						{
							if ( isdefined( trig.mwxradio ) && radio istouching( trig ) )
							{
								trig.mwxradio delete();
								trig.targetname = "hp_zone_trigger";
								trig.mwxradio = undefined;
							}
						}
					}
				}

				// last resort: a map whose hp brushes do not contain their own origin (or overlap
				// so much that the pairs were undone) gets a radio + trigger_radius on its hp zone
				// centres. istouching needs bounds on both sides, so the radio carries its model.
				left = 0;
				if ( isdefined( radios ) )
				{
					left = radios.size;
				}
				foreach ( trig in used )
				{
					if ( isdefined( trig.mwxradio ) )
					{
						left++;
					}
				}
				if ( left < 2 )
				{
					centres = getentarray( "hp_zone_center", "targetname" );
					if ( isdefined( centres ) )
					{
						foreach ( centre in centres )
						{
							if ( left < 2 )
							{
								far = 1;
								foreach ( other in used )
								{
									// CF3-KOTH: a used trigger whose radio failed verification has
									// mwxradio undefined and is not a radio; do not let it block
									// the centre fallback (mp_sector17 then had too few radios).
									if ( isdefined( other.mwxradio ) && distance( other.origin, centre.origin ) < 128 )
									{
										far = 0;
									}
								}
								if ( far && !mwx_koth_zone_bad( mapname, centre.origin ) )
								{
									origin = centre.origin;
									trace = bulletTrace( origin, origin + ( 0, 0, -512 ), 0, undefined );
									if ( isdefined( trace ) && trace["fraction"] < 1 )
									{
										origin = trace["position"] + ( 0, 0, 2 );
									}
									radio = spawn( "script_model", origin );
									radio.targetname = "hq_hardpoint";
									radio.target = "mwx_hq_visual";
									radio setmodel( model );
									trig = spawn( "trigger_radius", origin, ( 0, 0, 0 ), 192, 192 );
									trig.targetname = "radiotrigger";
									// trigger_radius bounds are not visible to istouching in the
									// same frame; trust it here, koth's setupradios verifies it
									// once the level starts.
									left++;
								}
							}
						}
					}
					// CF3-KOTH: mp_sector17 has only one walkable hp zone (the other four are
					// exo-only cliffs); koth needs at least two radios. Put a second radio on
					// the same walkable trigger: setupradios() only requires each radio to be
					// inside exactly one radiotrigger, it does not require unique triggers.
					// (A synthetic trigger_radius was rejected by setupradios and aborted the
					// level; reusing the verified brush keeps the pair valid.)
					if ( left < 2 && mapname == "mp_sector17" )
					{
						foreach ( usedtrig in used )
						{
							if ( left < 2 && isdefined( usedtrig.mwxradio ) )
							{
								origin = usedtrig.mwxradio.origin;
								radio = spawn( "script_model", origin );
								radio.targetname = "hq_hardpoint";
								radio.target = "mwx_hq_visual";
								radio setmodel( model );
								left++;
							}
						}
					}
				}
			}
		}
	}

	// MW3 hp (L19, PARALLEL-1 P2): HMW's hp.gsc fills level.zones only inside is_not_h1_map()/
	// ish1map(), so on our ports it stays undefined and hardpointmainloop() indexes an undefined
	// array (no zone, no HQ). Build the list here from the radios the map already ships, with the
	// gametype's own matcher - setupzones() then only copies it (neither of its branches runs).
	// AW-FINAL P5b mirror: a radio that no radiotrigger touches gets its own trigger_radius
	// (matchzonestotriggers drops a radio without a trigger).
	if ( gametype == "hp" && !isdefined( level.zones ) )
	{
		if ( !isdefined( getent( "hp_zone_center", "targetname" ) ) && !isdefined( getent( "hp_zone_trigger", "targetname" ) ) )
		{
			radios = getentarray( "hq_hardpoint", "targetname" );
			if ( isdefined( radios ) && radios.size > 0 )
			{
				trigs = getentarray( "radiotrigger", "targetname" );
				foreach ( radio in radios )
				{
					covered = 0;
					if ( isdefined( trigs ) )
					{
						foreach ( trig in trigs )
						{
							if ( radio istouching( trig ) )
							{
								covered = 1;
								break;
							}
						}
					}
					if ( !covered )
					{
						trig = spawn( "trigger_radius", radio.origin, ( 0, 0, 0 ), 96, 96 );
						trig.targetname = "radiotrigger";
					}
				}

				// the matcher creates the zone useobjects (with objective ids) now; _gameobjects::
				// init() resets level.objidstart to 0 later, so keep our ids above that range.
				if ( !isdefined( level.objidstart ) )
				{
					level.objidstart = 100;
				}
				level.zones = maps\mp\gametypes\hp::matchzonestotriggers( radios, getentarray( "radiotrigger", "targetname" ) );
			}
		}
	}
	if ( gametype == "sab" && !isdefined( getent( "sab_bomb_allies", "targetname" ) ) )
	{
		// CF3-OBJ: mp_bigben2 ships sab_bomb + sab_bomb_pickup_trig but none of the plant zones;
		// renaming its SD bomb/pickup as well created two entities of each name and H1's
		// sabotage() aborted (level.sabbomb stayed undefined). Keep a native sab_bomb/pickup.
		bomb = getent( "sd_bomb", "targetname" );
		if ( isdefined( bomb ) && !isdefined( getent( "sab_bomb", "targetname" ) ) )
		{
			bomb.targetname = "sab_bomb";
		}

		zones = getentarray( "bombzone", "targetname" );
		if ( isdefined( zones ) && zones.size > 1 )
		{
			zones[0].targetname = "sab_bomb_allies";
			zones[1].targetname = "sab_bomb_axis";

			defuse = spawn( "script_origin", zones[0].origin );
			defuse.targetname = "sab_bomb_defuse_allies";
			defuse = spawn( "script_origin", zones[1].origin );
			defuse.targetname = "sab_bomb_defuse_axis";
		}

		pickup = getent( "sd_bomb_pickup_trig", "targetname" );
		if ( isdefined( pickup ) && !isdefined( getent( "sab_bomb_pickup_trig", "targetname" ) ) )
		{
			pickup.targetname = "sab_bomb_pickup_trig";
		}
		else if ( isdefined( bomb ) && !isdefined( getent( "sab_bomb_pickup_trig", "targetname" ) ) )
		{
			pickup = spawn( "trigger_radius", bomb.origin, ( 0, 0, 0 ) );
			pickup.radius = 128;
			pickup.targetname = "sab_bomb_pickup_trig";
		}

		// _gameobjects::main() deletes every entity whose script_gameobjectname is not one of the
		// gametype's names (sab, airdrop_pallet, boost_*), and it runs after sabotage() made the
		// objects: the AW SD set vanished (no trigger, no bomb model, no bombzone targets). Re-tag
		// the set so the cleanup keeps it. getentarray() does not index script_gameobjectname, so
		// walk every entity (the same way _gameobjects::main does).
		foreach ( e in getentarray() )
		{
			if ( isdefined( e.script_gameobjectname ) )
			{
				if ( e.script_gameobjectname == "sd" || e.script_gameobjectname == "bombzone" )
				{
					e.script_gameobjectname = "sab";
				}
			}
		}

		// the gametype's own onstartgametype runs sabotage() once the match starts; this re-run
		// only covers a start that already ran it (level.objidstart is set then).
		if ( !isdefined( level.sabbomb ) && isdefined( level.objidstart ) && isdefined( getent( "sab_bomb_pickup_trig", "targetname" ) ) )
		{
			level thread maps\mp\gametypes\sab::sabotage();
		}
	}
}

// CF3-KOTH: same AW unreachable-zone table as scripts/mp/mwx_hp_aw.gsc::mwx_hp_zone_walkable.
// It is duplicated here because mode_tags.gsc is inlined into the map scripts (which cannot call
// into the separate scripts/mp file); keep the two tables in sync when a zone entry changes.
mwx_koth_zone_bad( mapname, origin )
{
	switch ( mapname )
	{
	case "mp_blackbox":
		if ( distance( origin, (-1060, -456, 1148) ) < 64 )
			return 1;
		if ( distance( origin, (-1600, 1332, 852) ) < 64 )
			return 1;
		break;
	case "mp_climate_3":
		if ( distance( origin, (42, 1260, 216) ) < 64 )
			return 1;
		if ( distance( origin, (288, -1361, 272) ) < 64 )
			return 1;
		break;
	case "mp_clowntown3":
		if ( distance( origin, (-1040, -1128, 256) ) < 64 )
			return 1;
		break;
	case "mp_dam":
		if ( distance( origin, (824, 2308, 44) ) < 64 )
			return 1;
		break;
	case "mp_greenband":
		if ( distance( origin, (-92, 636, 71) ) < 64 )
			return 1;
		if ( distance( origin, (-488, -572, 51) ) < 64 )
			return 1;
		break;
	case "mp_highrise2":
		if ( distance( origin, (588, 6400, 2892) ) < 64 )
			return 1;
		break;
	case "mp_lab2":
		if ( distance( origin, (-1548, -615, 460) ) < 64 )
			return 1;
		if ( distance( origin, (-1020, 222, 383) ) < 64 )
			return 1;
		break;
	case "mp_lair":
		if ( distance( origin, (-434, -1236, 880) ) < 64 )
			return 1;
		if ( distance( origin, (-1600, 32, 792) ) < 64 )
			return 1;
		break;
	case "mp_laser2":
		if ( distance( origin, (1664, 448, 378) ) < 64 )
			return 1;
		if ( distance( origin, (-8, 400, 312) ) < 64 )
			return 1;
		break;
	case "mp_levity":
		if ( distance( origin, (1371, -2558, 1521) ) < 64 )
			return 1;
		if ( distance( origin, (-2024, -1863, 1457) ) < 64 )
			return 1;
		break;
	case "mp_liberty":
		if ( distance( origin, (-1188, 224, 212) ) < 64 )
			return 1;
		if ( distance( origin, (584, 2076, 204) ) < 64 )
			return 1;
		break;
	case "mp_perplex_1":
		if ( distance( origin, (448, 368, 264) ) < 64 )
			return 1;
		if ( distance( origin, (-568, -408, 712) ) < 64 )
			return 1;
		if ( distance( origin, (744, 392, 712) ) < 64 )
			return 1;
		break;
	case "mp_recovery":
		if ( distance( origin, (-64, 604, 193) ) < 64 )
			return 1;
		break;
	case "mp_sector17":
		if ( distance( origin, (1030, 1765, 1262) ) < 64 )
			return 1;
		if ( distance( origin, (-1344, 258, 1470) ) < 64 )
			return 1;
		if ( distance( origin, (-400, 1256, 1408) ) < 64 )
			return 1;
		if ( distance( origin, (-1272, 2322, 1403) ) < 64 )
			return 1;
		break;
	case "mp_seoul2":
		if ( distance( origin, (-420, 2164, 263) ) < 64 )
			return 1;
		if ( distance( origin, (-1242, 1267, 404) ) < 64 )
			return 1;
		break;
	case "mp_torqued":
		if ( distance( origin, (-188, -954, 1082) ) < 64 )
			return 1;
		break;
	case "mp_venus":
		if ( distance( origin, (-1736, 744, 624) ) < 64 )
			return 1;
		break;
	}

	return 0;
}

// L21: see the call in mwx_mode_tags(). _load::main() sets the gametype up (and overwrites
// level.getspawnpoint) after this script has returned, so keep the port's selector in place.
// B5 (15 Dec): a 10 s window was not enough - something sets level.getspawnpoint back to a selector
// that returns undefined later in the match, so every RESPAWN went to mp_global_intermission
// (mp_aground_ss: bots dropped off the map from there, 0 kills / 0 score in 3 min). Hold it for the
// whole match.
mwx_hp_spawnpoint()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		level.getspawnpoint = maps\mp\gametypes\hp::getspawnpointiw4;
		wait 0.05;
	}
}
