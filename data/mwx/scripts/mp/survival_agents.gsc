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

// our spawn: the stock player spawn does the engine work. The spawn POINT is H1's (MAIN's probe: an
// origin passed as (0,0,0) dropped the agent out of the map), so the agent spawns where H1 wants and
// is moved to the mode's point afterwards. The arguments are add_humanoid_agent's var_5..var_8: the
// difficulty is the last one (spawn_agent_player's agent_override_difficulty).
mwx_surv_agent_spawn(origin, angles, team_entity, randomized, respawn, difficulty)
{
    // self = the agent
    target = undefined;

    if (isdefined(origin) && (abs(origin[0]) > 1 || abs(origin[1]) > 1))
        target = origin;

    maps\mp\agents\_agents::spawn_agent_player(undefined, undefined, undefined, randomized, respawn, difficulty);

    wait 0.1;

    if (isdefined(target))
    {
        self setorigin(target);
        if (isdefined(angles))
            self.angles = angles;
    }

    // MAIN's probe: model= is empty after giveandapplyloadout, so the body and the head are set here
    mwx_surv_agent_body(self);

    if (isdefined(level.mwx_surv_on_agent_spawned))
        [[level.mwx_surv_on_agent_spawned]](self);
}

// the enemy army of the MAP (DECISION-FACTIONS 24 Dec): 3-4 body variants so a wave does not look
// cloned; the head belongs to the body
mwx_surv_agent_body(agent)
{
    variants = [];

    foreach (suffix in ["", "_2", "_3", "_4"])
    {
        // DECISION-FACTIONS (24 Dec): factions belong to the MAP, never the era. The army layer
        // (MWR's map -> two armies table, ZONES' bodies) answers the map's hostile army through
        // these dvars; the era role is only the fallback until a map answers them.
        body = getdvar("mwx_army_enemy_body" + suffix);
        head = getdvar("mwx_army_enemy_head" + suffix);

        if (!isdefined(body) || body == "")
        {
            body = scripts\mp\mwx_era::role("survival_enemy_body" + suffix);
            head = scripts\mp\mwx_era::role("survival_enemy_head" + suffix);

            if (!isdefined(level.mwx_surv.armyfallbacklogged))
            {
                level.mwx_surv.armyfallbacklogged = 1;
                print("[survival] agents: the map has no army body (mwx_army_enemy_body*), using the era role");
            }
        }

        if (!isdefined(body) || body == "none")
            continue;

        entry = [];
        entry["body"] = body;
        entry["head"] = head;
        variants[variants.size] = entry;
    }

    if (variants.size == 0)
    {
        print("[survival] agents: no army body for this map or era, the body stays empty");
        return;
    }

    variant = variants[randomint(variants.size)];
    body = variant["body"];
    head = variant["head"];

    // a re-used slot keeps its old attachments
    agent detachall();
    agent setmodel(body);

    // a body the loaded zones do not have leaves model empty: fall back to a model that always is
    // (era mwr names OpFor bodies that only mwx_era_mwr ships, see reports\ERA\STATE-ZONES.md)
    if (!isdefined(agent.model) || agent.model == "")
    {
        fallback = scripts\mp\mwx_era::role("survival_enemy_body_fallback");
        if (!isdefined(fallback) || fallback == "none")
            fallback = "body_usmc_desert_assault_mp";

        agent setmodel(fallback);
        head = scripts\mp\mwx_era::role("survival_enemy_head_fallback");

        if (!isdefined(level.mwx_surv.bodyfallbacklogged))
        {
            level.mwx_surv.bodyfallbacklogged = 1;
            print("[survival] agents: body " + body + " is not in the loaded zones, using " + fallback);
        }
    }

    if (isdefined(head) && head != "none")
    {
        agent attach(head, "", 1);
        agent.headmodel = head;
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
