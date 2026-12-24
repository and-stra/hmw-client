// MWX: the WaW armies of the 23 WaW ports (SIDE-DAY2 item 2) and the AW soldiers of the 30 AW ports
// (DAY3-SIDE item 2).
//
// The bodies, heads and 1P hands are chosen by the engine from mp/costumemodeltable.csv (see
// src\client\component\armies.cpp): the rows carry the map's environment (`waw_pacific` /
// `waw_europe` / `aw_soldiers`), the side and the weapon class, and the client answers that
// environment for the ports. This script only does what the table cannot:
//   1. precache the models of the two armies in play (they ship in mwx_factions' waw_bodies /
//      aw_soldiers parts),
//   2. log the pairing and, per spawn, which body/head/hands class a player should have - that is
//      the line the in-game check reads (reports\DAY2-SIDE.md item 3, READY-DAY3-SIDE-1).
//
// A stock map returns here: neither game["allies"] nor game["axis"] is one of our factions.

main()
{
    // HMW builds the crate model as "com_plasticcase_" + the faction ref (h2_killstreaks\_airdrop).
    // That is wrong for every ref that has no crate of its own, and since the stock maps answer their
    // own MWR refs (v17: opfor_mwr, russian_mwr) it built com_plasticcase_opfor_mwr, which exists in
    // no zone (lane 2, Crash: "missing asset com_plasticcase_opfor_mwr"). The replacement runs in
    // EVERY era, also in era mwr: it is a name mapping, not an asset of HMW's airdrop streak.
    replacefunc(maps\mp\h2_killstreaks\_airdrop::h2_getteamcratemodel, ::mwx_team_crate_model);
}

// the base ref of a faction ref: the stock maps answer opfor_mwr / russian_mwr, the ports their own
mwx_crate_base_ref(name)
{
    if (name == "opfor_mwr")
        return "opfor";
    if (name == "russian_mwr")
        return "russian";
    if (name == "marines_mwr")
        return "marines";
    if (name == "sas_mwr")
        return "sas";

    // any other "<ref>_mwr" keeps its base
    if (getsubstr(name, name.size - 4, 4) == "_mwr")
        return getsubstr(name, 0, name.size - 4);

    return name;
}

// HMW builds the crate name from the faction ref; the four WaW factions have no crate of their own
mwx_team_crate_model(team)
{
    name = mwx_crate_base_ref(game[team]);
    switch (name)
    {
        case "opfor": return "com_plasticcase_arab";
        case "marines":
        case "marines_waw":
        case "rangers": return "com_plasticcase_rangers";
        case "sas":
        case "tf141": return "com_plasticcase_taskforce141";
        case "russian": return "com_plasticcase_ussr";
        case "japanese":
        case "german": return "com_plasticcase_militia";
        default: return "com_plasticcase_" + name;
    }
}

init()
{
    mapname = getdvar("mapname");
    if (mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background")
        return;

    if (getdvarint("mwx_waw_armies", 1) == 0)
        return;

    // CLEAN-NIGHT step 2.1: WaW is parked behind mwx_waw_maps (default 0, registered in
    // armies.cpp). Off means no WaW armies work at all, whatever mwx_waw_armies says.
    if (getdvarint("mwx_waw_maps", 0) == 0)
        return;

    // the arena's keys, not game["allies"]: that is set after this init runs
    army_allies = mwx_army_key(getmapcustom("allieschar"));
    army_axis = mwx_army_key(getmapcustom("axischar"));
    if (army_allies == "" && army_axis == "")
        return;

    level.mwx_army_allies = army_allies;
    level.mwx_army_axis = army_axis;
    level.mwx_army_environment = getmapcustom("environment");

    // the hands are not picked from the costume table: a player's gloves costume id is 0, and
    // custom_teams.gsc sets the viewmodel by script after every spawn - it calls this at the end
    level.mwx_army_sethands = ::mwx_army_sethands;

    level thread mwx_armies_precache();
    level thread mwx_armies_watch();

    mwx_armies_log("[mwx-armies] " + mapname + ": allies " + mwx_army_text(army_allies) + ", axis " +
        mwx_army_text(army_axis) + ", environment " + level.mwx_army_environment);
}

// the project's log shape (data\mwx\scripts\mp\mwx_bots_infect.gsc): console + games_mp.log, never
// on screen
mwx_armies_log(line)
{
    print(line);
    logprint(line);
}

// the faction table ref -> the army key the model names use ("" when it is not one of our factions)
mwx_army_key(faction)
{
    if (!isdefined(faction))
        return "";

    switch (faction)
    {
        case "marines_waw": return "usa";
        case "japanese": return "jap";
        case "russian": return "rus";
        case "german": return "ger";
        // "atlas" / "sentinel": off until the aw_soldiers part is in mwx_factions (armies.cpp,
        // aw_soldiers_shipped)
        default: return "";
    }
}

mwx_army_text(key)
{
    switch (key)
    {
        case "usa": return "marines_waw (US Marine Raider)";
        case "jap": return "japanese (Imperial Japanese Infantry)";
        case "rus": return "russian (Red Army Guard)";
        case "ger": return "german (Wehrmacht Heer)";
        case "atlas": return "atlas (Atlas PMC)";
        case "sentinel": return "sentinel (Sentinel Task Force)";
        default: return "none";
    }
}

// AW: the soldier is not one model per faction, so the tables below name each class's own model
// (the same names armies.cpp writes into the costume rows).
mwx_army_is_aw(key)
{
    return (key == "atlas" || key == "sentinel");
}

mwx_aw_bodies(key)
{
    if (key == "atlas")
        return ["atlas_pmc_assault_gideon", "atlas_pmc_body", "atlas_pmc_body", "atlas_pmc_smg_asi",
            "atlas_pmc_smg"];

    return ["sentinel_body_a", "sentinel_body_b", "sentinel_body_c", "sentinel_body_c",
        "sentinel_body_b"];
}

mwx_aw_heads(key)
{
    if (key == "atlas")
        return ["head_m_gen_asi_kang_atlas_pmc", "head_m_gen_asi_kang_atlas_pmc",
            "head_m_gen_cau_clark_atlas_pmc", "head_m_gen_cau_young_atlas_pmc",
            "head_m_gen_cau_barton_atlas_pmc"];

    return ["sentinel_head_a", "sentinel_head_b", "sentinel_head_c", "sentinel_head_c",
        "sentinel_head_b"];
}

mwx_aw_hands(key)
{
    if (key == "atlas")
        return "mwx_viewhands_atlas";

    return "viewhands_player_sentinel";
}

// MWR's own weapon classes, the order of mwx_aw_bodies/mwx_aw_heads
mwx_aw_classes()
{
    return ["assault", "shotgun", "lmg", "sniper", "smg"];
}

mwx_army_prefix(key)
{
    switch (key)
    {
        case "usa": return "char_usa_raider_player_";
        case "jap": return "char_jap_impinf_player_";
        case "rus": return "char_rus_guard_player_";
        case "ger": return "char_ger_hnrgd_player_";
        default: return "";
    }
}

mwx_army_hands(key)
{
    switch (key)
    {
        case "usa": return "viewmodel_usa_marine_arms";
        case "jap": return "viewmodel_jap_infantry_arms";
        case "rus": return "viewmodel_rus_guard_arms";
        case "ger": return "viewmodel_ger_waffen_rolledup_arms";
        default: return "";
    }
}

// self = the player, called by custom_teams.gsc::apply_iw4_costumes
mwx_army_sethands(weapon_class)
{
    army = level.mwx_army_allies;
    if (self.team == "axis")
        army = level.mwx_army_axis;
    if (!isdefined(army) || army == "")
        return;

    if (mwx_army_is_aw(army))
        hands = mwx_aw_hands(army);
    else if (army == "jap" && isdefined(weapon_class) && weapon_class == "weapon_sniper")
        hands = "viewmodel_jap_infantry_ghillie_arms";
    else
        hands = mwx_army_hands(army);

    self setviewmodel(hands);
}

// WaW's own 5 character classes, in the order the model names use
mwx_army_classes()
{
    return ["assault", "cqb", "lmg", "rifle", "smg"];
}

mwx_armies_precache()
{
    armies = [];
    if (level.mwx_army_allies != "")
        armies[armies.size] = level.mwx_army_allies;
    if (level.mwx_army_axis != "" && level.mwx_army_axis != level.mwx_army_allies)
        armies[armies.size] = level.mwx_army_axis;

    for (i = 0; i < armies.size; i++)
    {
        army = armies[i];

        if (mwx_army_is_aw(army))
        {
            bodies = mwx_aw_bodies(army);
            heads = mwx_aw_heads(army);
            for (c = 0; c < bodies.size; c++)
            {
                precachemodel(bodies[c]);
                precachemodel(heads[c]);
            }
            precachemodel(mwx_aw_hands(army));
            continue;
        }

        classes = mwx_army_classes();
        prefix = mwx_army_prefix(army);
        for (c = 0; c < classes.size; c++)
        {
            precachemodel(prefix + "body_" + classes[c]);
            precachemodel(prefix + "head_" + classes[c]);
        }
        precachemodel(mwx_army_hands(army));
    }

    // the Japanese rifle class has its own ghillie hands (armies.cpp adds the matching row).
    // 23 Dec: the model ships in the `waw_bodies` part of mwx_factions, so it is precached again as
    // soon as that part is in the zone (the refs lint stopped complaining with the usermap load sets).
    if (level.mwx_army_allies == "jap" || level.mwx_army_axis == "jap")
        precachemodel("viewmodel_jap_infantry_ghillie_arms");
}

mwx_armies_watch()
{
    level endon("game_ended");

    for (;;)
    {
        level waittill("player_spawned", player);
        if (!isdefined(player) || !isplayer(player))
            continue;

        // one line per player per match: the spawn notify fires on every respawn
        if (isdefined(player.mwx_army_logged))
            continue;
        player.mwx_army_logged = 1;

        army = level.mwx_army_allies;
        if (player.team == "axis")
            army = level.mwx_army_axis;
        if (!isdefined(army) || army == "")
            continue;

        weapon = player getcurrentweapon();
        if (!isdefined(weapon))
            continue;

        if (mwx_army_is_aw(army))
        {
            class = mwx_aw_class(weapon);
            bodies = mwx_aw_bodies(army);
            heads = mwx_aw_heads(army);
            index = mwx_aw_class_index(class);
            mwx_armies_log("[mwx-armies] " + player.name + " (" + player.team + ", " + army + "): " +
                weapon + " -> body " + bodies[index] + ", head " + heads[index] + ", hands " +
                mwx_aw_hands(army));
            continue;
        }

        class = mwx_army_class(weapon);
        if (!isdefined(class))
            continue;

        prefix = mwx_army_prefix(army);
        mwx_armies_log("[mwx-armies] " + player.name + " (" + player.team + ", " + army + "): " + weapon +
            " -> body " + prefix + "body_" + class + ", head " + prefix + "head_" + class +
            ", hands " + mwx_army_hands(army));
    }
}

// the weapon -> WaW class table: MWR's weapon class (statstable column 4) mapped 1:1 onto WaW's
// 5 character classes (WaW's cqb is the shotgun class, its rifle the sniper class)
mwx_army_class(weapon)
{
    if (!isdefined(weapon))
        return undefined;

    weapon_class = tablelookup("mp/statstable.csv", 4, weapon, 2);
    if (!isdefined(weapon_class))
        weapon_class = weaponclass(weapon);

    switch (weapon_class)
    {
        case "weapon_assault": return "assault";
        case "weapon_shotgun": return "cqb";
        case "weapon_lmg":
        case "weapon_heavy": return "lmg";
        case "weapon_sniper": return "rifle";
        case "weapon_smg": return "smg";
        default: return "assault";
    }
}

// the AW rows use MWR's own weapon classes (group3 of the costume row), so the log names them as
// they are
mwx_aw_class(weapon)
{
    weapon_class = tablelookup("mp/statstable.csv", 4, weapon, 2);
    if (!isdefined(weapon_class))
        weapon_class = weaponclass(weapon);

    switch (weapon_class)
    {
        case "weapon_assault": return "assault";
        case "weapon_shotgun": return "shotgun";
        case "weapon_lmg":
        case "weapon_heavy": return "lmg";
        case "weapon_sniper": return "sniper";
        case "weapon_smg": return "smg";
        default: return "assault";
    }
}

mwx_aw_class_index(class)
{
    switch (class)
    {
        case "assault": return 0;
        case "shotgun": return 1;
        case "lmg": return 2;
        case "sniper": return 3;
        case "smg": return 4;
        default: return 0;
    }
}
