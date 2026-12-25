// The class validators of a match, per era (NIGHT 25 Dec).
//
// HMW's match layer (scripts\mp_patches\custom_weapons) runs in every era, and its validators are
// hardcoded lists of HMW's own content: in era mwr every stock gun and most stock perks of a class were
// refused, so the player spawned with the default rifle and without perks. Another era than hmw answers
// from its own lists and tables instead. Era hmw: nothing is replaced.
#include scripts\mp\mwx_era;

main()
{
    if (name() == "hmw")
        return;

    install();
    // scripts\mp\mwr_weapons.gsc installs its own list at 0.05 s and 0.5 s: ours is the last one
    level thread install_again();
}

install_again()
{
    wait 0.05;
    waittillframeend;
    install();
    wait 0.5;
    waittillframeend;
    install();
}

install()
{
    replacefunc(maps\mp\gametypes\_class::isvalidprimary, ::era_isvalidprimary);
    replacefunc(maps\mp\gametypes\_class::isvalidsecondary, ::era_isvalidsecondary);
    replacefunc(maps\mp\gametypes\_class::isvalidmeleeweapon, ::era_isvalidmeleeweapon);
    replacefunc(maps\mp\gametypes\_class::isvalidcamo, ::era_isvalidcamo);
    replacefunc(maps\mp\gametypes\_class::isvalidreticle, ::era_isvalidreticle);
    replacefunc(maps\mp\perks\_perks::validateperk, ::era_validateperk);
    replacefunc(scripts\mp_patches\custom_weapons::isvalidprimary, ::era_isvalidprimary);
    replacefunc(scripts\mp_patches\custom_weapons::isvalidsecondary, ::era_isvalidsecondary);
    // mwr_weapons.gsc replaces the name builder too early like the checks above: without this the MWR
    // base kit (front part of the MP5) and the double attachments never reached a class gun
    replacefunc(scripts\mp_patches\custom_weapons::buildweaponname, scripts\mp\mwr_weapons::mwx_custom_buildweaponname);
}

in_list(what, ref)
{
    refs = list(what);
    for (i = 0; i < refs.size; i++)
    {
        if (isstring(refs[i]) && refs[i] == ref)
            return true;
    }

    return false;
}

era_isvalidprimary(ref, flag)
{
    if (!isdefined(ref))
        return false;

    return in_list("guns_primary_assault", ref) || in_list("guns_primary_smg", ref)
        || in_list("guns_primary_lmg", ref) || in_list("guns_primary_sniper", ref)
        || in_list("guns_primary_shotgun", ref);
}

era_isvalidsecondary(ref, two_primaries, flag)
{
    if (!isdefined(ref))
        return false;

    if (ref == "none")
        return true;

    if (isdefined(two_primaries) && two_primaries && era_isvalidprimary(ref))
        return true;

    return in_list("guns_secondary_pistol", ref) || in_list("guns_secondary_machine_pistol", ref)
        || in_list("guns_secondary_shotgun", ref) || in_list("guns_secondary_launcher", ref);
}

// era mwr: MWR's melee weapons; era mw2: the slot holds HMW's death streak
era_isvalidmeleeweapon(ref, flag)
{
    if (!isdefined(ref))
        return false;

    if (ref == "none")
        return true;

    if (name() == "mwr")
        return issubstr(ref, "h1_melee");

    return ref == "specialty_combathigh" || ref == "specialty_copycat" || ref == "specialty_finalstand"
        || ref == "specialty_grenadepulldeath";
}

era_isvalidcamo(ref, flag)
{
    return isdefined(ref) && (ref == "none" || tablelookup("mp/camotable.csv", 1, ref, 0) != "");
}

era_isvalidreticle(ref, flag)
{
    return isdefined(ref) && (ref == "none" || tablelookup("mp/reticletable.csv", 1, ref, 0) != "");
}

// the era's perk table names the slot of every perk (and of its pro version)
era_validateperk(slot, ref)
{
    if (isdefined(ref) && tablelookup("mp/perktable.csv", 1, ref, 5) == "Perk_Slot" + (slot + 1))
        return ref;

    return "specialty_null";
}
