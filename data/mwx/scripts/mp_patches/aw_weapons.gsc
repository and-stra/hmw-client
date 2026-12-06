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

	// F1 (6 Dec): the AW crossbow has exactly one def (`iw5_exocrossbow_mp`): the attachments are
	// engine-side (N36c) and the camo is applied to the base model. Appending `_<attachment>` or
	// `_camoNNN` built a name with no def, the give failed and the player kept the secondary - the
	// playtest's "crossbow not shown, stuck on the secondary". Keep the plain name.
	if (ref == "iw5_exocrossbow")
		return name;

	if (isdefined(attachment1) && attachment1 != "" && attachment1 != "none")
	{
		allowed = maps\mp\_utility::getweaponattachmentarrayfromstats(ref);
		if (common_scripts\utility::array_contains(allowed, attachment1))
		{
			attach = tablelookup("mp/attachkits.csv", 1, attachment1, 2);
			if (!isdefined(attach) || attach == "")
				attach = attachment1;
			name = name + "_" + attach;
		}
	}

	if (isdefined(camo) && camo > 0)
		name = maps\mp\gametypes\_class::buildweaponnamecamo(name, camo);

	return name;
}
