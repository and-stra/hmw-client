// MWX survival: the data (24 Dec 2026, MODES; numbers re-taken from the reference 25 Dec, SURVPORT).
//
// Rules and numbers from F:\refs\source\h2-survival-mod (read-only reference: survival\maps\
// _so_survival.gsc and _so_survival_ai.gsc constants, zonetool\common_survival\sp\survival_waves.csv
// and survival_armories.csv). That mod is a campaign mod of MW2CR (SP actors); nothing of its assets
// is copied, only the numbers and the shop's prices. No licence is stated in its repository, so this
// file notes every value that comes from it: waves 1-21 (types, counts, boss, unlock), the enemy table
// (health, speed, xp = money per kill, accuracy), the prices, the wave reward formula and the endless
// wave boost.
//
// The enemy weapon is a ROLE of the era (mwx_era::role "survival_weapon_<type>"), so an MWR match
// gets MWR guns and an MW2 match MW2 guns; the CSV's h2_* refs are the era hmw / mw2 values.

// --- waves -------------------------------------------------------------------------------------
// waves.csv columns: a0 index, b1 boss delay, c2 wave, d3 squad type, e4 squad size, f5 special type,
// g6 special count, h7 boss AI, i8 boss non-AI (a chopper count), j9 repeat, k10 armory unlock.
// [ groups, unlock ] per wave; a group is [type, count]; unlock is the station the wave END opens
// (the CSV's k10 column: wave 1 weapon, wave 2 equipment, wave 3 airsupport).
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

    // wave 1: easy 7, weapons station opens at the wave's end
    waves[0] = mwx_surv_wave_entry([mwx_surv_group("easy", 7)], "weapons");
    // wave 2: easy 9, equipment
    waves[1] = mwx_surv_wave_entry([mwx_surv_group("easy", 9)], "equipment");
    // wave 3: easy 9 + dogs 2, air support
    waves[2] = mwx_surv_wave_entry([mwx_surv_group("easy", 9), mwx_surv_group("dog_reg", 2)], "support");
    // wave 4: regular 9
    waves[3] = mwx_surv_wave_entry([mwx_surv_group("regular", 9)], "");
    // wave 5: regular 12
    waves[4] = mwx_surv_wave_entry([mwx_surv_group("regular", 12)], "");
    // wave 6: two choppers (the CSV's boss non-AI column)
    waves[5] = mwx_surv_wave_entry([mwx_surv_group("chopper", 2)], "");
    // wave 7: regular 9 + martyrdom 5
    waves[6] = mwx_surv_wave_entry([mwx_surv_group("regular", 9), mwx_surv_group("martyrdom", 5)], "");
    // wave 8: regular 9 + martyrdom 5 + dogs 3
    waves[7] = mwx_surv_wave_entry([mwx_surv_group("regular", 9), mwx_surv_group("martyrdom", 5),
        mwx_surv_group("dog_splode", 3)], "");
    // wave 9: regular 3 + martyrdom 5 + dogs 3 + 1 juggernaut
    waves[8] = mwx_surv_wave_entry([mwx_surv_group("regular", 3), mwx_surv_group("martyrdom", 5),
        mwx_surv_group("dog_splode", 3), mwx_surv_group("jug_regular", 1)], "");
    // wave 10: hardened 7
    waves[9] = mwx_surv_wave_entry([mwx_surv_group("hardened", 7)], "");
    // wave 11: hardened 9
    waves[10] = mwx_surv_wave_entry([mwx_surv_group("hardened", 9)], "");
    // wave 12: hardened 6 + juggernauts 2 (riot shield + regular)
    waves[11] = mwx_surv_wave_entry([mwx_surv_group("hardened", 6), mwx_surv_group("jug_riotshield", 1),
        mwx_surv_group("jug_regular", 1)], "");
    // wave 13: hardened 9 + chemical 3
    waves[12] = mwx_surv_wave_entry([mwx_surv_group("hardened", 9), mwx_surv_group("chemical", 3)], "");
    // wave 14: hardened 12 + chemical 3
    waves[13] = mwx_surv_wave_entry([mwx_surv_group("hardened", 12), mwx_surv_group("chemical", 3)], "");
    // wave 15: hardened 9 + chemical 3 + choppers 2
    waves[14] = mwx_surv_wave_entry([mwx_surv_group("hardened", 9), mwx_surv_group("chemical", 3),
        mwx_surv_group("chopper", 2)], "");
    // wave 16: veteran 10 + 1 chopper (the CSV's repeating rows start here)
    waves[15] = mwx_surv_wave_entry([mwx_surv_group("veteran", 10), mwx_surv_group("chopper", 1)], "");
    // wave 17: veteran 9 + 2 riot-shield juggernauts + 1 chopper
    waves[16] = mwx_surv_wave_entry([mwx_surv_group("veteran", 9), mwx_surv_group("jug_riotshield", 2),
        mwx_surv_group("chopper", 1)], "");
    // wave 18: veteran 9 + chemical 3 + martyrdom 4 + dogs 2 + 1 chopper
    waves[17] = mwx_surv_wave_entry([mwx_surv_group("veteran", 9), mwx_surv_group("chemical", 3),
        mwx_surv_group("martyrdom", 4), mwx_surv_group("dog_splode", 2), mwx_surv_group("chopper", 1)], "");
    // wave 19: veteran 9 + 2 explosive juggernauts + 1 chopper
    waves[18] = mwx_surv_wave_entry([mwx_surv_group("veteran", 9), mwx_surv_group("jug_explosive", 2),
        mwx_surv_group("chopper", 1)], "");
    // wave 20: veteran 10 + chemical 2 + martyrdom 4 + dogs 4 + 1 chopper
    waves[19] = mwx_surv_wave_entry([mwx_surv_group("veteran", 10), mwx_surv_group("chemical", 2),
        mwx_surv_group("martyrdom", 4), mwx_surv_group("dog_splode", 4), mwx_surv_group("chopper", 1)], "");
    // wave 21: veteran 9 + choppers 3
    waves[20] = mwx_surv_wave_entry([mwx_surv_group("veteran", 9), mwx_surv_group("chopper", 3)], "");

    return waves;
}

// the first wave the CSV marks as repeating (its j9 column); past the last one the mode cycles these
mwx_surv_first_repeat()
{
    return 16;
}

// the wave a number asks for: 1-21 are the CSV's rows; past them the repeating rows (16-21) come
// again in order, and every pass makes the enemies tougher (mwx_surv_scale)
mwx_surv_wave(wave)
{
    waves = mwx_surv_waves();

    if (wave <= waves.size)
        return waves[wave - 1];

    first = mwx_surv_first_repeat();
    pool = waves.size - first + 1;
    index = first - 1 + ((wave - waves.size - 1) % pool);

    return waves[index];
}

// how often the repeating rows have run (0 for waves 1-21)
mwx_surv_repeat(wave)
{
    if (wave <= mwx_surv_waves().size)
        return 0;

    return wave - mwx_surv_waves().size;
}

// The reference's repeat boosts (survival_ai.gsc: CONST_AI_REPEAT_BOOST_HEALTH 0.10,
// CONST_AI_REPEAT_BOOST_SPEED 0.05, CONST_AI_SPEED_MAX 1.5, CONST_AI_REPEAT_BOOST_ACCURACY 0.2):
// [health scale, speed scale, accuracy bonus] for a wave
mwx_surv_scale(wave)
{
    repeat = mwx_surv_repeat(wave);
    scale = [];

    scale[0] = 1.0 + 0.10 * repeat;             // health
    scale[1] = 1.0 + 0.05 * repeat;             // speed
    if (scale[1] > 1.5)
        scale[1] = 1.5;
    scale[2] = 0.2 * repeat;                    // accuracy (added to the type's own)

    return scale;
}

// --- enemy types -------------------------------------------------------------------------------
// type -> [weapon role, health, speed, xp (money per kill), flags, bot difficulty, accuracy]
// health, speed, xp and accuracy are the waves.csv's (h7 health, i8 speed, j9 xp, l11 accuracy).
// flags: "martyrdom" (drops C4 on death), "claymore" (plants claymores), "chemical" (a gas tank),
// "ally" (a friendly squad of the air support station), "dog" (the dog script), "chopper" (the
// helicopter script), "placeholder:<type>" (no assets for this type yet - spawned as <type> and the
// wave summary says so; see the blueprint section (b)).
mwx_surv_types()
{
    types = [];

    // [weapon role, health, speed, xp, flags, bot difficulty (the accuracy the bots get), accuracy]
    types["easy"] = ["survival_weapon_easy", 50, 0.9, 100, "", "easy", 1.3];
    types["regular"] = ["survival_weapon_regular", 86, 1.0, 125, "", "normal", 1.1];
    types["hardened"] = ["survival_weapon_hardened", 158, 1.1, 150, "", "hard", 1.2];
    types["veteran"] = ["survival_weapon_veteran", 194, 1.2, 200, "", "hard", 1.5];
    types["elite"] = ["survival_weapon_elite", 266, 1.3, 275, "", "hard", 1.8];
    types["martyrdom"] = ["survival_weapon_martyrdom", 86, 1.1, 150, "martyrdom", "normal", 1.25];
    types["claymore"] = ["survival_weapon_claymore", 158, 1.0, 150, "claymore", "hard", 1.3];

    // the attack dogs are real when the dog zone is loaded (mwx_survival.ff, survival_dogs.gsc):
    // 100 health. Without the zone mwx_surv_spawn_type() names the soldier they fall back to.
    types["dog_reg"] = ["survival_weapon_easy", 100, 1.0, 100, "dog", "easy", 0];
    types["dog_splode"] = ["survival_weapon_martyrdom", 100, 1.0, 150, "dog", "easy", 0];

    // the chemical runner: a gas tank on his back, 135 health, the CSV's p90
    types["chemical"] = ["survival_weapon_chemical", 135, 1.0, 150, "chemical", "hard", 1.3];

    // the juggernaut is real: an LMG (MW3's suit carries a minigun, which is in no zone of ours - see
    // handoff\OC-SURVIVAL.md), 1000 health (a regular has 86). The suit and the riot shield have no
    // model, so the three variants are the same soldier and say placeholder.
    types["jug_regular"] = ["survival_weapon_juggernaut", 1000, 1.0, 500, "", "hard", 1.3];
    types["jug_riotshield"] = ["survival_weapon_juggernaut", 1000, 1.2, 750, "placeholder:jug_regular", "hard", 1.3];
    types["jug_explosive"] = ["survival_weapon_juggernaut", 1000, 1.2, 1000, "placeholder:jug_regular", "hard", 1.3];
    types["jug_minigun"] = ["survival_weapon_juggernaut", 2000, 1.0, 1000, "placeholder:jug_regular", "hard", 1.3];

    // the chopper is real (survival_chopper.gsc: the stock killstreak model with health and a
    // reward); "chopper" is its flag, not a placeholder
    types["chopper"] = ["survival_weapon_regular", 1500, 1.0, 600, "chopper", "normal", 0];

    // the air support station's two squads (the CSV's friendly_support_* rows): 500 health, 100 xp
    types["friendly_support_delta"] = ["survival_weapon_allied_delta", 500, 1.0, 100, "ally", "normal", 1.3];
    types["friendly_support_riotshield"] = ["survival_weapon_allied_riot", 500, 1.0, 100, "ally", "normal", 1.3];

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

// the money one kill of this type pays (the CSV's xp column; a type we do not know pays a regular's)
mwx_surv_kill_money(type)
{
    types = mwx_surv_types();

    if (isdefined(types[type]) && isdefined(types[type][3]) && types[type][3] > 0)
        return types[type][3];

    return 125;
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

// --- prices (the armory CSV's own cost column) ---------------------------------------------------
// The reference's price classes (survival_armories.csv col 3). Kept for a ref without an entry in
// mwx_surv_item_price() below.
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
    case "launcher": return 2000;
    case "attachment": return 750;
    case "grenade": return 750;
    case "equipment": return 1000;
    case "support": return 2500;
    case "perk": return 3000;
    case "armor": return 2000;
    case "revive": return 4000;
    }
    return 2000;
}

// one item of the armory, by the reference's own ref (its cost column): the equipment and air
// support items keep the CSV's prices exactly
mwx_surv_item_price(item)
{
    switch (item)
    {
    case "ammo": return 750;
    case "fraggrenade": return 750;
    case "flash_grenade": return 1000;
    case "claymore": return 1000;
    case "c4": return 1500;
    case "rpg": return 2000;
    case "armor": return 2000;
    case "laststand": return 4000;
    case "sentry": return 3000;
    case "sentry_gl": return 4000;
    case "riotshield": return 3000;
    case "remote_missile": return 2500;
    case "precision_airstrike": return 2500;
    case "friendly_support_delta": return 3000;
    case "friendly_support_riotshield": return 5000;
    case "specialty_quickdraw": return 3000;
    case "specialty_bulletaccuracy": return 3000;
    case "specialty_stalker": return 4000;
    case "specialty_longersprint": return 4000;
    case "specialty_fastreload": return 5000;
    case "eotech": return 1000;
    case "reflex": return 750;
    case "grip": return 1250;
    case "gl": return 1500;
    case "gp25": return 1500;
    case "m320": return 1500;
    case "acog": return 1250;
    case "shotgun_attach": return 1500;
    }
    return -1;
}

// how many of an item a player may hold (the CSV's stock column: one of each weapon, 20 C4, 20
// claymores, 2 sentries); -1 = no limit of ours
mwx_surv_item_max(item)
{
    switch (item)
    {
    case "c4": return 20;
    case "claymore": return 20;
    case "sentry": return 2;
    case "sentry_gl": return 2;
    case "armor": return 1;
    case "riotshield": return 1;
    }
    return -1;
}

// --- the shop's item lists ---------------------------------------------------------------------
// The reference's equipment armory (survival_armories.csv rows 1000-1009), in its own order and at
// its own prices: [item, era role, kind]. An empty role is an item the mode itself handles (armor,
// the self-revive). An item whose role the era does not answer is left out of the shop.
// Not sold: riotshield (no shield weapon in the MP weapon table - asset), sentry_gl (needs the
// sentry's grenade launcher variant), the four scope upgrades (0 credits in the CSV).
mwx_surv_equipment_items()
{
    items = [];

    items[items.size] = ["fraggrenade", "survival_lethal", "lethal"];
    items[items.size] = ["flash_grenade", "survival_lethal_flash", "tactical"];
    items[items.size] = ["claymore", "survival_lethal_claymore", "lethal"];
    items[items.size] = ["c4", "survival_lethal_c4", "lethal"];
    items[items.size] = ["rpg", "survival_weapon_rpg", "weapon"];
    items[items.size] = ["armor", "", "armor"];
    items[items.size] = ["laststand", "", "revive"];
    items[items.size] = ["sentry", "survival_airsupport_sentry", "sentry"];

    return items;
}

// The reference's air support armory (rows 10000-10008): the two killstreaks H1's own scripts load,
// the two friendly squads, and the three of MW3's five shop perks H1 has (quickdraw and stalker are
// MW3 perks, in no era of ours - listed in the report, not sold).
mwx_surv_support_items()
{
    items = [];

    items[items.size] = ["remote_missile", "survival_airsupport_missile", "missile"];
    items[items.size] = ["precision_airstrike", "survival_airsupport_airstrike", "airstrike"];
    items[items.size] = ["friendly_support_delta", "", "ally_delta"];
    items[items.size] = ["friendly_support_riotshield", "", "ally_riot"];
    items[items.size] = ["specialty_fastreload", "survival_perk_fastreload", "perk"];
    items[items.size] = ["specialty_bulletaccuracy", "survival_perk_steadyaim", "perk"];
    items[items.size] = ["specialty_longersprint", "survival_perk_longersprint", "perk"];

    return items;
}

// the credit share button of the reference's armory (CREDIT_SHARE_INCREMENT 500, CREDIT_SHARE_BONUS
// 0.1: the receiver gets 10% more than the giver pays)
mwx_surv_share_amount()
{
    return 500;
}

mwx_surv_share_bonus()
{
    return 0.1;
}

// how many soldiers a friendly squad has (the reference's friendly_support rows carry no count; MW3
// sends three Delta soldiers and two riot-shield soldiers)
mwx_surv_ally_count(kind)
{
    if (kind == "ally_riot")
        return 2;

    return 3;
}

// --- sounds (H1's own aliases; the reference's own sounds are MW2CR's and are not copied) --------
// The reference plays one alias per event (survival_purchase, semtex_warning_so, ...). H1's zones
// ship these instead, all verified in the asset index (reports\asset-index.tsv):
//   wave_start      ui_mp_timer_countdown   (common_mp)
//   wave_cleared    mp_challenge_complete   (common_mp)
//   defeat          mp_war_objective_lost   (common_mp)
//   victory         mp_level_up             (common_mp)
//   purchase        h1_ui_menu_accept       (code_post_gfx)
//   no_money        mp_hit_armor            (common_mp)
//   last_stand      mp_last_stand           (common_mp)
//   revive          h1_mp_flag_grab         (common_mp)
//   share           ui_pulse_text_type      (common_mp)
//   kill            scavenger_pack_pickup   (common_mp, the streak pack pickup)
//   c4_warn         semtex_warning          (common_mp)
//   explosion       grenade_explode_default (common_mp)
//   chopper_down    mp_killstreak_heli      (common_mp)
//   gas             wpn_smoke_grenade_exp   (common)
//   claymore_plant  claymore_plant_concrete (common)
// Not available: MW3's mp_juggernaut_breath_1..3 are loaded_sound files in common_mp with no sound
// alias, so GSC cannot play them (needs a soundalias entry in one of our zones - listed in the
// report). The reference's own names (survival_purchase, semtex_warning_so, martyrdom_*) are in
// MW2CR's zones only.
mwx_surv_sound_alias(event)
{
    switch (event)
    {
    case "wave_start": return "ui_mp_timer_countdown";
    case "wave_cleared": return "mp_challenge_complete";
    case "defeat": return "mp_war_objective_lost";
    case "victory": return "mp_level_up";
    case "purchase": return "h1_ui_menu_accept";
    case "no_money": return "mp_hit_armor";
    case "last_stand": return "mp_last_stand";
    case "revive": return "h1_mp_flag_grab";
    case "share": return "ui_pulse_text_type";
    case "kill": return "scavenger_pack_pickup";
    case "c4_warn": return "semtex_warning";
    case "explosion": return "grenade_explode_default";
    case "chopper_down": return "mp_killstreak_heli";
    case "gas": return "wpn_smoke_grenade_exp";
    case "claymore_plant": return "claymore_plant_concrete";
    }
    return "";
}

// --- the three stations ------------------------------------------------------------------------
// [key, name key, unlock wave] - the CSV's armory types: weapon, equipment, airsupport. The unlock
// wave is the wave whose END opens the station (survival_armories.gsc: ARMORY_UNLOCK_WEAPON 0,
// _EQUIPMENT 3, _AIRSUPPORT 4; the waves CSV names them at waves 1, 2 and 3).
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

// --- the wave reward (the reference's reward_calculation) ---------------------------------------
// survival.gsc:  player_performance_init(): accuracy 3 points per 1% above 25, damage taken 2 points
// per damage off a 400 cap, time 2 points per second under 90; kill/headshot/wave bonus are the
// co-op set when two players are in (50/50/50) and the solo set otherwise (10/20/25).
mwx_surv_reward_bonus(coop)
{
    bonus = [];

    bonus["accuracy"] = 3;
    bonus["damagetaken"] = 2;
    bonus["time"] = 2;

    if (coop)
    {
        bonus["wavebonus"] = 50;
        bonus["headshot"] = 50;
        bonus["kill"] = 50;
    }
    else
    {
        bonus["wavebonus"] = 25;
        bonus["headshot"] = 20;
        bonus["kill"] = 10;
    }

    return bonus;
}

// one player's wave reward: kills, headshots, accuracy (0 = not measured), damage taken and the
// seconds the wave took. Headshots and accuracy are not measured by our engine hooks yet (no MP
// stat of our own): a caller passes 0 for both, so only the kill, wave, time and damage parts count.
mwx_surv_wave_reward(coop, wave, kills, headshots, accuracy, damagetaken, seconds)
{
    bonus = mwx_surv_reward_bonus(coop);

    points = 0;
    points = points + wave * bonus["wavebonus"];
    points = points + kills * bonus["kill"];
    points = points + headshots * bonus["headshot"];

    if (accuracy > 25)
        points = points + int(accuracy - 25) * bonus["accuracy"];

    points = points + int(max(90 - seconds, 0)) * bonus["time"];
    points = points + int(max(400 - damagetaken * bonus["damagetaken"], 0));

    return int(max(points, 0));
}

// --- revive window (the reference's CONST_START_REV_TIMER / MIN / DECREASE) --------------------
// 120 s at wave 1, 8 s less per wave, never under 30 s.
mwx_surv_revive_time(wave)
{
    seconds = 120 - 8 * (wave - 1);

    if (seconds < 30)
        seconds = 30;

    return seconds;
}
