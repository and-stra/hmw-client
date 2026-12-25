// MWX survival: the agent backend (24 Dec 2026, MODES). H1's humanoid-agent framework, entered the
// way the round-2 probe found it works (work\agents\probe2\agents_probe.gsc):
//
//   maps\mp\agents\_agents::main()      installs level.agent_funcs["player"] and starts
//                                       _agent_common::init() - but that waits for level "connected",
//                                       which fired long ago, so the slots are added by hand here
//   addagent()                          one slot per call, codecallback_agentadded fills
//                                       level.agentarray
//   add_humanoid_agent(type, team, ...)  reuses a free slot and spawns through the type's funcs
//
// Our own type "survival" (level.agent_funcs["survival"]): its own spawn (no respawn, health and
// weapon from the type table), the stock bot think, and its own on_killed (money, count, deactivate).
// The stock "player" type is left exactly as H1 set it up.
//
// Failure rule (task v4): no slot or no body after 5 s = one log line, the bots take over.

#include scripts\mp\survival_data;

mwx_surv_agents_ready()
{
    return isdefined(level.mwx_surv) && isdefined(level.mwx_surv.agents_ok) && level.mwx_surv.agents_ok;
}

// the probe the mode waits for (its own thread, so a script error in the engine's agent framework
// only kills the probe and the mode falls back to bots)
mwx_surv_agents_probe()
{
    mwx_surv_agents_init();
    level.mwx_surv.agents_probe_done = 1;
}

// called once at mode start; 1 = agents usable, 0 = use the bots
mwx_surv_agents_init()
{
    level.mwx_surv.agents_ok = 0;

    if (!isdefined(level.agent_funcs))
        maps\mp\agents\_agents::main();
    else if (!isdefined(level.agent_funcs["player"]))
        maps\mp\agents\_agents::main();

    if (!isdefined(level.agent_funcs))
    {
        print("[survival] agents: _agents::main() installed nothing, bots take over");
        return 0;
    }

    // our type, after main() so its setup_callbacks() cannot overwrite it
    level.agent_funcs["survival"] = [];
    level.agent_funcs["survival"]["spawn"] = ::mwx_surv_agent_spawn;
    level.agent_funcs["survival"]["think"] = maps\mp\bots\_bots_gametype_war::bot_war_think;
    level.agent_funcs["survival"]["on_killed"] = ::mwx_surv_agent_killed;
    level.agent_funcs["survival"]["on_damaged"] = maps\mp\agents\_agents::on_agent_player_damaged;
    level.agent_funcs["survival"]["on_damaged_finished"] = maps\mp\agents\_agents::agent_damage_finished;

    // the slots: _agent_common::add_agents_to_game() waits for "connected", which is gone
    want = getmaxagents();

    if (want < 1)
    {
        print("[survival] agents: getmaxagents() is 0 (scr_survival_maxagents), bots take over");
        return 0;
    }

    for (tries = 0; level.agentarray.size < want && tries < 200; tries++)
    {
        added = addagent();

        if (!isdefined(added))
            wait 0.05;
    }

    if (level.agentarray.size < 1)
    {
        print("[survival] agents: addagent() gave no slot (" + tries + " tries), bots take over");
        return 0;
    }

    level.mwx_surv.agents_ok = 1;
    print("[survival] agents: " + level.agentarray.size + " of " + want + " slots");
    return 1;
}

// our spawn: the stock player spawn does everything, and it picks the point itself (the gametype's
// getspawnpoint: the enemy side's spawns, away from the players). A point of our own is not passed:
// an agent put on a ground trace fell through the map (lane 2, Crash). The difficulty is
// add_humanoid_agent's last argument (spawn_agent_player's agent_override_difficulty).
mwx_surv_agent_spawn(origin, angles, team_entity, randomized, respawn, difficulty)
{
    // self = the agent
    maps\mp\agents\_agents::spawn_agent_player(undefined, undefined, undefined, randomized, respawn, difficulty);
    mwx_surv_agent_body(self);

    if (isdefined(level.mwx_surv_on_agent_spawned))
        [[level.mwx_surv_on_agent_spawned]](self);
}

// The armies of the MAP (user rule: factions belong to the map, never to the era). Players and bots
// get their body from the costume table with the map's environment or the port's army; the builtin
// (setcostumemodels) does nothing on an agent, so the same rows are read here: one body and head per
// weapon class and side. Called from the gametype's main(), models can only be precached there.
mwx_surv_armies_precache()
{
    level.mwx_surv_army = [];
    level.mwx_surv_army_score = [];
    environment = getmapcustom("environment");
    wanted = [];

    foreach (team in ["allies", "axis"])
    {
        level.mwx_surv_army[team] = [];
        level.mwx_surv_army_score[team] = [];
        wanted[team] = scripts\mp_patches\custom_teams::mwx_costume_environment(environment, team);
    }

    table = "mp/costumemodeltable.csv";

    for (row = 1; row < 6000; row++)
    {
        model = tablelookupbyrow(table, row, 0);
        if (!isdefined(model) || model == "")
            break;

        category = tablelookupbyrow(table, row, 1);
        if (category != "shirt" && category != "head")
            continue;

        side = tablelookupbyrow(table, row, 11);
        team = "axis";
        if (side == "ally")
            team = "allies";
        else if (side != "!ally")
            continue;

        if (tablelookupbyrow(table, row, 10) != wanted[team])
            continue;

        if (tablelookupbyrow(table, row, 13) == "female")
            continue;

        // the camo variants of H1's bodies are in no zone HMW ships (lane 2, Crash: every axis
        // desert shirt row is a _camo one, and every agent spawned with an invisible body because
        // setmodel was handed a model that is not loaded). Rank the rows instead of taking the first
        // one: the map's own body first, HMW's own (h2_) body second, a camo variant last.
        rank = 0;

        if (issubstr(model, "h2_") || issubstr(model, "h3_"))
            rank = 1;

        if (issubstr(model, "_camo"))
            rank = 2;

        klass = tablelookupbyrow(table, row, 12);
        if (klass == "")
            klass = "assault";

        key = category + "_" + klass;

        if (isdefined(level.mwx_surv_army[team][key]) && level.mwx_surv_army_score[team][key] <= rank)
            continue;

        level.mwx_surv_army[team][key] = model;
        level.mwx_surv_army_score[team][key] = rank;
        precachemodel(model);
    }

    foreach (team in ["allies", "axis"])
        print("[survival] army of " + team + " (" + wanted[team] + "): " + level.mwx_surv_army[team].size + " models");
}

// the costume table's class names for a weapon
mwx_surv_body_class(weapon)
{
    switch (weaponclass(weapon))
    {
        case "smg": return "smg";
        case "mg": return "lmg";
        case "spread": return "shotgun";
        case "sniper": return "sniper";
    }
    return "assault";
}

mwx_surv_agent_body(agent, weapon)
{
    army = level.mwx_surv_army[agent.team];

    if (!isdefined(weapon))
        weapon = agent getcurrentweapon();

    klass = mwx_surv_body_class(weapon);
    if (!isdefined(army["shirt_" + klass]))
        klass = "assault";

    if (!isdefined(army["shirt_" + klass]))
    {
        if (!isdefined(level.mwx_surv.bodylogged))
            print("[survival] agents: no army body for this map, team " + agent.team);
        level.mwx_surv.bodylogged = 1;
        return;
    }

    // a re-used slot keeps its old attachments
    agent detachall();
    agent setmodel(army["shirt_" + klass]);

    head = army["head_" + klass];
    if (!isdefined(head))
        head = army["head_assault"];

    if (isdefined(head))
    {
        agent attach(head, "", 1);
        agent.headmodel = head;
    }

    if (!isdefined(level.mwx_surv.bodylogged))
    {
        level.mwx_surv.bodylogged = 1;
        print("[survival] agents: body " + army["shirt_" + klass]);
    }
}

// our on_killed: money to the killer, one count, no respawn (the stock player type respawns when
// respawn_on_death is set; this type never sets it)
mwx_surv_agent_killed(einflictor, attacker, idamage, smeansofdeath, sweapon, vdir, shitloc, offsettime, deathanimduration)
{
    // self = the agent
    maps\mp\agents\_agents::on_humanoid_agent_killed_common(einflictor, attacker, idamage, smeansofdeath,
        sweapon, vdir, shitloc, offsettime, deathanimduration, 0);

    if (isdefined(level.mwx_surv_on_agent_killed))
        [[level.mwx_surv_on_agent_killed]](self, attacker);

    maps\mp\agents\_agent_utility::deactivateagent();
}

// a spawn that leaves no body within 5 s means the agent path is dead for this match
mwx_surv_agent_body_check(agent)
{
    if (!isdefined(agent))
        return 0;

    for (waited = 0; waited < 50; waited++)
    {
        if (isdefined(agent.model) && isalive(agent) && isdefined(agent.origin))
            return 1;

        wait 0.1;
    }

    if (!isdefined(level.mwx_surv.agents_failed))
    {
        level.mwx_surv.agents_failed = 1;
        level.mwx_surv.agents_ok = 0;
        print("[survival] agents: the first agent has no body after 5 s, bots take over");
    }

    return 0;
}
