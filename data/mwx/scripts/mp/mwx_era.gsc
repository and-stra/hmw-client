// MWX eras: the role / mode-state lookup the modes ask (ERA-CONTRACT, MODES worker).
//
// STUB - MAIN owns this file. `tools\era\gen-era.py` generates it from data\mwx\eras.json
// (the modes part is data\mwx\eras\modes.json, owned by MODES). Until the generated file is in,
// this stub answers era "hmw" with today's values, so every mode behaves exactly as before
// (the era-hmw = no-difference test). Drop this file at the merge, do not edit it by hand.
//
//   mwx_era::name()          "hmw" | "mwr" | "mw2"
//   mwx_era::role(role)      the era's asset name for a role, or undefined (role not in this era
//                            -> the mode is hidden), or "none" (the era has nothing here and the
//                            mode works without it)
//   mwx_era::mode_state(m)   "original" | "adapted" | "hidden"
//   mwx_era::list(what)      an array of weapon refs of this era for a mode set, or undefined
//                            (undefined = the mode keeps its own list, which is today's behaviour)
//
// Values are the ones the modes had before the era split (see reports\ERA\modes.tsv).

mwx_era_roles()
{
    if (isdefined(level.mwx_era_roles_stub))
        return level.mwx_era_roles_stub;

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

    // Survival prototype (branch survival-proto): the enemy CLASS of a wave, not a gun - the class
    // brings the loadout, so the era's guns come through the class table. The shop (later) gets its
    // own roles (survival_shop_1..n) once it exists; see data\mwx\eras\survival.json.
    roles["survival_enemy_easy"] = "class1";
    roles["survival_enemy_regular"] = "class2";
    roles["survival_enemy_elite"] = "class3";

    level.mwx_era_roles_stub = roles;
    return roles;
}

name()
{
    return "hmw";
}

role(role)
{
    roles = mwx_era_roles();

    if (isdefined(roles[role]))
        return roles[role];

    return undefined;
}

mode_state(mode)
{
    // era hmw: every mode as today, nothing hidden
    return "original";
}

list(what)
{
    // era hmw: every mode keeps its own list (today's behaviour)
    return undefined;
}
