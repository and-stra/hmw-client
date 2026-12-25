// MWX test: the era's answers (ERA-CONTRACT E5b, MODES). Runs once per era (tests.json sets
// mwx_era); it checks the table in reports\ERA\modes.json against what the mode code asks:
//   - mwx_era::name() is the dvar
//   - every role the era must answer has the value the table says (an independent copy, so a typo
//     in the data is caught)
//   - every mode's state is what the table says
//   - a hidden mode's role is undefined and its gametype row is gone from the table (the C++ side
//     drops it, so the menu, the vote and the rotation cannot offer it)
// What the player actually HOLDS is checked by each mode's own test (test_role_weapon) in its
// per-era run (<mode>_mwr / <mode>_mw2 in tests.json).

#include mwx\tests\_test;

mwx_era_all_modes()
{
    return [ "dm", "war", "sd", "dom", "conf", "sab", "koth", "hp", "dz", "infect", "gun", "slasher",
        "rpg", "oic", "aon", "cranked", "sharpshooter", "reinforce", "srescue", "mugger", "arena",
        "gunfight", "gridiron", "hunted", "ph", "mprops", "sas" ];
}

main()
{
    era = scripts\mp\mwx_era::name();
    test_step("era " + era);

    test_assert(era == getdvar("mwx_era"), "the era is the mwx_era dvar", getdvar("mwx_era"), era);

    // ---- the roles of this era (reports\ERA\modes.tsv, written out independently) ----------------
    pairs = [];
    hidden = [];
    states = [];

    if (era == "mwr")
    {
        pairs[pairs.size] = [ "oic_weapon", "h1_deserteagle" ];
        pairs[pairs.size] = [ "infect_primary", "h1_m1014" ];
        pairs[pairs.size] = [ "infect_secondary", "h1_usp" ];
        pairs[pairs.size] = [ "infect_lethal", "h1_fraggrenade_mp" ];
        pairs[pairs.size] = [ "infect_tactical", "h1_flashgrenade_mp" ];
        pairs[pairs.size] = [ "infect_first_primary", "h1_usp" ];
        pairs[pairs.size] = [ "infect_melee", "h1_meleeshovel" ];
        pairs[pairs.size] = [ "infect_knife", "none" ];
        pairs[pairs.size] = [ "gunfight_melee", "h1_meleeshovel_mp" ];
        pairs[pairs.size] = [ "gunfight_class", "h1_ak47" ];
        pairs[pairs.size] = [ "gunfight_flag", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "sharpshooter_class", "h1_ak47" ];
        pairs[pairs.size] = [ "gridiron_ball", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "gridiron_ballweapon", "none" ];
        pairs[pairs.size] = [ "mugger_tag", "com_cardboardbox06" ];
        pairs[pairs.size] = [ "srescue_tag", "com_cardboardbox06" ];
        pairs[pairs.size] = [ "arena_flag", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "reinforce_flag", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "gun_game_last", "h1_meleeshovel" ];
        pairs[pairs.size] = [ "dropzone_crate", "com_plasticcase_green_big" ];

        // MWR has no throwing knife and no crossbow: the three modes that need them are hidden
        hidden = [ "aon", "hunted", "sas" ];
        states["dz"] = "adapted";
        states["oic"] = "adapted";
        states["cranked"] = "adapted";
        states["sharpshooter"] = "adapted";
        states["reinforce"] = "adapted";
        states["arena"] = "adapted";
        states["gunfight"] = "adapted";
        states["gridiron"] = "adapted";
    }
    else if (era == "mw2")
    {
        // MW2 = today's HMW layer (MW2 content), so every value is today's - except S&S, which
        // plays without the crossbow (the user's decision)
        pairs[pairs.size] = [ "aon_weapon", "h2_usp" ];
        pairs[pairs.size] = [ "aon_lethal", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "oic_weapon", "h2_coltanaconda" ];
        pairs[pairs.size] = [ "infect_primary", "h2_spas12" ];
        pairs[pairs.size] = [ "infect_melee", "h2_hatchet" ];
        pairs[pairs.size] = [ "infect_knife", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "hunted_pistol", "h2_m9" ];
        pairs[pairs.size] = [ "hunted_crate", "com_plasticcase_friendly" ];
        pairs[pairs.size] = [ "sas_crossbow", "none" ];
        pairs[pairs.size] = [ "sas_melee", "h2_hatchet" ];
        pairs[pairs.size] = [ "sas_throwing", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "sas_pistol", "h2_usp" ];
        pairs[pairs.size] = [ "gunfight_flag", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "sharpshooter_class", "h1_ak47" ];
        pairs[pairs.size] = [ "gridiron_ball", "prop_drone_sphere" ];
        pairs[pairs.size] = [ "mugger_tag", "com_cardboardbox06" ];
        pairs[pairs.size] = [ "arena_flag", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "gun_game_last", "h2_shovel" ];
        pairs[pairs.size] = [ "dropzone_crate", "com_plasticcase_friendly" ];

        states["conf"] = "adapted";
        states["hp"] = "adapted";
        states["dz"] = "adapted";
        states["infect"] = "adapted";
        states["gun"] = "adapted";
        states["slasher"] = "adapted";
        states["rpg"] = "adapted";
        states["oic"] = "adapted";
        states["aon"] = "adapted";
        states["cranked"] = "adapted";
        states["sharpshooter"] = "adapted";
        states["reinforce"] = "adapted";
        states["srescue"] = "adapted";
        states["mugger"] = "adapted";
        states["arena"] = "adapted";
        states["gunfight"] = "adapted";
        states["gridiron"] = "adapted";
        states["hunted"] = "adapted";
        states["ph"] = "adapted";
        states["mprops"] = "adapted";
        states["sas"] = "adapted";
    }
    else
    {
        // era hmw: today's values, every mode as today
        pairs[pairs.size] = [ "aon_weapon", "h2_usp" ];
        pairs[pairs.size] = [ "aon_lethal", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "oic_weapon", "h2_coltanaconda" ];
        pairs[pairs.size] = [ "infect_primary", "h2_spas12" ];
        pairs[pairs.size] = [ "infect_melee", "h2_hatchet" ];
        pairs[pairs.size] = [ "infect_knife", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "hunted_pistol", "h2_m9" ];
        pairs[pairs.size] = [ "hunted_knife", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "hunted_crate", "com_plasticcase_friendly" ];
        pairs[pairs.size] = [ "sas_crossbow", "iw5_exocrossbow_mp" ];
        pairs[pairs.size] = [ "sas_melee", "h2_hatchet" ];
        pairs[pairs.size] = [ "sas_throwing", "iw9_throwknife_mp" ];
        pairs[pairs.size] = [ "gunfight_melee", "h1_meleeshovel_mp" ];
        pairs[pairs.size] = [ "gunfight_class", "h1_ak47" ];
        pairs[pairs.size] = [ "sharpshooter_class", "h1_ak47" ];
        pairs[pairs.size] = [ "gridiron_ball", "prop_drone_sphere" ];
        pairs[pairs.size] = [ "gridiron_ballweapon", "gamemode_ball" ];
        pairs[pairs.size] = [ "mugger_tag", "com_cardboardbox06" ];
        pairs[pairs.size] = [ "arena_flag", "h1_flag_mp_domination_default" ];
        pairs[pairs.size] = [ "gun_game_last", "h2_shovel" ];
    }

    test_step("role values");

    bad = 0;
    foreach (pair in pairs)
    {
        value = scripts\mp\mwx_era::role(pair[0]);
        if (value != pair[1])
        {
            bad++;
            test_log("role " + pair[0] + " = " + value + ", the table says " + pair[1]);
        }
    }
    test_assert(bad == 0, "every role of era " + era + " is the table value", "0", bad);

    // ---- the mode states ------------------------------------------------------------------------
    test_step("mode states");

    badstate = 0;
    hiddenseen = 0;
    foreach (mode in mwx_era_all_modes())
    {
        state = scripts\mp\mwx_era::mode_state(mode);
        // the generated reader answers "" for a mode the era table does not name
        if (!isdefined(state) || state == "")
            state = "original";

        expected = "original";
        if (isdefined(states[mode]))
            expected = states[mode];
        foreach (ref in hidden)
        {
            if (ref == mode)
                expected = "hidden";
        }

        if (state != expected)
        {
            badstate++;
            test_log("mode " + mode + " = " + state + ", the table says " + expected);
        }
        if (state == "hidden")
            hiddenseen++;
    }
    test_assert(badstate == 0, "every mode state of era " + era + " is the table value", "0", badstate);
    test_assert(hiddenseen == hidden.size, "the hidden mode count", hidden.size, hiddenseen);

    // ---- a hidden mode has no role and no gametype row -----------------------------------------
    if (hidden.size > 0)
    {
        test_step("hidden modes are gone");

        // the role that mode needs, per mode
        needed = [];
        needed["aon"] = "aon_lethal";
        needed["hunted"] = "hunted_knife";
        needed["sas"] = "sas_crossbow";

        badrow = 0;
        badrole = 0;
        foreach (mode in hidden)
        {
            if (isdefined(scripts\mp\mwx_era::role(needed[mode])))
                badrole++;

            // the gametype table row (C++ drops it): column 0 is the ref, 1 the name key
            name = tablelookup("mp\gametypesTable.csv", 0, mode, 1);
            if (isdefined(name) && name != "")
            {
                badrow++;
                test_log("hidden mode " + mode + " still has a table row: " + name);
            }
        }
        test_assert(badrole == 0, "a hidden mode has no role value", "0", badrole);
        test_assert(badrow == 0, "a hidden mode has no gametype table row", "0", badrow);
    }

    test_done(bad == 0 && badstate == 0);
}
