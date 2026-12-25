// MWX survival: the enemy helicopter. Wave 6 of the reference table is "chopper chopper", later waves
// add more. The stock killstreak model flies a circle over the map and fires bursts at the nearest
// living player it can see.
//
// It is not an agent (no actor): a script_model with setcandamage, its own health and its own alive
// flag (mwx_surv_up), which the enemy interface reads.

#include scripts\mp\survival_data;

// called from the gametype's main(): models are precached there, never in a running match
mwx_surv_chopper_precache()
{
    precachemodel("vehicle_cobra_helicopter_fly");
}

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

mwx_surv_chopper_spawn(origin, scale)
{
    state = level.mwx_surv;

    if (!isdefined(state.choppers))
        state.choppers = 0;
    state.choppers++;

    height = getdvarfloat("scr_survival_chopper_height", 900);
    if (height <= 0)
        height = 900;

    // two helicopters share the circle on opposite sides
    angle = 180 * state.choppers;
    centre = level.mwxmodes_mapcentre + (0, 0, height);
    spawn_origin = centre + (1200 * cos(angle), 1200 * sin(angle), 0);

    heli = spawn("script_model", spawn_origin);
    heli setmodel("vehicle_cobra_helicopter_fly");
    heli.angles = (0, angle + 90, 0);

    // the entity's own health stays high: the damage thread counts the real one
    heli setcandamage(1);
    heli.health = 100000;
    heli.maxhealth = 100000;

    // the type's own health (survival_data.gsc: the CSV's 1500) with the endless boost
    health = 1500;
    types = mwx_surv_types();

    if (isdefined(types["chopper"]))
        health = types["chopper"][1];

    if (isdefined(scale) && scale.size >= 1)
        health = int(health * scale[0]);

    heli.mwx_surv_health = health;
    heli.mwx_surv_chopper = 1;
    heli.mwx_surv_up = 1;
    heli.mwx_surv_type = "chopper";
    heli.mwx_surv_spawn_as = "chopper";

    state.enemies[state.enemies.size] = heli;

    heli thread mwx_surv_chopper_fly(heli, centre, angle);
    heli thread mwx_surv_chopper_guns(heli);
    heli thread mwx_surv_chopper_damage(heli);

    print("[survival] chopper up at " + spawn_origin);
    return heli;
}

mwx_surv_chopper_fly(heli, centre, angle)
{
    level endon("game_ended");
    heli endon("mwx_surv_down");

    for (;;)
    {
        // a strafing run (the reference's chopper attacks along the map's paths, not only hovering):
        // every third burst it drops over the nearest player and climbs back after it
        if (isdefined(heli.mwx_surv_run) && heli.mwx_surv_run)
        {
            target = mwx_surv_chopper_nearest_player(heli.origin);

            if (isdefined(target))
            {
                heli moveto(target.origin + (0, 0, 380), 0.6);
                heli rotateto((18, angle + 90, 0), 0.5);
            }

            wait 0.5;
            continue;
        }

        angle = angle + 6;

        if (angle >= 360)
            angle = angle - 360;

        heli moveto(centre + (1200 * cos(angle), 1200 * sin(angle), 0), 0.5);
        heli rotateto((10, angle + 90, 0), 0.5);
        wait 0.5;
    }
}

// a burst every few seconds at the nearest living player, only with a clear line to him
mwx_surv_chopper_guns(heli)
{
    level endon("game_ended");
    heli endon("mwx_surv_down");
    wait 3.0;

    bursts = 0;

    for (;;)
    {
        wait randomfloatrange(2.5, 4.0);

        // every third burst is a run at the player (see mwx_surv_chopper_fly)
        bursts++;
        heli.mwx_surv_run = 0;

        if (bursts % 3 == 0)
        {
            heli.mwx_surv_run = 1;
            wait 1.2;
        }

        fired = 0;

        for (i = 0; i < 12; i++)
        {
            target = mwx_surv_chopper_nearest_player(heli.origin);

            if (!isdefined(target))
                break;

            muzzle = heli.origin - (0, 0, 90);

            // the line is tested to the CHEST and the round goes to the chest: a ±45 spread at 2000
            // units missed every time (lane 2: 8 rounds a burst, the player's health never moved)
            chest = target.origin + (0, 0, 50);

            if (bullettracepassed(muzzle, chest, 0, heli))
            {
                magicbullet("cobra_20mm_mp", muzzle, chest + (randomfloat(24) - 12, randomfloat(24) - 12,
                    randomfloat(20) - 10));

                // radiusdamage does nothing for this weapon in H1 (measured 100 -> 100), so the
                // rounds that land hurt directly, one in three
                if (i % 3 == 0)
                    target dodamage(14, chest, heli, heli, "MOD_RIFLE_BULLET", "cobra_20mm_mp");

                fired++;
            }

            wait 0.1;
        }

        heli.mwx_surv_run = 0;

        if (fired > 0 && !isdefined(level.mwx_surv.chopperlogged))
        {
            level.mwx_surv.chopperlogged = 1;
            print("[survival] chopper: firing at the players (" + fired + " rounds this burst)");
        }
    }
}

mwx_surv_chopper_damage(heli)
{
    level endon("game_ended");

    for (;;)
    {
        heli waittill("damage", damage, attacker);
        heli.health = 100000;

        if (!isdefined(attacker) || !isplayer(attacker) || !isdefined(damage) || damage <= 0)
            continue;

        attacker thread maps\mp\gametypes\_damagefeedback::updatedamagefeedback("standard");
        heli.mwx_surv_health = heli.mwx_surv_health - damage;

        if (heli.mwx_surv_health <= 0)
        {
            mwx_surv_chopper_down(heli, attacker);
            return;
        }
    }
}

mwx_surv_chopper_down(heli, attacker)
{
    heli.mwx_surv_up = 0;
    heli notify("mwx_surv_down");
    origin = heli.origin;

    if (isdefined(level.chopper_fx) && isdefined(level.chopper_fx["explode"]) && isdefined(level.chopper_fx["explode"]["death"]))
        playfx(level.chopper_fx["explode"]["death"], origin);

    playsoundatpos(origin, "h1_ks_chopper_crash_mid");
    heli delete();
    level.mwx_surv.kills++;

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
