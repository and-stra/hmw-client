// MWX: the Advanced Warfare factions use their own spawn, victory and defeat music (CF3-C5).
//
// HMW builds the alias from a voice prefix (scripts/mp/patches.gsc, getteamvoiceprefix) that only knows its own
// factions, so Atlas and Sentinel both played the GIGN music. AW's aliases are in common_mp.

init()
{
    // scripts/mp also load in the frontend (virtual lobby); only run for a real map
    mapname = getdvar("mapname");
    if (mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background")
        return;

    level thread mwx_set_faction_music();
}

mwx_set_faction_music()
{
    level endon("game_ended");

    // HMW fills game["music"] while the gametype starts; players hear it 0.05 s after their first spawn
    waittillframeend;
    while (!isdefined(game["music"]) || !isdefined(game["music"]["defeat_axis"]))
        wait 0.05;

    teams = ["allies", "axis"];
    foreach (team in teams)
    {
        prefix = mwx_faction_music_prefix(game[team]);
        if (!isdefined(prefix))
            continue;

        game["music"]["spawn_" + team] = prefix + "spawn_music";
        game["music"]["victory_" + team] = prefix + "victory_music";
        game["music"]["defeat_" + team] = prefix + "defeat_music";
    }
}

mwx_faction_music_prefix(faction)
{
    if (!isdefined(faction))
        return undefined;

    if (faction == "atlas")
        return "at_";

    if (faction == "sentinel")
        return "se_";

    return undefined;
}
