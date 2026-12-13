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
	if ( !isdefined( level.globalvariable ) )
	{
		level.globalvariable = [];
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
	// AW hp zone brushes: each `hp_zone_trigger` becomes a `radiotrigger` and gets a radio spawned at
	// its origin (the AW hp zones are the map's own objective spots). hp reads hq_hardpoint on these
	// maps, not hp_zone_trigger, so the rename only matters inside a koth match.
	if ( gametype == "koth" )
	{
		radios = getentarray( "hq_hardpoint", "targetname" );
		count = 0;
		model = "";
		if ( isdefined( radios ) )
		{
			count = radios.size;
			if ( count > 0 )
			{
				// every AW map ships its HQ radio as this prop, so a map that has one also has
				// the model in its zone; a map without a radio gets a model-less (invisible) one.
				model = "mp_prison_plasticcase_beige_big";
			}
		}
		if ( count < 2 )
		{
			trigs = getentarray( "hp_zone_trigger", "targetname" );
			if ( isdefined( trigs ) )
			{
				// koth reads radio.target (getentarray of the visuals it hides/shows); a
				// model-less script_model is harmless there, so one shared visual is enough.
				visual = spawn( "script_model", ( 0, 0, 0 ) );
				visual.targetname = "mwx_hq_visual";
				foreach ( trig in trigs )
				{
					busy = 0;
					if ( isdefined( radios ) )
					{
						foreach ( radio in radios )
						{
							if ( distance( radio.origin, trig.origin ) < 256 )
							{
								busy = 1;
							}
						}
					}
					if ( busy )
					{
						continue;
					}

					trig.targetname = "radiotrigger";

					radio = spawn( "script_model", trig.origin );
					radio.targetname = "hq_hardpoint";
					radio.target = "mwx_hq_visual";
					if ( model != "" )
					{
						radio setmodel( model );
					}

					// no script_gameobjectname: _gameobjects::main() only deletes tagged
					// entities, so the spawned set survives the gametype's cleanup.
				}
			}
		}
	}

	if ( gametype == "sab" && !isdefined( getent( "sab_bomb_allies", "targetname" ) ) )
	{
		bomb = getent( "sd_bomb", "targetname" );
		if ( isdefined( bomb ) )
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
		if ( isdefined( pickup ) )
		{
			pickup.targetname = "sab_bomb_pickup_trig";
		}
		else if ( isdefined( bomb ) )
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
