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

// main(): the engine runs this after the script load (load_main_handles), so both stubs are
// replaced once per map. File-level code would not compile - GSC only runs functions.
main()
{
    replacefunc(scripts\mp\gun::setguns_stub, ::mwx_era_setguns);
    replacefunc(scripts\mp\gun::isdedicatedmeleeweapon_stub, ::mwx_era_isdedicatedmelee);
    // the class weapon must follow the gun of the level (see mwx_era_gungameclassupdate)
    replacefunc(maps\mp\gametypes\gun::gungameclassupdate, ::mwx_era_gungameclassupdate);
}

// H1's own gungameclassupdate leaves the player's class weapon on the first gun: it writes
// pers["loadoutPrimary"/"loadoutSecondary"] (fields nothing reads) and an empty gamemode loadout,
// while the held weapon changes every level. The viewmodel follows the class weapon, so a pistol
// reached on the ladder was drawn with the first gun's offset (BACKLOG: "pistol displaced in the
// hand"). Our copy keeps H1's two writes and also puts the gun on the live class fields that
// _class::applyloadout sets at spawn (loadoutprimary / loadoutsecondary) and into the gamemode
// loadout, so the next spawn gives the gun of the level as the class weapon.
mwx_era_gungameclassupdate(gun)
{
    self.pers["gamemodeLoadout"] = maps\mp\gametypes\_class::getemptyloadout();

    if (!isdefined(gun) || !isdefined(gun.basename))
        return;

    if (!maps\mp\gametypes\_class::isvalidprimary(gun.basename))
    {
        self.pers["loadoutSecondary"] = gun.fullname;
        self.pers["gamemodeLoadout"]["loadoutSecondary"] = gun.basename;
        self.loadoutsecondary = gun.basename;
        self.loadoutprimary = "none";
    }
    else
    {
        self.pers["loadoutPrimary"] = gun.fullname;
        self.pers["gamemodeLoadout"]["loadoutPrimary"] = gun.basename;
        self.loadoutprimary = gun.basename;
        self.loadoutsecondary = "none";
    }
}

mwx_era_setguns()
{
    era = scripts\mp\mwx_era::name();

    // MWR has Gun Game itself (its own table row "gun"), so era mwr plays MWR's own ladder -
    // H1's maps\mp\gametypes\gun.gsc::setguns, copied below, not a list built from the gun table.
    if (era == "mwr")
    {
        mwx_era_gunladder_mwr();
        return;
    }

    // era mw2 = today's HMW layer, and HMW's ladder IS MW2's ladder (its 27 h2_* guns with their
    // kits): it stays exactly as today. Only an era without a ladder of its own builds one from its
    // gun table.
    if (era != "mw2")
    {
        eraguns = scripts\mp\mwx_era_gunsets::mwx_era_guns("primary");
        foreach (weapon in scripts\mp\mwx_era_gunsets::mwx_era_guns("secondary"))
            eraguns[eraguns.size] = weapon;

        if (isdefined(eraguns) && eraguns.size > 0)
        {
            mwx_era_gunladder(eraguns);
            return;
        }
    }

    mwx_era_gunladder_hmw();
}

// MWR's own Gun Game ladder (H1's setguns, unchanged: 26 guns + the RPG and the shovel at the end,
// with the same attachment kits per step)
mwx_era_gunladder_mwr()
{
    shovel = "h1_meleeshovel";
    none_only = ["none"];
    level.gun_guns = [];

    switch (level.gun_weaponlist)
    {
    case 0:
    default:
        ar = ["none", "reflex", "gl", "silencer", "acog"];
        smg = ["none", "silencer", "reflex", "acog"];
        lmg = ["none", "reflex", "grip", "acog"];
        shotgun = ["none", "reflex", "grip"];
        sniper = ["none", "acog"];
        pistol = ["none", "silencer"];

        maps\mp\gametypes\gun::guninfo("h1_colt45", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_ak74u", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_m16", "reflex", ar);
        maps\mp\gametypes\gun::guninfo("h1_saw", "grip", lmg);
        maps\mp\gametypes\gun::guninfo("h1_m40a3", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_beretta", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_p90", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_mp44", "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_m1014", "grip", shotgun);
        maps\mp\gametypes\gun::guninfo("h1_m21", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_usp", "silencer", pistol);
        maps\mp\gametypes\gun::guninfo("h1_skorpion", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_m4", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_m60e4", "none", lmg);
        maps\mp\gametypes\gun::guninfo("h1_dragunov", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_g3", "reflex", ar);
        maps\mp\gametypes\gun::guninfo("h1_mp5", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_m14", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_winchester1200", "none", shotgun);
        maps\mp\gametypes\gun::guninfo("h1_remington700", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_g36c", "acog", ar);
        maps\mp\gametypes\gun::guninfo("h1_deserteagle", "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_uzi", "silencer", smg);
        maps\mp\gametypes\gun::guninfo("h1_ak47", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_rpd", "reflex", lmg);
        maps\mp\gametypes\gun::guninfo("h1_barrett", "none", sniper);
        break;
    case 1:
        ar = ["none", "reflex", "silencer"];
        smg = ["none", "silencer", "reflex"];
        shotgun = ["none", "reflex", "grip"];
        pistol = ["none", "silencer"];

        maps\mp\gametypes\gun::guninfo("h1_colt45", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_ak74u", "silencer", smg);
        maps\mp\gametypes\gun::guninfo("h1_m16", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_beretta", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_p90", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_g36c", "silencer", ar);
        maps\mp\gametypes\gun::guninfo("h1_m1014", "grip", shotgun);
        maps\mp\gametypes\gun::guninfo("h1_usp", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_skorpion", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_m4", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_g3", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_mp5", "silencer", smg);
        maps\mp\gametypes\gun::guninfo("h1_m14", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_winchester1200", "grip", shotgun);
        maps\mp\gametypes\gun::guninfo("h1_mp44", "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_deserteagle", "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_uzi", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_ak47", "none", ar);
        break;
    case 2:
        ar = ["none", "reflex", "acog"];
        lmg = ["none", "reflex", "grip", "acog"];
        sniper = ["none", "acog"];

        maps\mp\gametypes\gun::guninfo("h1_m16", "reflex", ar);
        maps\mp\gametypes\gun::guninfo("h1_saw", "grip", lmg);
        maps\mp\gametypes\gun::guninfo("h1_m40a3", "acog", sniper);
        maps\mp\gametypes\gun::guninfo("h1_mp44", "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_m21", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_m4", "acog", ar);
        maps\mp\gametypes\gun::guninfo("h1_m60e4", "reflex", lmg);
        maps\mp\gametypes\gun::guninfo("h1_dragunov", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_g3", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_m14", "reflex", ar);
        maps\mp\gametypes\gun::guninfo("h1_remington700", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_g36c", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_ak47", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_rpd", "grip", lmg);
        maps\mp\gametypes\gun::guninfo("h1_barrett", "none", sniper);
        break;
    case 3:
        ar = ["none", "reflex", "gl", "silencer", "acog"];

        maps\mp\gametypes\gun::guninfo("h1_m16", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_mp44", "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_m4", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_g3", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_g36c", "none", ar);
        maps\mp\gametypes\gun::guninfo("h1_ak47", "none", ar);
        break;
    case 4:
        smg = ["none", "silencer", "reflex", "acog"];

        maps\mp\gametypes\gun::guninfo("h1_ak74u", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_p90", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_skorpion", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_mp5", "none", smg);
        maps\mp\gametypes\gun::guninfo("h1_uzi", "none", smg);
        break;
    case 5:
        sniper = ["none", "acog"];

        maps\mp\gametypes\gun::guninfo("h1_m40a3", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_m21", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_dragunov", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_remington700", "none", sniper);
        maps\mp\gametypes\gun::guninfo("h1_barrett", "none", sniper);
        break;
    case 6:
        shotgun = ["none", "reflex", "grip"];

        maps\mp\gametypes\gun::guninfo("h1_m1014", "none", shotgun);
        maps\mp\gametypes\gun::guninfo("h1_winchester1200", "none", shotgun);
        break;
    case 7:
        lmg = ["none", "reflex", "grip", "acog"];

        maps\mp\gametypes\gun::guninfo("h1_saw", "none", lmg);
        maps\mp\gametypes\gun::guninfo("h1_m60e4", "none", lmg);
        maps\mp\gametypes\gun::guninfo("h1_rpd", "none", lmg);
        break;
    case 8:
        pistol = ["none", "silencer"];

        maps\mp\gametypes\gun::guninfo("h1_colt45", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_beretta", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_usp", "none", pistol);
        maps\mp\gametypes\gun::guninfo("h1_deserteagle", "none", none_only);
        break;
    case 9:
        gl_only = ["gl"];

        maps\mp\gametypes\gun::guninfo("h1_m16", "gl", gl_only, 1);
        maps\mp\gametypes\gun::guninfo("h1_m4", "gl", gl_only, 1);
        maps\mp\gametypes\gun::guninfo("h1_g3", "gl", gl_only, 1);
        maps\mp\gametypes\gun::guninfo("h1_m14", "gl", gl_only, 1);
        maps\mp\gametypes\gun::guninfo("h1_g36c", "gl", gl_only, 1);
        maps\mp\gametypes\gun::guninfo("h1_ak47", "gl", gl_only, 1);
        break;
    }

    switch (level.gun_weaponorder)
    {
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
    default:
        maps\mp\gametypes\gun::guninfo("h1_rpg", "none", none_only);
        maps\mp\gametypes\gun::guninfo(shovel, "none", none_only);
        break;
    case 1:
        maps\mp\gametypes\gun::guninfo(shovel, "none", none_only);
        maps\mp\gametypes\gun::guninfo("h1_rpg", "none", none_only);
        break;
    case 2:
        maps\mp\gametypes\gun::guninfo("h1_rpg", "none", none_only);
        break;
    case 3:
        maps\mp\gametypes\gun::guninfo(shovel, "none", none_only);
        break;
    case 4:
        break;
    }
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
