// Ported Advanced Warfare weapons (W1: the explosive crossbow).
//
// QUEUE-19 part 9: the crossbow is a PRIMARY (sniper) now. The vlobby only loads scripts\mp_patches\,
// so in the lobby HMW's own isvalidprimary (h2_/h1_ whitelist) is the one that decides whether the
// CAC preview accepts the ref - it rejected iw5_exocrossbow and the preview kept the previous gun.
// This script therefore hooks _class::isvalidprimary (and only that one; in a match
// data\mwx\scripts\mp\mwr_weapons.gsc installs the full whitelist).
//
// buildweaponname(): HMW's replacement (scripts/mp_patches/custom_weapons.gsc) builds
// "<ref>_mp_<attachment>" for iw5_* but has no return in that branch, so the class would get an
// undefined weapon name. AW/H1 assets are named "<ref>_mp[_<attachment>]" and attachment variants
// are resolved by the engine from the weapon def, so the name is built directly here.
//
// Camos (W1.1): HMW hands the engine the full name "<ref>_mp[_<attachment>]_camoNNN" and the camo
// index; the engine strips the suffix and applies the mp/camoTable.csv design to the weapon's
// camo-ready material. The suffix is exactly what HMW's own _class::buildweaponnamecamo() builds
// (_camo00N / _camo0NN / _camoNNN), so iw5_* weapons delegate to it too.
//
// Both replacefunc calls run in init(): the loader executes every script's main() first (that is
// where HMW installs its replacements) and init() afterwards, so ours wins.

init()
{
	// Era mwr (tasks\ERA-CONTRACT.md): the crossbow is HMW/AW content and scripts\mp_patches\
	// custom_weapons is not loaded there; the stock _class validators must stay untouched.
	if (scripts\mp\mwx_era::name() == "mwr")
		return;

	replacefunc(maps\mp\gametypes\_class::isvalidprimary, ::aw_isvalidprimary);
	replacefunc(maps\mp\gametypes\_class::buildweaponname, ::aw_buildweaponname);
}

aw_isvalidprimary(weapon, report)
{
	// F1 (6 Dec): always answer with our full whitelist (mwr_weapons.gsc). Before, a non-crossbow ref
	// went to HMW's own list, so whichever replacefunc ran last decided whether an MWR DLC gun was a
	// valid primary at all.
	return scripts\mp\mwr_weapons::mwx_isvalidprimary(weapon, report);
}

aw_buildweaponname(ref, attachment1, attachment2, camo, perks, unused)
{
	if (!isdefined(ref) || ref == "" || ref == "none")
		return ref;

	// 10 Dec: the AW combat knife is removed (user request: no AW knife in mwx). A class saved
	// with it would build "iw5_combatknife_mp", which has no def any more and would leave the
	// melee slot empty; hand the engine "none" - the stock melee (statstable row 3377) - instead.
	if (ref == "iw5_combatknife" || ref == "iw5_combatknife_mp")
	{
		logprint("mwx aw: " + ref + " is removed, using the stock knife");
		return "none";
	}


	if (!issubstr(ref, "iw5_"))
		return scripts\mp_patches\custom_weapons::buildweaponname(ref, attachment1, attachment2, camo, perks);

	// AW naming: <ref>_mp, then _<attachment>. The attachment is only appended when the weapon's
	// statstable attachment list allows it (the same list isvalidattachment checks). The class
	// passes the attach kit name ("acogh2", "reflex"); the AW weapon variants are named by the
	// kit's attach1 ("acog", "reflex"), so map it through mp/attachkits.csv (column 1 -> 2), like
	// HMW's own get_attachment_name(). Then the camo suffix (_camoNNN) HMW's own weapons use, so a
	// selected camo reaches the engine instead of being dropped. buildweaponnamecamo() ignores an
	// undefined/none camo, so a class without a camo keeps the plain name.
	name = ref + "_mp";

	// F1 (6 Dec): the crossbow has one def per sight kit (tools\zone\gen-crossbow-variants.py:
	// iw5_exocrossbow_mp_acog/_reflex/_holo/_thermal). A kit without a def is dropped here (the class
	// still spawns the plain gun) instead of building a name that gives nothing - that was the
	// playtest's "crossbow stuck on the secondary".
	if (isdefined(attachment1) && attachment1 != "" && attachment1 != "none")
	{
		allowed = maps\mp\_utility::getweaponattachmentarrayfromstats(ref);
		if (common_scripts\utility::array_contains(allowed, attachment1))
		{
			attach = tablelookup("mp/attachkits.csv", 1, attachment1, 2);
			if (!isdefined(attach) || attach == "")
				attach = attachment1;
			// N36c (10 Dec): AW's own acog/reflex attachments carry no model, so the crossbow
			// gets its own copies of the MWR optics (acogcrossbow/reflexcrossbow in the
			// hmw_aw_weapons dump) and the composed variant name has to carry that name.
			if (ref == "iw5_exocrossbow")
			{
				if (attach == "acog")
					attach = "acogcrossbow";
				else if (attach == "reflex")
					attach = "reflexcrossbow";
			}
			if (aw_has_variant(ref, attach))
				name = name + "_" + attach;
		}
	}

	// the camo suffix (_camoNNN): the engine strips it and applies the camo design to the weapon's
	// camo-ready material, so it needs no def of its own (the crossbow model has mtl_crossbow_camo)
	if (isdefined(camo) && camo > 0)
		name = maps\mp\gametypes\_class::buildweaponnamecamo(name, camo);

	return name;
}

// F1 (6 Dec): does `<ref>_mp_<attach>` exist as an asset? One row per def the zones ship for a
// single-def AW weapon (generated by tools\zone\gen-crossbow-variants.py, which prints the list).
aw_has_variant(ref, attach)
{
	if (!issubstr(ref, "iw5_"))
		return 1;

	// 6 Dec (late): the engine composes these from the def's attachments list (["acog","reflex"]);
	// the cloned variant defs are gone, so holo/thermal are no longer offered.
	// N36c (10 Dec): the def now lists acogcrossbow/reflexcrossbow (the MWR optics); the plain
	// names stay accepted so an older saved class keeps its sight.
	switch (ref + "_" + attach)
	{
		case "iw5_exocrossbow_acog":
		case "iw5_exocrossbow_reflex":
		case "iw5_exocrossbow_acogcrossbow":
		case "iw5_exocrossbow_reflexcrossbow":
			return 1;
	}

	logprint("mwx aw: no def for " + ref + "_mp_" + attach + ", dropping the attachment");
	return 0;
}
