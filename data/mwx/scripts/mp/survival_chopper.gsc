// MWX survival: the enemy helicopter (24 Dec 2026, MODES). Wave 6 of the CSV is "chopper chopper",
// later waves add more. The stock model is used (vehicle_cobra_helicopter_fly, common_core_mp - the
// same model the MWR killstreak chopper flies), with its own health and a reward for shooting it down.
//
// It is not an agent (no actor), so it carries its own alive flag and damage box: a script_model has
// no health, and a trigger_damage linked to it turns the players' bullets into damage (the
// "_dynamic_world" pattern: waittill("damage", damage, attacker, ...)).

#include scripts\mp\survival_data;

// the nearest LIVING human player (local, so this file calls nothing outside itself)
mwx_surv_chopper_nearest_player(origin)
{
    best = undefined;
    best_distance = 999999;

    foreach (player in level.players)
    {
        if (!isdefined(player) || isbot(player) || !isalive(player))
            continue;

        d = distance(origin, player.origin);

        if (d < best_distance)
        {
            best_distance = d;
            best = player;
        }
    }

    return best;
}

mwx_surv_chopper_spawn(origin)
{
    state = level.mwx_surv;

    height = getdvarfloat("scr_survival_chopper_height", 420);
    if (height <= 0)
        height = 420;

    spawn_origin = origin + (0, 0, height);

    precachemodel("vehicle_cobra_helicopter_fly");

    heli = spawn("script_model", spawn_origin);
    heli setmodel("vehicle_cobra_helicopter_fly");
    heli.angles = (0, 0, 0);

    heli.health = 3000;
    heli.maxhealth = 3000;
    heli.mwx_surv_chopper = 1;
    heli.mwx_surv_up = 1;
    heli.mwx_surv_type = "chopper";
    heli.mwx_surv_spawn_as = "chopper";

    // the damage box follows the model
    trigger = spawn("trigger_damage", spawn_origin);
    trigger setmodel("tag_origin");
    trigger.angles = (0, 0, 0);
    trigger linkto(heli);
    heli.mwx_surv_trigger = trigger;

    state.enemies[state.enemies.size] = heli;

    heli thread mwx_surv_chopper_think(heli);
    trigger thread mwx_surv_chopper_damage(heli, trigger);

    print("[survival] chopper up at " + spawn_origin);
    return heli;
}

// orbit the map centre and strafe the nearest living player every few seconds
mwx_surv_chopper_think(heli)
{
    level endon("game_ended");
    heli endon("delete");

    centre = level.mwxmodes_mapcentre;
    radius = 900;
    angle = 0;
    cooldown = 3;

    while (heli.mwx_surv_up)
    {
        angle = angle + 4;

        if (angle > 360)
            angle = angle - 360;

        pos = centre + (radius * cos(angle), radius * sin(angle), 0);
        heli setorigin(pos + (0, 0, 420));
        heli.angles = (0, angle + 90, 0);

        cooldown--;

        if (cooldown <= 0)
        {
            cooldown = 3;
            target = mwx_surv_chopper_nearest_player(heli.origin);

            if (isdefined(target) && isalive(target))
            {
                // a gun run: the shots land around the player, not exactly on him
                shot = target.origin + (randomfloat(120) - 60, randomfloat(120) - 60, 0);
                radiusdamage(shot, 160, 60, 10, undefined, "MOD_EXPLOSIVE", "helicopter_mp");
                print("[survival] chopper strafe at " + shot);
            }
        }

        wait 0.25;
    }
}

mwx_surv_chopper_damage(heli, trigger)
{
    level endon("game_ended");

    for (;;)
    {
        trigger waittill("damage", damage, attacker, inflictor, dir, mod, weapon);

        if (!isdefined(heli) || !heli.mwx_surv_up)
            return;

        if (isdefined(attacker) && isplayer(attacker))
            heli.mwx_surv_last_attacker = attacker;

        if (!isdefined(damage) || damage <= 0)
            continue;

        heli.health = heli.health - damage;

        if (heli.health <= 0)
        {
            mwx_surv_chopper_down(heli);
            return;
        }
    }
}

mwx_surv_chopper_down(heli)
{
    heli.mwx_surv_up = 0;

    if (isdefined(heli.mwx_surv_trigger))
        heli.mwx_surv_trigger delete();

    origin = heli.origin;
    heli delete();

    radiusdamage(origin, 300, 120, 30, undefined, "MOD_EXPLOSIVE", "helicopter_mp");

    state = level.mwx_surv;
    state.kills++;

    attacker = heli.mwx_surv_last_attacker;

    if (isdefined(attacker) && isplayer(attacker) && !isbot(attacker))
    {
        id = attacker getentitynumber();
        if (!isdefined(level.mwx_surv.money[id]))
            level.mwx_surv.money[id] = 500;
        level.mwx_surv.money[id] = level.mwx_surv.money[id] + 250;
        attacker maps\mp\gametypes\_hud_message::hintmessage(&"MWX_SURV_CHOPPER_DOWN");
    }

    print("[survival] chopper destroyed");
}
