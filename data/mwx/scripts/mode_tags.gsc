// MWX: retag the AW mode entities to the names H1's gametypes look up (Q6, A2).
//
// AW labels its objectives with `script_gameobjectname`:
//   dom onslaught | sd | sab | hp | ctf | gtnw | twar_zone
// H1's gametypes use targetnames instead. Most AW names already match H1's:
//   sab_bomb / sab_bomb_allies / sab_bomb_axis / sab_bomb_defuse_*  (H1 sab.gsc)
//   hp_zone_trigger / hp_zone_trigger_augmented / hp_zone_center    (H1 hp.gsc)
//   sd_bomb / sd_bomb_pickup_trig / bombzone                        (H1 sd)
//   twar_zone                                                       (H1 war)
// Domination is the one that differs: H1's `dom.gsc` does
//   getEntArray("flag_primary", "targetname")  (>= 2, `script_label` must be unique)
// so the AW `dom onslaught` points are renamed in place. koth is not a rename: H1's koth wants
// `hq_hardpoint` radios plus `radiotrigger` triggers touching them, which AW does not carry.
//
// Run it from the map script before `_load::main()` (the gametype is set up there).

mwx_mode_tags()
{
	points = getentarray("dom onslaught", "script_gameobjectname");
	if (isdefined(points))
	{
		foreach (point in points)
		{
			point.targetname = "flag_primary";
		}
	}
}