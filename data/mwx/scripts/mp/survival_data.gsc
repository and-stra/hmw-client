// MWX survival: the data (24 Dec 2026, MODES).
//
// Rules and numbers from F:\refs\source\h2-survival-mod (read-only reference: survival\maps\
// _so_survival.gsc constants and zonetool\common_survival\sp\survival_waves.csv + survival_armories
// .csv). That mod is a campaign mod of MW2CR (SP actors); nothing of its assets is copied, only the
// numbers and the shop's price classes. No licence is stated in its repository, so this file notes
// every value that comes from it: waves 1-15 (types, counts, unlock wave), the enemy table (health,
// cost, speed) and the prices.
//
// The enemy weapon is a ROLE of the era (mwx_era::role "survival_weapon_<type>"), so an MWR match
// gets MWR guns and an MW2 match MW2 guns; the CSV's h2_* refs are the era hmw / mw2 values.

// --- waves -------------------------------------------------------------------------------------
// [ groups, unlock ] per wave; a group is [type, count]. Waves 1-15 of the CSV (its 1-21 rows; 16-21
// need juggernauts, dogs, chemical and choppers, which this table names as placeholders instead of
// inventing them). unlock: 1 = weapons station, 2 = equipment, 3 = support (the CSV's k10 column:
// wave 1 weapon, wave 2 equipment, wave 3 airsupport).
//
// The arrays are built in steps: H1 reads "[ [" as the function-pointer call [[ ]], so a nested
// literal is a syntax error (MODES, lane 2, REPLY-MODES-SURV2 point 2).
mwx_surv_group(type, count)
{
    group = [];
    group[0] = type;
    group[1] = count;
    return group;
}

mwx_surv_wave_entry(groups, unlock)
{
    entry = [];
    entry[0] = groups;
    entry[1] = unlock;
    return entry;
}

mwx_surv_waves()
{
    waves = [];

    // wave 1: easy 7, weapons station opens
    waves[0] = mwx_surv_wave_entry([mwx_surv_group("easy", 7)], 1);
    // wave 2: easy 9, equipment
    waves[1] = mwx_surv_wave_entry([mwx_surv_group("easy", 9)], 2);
    // wave 3: easy 9 + dogs 2 (placeholder), support
    waves[2] = mwx_surv_wave_entry([mwx_surv_group("easy", 9), mwx_surv_group("dog_reg", 2)], 3);
    // wave 4: regular 9
    waves[3] = mwx_surv_wave_entry([mwx_surv_group("regular", 9)], 0);
    // wave 5: regular 12
    waves[4] = mwx_surv_wave_entry([mwx_surv_group("regular", 12)], 0);
    // wave 6: choppers only (placeholder)
    waves[5] = mwx_surv_wave_entry([mwx_surv_group("chopper", 2)], 0);
    // wave 7: regular 9 + martyrdom 5
    waves[6] = mwx_surv_wave_entry([mwx_surv_group("regular", 9), mwx_surv_group("martyrdom", 5)], 0);
    // wave 8: regular 9 + martyrdom 5 + dogs 3 (placeholder)
    waves[7] = mwx_surv_wave_entry([mwx_surv_group("regular", 9), mwx_surv_group("martyrdom", 5),
        mwx_surv_group("dog_splode", 3)], 0);
    // wave 9: regular 3 + martyrdom 5 + dogs 3 + 1 juggernaut (placeholder)
    waves[8] = mwx_surv_wave_entry([mwx_surv_group("regular", 3), mwx_surv_group("martyrdom", 5),
        mwx_surv_group("dog_splode", 3), mwx_surv_group("jug_regular", 1)], 0);
    // wave 10: hardened 7
    waves[9] = mwx_surv_wave_entry([mwx_surv_group("hardened", 7)], 0);
    // wave 11: hardened 9
    waves[10] = mwx_surv_wave_entry([mwx_surv_group("hardened", 9)], 0);
    // wave 12: hardened 6 + juggernauts 2 (placeholder)
    waves[11] = mwx_surv_wave_entry([mwx_surv_group("hardened", 6), mwx_surv_group("jug_riotshield", 1),
        mwx_surv_group("jug_regular", 1)], 0);
    // wave 13: hardened 9 + chemical 3 (placeholder)
    waves[12] = mwx_surv_wave_entry([mwx_surv_group("hardened", 9), mwx_surv_group("chemical", 3)], 0);
    // wave 14: hardened 12 + chemical 3 (placeholder)
    waves[13] = mwx_surv_wave_entry([mwx_surv_group("hardened", 12), mwx_surv_group("chemical", 3)], 0);
    // wave 15: hardened 9 + chemical 3 + choppers 2 (placeholder)
    waves[14] = mwx_surv_wave_entry([mwx_surv_group("hardened", 9), mwx_surv_group("chemical", 3),
        mwx_surv_group("chopper", 2)], 0);

    return waves;
}

// the wave a number asks for: 1-15 are the CSV's rows; 16+ loop the last row with one more enemy per
// group every other wave (MW3's endless survival: after the authored waves the fight goes on and the
// enemies get tougher, see mwx_surv_health_scale)
mwx_surv_wave(wave)
{
    waves = mwx_surv_waves();

    if (wave <= waves.size)
        return waves[wave - 1];

    // endless: wave 15's groups, +1 enemy per group every 2 waves past 15
    last = waves[waves.size - 1];
    groups = [];
    extra = (wave - waves.size) / 2;

    foreach (group in last[0])
    {
        entry = [];
        entry[0] = group[0];
        entry[1] = group[1] + extra;
        groups[groups.size] = entry;
    }

    return [ groups, 0 ];
}

// MW3's survival: every wave after the authored ones is tougher (health x1.15 per wave past 15)
mwx_surv_health_scale(wave)
{
    if (wave <= 15)
        return 1.0;

    return 1.0 + 0.15 * (wave - 15);
}

// --- enemy types -------------------------------------------------------------------------------
// type -> [weapon role, health, speed scale, cost, flags]
// health, cost and speed are the CSV's (a0=index row 100+: b1 ref, h7 health, j9 cost, l11 speed).
// flags: "martyrdom" (drops a live grenade on death), "claymore" (drops a claymore), "placeholder"
// (the type has no assets in the MP zones yet - spawned as `substitute`, and the wave summary says
// so; see the blueprint section (b)).
mwx_surv_types()
{
    types = [];

    // [weapon role, health, speed scale, cost, flags, bot difficulty (the accuracy the bots get)]
    types["easy"] = ["survival_weapon_easy", 50, 1.3, 100, "", "easy"];
    types["regular"] = ["survival_weapon_regular", 86, 1.1, 125, "", "normal"];
    types["hardened"] = ["survival_weapon_hardened", 158, 1.2, 150, "", "hard"];
    types["veteran"] = ["survival_weapon_veteran", 194, 1.5, 200, "", "hard"];
    types["elite"] = ["survival_weapon_elite", 266, 1.8, 275, "", "hard"];
    types["martyrdom"] = ["survival_weapon_martyrdom", 86, 1.25, 150, "martyrdom", "normal"];
    types["claymore"] = ["survival_weapon_claymore", 158, 1.3, 150, "claymore", "hard"];

    // the attack dogs are real when the dog zone is loaded (mwx_survival.ff, survival_dogs.gsc):
    // MW3's numbers, 100 health and 1.4x speed. Without the zone mwx_surv_spawn_type() names the
    // soldier they fall back to, so the wave still fills and says placeholder.
    types["dog_reg"] = ["survival_weapon_easy", 100, 1.4, 100, "dog", "easy"];
    types["dog_splode"] = ["survival_weapon_martyrdom", 100, 1.4, 150, "dog", "easy"];
    types["chemical"] = ["survival_weapon_hardened", 135, 1.3, 150, "placeholder:hardened", "hard"];
    // the juggernaut is real: an LMG (MW3's suit carries a minigun, which is in no zone of ours - see
    // handoff\OC-SURVIVAL.md), 1200 health (a regular has 86) and 0.6x speed. The suit and the riot
    // shield have no model, so the two variants are the same soldier and say placeholder.
    types["jug_regular"] = ["survival_weapon_juggernaut", 1200, 0.6, 500, "", "hard"];
    types["jug_riotshield"] = ["survival_weapon_juggernaut", 1400, 0.55, 750, "placeholder:jug_regular", "hard"];
    types["jug_explosive"] = ["survival_weapon_juggernaut", 1200, 0.6, 1000, "placeholder:jug_regular", "hard"];
    // the chopper is real now (survival_chopper.gsc: the stock killstreak model with health and a
    // reward); "chopper" is its flag, not a placeholder
    types["chopper"] = ["survival_weapon_regular", 3000, 1.0, 600, "chopper", "normal"];

    return types;
}

// the type an enemy is really spawned as, and whether that is a placeholder
mwx_surv_spawn_type(type)
{
    types = mwx_surv_types();

    if (!isdefined(types[type]))
        return [ type, 0 ];

    flags = types[type][4];

    // the attack dogs need their own zone (survival_dogs.gsc); without it the dog waves keep the
    // soldier they had before, and the wave summary says placeholder
    if (issubstr(flags, "dog"))
    {
        if (mwx_surv_dogs_ready())
            return [ type, 0 ];

        return [ "easy", 1 ];
    }

    if (issubstr(flags, "placeholder:"))
        return [ getsubstr(flags, 12, flags.size), 1 ];

    return [ type, 0 ];
}

// --- attack dogs ---------------------------------------------------------------------------------
// The dogs' model, animations and sounds live in a zone of ours (mwx_survival.ff), never in the MP
// zones. The client loads that zone and sets mwx_surv_dogs 1; with the dvar at 0 the mode keeps its
// placeholder for the dog waves, so a match on a game folder without the zone is unchanged.
mwx_surv_dogs_ready()
{
    return getdvarint("mwx_surv_dogs", 0) > 0;
}

// a dog type (spawned as a script model, survival_dogs.gsc) or a soldier
mwx_surv_is_dog_type(type)
{
    types = mwx_surv_types();

    if (!isdefined(types[type]))
        return false;

    return issubstr(types[type][4], "dog");
}

// --- prices (MW3's price classes, from the armory CSV) -----------------------------------------
mwx_surv_price(class)
{
    switch (class)
    {
    case "ammo": return 750;
    case "pistol": return 250;
    case "machinepistol": return 1500;
    case "smg": return 2000;
    case "shotgun": return 2000;
    case "shotgun_heavy": return 4000;
    case "assault": return 3000;
    case "lmg": return 7000;
    case "sniper": return 2000;
    case "launcher": return 4000;
    case "attachment": return 750;
    case "grenade": return 250;
    case "equipment": return 1000;
    case "support": return 2000;
    case "perk": return 2500;
    case "armor": return 2000;
    case "revive": return 4000;
    }
    return 2000;
}

// --- the three stations ------------------------------------------------------------------------
// [key, name key, unlock wave] - the CSV's armory types: weapon, equipment, airsupport.
// Built in steps: H1 reads "[ [" as the function-pointer call [[ ]], so a nested literal cannot be
// written (MODES, lane 2, REPLY-MODES-SURV2).
mwx_surv_stations()
{
    stations = [];

    weapons = [];
    weapons[0] = "weapons";
    weapons[1] = "MWX_SURV_STATION_WEAPONS";
    weapons[2] = 1;
    stations[stations.size] = weapons;

    equipment = [];
    equipment[0] = "equipment";
    equipment[1] = "MWX_SURV_STATION_EQUIPMENT";
    equipment[2] = 2;
    stations[stations.size] = equipment;

    support = [];
    support[0] = "support";
    support[1] = "MWX_SURV_STATION_SUPPORT";
    support[2] = 3;
    stations[stations.size] = support;

    return stations;
}
