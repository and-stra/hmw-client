// MWX: the WaW armies of the 23 WaW ports (SIDE-DAY2 item 2).
//
// The bodies, heads and 1P hands are chosen by the engine from mp/costumemodeltable.csv (see
// src\client\component\armies.cpp): the rows carry the map's environment (`waw_pacific` /
// `waw_europe`), the side and the weapon class, and the client answers that environment for the
// 23 ports. This script only does what the table cannot:
//   1. precache the models of the two armies in play (they ship in mwx_factions' waw bodies part),
//   2. log the pairing and, per spawn, which body/head/hands class a player should have - that is
//      the line the in-game check reads (reports\DAY2-SIDE.md, item 3).
//
// A stock map returns here: neither game["allies"] nor game["axis"] is a WaW army.

init()
{
    mapname = getdvar("mapname");
    if (mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background")
        return;

    if (getdvarint("mwx_waw_armies", 1) == 0)
        return;

    army_allies = mwx_army_key(game["allies"]);
    army_axis = mwx_army_key(game["axis"]);
    if (!isdefined(army_allies) && !isdefined(army_axis))
        return;

    level.mwx_army_allies = army_allies;
    level.mwx_army_axis = army_axis;
    level.mwx_army_environment = getmapcustom("environment");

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

// the faction table ref -> the army key the model names use ("" when it is not a WaW army)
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
        default: return "none";
    }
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

    classes = mwx_army_classes();
    for (i = 0; i < armies.size; i++)
    {
        prefix = mwx_army_prefix(armies[i]);
        for (c = 0; c < classes.size; c++)
        {
            precachemodel(prefix + "body_" + classes[c]);
            precachemodel(prefix + "head_" + classes[c]);
        }
        precachemodel(mwx_army_hands(armies[i]));
    }

    // the Japanese rifle class has its own ghillie hands (armies.cpp adds the matching row)
    // 23 Dec (refs lint): that model (viewmodel_jap_infantry_ghillie_arms) is staged for the WaW
    // bodies part (work\waw\loc_makin\xmodel) but no zone we load ships it yet, so its precache
    // would only log a missing asset; the line comes back with mwx_factions_waw_bodies.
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
