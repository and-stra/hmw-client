// MWX eras: the era's weapon sets for the modes (ERA-CONTRACT E5b, MODES).
//
// The era data holds the guns per slot and class (eras.json: guns.primary.<class>, guns.secondary.<class>,
// refs as the game names them, h1_ak47). mwx_era::list answers them per class; these helpers put the
// classes together and turn a ref into the engine weapon name (ref + _mp), which is what
// loadweapons()/giveweapon() want.
//
// Era hmw has no lists at all, so mwx_era_guns() is empty there and every mode keeps its own list -
// that is what makes era hmw = today.

mwx_era_gun_classes()
{
    // every class name any era table uses: MAIN's gen-era.py emits guns_<slot>_<class> for its own
    // class list, and a name it does not know answers an empty list (harmless). MWR's table says
    // "heavy" for its LMGs and "melee" for the secondary melee weapons, so both are asked here.
    return ["assault", "smg", "lmg", "heavy", "sniper", "shotgun", "marksman", "launcher", "special", "pistol", "melee"];
}

// every gun of the era for a slot ("primary" | "secondary"), as engine weapon names; empty = the era
// has no list (era hmw) and the caller keeps its own
mwx_era_guns(slot)
{
    result = [];

    foreach (klass in mwx_era_gun_classes())
    {
        refs = scripts\mp\mwx_era::list("guns_" + slot + "_" + klass);

        if (!isdefined(refs))
            continue;

        foreach (ref in refs)
        {
            weapon = mwx_era_weaponname(ref);

            if (isdefined(weapon) && weapon != "none")
                result[result.size] = weapon;
        }
    }

    return result;
}

// a ref of the era data as the engine weapon name: ref + _mp (h1_ak47 -> h1_ak47_mp); "none" stays
mwx_era_weaponname(ref)
{
    if (!isdefined(ref) || ref == "" || ref == "none")
        return "none";

    if (ref.size > 3 && getsubstr(ref, ref.size - 3, ref.size) == "_mp")
        return ref;

    return ref + "_mp";
}
