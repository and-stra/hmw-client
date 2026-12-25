// MWX item 12: the MWR DLC/CoD4 guns and melee weapons in Create-a-Class.
//
// HMW's scripts/mp_patches/custom_weapons.gsc replaces the _class validators with hardcoded h2_*
// switches, so the h1_* refs the MWR rows add to mp/statstable.csv and mp/customweapons.csv are
// rejected. This script installs the same validators again, with the MWR refs added. It waits so it
// always wins over HMW's main() (both run from load_init_handles/load_main_handles in map order).
//
// hmw_weapons 0 leaves HMW's whitelist untouched (the CAC lists are exactly as before).

main()
{
    // F1 (6 Dec): install at once as well as after the 0.5 s wait. A test/harness that spawns within
    // half a second of the map load otherwise ran with HMW's validators, rejected the ported primary
    // and fell back to the secondary (the CAC test passed and failed on alternate runs).
    level thread mwx_mwr_weapons_apply();
    wait 0.05;
    mwx_mwr_weapons_install();
}

mwx_mwr_weapons_apply()
{
    wait 0.5;
    mwx_mwr_weapons_install();
}

mwx_mwr_weapons_install()
{
    if (!getdvarint("hmw_weapons", 1))
    {
        logprint("mwx mwr weapons: disabled (hmw_weapons 0)");
        return;
    }

    // Era mwr (tasks\ERA-CONTRACT.md): HMW's layer is not loaded, the stock _class validators
    // already accept every stock h1_* ref, and scripts\mp_patches\custom_weapons does not exist -
    // replacing it would be an error. Nothing to do.
    if (scripts\mp\mwx_era::name() == "mwr")
    {
        logprint("mwx mwr weapons: era mwr, stock validators left alone");
        return;
    }

    replacefunc(maps\mp\gametypes\_class::isvalidprimary, ::mwx_isvalidprimary);
    replacefunc(maps\mp\gametypes\_class::isvalidsecondary, ::mwx_isvalidsecondary);
    replacefunc(maps\mp\gametypes\_class::isvalidmeleeweapon, ::mwx_isvalidmeleeweapon);

    // WEAPONS-1 (3 Dec 2026): HMW's getloadout (custom_weapons.gsc) calls its *own* isvalidprimary
    // and isvalidsecondary, not the _class ones above. A saved class with an MWR gun failed that
    // check and fell back to the class table's default weapon (MAC-10 -> L86 LSW in a match).
    replacefunc(scripts\mp_patches\custom_weapons::isvalidprimary, ::mwx_isvalidprimary);
    replacefunc(scripts\mp_patches\custom_weapons::isvalidsecondary, ::mwx_isvalidsecondary);

    // QUEUE-19 4a: camo 368 (wc_super_reward) has no variant for the Enforce baton; drop the camo
    // suffix for that one combination so a saved class still spawns with the baton.
    replacefunc(maps\mp\gametypes\_class::buildweaponnamecamo, ::mwx_buildweaponnamecamo);

    // F1 (6 Dec): in a match HMW's own buildweaponname (cdata custom_weapons.gsc) builds the weapon
    // name; for an iw5_ ref it appends the attachment/camo suffix, and the crossbow has only
    // `iw5_exocrossbow_mp` -> a name with no def, the give failed and the player kept the secondary.
    // Route iw5_ refs to the AW builder (plain name), everything else to HMW's.
    replacefunc(maps\mp\gametypes\_class::buildweaponname, ::mwx_buildweaponname);

    // Crossbow (6 Dec evening, verified with gsc_eval): HMW's getloadout calls its OWN
    // custom_weapons::buildweaponname directly, not the _class one above. In HMW's shipped version
    // the iw5_ branch appends the attachment and then falls off the end of the function, so it
    // returns undefined for every iw5_exocrossbow input -> no primary in a match. Replace it with a
    // full copy (mwx_custom_buildweaponname). The copy must never call
    // custom_weapons::buildweaponname itself: that is now the copy (endless recursion, f817d891).
    replacefunc(scripts\mp_patches\custom_weapons::buildweaponname, ::mwx_custom_buildweaponname);

    logprint("mwx mwr weapons: CAC whitelist installed");
}

mwx_buildweaponname(ref, attach1, attach2, camo, perks, unused)
{
    if (isdefined(ref) && issubstr(ref, "iw5_"))
    {
        return scripts\mp_patches\aw_weapons::aw_buildweaponname(ref, attach1, attach2, camo, perks, unused);
    }

    return scripts\mp_patches\custom_weapons::buildweaponname(ref, attach1, attach2, camo, perks, unused);
}

// A copy of HMW's scripts\mp_patches\custom_weapons::buildweaponname (refs\dumps\hmw_files, line
// 1045) with its two fall-through bugs fixed: an iw5_ ref goes to the AW builder (it handles the
// crossbow's attachment variants and camo), and a ref without a game prefix returns its name.
mwx_custom_buildweaponname(ref, attach1, furniture, camo, perks, unused)
{
    if (!isdefined(ref) || ref == "none" || ref == "")
    {
        return ref;
    }

    if (issubstr(ref, "iw5_"))
    {
        return scripts\mp_patches\aw_weapons::aw_buildweaponname(ref, attach1, furniture, camo, perks, unused);
    }

    if (!isdefined(level.lettertonumber))
    {
        level.lettertonumber = maps\mp\gametypes\_class::makeletterstonumbers();
    }

    if (issubstr(ref, "h1_") || issubstr(ref, "h2_") || ref == "at4" || ref == "stinger" || ref == "javelin")
    {
        name = ref + "_mp";

        if (name == "h1_junsho_mp")
        {
            attach1 = "akimbohidden";
        }

        // HMW: a furniture kit "base" (the gun has a furniture row) is passed on as "none"
        if (!isdefined(furniture) || furniture == "none" || furniture == "base")
        {
            furniture = "none";
        }

        built = scripts\mp_patches\custom_weapons::h2_buildweaponname(name, attach1, furniture, camo, perks);
        return mwx_add_base_kit(mwx_add_pre_attachment(built));
    }

    name = ref;

    if (isdefined(attach1) && attach1 != "none")
    {
        attachment = scripts\mp_patches\custom_weapons::get_attachment_name(ref, attach1);

        if (isdefined(attachment) && attachment != "")
        {
            name += "_" + attachment;
        }
    }

    return name;
}

// 25 Dec: the front part of the MWR MP5 and the default sights of the MP5 and the Mini-Uzi are not in
// the gun model but in its furniture kit "base" (without it the MP5 ends behind the hand guard).
// Kits have their own slot in a stock weapon name: h1_mp5_mp_a#reflexmwr_f#base
mwx_add_base_kit(name)
{
    if (!isdefined(name) || issubstr(name, "#"))
        return name;

    if (!issubstr(name, "h1_mp5_mp") && !issubstr(name, "h1_uzi_mp"))
        return name;

    tokens = strtok(name, "_");
    attachment = "none";

    if (tokens.size > 4)
        return name;

    if (tokens.size == 4)
        attachment = tokens[3];

    return tokens[0] + "_" + tokens[1] + "_" + tokens[2] + "_a#" + mwx_attach_kit(attachment) + "_f#base";
}

// 6 Dec: the MWR grenade launcher and masterkey are two attachments each (glmwr + glpremwr,
// masterkeymwr + masterkeypremwr: the second is the under-barrel alt weapon). HMW's builder adds the
// "pre" part only for its own gl/glak47/sho kits, so add it for the MWR kits (attach_kits.cpp).
mwx_add_pre_attachment(name)
{
    if (!isdefined(name))
    {
        return name;
    }

    if (issubstr(name, "_glmwr") && !issubstr(name, "glpremwr"))
    {
        name = mwx_insert_after_token(name, "glmwr", "glpremwr");
    }

    if (issubstr(name, "_masterkeymwr") && !issubstr(name, "masterkeypremwr"))
    {
        name = mwx_insert_after_token(name, "masterkeymwr", "masterkeypremwr");
    }

    return name;
}

mwx_insert_after_token(name, token, extra)
{
    tokens = strtok(name, "_");
    result = "";

    foreach (t in tokens)
    {
        if (result == "")
        {
            result = t;
        }
        else
        {
            result = result + "_" + t;
        }

        if (t == token)
        {
            result = result + "_" + extra;
        }
    }

    return result;
}

mwx_buildweaponnamecamo(weapon, camo)
{
    if (!isdefined(weapon))
    {
        return weapon;
    }

    // F6 (6 Dec): the M320 is a launcher with no camo support (like the Thumper); a camo saved on
    // the class must not build a name the give cannot use.
    if (weapon == "h2_m320" || weapon == "h2_m320_mp")
    {
        camo = 0;
    }

    // F6 (6 Dec): HMW's h2_buildweaponname adds the weapon's own default scope attachment to a
    // sniper name whenever the class has no `acogh2`/`thermal` kit. The MWR kits are `acogmwr` /
    // `thermalmwr`, so an S-TAC with an ACOG got the ACOG *and* its default scope (two optics).
    // Drop the default scope token when another optic is on the name.
    weapon = mwx_strip_default_scope(weapon);

    // QUEUE-19 N7: the exact Enforce base name (a prefix match would also hit a future
    // h1_meleeaug4x). HMW calls this with the base ref (without the "_mp"); accept both spellings
    // of the same ref.
    if ((weapon == "h1_meleeaug4" || weapon == "h1_meleeaug4_mp") && isdefined(camo) && int(camo) == 368)
    {
        return weapon;
    }

    if (!isdefined(camo) || int(camo) <= 0)
    {
        return weapon;
    }

    // PT-FIX-3 follow-up 4 (user decision 9 Dec): the elemental camos are removed. A class saved
    // with one must build the base weapon (no camo) instead of the removed element materials; the
    // camo table indices are camo052=35, camo049=36, camo053=37, camo050=38, camo051=39,
    // camo048=40, camo057=41, toxicwaste=44.
    if (int(camo) == 35 || int(camo) == 36 || int(camo) == 37 || int(camo) == 38 ||
        int(camo) == 39 || int(camo) == 40 || int(camo) == 41 || int(camo) == 44)
    {
        return weapon;
    }

    if (int(camo) < 10)
    {
        return weapon + "_camo00" + int(camo);
    }

    if (int(camo) < 100)
    {
        return weapon + "_camo0" + int(camo);
    }

    return weapon + "_camo" + int(camo);
}

// F6 (6 Dec): remove the weapon's own default scope token (`junsnpscope`, `dragunovscope`,
// `remington700scope` - HMW's h2_getsniperscope builds `<weapon>scope`) from a name that already
// carries another optic, so a sniper with an ACOG/thermal does not draw two scopes.
mwx_strip_default_scope(name)
{
    if (!isdefined(name) || !issubstr(name, "scope"))
    {
        return name;
    }

    tokens = strtok(name, "_");
    has_optic = 0;
    default_scope = "";

    foreach (token in tokens)
    {
        if (issubstr(token, "acog") || issubstr(token, "thermal") || issubstr(token, "holo") ||
            issubstr(token, "reflex") || issubstr(token, "varzoom"))
        {
            has_optic = 1;
        }
        else if (token == "junsnpscope" || token == "dragunovscope" || token == "remington700scope")
        {
            default_scope = token;
        }
    }

    if (!has_optic || default_scope == "")
    {
        return name;
    }

    result = "";

    foreach (token in tokens)
    {
        if (token == default_scope)
        {
            continue;
        }

        if (result == "")
        {
            result = token;
        }
        else
        {
            result = result + "_" + token;
        }
    }

    logprint("mwx weapons: " + name + " -> " + result + " (default scope dropped, an optic is on it)");
    return result;
}

mwx_isvalidprimary(weapon, flag)
{
    switch (weapon)
    {
        // HMW
        case "h2_m4":
        case "h2_famas":
        case "h2_scar":
        case "h2_tavor":
        case "h2_fal":
        case "h2_m16":
        case "h2_masada":
        case "h2_fn2000":
        case "h2_ak47":
        case "h2_mp5k":
        case "h2_ump45":
        case "h2_kriss":
        case "h2_p90":
        case "h2_uzi":
        case "h2_ak74u":
        case "h2_cheytac":
        case "h2_barrett":
        case "h2_wa2000":
        case "h2_m21":
        case "h2_m40a3":
        case "h2_sa80":
        case "h2_rpd":
        case "h2_mg4":
        case "h2_aug":
        case "h2_m240":
        case "h2_inspect":
        // CLEAN-NIGHT (23 Dec): this list REPLACES HMW's, and these guns of HMW's own list were not in it.
        // A refused gun becomes the class table's default, the L86 LSW (ACR 6.8, Honey Badger, MP5, ...).
        // Keep the list a superset of refs hmw_files custom_weapons.gsc isvalidprimary/isvalidsecondary.
        case "h2_aac":
        case "h2_as50":
        case "h2_cm901":
        case "h2_d25s":
        case "h2_g36c":
        case "h2_iw5acr":
        case "h2_l118a":
        case "h2_mp5":
        case "h2_msr":
        case "h2_pkm":
        case "h2_usr":
        // QUEUE-19: two of the unreleased HMW DLC guns (the other two are in
        // isvalidsecondary); HMW's own validators do not know them. N36: h2_bizon removed.
        case "h2_mp7":
        case "h2_pm9":
        // QUEUE-19 part 9: the AW exo crossbow is a SNIPER (primary), not a launcher - the sas bug
        case "iw5_exocrossbow":
        // F1 (6 Dec): the CAC/class path passes the built name in some flows; accept it too
        case "iw5_exocrossbow_mp":
        // MWR DLC (11, duplicates excluded)
        case "h1_xmlar":
        case "h1_aprast":
        case "h1_augast":
        case "h1_febsmg":
        case "h1_aprsmg":
        case "h1_augsmg":
        case "h1_junlmg":
        case "h1_kam12":
        case "h1_junsnp":
        // out of HMW's mix (4 Dec), but part of era mwr (25 Dec): PKM, Ranger, D-25S, .44 Magnum
        case "h1_feblmg":
        case "h1_junsho":
        case "h1_febsnp":
        case "h1_janpst":
        // MWR CoD4 (8)
        case "h1_g3":
        case "h1_m14":
        case "h1_mp44":
        case "h1_skorpion":
        case "h1_m60e4":
        case "h1_saw":
        case "h1_dragunov":
        case "h1_remington700":
            return 1;
        default:
            return 0;
    }

    return 0;
}

mwx_isvalidsecondary(weapon, flag, isdefault)
{
    switch (weapon)
    {
        case "none":
        // HMW
        case "h2_pp2000":
        case "h2_glock":
        case "h2_beretta393":
        case "h2_tmp":
        case "h2_usp":
        case "h2_coltanaconda":
        case "h2_m9":
        case "h2_colt45":
        case "h2_deserteagle":
        case "h2_spas12":
        case "h2_aa12":
        case "h2_striker":
        case "h2_ranger":
        case "h2_winchester1200":
        case "h2_m1014":
        case "h2_model1887":
        case "at4":
        case "h2_m79":
        case "stinger":
        case "javelin":
        case "h2_rpg":
        case "h2_shovel":
        case "h2_karambit":
        case "h2_hatchet":
        case "h2_icepick":
        case "h2_sickle":
        // QUEUE-19: the two unreleased HMW DLC secondaries (machine pistol + revolver)
        case "h2_fmg9":
        case "h2_mp412":
        // CLEAN-DAY (24 Dec): the CAC lists the P226 (Secondary.weapon_pistol #6) and the validator
        // did not know it, so a class with it fell back to the class default (h2_m9) - the same
        // family as the 13 refused primaries of 2d208fc4.
        case "h2_p226":
        // CLEAN-NIGHT (23 Dec): in HMW's own list, missing here (see mwx_isvalidprimary)
        case "h2_ksg":
        case "h2_m320":
        // MWR DLC pistols
        case "h1_aprpst":
        case "h1_augpst":
        // the MWR launcher
        case "h1_rpg":
            return 1;
        default:
            return 0;
    }

    return 0;
}

mwx_isvalidmeleeweapon(weapon, flag)
{
    switch (weapon)
    {
        case "none":
        case "specialty_combathigh":
        case "specialty_copycat":
        case "specialty_finalstand":
        case "specialty_grenadepulldeath":
        // MWR DLC melee (CQB Bayonet once: h1_meleebayonet)
        case "h1_meleeapr1":
        case "h1_meleeapr2":
        case "h1_meleeapr3":
        case "h1_meleeapr4":
        case "h1_meleeaug1":
        case "h1_meleeaug2":
        case "h1_meleeaug3":
        case "h1_meleeaug4":
        case "h1_meleebayonet":
        case "h1_meleeblade":
        case "h1_meleebottle":
        case "h1_meleefeb1":
        case "h1_meleefeb2":
        case "h1_meleefeb3":
        case "h1_meleefeb4":
        case "h1_meleefeb5":
        case "h1_meleegladius":
        case "h1_meleehatchet":
        case "h1_meleeicepick":
        case "h1_meleejun1":
        case "h1_meleejun2":
        case "h1_meleejun3":
        case "h1_meleejun4":
        case "h1_meleejun5":
        case "h1_meleejun6":
        case "h1_meleepaddle":
        case "h1_meleeshovel":
        case "h1_meleesickle":
            return 1;
        default:
            if (maps\mp\_utility::is_true(flag))
            {
                maps\mp\gametypes\_class::foundinfraction("Replacing invalid melee weapon: " + weapon);
            }

            return 0;
    }
}

// "a#" takes the name of an attachment KIT (mp/attachkits.csv column 1: "acog"), not of the attachment
// (column 2: "acogmwr") - with the attachment's name the engine gives no weapon at all (25 Dec)
mwx_attach_kit(attachment)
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
