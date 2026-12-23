// MWX: shared per-map data for the PARALLEL-3 modes (Gunfight, Gridiron, Hunted).
//
// Every mode needs two opposite sides of the map and spawn points on them. The sources, in order
// (all from the map's own entities, nothing hand-placed):
//
//   1. classname mp_tdm_spawn_allies_start / mp_tdm_spawn_axis_start  - HMW maps and the MW3 ports
//   2. classname mp_tdm_spawn, split by the two farthest spawn points - any map with tdm spawns
//   3. targetname ctf_zone_allies / ctf_zone_axis                     - AW maps: they ship NO spawn
//      entities at all (AW computes spawns from the BSP), but every AW map carries its CTF bases
//   4. entity bounds: two points at +-0.3 of the longest horizontal axis around the centre
//
// Spawn points: the map's own spawn entities near a side when there are any, else four script
// origins created around the side origin (so a 2v2 round does not telefrag two teammates).
//
// H1 looks spawn points up by CLASSNAME (getspawnarray), not targetname - the ents of HMW and MW3
// maps carry "classname" "mp_tdm_spawn", the targetname is empty.

#define MWXMODES_SPAWN_RING 96
#define MWXMODES_FOOTPRINT 2500

mwxmodes_init()
{
    if (isdefined(level.mwxmodes_ready))
        return;

    level.mwxmodes_ready = 1;
    level.mwxmodes_spawns = mwxmodes_byclass("mp_tdm_spawn");
    level.mwxmodes_starts = [];
    level.mwxmodes_starts["allies"] = mwxmodes_byclass("mp_tdm_spawn_allies_start");
    level.mwxmodes_starts["axis"] = mwxmodes_byclass("mp_tdm_spawn_axis_start");
    level.mwxmodes_ctf = [];
    level.mwxmodes_ctf["allies"] = mwxmodes_byname("ctf_zone_allies");
    level.mwxmodes_ctf["axis"] = mwxmodes_byname("ctf_zone_axis");

    level.mwxmodes_bounds = mwxmodes_bounds();
    level.mwxmodes_mapcentre = level.mwxmodes_bounds["centre"];

    mwxmodes_buildsides();
}

mwxmodes_byclass(name)
{
    ents = getentarray(name, "classname");
    if (!isdefined(ents))
        ents = [];
    return ents;
}

mwxmodes_byname(name)
{
    ents = getentarray(name, "targetname");
    if (!isdefined(ents))
        ents = [];
    return ents;
}

mwxmodes_bounds()
{
    bounds = [];
    mins = undefined;
    maxs = undefined;

    foreach (ent in getentarray())
    {
        if (!isdefined(ent.origin))
            continue;

        // skip the worldspawn (0 0 0) and far-away FX/script structs
        if (abs(ent.origin[0]) < 1 && abs(ent.origin[1]) < 1 && abs(ent.origin[2]) < 1)
            continue;

        if (!isdefined(mins))
        {
            mins = ent.origin;
            maxs = ent.origin;
            continue;
        }

        mins = (min(mins[0], ent.origin[0]), min(mins[1], ent.origin[1]), min(mins[2], ent.origin[2]));
        maxs = (max(maxs[0], ent.origin[0]), max(maxs[1], ent.origin[1]), max(maxs[2], ent.origin[2]));
    }

    if (!isdefined(mins))
    {
        mins = (0, 0, 0);
        maxs = (0, 0, 0);
    }

    bounds["mins"] = mins;
    bounds["maxs"] = maxs;
    bounds["centre"] = (mins + maxs) * 0.5;
    return bounds;
}

// two opposite sides, from the first source that yields both
mwxmodes_buildsides()
{
    sides = [];
    level.mwxmodes_sidepoints = [];
    level.mwxmodes_source = "bounds";

    // 1. team start spawns
    allies = level.mwxmodes_starts["allies"];
    axis = level.mwxmodes_starts["axis"];

    if (allies.size > 0 && axis.size > 0)
    {
        sides["allies"] = mwxmodes_centroid(allies);
        sides["axis"] = mwxmodes_centroid(axis);
        level.mwxmodes_sidepoints["allies"] = allies;
        level.mwxmodes_sidepoints["axis"] = axis;
        level.mwxmodes_source = "start spawns";
        level.mwxmodes_sides = sides;
        return sides;
    }

    // 2. any tdm spawns, split by the two farthest apart
    spawns = level.mwxmodes_spawns;
    if (spawns.size >= 4)
    {
        far = mwxmodes_farthestpair(spawns);
        if (isdefined(far))
        {
            a = [];
            b = [];
            foreach (spawn in spawns)
            {
                if (distancesquared(spawn.origin, far[0].origin) <= distancesquared(spawn.origin, far[1].origin))
                    a[a.size] = spawn;
                else
                    b[b.size] = spawn;
            }

            if (a.size > 0 && b.size > 0)
            {
                sides["allies"] = mwxmodes_centroid(a);
                sides["axis"] = mwxmodes_centroid(b);
                level.mwxmodes_sidepoints["allies"] = a;
                level.mwxmodes_sidepoints["axis"] = b;
                level.mwxmodes_source = "tdm spawns";
                level.mwxmodes_sides = sides;
                return sides;
            }
        }
    }

    // 3. the CTF bases (every AW map has them; AW maps ship no spawn entities)
    ca = level.mwxmodes_ctf["allies"];
    cx = level.mwxmodes_ctf["axis"];
    if (ca.size > 0 && cx.size > 0)
    {
        sides["allies"] = ca[0].origin;
        sides["axis"] = cx[0].origin;
        level.mwxmodes_source = "ctf zones";
        level.mwxmodes_sides = sides;
        return sides;
    }

    // 4. the map's own bounds along its longest horizontal axis
    centre = level.mwxmodes_mapcentre;
    mins = level.mwxmodes_bounds["mins"];
    maxs = level.mwxmodes_bounds["maxs"];
    dx = maxs[0] - mins[0];
    dy = maxs[1] - mins[1];

    if (dx >= dy)
    {
        offset = (dx * 0.3, 0, 0);
    }
    else
    {
        offset = (0, dy * 0.3, 0);
    }

    sides["allies"] = centre - offset;
    sides["axis"] = centre + offset;
    level.mwxmodes_sides = sides;
    return sides;
}

mwxmodes_farthestpair(ents)
{
    best = undefined;
    bestdist = 0;

    for (i = 0; i < ents.size; i++)
    {
        for (j = i + 1; j < ents.size; j++)
        {
            dist = distancesquared(ents[i].origin, ents[j].origin);
            if (dist > bestdist)
            {
                bestdist = dist;
                best = [ents[i], ents[j]];
            }
        }
    }

    return best;
}

mwxmodes_centroid(ents)
{
    total = (0, 0, 0);
    count = 0;

    foreach (ent in ents)
    {
        if (!isdefined(ent.origin))
            continue;
        total = total + ent.origin;
        count++;
    }

    if (count == 0)
        return level.mwxmodes_mapcentre;

    return total / count;
}

mwxmodes_sideorigin(team)
{
    if (isdefined(level.mwxmodes_sides) && isdefined(level.mwxmodes_sides[team]))
        return level.mwxmodes_sides[team];

    return level.mwxmodes_mapcentre;
}

mwxmodes_otherteam(team)
{
    if (team == "allies")
        return "axis";
    return "allies";
}

// a spawnpoint entity for the team: a map spawn near the side when there is one, else a ring of
// script origins around the side origin (cached per team, so a match does not leak entities)
mwxmodes_spawnpoint(team)
{
    mwxmodes_init();

    side = mwxmodes_sideorigin(team);
    points = level.mwxmodes_sidepoints;

    if (isdefined(points) && isdefined(points[team]) && points[team].size > 0)
    {
        ents = points[team];
        return ents[randomint(ents.size)];
    }

    if (!isdefined(level.mwxmodes_ring))
        level.mwxmodes_ring = [];

    if (isdefined(level.mwxmodes_ring[team]))
        return level.mwxmodes_ring[team][randomint(level.mwxmodes_ring[team].size)];

    ring = [];
    ring[0] = mwxmodes_makespawn(side);
    ring[1] = mwxmodes_makespawn(side + (MWXMODES_SPAWN_RING, 0, 0));
    ring[2] = mwxmodes_makespawn(side + (0, MWXMODES_SPAWN_RING, 0));
    ring[3] = mwxmodes_makespawn(side - (MWXMODES_SPAWN_RING, 0, 0));
    ring[4] = mwxmodes_makespawn(side - (0, MWXMODES_SPAWN_RING, 0));

    level.mwxmodes_ring[team] = ring;
    return ring[randomint(ring.size)];
}

mwxmodes_makespawn(origin)
{
    ent = spawn("script_origin", mwxmodes_ground(origin));
    ent.angles = (0, 0, 0);
    return ent;
}

// anchors: everything a generated point may sit next to (spawn points, CTF bases, path nodes)
mwxmodes_anchors()
{
    if (isdefined(level.mwxmodes_anchorlist))
        return level.mwxmodes_anchorlist;

    anchors = [];

    foreach (spawn in level.mwxmodes_spawns)
        anchors[anchors.size] = spawn.origin;

    foreach (team in ["allies", "axis"])
    {
        foreach (zone in level.mwxmodes_ctf[team])
            anchors[anchors.size] = zone.origin;
    }

    nodes = getallnodes();
    if (isdefined(nodes))
    {
        foreach (node in nodes)
        {
            if (isdefined(node.origin))
                anchors[anchors.size] = node.origin;
        }
    }

    level.mwxmodes_anchorlist = anchors;
    return anchors;
}

// the playable extent (width, depth) of the anchors - the Gunfight "small map" metric
mwxmodes_extent()
{
    anchors = mwxmodes_anchors();
    extent = [0, 0];

    if (anchors.size == 0)
        return extent;

    mins = anchors[0];
    maxs = anchors[0];

    foreach (anchor in anchors)
    {
        mins = (min(mins[0], anchor[0]), min(mins[1], anchor[1]), min(mins[2], anchor[2]));
        maxs = (max(maxs[0], anchor[0]), max(maxs[1], anchor[1]), max(maxs[2], anchor[2]));
    }

    extent[0] = maxs[0] - mins[0];
    extent[1] = maxs[1] - mins[1];
    return extent;
}

// a generated point counts as inside the map when an anchor is within MWXMODES_FOOTPRINT units
// (the offline proof in reports\PARALLEL-3-mapdata.md uses the same rule)
mwxmodes_isinside(pos)
{
    if (!isdefined(level.mwxmodes_anchors_done))
    {
        level.mwxmodes_anchors_done = 1;
        level.mwxmodes_anchorlist = mwxmodes_anchors();
    }

    foreach (anchor in level.mwxmodes_anchorlist)
    {
        if (distancesquared(anchor, pos) <= MWXMODES_FOOTPRINT * MWXMODES_FOOTPRINT)
            return 1;
    }

    return 0;
}

// the floor under a point (so a created spawn or a goal never floats); a miss is counted so the
// phase-B test can assert level.mwxmodes_badspots == 0
// a spot a player can stand on: the path node next to pos (flat distance). The map centre alone is
// the middle of the bounds, on a hilly map inside a slope or in the air.
mwxmodes_reachable(pos)
{
    best = undefined;
    bestdist = 0;
    foreach (node in getallnodes())
    {
        dist = distance2dsquared(node.origin, pos);
        if (!isdefined(best) || dist < bestdist)
        {
            best = node.origin;
            bestdist = dist;
        }
    }

    if (!isdefined(best))
        return mwxmodes_ground(pos);
    return best + (0, 0, 8);
}

mwxmodes_ground(pos)
{
    trace = bullettrace(pos + (0, 0, 128), pos - (0, 0, 512), 0, undefined);

    if (!isdefined(trace) || trace["fraction"] >= 1)
    {
        if (!isdefined(level.mwxmodes_badspots))
            level.mwxmodes_badspots = 0;
        level.mwxmodes_badspots++;
        return pos;
    }

    return trace["position"] + (0, 0, 8);
}
