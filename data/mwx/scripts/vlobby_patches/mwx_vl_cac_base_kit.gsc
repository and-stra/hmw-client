// GUNS (25 Dec): the Create-a-Class preview of era mwr's MP5 and Mini-Uzi showed the gun without
// its furniture kit "base" (no front part, no default sights) while a match had it.
//
// Why: the virtual lobby builds the preview name in maps\mp\_vl_cac::buildweaponnamecac ->
// maps\mp\gametypes\_class::buildweaponname, and H1's own builder only adds `_f#base` when
// mp\furniturekits\base.csv has a row for the weapon - no zone of this build carries that table
// (nothing in asset_listing\h1 defines it), so the stock builder never adds the kit. The match path
// is fixed by scripts\mp\mwr_weapons.gsc::mwx_add_base_kit, but the vlobby loads
// scripts\vlobby_patches\ instead of scripts\mp\ (src\client\component\gsc\script_loading.cpp), so
// that fix never runs there.
//
// This replaces the preview's name builder with the same rule, era mwr only (era hmw keeps exactly
// what it showed before). The function is a copy of mwx_add_base_kit (mwr_weapons.gsc:141) so the
// preview and the class gun build the same name: h1_mp5_mp_a#none_f#base.
vl_main()
{
    replacefunc(maps\mp\_vl_cac::buildweaponnamecac, ::mwx_vl_buildweaponnamecac);
}

mwx_vl_buildweaponnamecac(ref, attach1, furniture, camo, perks, unused)
{
    // H1's own first step (the three melee bottles use the lobby's own model)
    if (issubstr(ref, "meleebottle") || issubstr(ref, "meleejun6") || issubstr(ref, "meleejun5"))
    {
        furniture = "lby";
    }

    name = maps\mp\gametypes\_class::buildweaponname(ref, attach1, furniture, camo, perks, unused);

    if (getdvar("mwx_era") != "mwr")
    {
        return name;
    }

    return mwx_vl_add_base_kit(name);
}

// copy of scripts\mp\mwr_weapons::mwx_add_base_kit (the front part of the MWR MP5 and the default
// sights of the MP5 and the Mini-Uzi live in the furniture kit "base")
mwx_vl_add_base_kit(name)
{
    if (!isdefined(name) || issubstr(name, "#"))
    {
        return name;
    }

    if (!issubstr(name, "h1_mp5_mp") && !issubstr(name, "h1_uzi_mp"))
    {
        return name;
    }

    tokens = strtok(name, "_");
    attachment = "none";

    if (tokens.size > 4)
    {
        return name;
    }

    if (tokens.size == 4)
    {
        attachment = tokens[3];
    }

    return tokens[0] + "_" + tokens[1] + "_" + tokens[2] + "_a#" + mwx_vl_attach_kit(attachment) + "_f#base";

}

// "a#" takes the name of an attachment KIT (mp/attachkits.csv column 1: "acog"), not of the attachment
// (column 2: "acogmwr") - with the attachment's name the engine gives no weapon at all (25 Dec)
mwx_vl_attach_kit(attachment)
{
    if (attachment == "none")
    {
        return attachment;
    }

    kit = tablelookup("mp/attachkits.csv", 2, attachment, 1);

    if (isdefined(kit) && kit != "")
    {
        return kit;
    }

    // it may be a kit already; an unknown one is left out: the gun matters more than its scope
    if (tablelookup("mp/attachkits.csv", 1, attachment, 1) != "")
    {
        return attachment;
    }

    return "none";
}
