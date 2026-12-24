// MWX eras: the role / mode-state lookup the modes ask (ERA-CONTRACT, MODES worker).
//
// STUB - MAIN owns this file. `tools\era\gen-era.py` generates it from data\mwx\eras.json (the
// modes part is data\mwx\eras\modes.json, owned by MODES). Until the generated file is in, this
// stub answers from the same table, so the per-era tests can already run:
//   dvar mwx_era  hmw (default, today) | mwr | mw2
// Drop this file at the merge, do not edit it by hand.
//
//   mwx_era::name()          "hmw" | "mwr" | "mw2"
//   mwx_era::role(role)      the era's asset name for a role, or undefined (role not in this era
//                            -> the mode is hidden), or "none" (the era has nothing here and the
//                            mode works without it)
//   mwx_era::mode_state(m)   "original" | "adapted" | "hidden"
//   mwx_era::list(what)      an array of engine weapon names of this era for a mode set, or
//                            undefined (undefined = the mode keeps its own list = today's behaviour;
//                            the generated file fills these from that era's guns)
//
// Values are the ones the modes had before the era split (era hmw) and the era decisions in
// reports\ERA\modes.md / modes.tsv.

name()
{
    era = getdvar("mwx_era");

    if (era == "mwr" || era == "mw2")
        return era;

    return "hmw";
}

role(role)
{
    era = name();

    if (era == "mwr")
        return mwx_era_roles_mwr()[role];

    value = mwx_era_roles_hmw()[role];

    // MW2 = today's HMW layer, which is MW2 content, so the values are today's - with one
    // decision: Sticks and Stones plays without the crossbow (throwing knife + pistol, the user's
    // rule in ERA-SPLIT E5b).
    if (era == "mw2" && role == "sas_crossbow")
        return "none";

    return value;
}

mode_state(mode)
{
    era = name();

    if (era == "mwr")
        return mwx_era_modes_mwr()[mode];

    if (era == "mw2")
        return mwx_era_modes_mw2()[mode];

    return "original";
}

list(what)
{
    // era hmw: every mode keeps its own list (today's behaviour). The generated file returns the
    // era's gun lists for mwr / mw2 here.
    return undefined;
}

mwx_era_roles_hmw()
{
    if (isdefined(level.mwx_era_stub_hmw))
        return level.mwx_era_stub_hmw;

    roles = [];

    // All or Nothing
    roles["aon_weapon"] = "h2_usp";
    roles["aon_lethal"] = "iw9_throwknife_mp";

    // One in the Chamber
    roles["oic_weapon"] = "h2_coltanaconda";

    // Infected
    roles["infect_primary"] = "h2_spas12";
    roles["infect_secondary"] = "h2_usp";
    roles["infect_lethal"] = "h1_fraggrenade_mp";
    roles["infect_tactical"] = "h1_flashgrenade_mp";
    roles["infect_first_primary"] = "h2_usp";
    roles["infect_melee"] = "h2_hatchet";
    roles["infect_knife"] = "iw9_throwknife_mp";

    // Hunted
    roles["hunted_pistol"] = "h2_m9";
    roles["hunted_knife"] = "iw9_throwknife_mp";
    roles["hunted_melee"] = "h1_meleeshovel";
    roles["hunted_crate"] = "com_plasticcase_friendly";

    // Sticks and Stones
    roles["sas_crossbow"] = "iw5_exocrossbow_mp";
    roles["sas_melee"] = "h2_hatchet";
    roles["sas_throwing"] = "iw9_throwknife_mp";
    roles["sas_fallback"] = "h2_m21_mp";
    roles["sas_pistol"] = "h2_usp";

    // Gunfight
    roles["gunfight_melee"] = "h1_meleeshovel_mp";
    roles["gunfight_class"] = "h1_ak47";
    roles["gunfight_flag"] = "h1_flag_mp_domination_default";

    // Sharpshooter
    roles["sharpshooter_class"] = "h1_ak47";

    // Gridiron
    roles["gridiron_ball"] = "prop_drone_sphere";
    roles["gridiron_goal"] = "me/vfx_effects_uplink_goal";
    roles["gridiron_goal_friendly"] = "me/vfx_effects_uplink_goal_friendly";
    roles["gridiron_ballweapon"] = "gamemode_ball";

    // Search & Rescue / Mugger tags
    roles["mugger_tag"] = "com_cardboardbox06";
    roles["srescue_tag"] = "com_cardboardbox06";

    // Arena / Reinforce flags
    roles["arena_flag"] = "h1_flag_mp_domination_default";
    roles["reinforce_flag"] = "h1_flag_mp_domination_default";

    // Gun Game: the last-kill melee weapon of the ladder (HMW's shovel today)
    roles["gun_game_last"] = "h2_shovel";

    level.mwx_era_stub_hmw = roles;
    return roles;
}

// MWR: its own guns and items. No aon_* / hunted_* / sas_* (MWR has no throwing knife and no
// crossbow), no gunfight/sharpshooter/gun lists (the generated file fills them from mwr.json).
mwx_era_roles_mwr()
{
    if (isdefined(level.mwx_era_stub_mwr))
        return level.mwx_era_stub_mwr;

    roles = [];

    roles["oic_weapon"] = "h1_janpst";

    roles["infect_primary"] = "h1_m1014";
    roles["infect_secondary"] = "h1_usp";
    roles["infect_lethal"] = "h1_fraggrenade_mp";
    roles["infect_tactical"] = "h1_flashgrenade_mp";
    roles["infect_first_primary"] = "h1_usp";
    roles["infect_melee"] = "h1_meleeshovel";
    roles["infect_knife"] = "none";

    roles["gunfight_melee"] = "h1_meleeshovel_mp";
    roles["gunfight_class"] = "h1_ak47";
    roles["gunfight_flag"] = "h1_flag_mp_domination_default";
    roles["sharpshooter_class"] = "h1_ak47";

    roles["gridiron_ball"] = "h1_flag_mp_domination_default";
    roles["gridiron_goal"] = "h1_flag_mp_domination_default";
    roles["gridiron_goal_friendly"] = "h1_flag_mp_domination_default";
    roles["gridiron_ballweapon"] = "none";

    roles["mugger_tag"] = "com_cardboardbox06";
    roles["srescue_tag"] = "com_cardboardbox06";
    roles["arena_flag"] = "h1_flag_mp_domination_default";
    roles["reinforce_flag"] = "h1_flag_mp_domination_default";

    roles["gun_game_last"] = "h1_meleeshovel";
    roles["dropzone_crate"] = "me_woodcrateclosed";

    level.mwx_era_stub_mwr = roles;
    return roles;
}

mwx_era_modes_mwr()
{
    if (isdefined(level.mwx_era_stub_modes_mwr))
        return level.mwx_era_stub_modes_mwr;

    modes = [];
    modes["aon"] = "hidden";
    modes["hunted"] = "hidden";
    modes["sas"] = "hidden";

    modes["dz"] = "adapted";
    modes["oic"] = "adapted";
    modes["cranked"] = "adapted";
    modes["sharpshooter"] = "adapted";
    modes["reinforce"] = "adapted";
    modes["arena"] = "adapted";
    modes["gunfight"] = "adapted";
    modes["gridiron"] = "adapted";

    level.mwx_era_stub_modes_mwr = modes;
    return modes;
}

mwx_era_modes_mw2()
{
    if (isdefined(level.mwx_era_stub_modes_mw2))
        return level.mwx_era_stub_modes_mw2;

    modes = [];
    modes["conf"] = "adapted";
    modes["hp"] = "adapted";
    modes["dz"] = "adapted";
    modes["infect"] = "adapted";
    modes["gun"] = "adapted";
    modes["slasher"] = "adapted";
    modes["rpg"] = "adapted";
    modes["oic"] = "adapted";
    modes["aon"] = "adapted";
    modes["cranked"] = "adapted";
    modes["sharpshooter"] = "adapted";
    modes["reinforce"] = "adapted";
    modes["srescue"] = "adapted";
    modes["mugger"] = "adapted";
    modes["arena"] = "adapted";
    modes["gunfight"] = "adapted";
    modes["gridiron"] = "adapted";
    modes["hunted"] = "adapted";
    modes["ph"] = "adapted";
    modes["mprops"] = "adapted";
    modes["sas"] = "adapted";

    level.mwx_era_stub_modes_mw2 = modes;
    return modes;
}
