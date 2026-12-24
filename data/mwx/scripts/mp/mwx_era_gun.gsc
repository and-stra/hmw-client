// MWX eras: the Gun Game ladder per era (ERA-CONTRACT E5b, MODES).
//
// HMW installs its own ladder from scripts\mp\gun.gsc::main():
//     replacefunc(maps\mp\gametypes\gun::setguns, ::setguns_stub)
// We do not edit HMW's file. We replace that stub with our copy, so the ladder follows the era:
//   - era hmw (and any era without its own list): HMW's ladder, byte for byte the same guns,
//     attachments and the shovel at the end - nothing changes today.
//   - an era with its own guns (mwx_era_guns "primary"/"secondary", from that era's gun table): one step
//     per gun of that era, no attachments, and the era's melee weapon as the last kill
//     (role gun_game_last).
//
// Replacing the STUB (not setguns) is order-proof: whichever of our file and HMW's loads first,
// setguns ends up in the same chain and calls our function.

replacefunc(scripts\mp\gun::setguns_stub, ::mwx_era_setguns);
replacefunc(scripts\mp\gun::isdedicatedmeleeweapon_stub, ::mwx_era_isdedicatedmelee);

mwx_era_setguns()
{
    eraguns = scripts\mp\mwx_era_guns("primary");
    foreach (weapon in scripts\mp\mwx_era_guns("secondary"))
        eraguns[eraguns.size] = weapon;

    if (isdefined(eraguns) && eraguns.size > 0)
    {
        mwx_era_gunladder(eraguns);
        return;
    }

    mwx_era_gunladder_hmw();
}

// one step per gun of the era; the list carries engine weapon names (h1_m16_mp), guninfo wants the
// bare ref (h1_m16), so the _mp suffix goes before the call
mwx_era_gunladder(guns)
{
    level.gun_guns = [];
    default_attachments = ["none"];

    foreach (gun in guns)
        maps\mp\gametypes\gun::guninfo(mwx_era_gunref(gun), "none", default_attachments);

    switch (level.gun_weaponorder)
    {
    case 1:
        level.gun_guns = common_scripts\utility::array_randomize(level.gun_guns);
        break;
    case 2:
        level.gun_guns = common_scripts\utility::array_reverse(level.gun_guns);
        break;
    }

    last = scripts\mp\mwx_era::role("gun_game_last");
    if (!isdefined(last) || last == "none")
        last = "h2_shovel";

    maps\mp\gametypes\gun::guninfo(last, "none", default_attachments);
}

mwx_era_gunref(gun)
{
    if (gun.size > 3 && getsubstr(gun, gun.size - 3, gun.size) == "_mp")
        return getsubstr(gun, 0, gun.size - 3);

    return gun;
}

// HMW's ladder (scripts\mp\gun.gsc::setguns_stub), unchanged - era hmw must play exactly as today
mwx_era_gunladder_hmw()
{
    last_kill_shovel_1 = "h2_shovel";
    last_kill_shovel_2 = "h2_karambit";

    level.gun_guns = [];

    ar_additional_attachments       = ["none", "reflex", "silencerar", "acog"]; // TODO: add "gl"

    shotgun_additional_attachments  = ["none", "reflex", "foregrip"];
    shotgun_additional_attachments_akimbo = ["none", "fmj", "akimbo"];

    snipers_additional_attachments  = ["none", "acog", "fmj", "silencersniper"];
    lmg_additional_attachments      = ["none", "reflex", "foregrip", "acog"];
    smg_additional_attachments      = ["none", "silencersmg", "reflex", "acog"];
    pistol_additional_attachments   = ["none", "fmj", "akimbo"];

    default_attachments = ["none"];

    switch (level.gun_weaponlist)
    {
    case 0:
    default:
        maps\mp\gametypes\gun::guninfo("h2_colt45", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak74u", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m16", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m240", "foregrip", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m40a3", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m9", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_p90", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_masada", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_spas12", "none", shotgun_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_wa2000", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_deserteagle", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_kriss", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_scar", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_mg4", "none", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_cheytac", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fal", "reflex", ar_additional_attachments);        // no grenade luancher (3/18/2024)
        maps\mp\gametypes\gun::guninfo("h2_mp5k", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fn2000", "none", ar_additional_attachments);       // no grenade luancher (3/18/2024)
        maps\mp\gametypes\gun::guninfo("h2_model1887", "none", shotgun_additional_attachments_akimbo);
        maps\mp\gametypes\gun::guninfo("h2_barrett", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_tavor", "acog", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_glock", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ump45", "silencersmg", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak47", "none", ar_additional_attachments);         // has own gl attachment
        maps\mp\gametypes\gun::guninfo("h2_rpd", "reflex", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m21", "none", snipers_additional_attachments);
        break;
    case 1:
        maps\mp\gametypes\gun::guninfo("h2_colt45", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak74u", "silencersmg", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m16", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m9", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_p90", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_tavor", "silencerar", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_spas12", "foregrip", shotgun_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_deserteagle", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_kriss", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_scar", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fal", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_mp5k", "silencersmg", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fn2000", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_model1887", "akimbo", shotgun_additional_attachments_akimbo);
        maps\mp\gametypes\gun::guninfo("h2_masada", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_glock", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ump45", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak47", "none", ar_additional_attachments);
        break;
    case 2:
        maps\mp\gametypes\gun::guninfo("h2_m16", "reflex", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m240", "foregrip", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m40a3", "acog", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_masada", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_wa2000", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_scar", "acog", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_mg4", "reflex", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_cheytac", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fal", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fn2000", "reflex", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_barrett", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_tavor", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak47", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_rpd", "foregrip", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m21", "none", snipers_additional_attachments);
        break;
    case 3:
        maps\mp\gametypes\gun::guninfo("h2_m4", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_famas", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_scar", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_tavor", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fal", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m16", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_masada", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_fn2000", "none", ar_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak47", "none", ar_additional_attachments);
        break;
    case 4:
        maps\mp\gametypes\gun::guninfo("h2_uzi", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ak74u", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_p90", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_kriss", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_mp5k", "none", smg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ump45", "none", smg_additional_attachments);
        break;
    case 5:
        maps\mp\gametypes\gun::guninfo("h2_m40a3", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_wa2000", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_cheytac", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_barrett", "none", snipers_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m21", "none", snipers_additional_attachments);
        break;
    case 6:
        maps\mp\gametypes\gun::guninfo("h2_spas12", "none", shotgun_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_aa12", "none", shotgun_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_striker", "none", shotgun_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_ranger", "none", shotgun_additional_attachments_akimbo);
        maps\mp\gametypes\gun::guninfo("h2_model1887", "none", shotgun_additional_attachments_akimbo);
        maps\mp\gametypes\gun::guninfo("h2_winchester1200", "none", shotgun_additional_attachments); // should have foregrip
        maps\mp\gametypes\gun::guninfo("h2_m1014", "none", shotgun_additional_attachments); // should have foregrip
        break;
    case 7:
        maps\mp\gametypes\gun::guninfo("h2_m240", "none", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_mg4", "none", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_rpd", "none", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_aug", "none", lmg_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_sa80", "none", lmg_additional_attachments);
        break;
    case 8:
        maps\mp\gametypes\gun::guninfo("h2_pp2000", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_glock", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_beretta393", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_tmp", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_usp", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_coltanaconda", "none", default_attachments); // pistol_additional_attachments
        maps\mp\gametypes\gun::guninfo("h2_m9", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_colt45", "none", pistol_additional_attachments);
        maps\mp\gametypes\gun::guninfo("h2_deserteagle", "none", pistol_additional_attachments);
        break;
    case 9:
        maps\mp\gametypes\gun::guninfo("at4", "none", default_attachments);
        maps\mp\gametypes\gun::guninfo("h2_m79", "none", default_attachments);
        maps\mp\gametypes\gun::guninfo("h2_rpg", "none", default_attachments);
        break;
    }

    switch (level.gun_weaponorder)
    {
    case 0:
    default:
        break;
    case 1:
        level.gun_guns = common_scripts\utility::array_randomize(level.gun_guns);
        break;
    case 2:
        level.gun_guns = common_scripts\utility::array_reverse(level.gun_guns);
        break;
    }

    switch (level.gun_weaponlistend)
    {
    case 0:
    case 1:
    case 2:
        maps\mp\gametypes\gun::guninfo(last_kill_shovel_1, "none", default_attachments);
        break;
    case 2:
    case 3:
    default:
        maps\mp\gametypes\gun::guninfo(last_kill_shovel_2, "none", default_attachments);
        break;
    }
}

// HMW's isdedicatedmeleeweapon_stub plus the era's last-kill melee weapon, so the final step of an
// era ladder counts as a melee weapon like HMW's shovel does
mwx_era_isdedicatedmelee(weapon)
{
    if (weapon == "h2_shovel_mp" || weapon == "h2_karambit_mp" || weapon == "h2_sickle_mp"
        || weapon == "h2_hatchet_mp" || weapon == "h2_icepick_mp")
        return 1;

    last = scripts\mp\mwx_era::role("gun_game_last");
    if (isdefined(last) && last != "none" && issubstr(weapon, last))
        return 1;

    return 0;
}
