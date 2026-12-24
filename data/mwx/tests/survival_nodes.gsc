// MWX test: dump the navigation (path) nodes of the current map, plus the spawn data the survival
// stations are derived from, so fixed station positions can be written into a CSV.
//
// MAIN runs it once per map (mp_crash, mp_backlot, mp_vacant); the lines go to
// GAME\hmw-mod\logs\games_mp.log with the prefix [survival-nodes] and are copied into
// reports\ERA\survival-nodes\<map>.txt. Nothing is changed in the match.

#include mwx\tests\_test;

main()
{
    level thread mwx_surv_nodes_dump();
}

mwx_surv_nodes_dump()
{
    level endon("game_ended");
    wait 2.0;

    map = getdvar("mapname");
    nodes = getallnodes();
    count = 0;

    if (isdefined(nodes))
        count = nodes.size;

    mwx_test_log("[survival-nodes] map " + map + " nodes " + count);
    logprint("[survival-nodes] map " + map + " nodes " + count);

    if (isdefined(nodes))
    {
        for (i = 0; i < nodes.size; i++)
        {
            node = nodes[i];

            if (!isdefined(node) || !isdefined(node.origin))
                continue;

            line = "[survival-nodes] node " + i + " " + int(node.origin[0]) + " " + int(node.origin[1])
                + " " + int(node.origin[2]);
            logprint(line);
        }
    }

    // the spawn entities the station derivation uses (the tiered sides of _mwx_modes.gsc)
    foreach (classname in ["mp_tdm_spawn", "mp_tdm_spawn_allies_start", "mp_tdm_spawn_axis_start"])
    {
        ents = getentarray(classname, "classname");

        if (!isdefined(ents))
            continue;

        mwx_test_log("[survival-nodes] " + classname + " " + ents.size);
        logprint("[survival-nodes] " + classname + " " + ents.size);

        for (i = 0; i < ents.size; i++)
        {
            logprint("[survival-nodes] " + classname + " " + i + " " + int(ents[i].origin[0]) + " "
                + int(ents[i].origin[1]) + " " + int(ents[i].origin[2]));
        }
    }

    foreach (name in ["ctf_zone_allies", "ctf_zone_axis"])
    {
        ents = getentarray(name, "targetname");

        if (!isdefined(ents))
            continue;

        for (i = 0; i < ents.size; i++)
        {
            logprint("[survival-nodes] " + name + " " + i + " " + int(ents[i].origin[0]) + " "
                + int(ents[i].origin[1]) + " " + int(ents[i].origin[2]));
        }
    }

    // where the mode would put the three stations today (the derivation the CSV replaces)
    maps\mp\gametypes\_mwx_modes::mwxmodes_init();
    side = maps\mp\gametypes\_mwx_modes::mwxmodes_sideorigin("allies");
    logprint("[survival-nodes] side allies " + int(side[0]) + " " + int(side[1]) + " " + int(side[2]));

    test_done(1);
}
