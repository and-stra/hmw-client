// MWX survival: the attack dogs (25 Dec 2026, DOGS).
//
// MW3 survival sends dogs in waves 3, 8, 9 and later (survival_data.gsc: dog_reg / dog_splode). H1
// multiplayer ships no dog (no model, no xanim; the asset lists of every MP zone were searched) and
// the single-player dog is not in this install, so the body and the animations are a zone of ours:
// mwx_survival.ff, built from Ghosts' guard dog (iw6 -> h1, work\dogs\out in the DOGS task):
//   model   mp_fullbody_dog_a (5 lods, materials m/mtl_dog_a_*)
//   anims   62 xanims, iw6_dog_* (run, sprint, walk, fastwalk, attackidle, death_4/6, turn, traverse)
//   sounds  elm_dog .. elm_dog3 (bark)
// The zone also carries the animclass dog_animclass and the animtree dog_mp.atr, so an agent-based
// dog can be tried later (see the note at the end of this file).
//
// A dog is NOT an agent here: like the helicopter (survival_chopper.gsc) it is a script_model with
// setcandamage, its own health and its own alive flag, because H1's agent path needs a body from the
// character/costume system, and setmodel on an agent is unproven. Every engine call below is one H1
// MP itself uses: scriptmodelplayanim (maps\mp\gametypes\conf.gsc), getanimlength, getgroundposition,
// movetype/moveto, dodamage, playsoundatpos, waittill("damage").
//
// GATE: the dogs only spawn when the client has loaded mwx_survival.ff and set mwx_surv_dogs 1;
// without the zone the model would be a missing asset (a default), so the mode keeps its old
// placeholder for the dog waves (survival_data.gsc: mwx_surv_spawn_type).

#include scripts\mp\survival_data;

// --- numbers ------------------------------------------------------------------------------------
// MW3's dogs die to a few rounds (a regular soldier has 86 health in our table, a dog 100) and bite
// for a big share of a player's health: 40 a bite, one bite a second, 96 units reach
#define MWX_DOG_MODEL "mp_fullbody_dog_a"
#define MWX_DOG_BITE_RANGE 96
#define MWX_DOG_BITE_DAMAGE 40
#define MWX_DOG_BITE_WEAPON "h1_meleeblade_mp"
#define MWX_DOG_RUN_ANIM "iw6_dog_run"
#define MWX_DOG_IDLE_ANIM "iw6_dog_casualidle"
#define MWX_DOG_BITE_ANIM "iw6_dog_kill_front_quick_1"
#define MWX_DOG_DEATH_ANIM "iw6_dog_death_4"
#define MWX_DOG_BARK_SOUND "elm_dog"
#define MWX_DOG_DEATH_SOUND "elm_dog2"
#define MWX_DOG_KILL_MONEY 100

// called from the gametype's main(), like the chopper's precache: models and sounds are precached
// before the match, never while it runs. Only when the dog zone is there.
mwx_surv_dogs_precache()
{
    if (!mwx_surv_dogs_ready())
        return;

    precachemodel(MWX_DOG_MODEL);
    precachesound(MWX_DOG_BARK_SOUND);
    precachesound(MWX_DOG_DEATH_SOUND);
}

// the nearest LIVING human player (local, so this file calls nothing outside itself)
mwx_surv_dog_nearest_player(origin)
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

// spawn one dog; returns the entity (undefined when the dog zone is not loaded). `scale` is the
// endless-wave boost (survival_data.gsc mwx_surv_scale)
mwx_surv_dog_spawn(origin, type, scale)
{
    state = level.mwx_surv;

    if (!mwx_surv_dogs_ready())
        return undefined;

    types = mwx_surv_types();
    data = types[type];
    health = 100;

    // the dog's own chase speed: the CSV's speed column is the actor's move scale, not ours (our dog is
    // a script model that moves 160 units/s per 1.0), so the scripted dog keeps the 1.4 it was tuned at
    speed = 1.4;

    if (isdefined(data))
        health = data[1];

    // past wave 21 the same endless scaling the soldiers get
    if (isdefined(scale) && scale.size >= 1)
        health = int(health * scale[0]);

    dog = spawn("script_model", origin);
    dog setmodel(MWX_DOG_MODEL);
    dog.angles = (0, randomint(360), 0);
    dog setcandamage(1);

    // the entity's own health stays high: the damage thread counts the real one (the chopper's
    // pattern - a script_model's health is reset by the engine on every hit)
    dog.health = 100000;
    dog.maxhealth = 100000;
    dog.mwx_surv_health = health;
    dog.mwx_surv_dog = 1;
    dog.mwx_surv_up = 1;
    dog.mwx_surv_type = type;
    dog.mwx_surv_spawn_as = type;
    dog.mwx_surv_placeholder = 0;
    dog.mwx_surv_movespeed = speed;
    dog.mwx_surv_anim = MWX_DOG_RUN_ANIM;

    if (!isdefined(state.dogs))
        state.dogs = 0;
    state.dogs++;

    dog thread mwx_surv_dog_animate(dog);
    dog thread mwx_surv_dog_think(dog);
    dog thread mwx_surv_dog_damage(dog);

    playsoundatpos(origin, MWX_DOG_BARK_SOUND);
    print("[survival] dog up at " + origin + " (" + type + ", " + health + " health)");
    return dog;
}

// the animation loop: script models play one animation and stop, so the current one is repeated for
// as long as its own length (getanimlength, seconds)
mwx_surv_dog_animate(dog)
{
    level endon("game_ended");
    dog endon("mwx_surv_dog_down");

    for (;;)
    {
        clip = dog.mwx_surv_anim;

        if (!isdefined(clip))
        {
            wait 0.2;
            continue;
        }

        dog scriptmodelplayanim(clip);
        length = getanimlength(clip);

        // a missing animation answers 0: do not spin on it
        if (!isdefined(length) || length <= 0)
            length = 1.0;

        wait length;
    }
}

// chase the nearest player and bite: the dog runs at the player's ground position and, inside the
// bite reach, plays its kill animation and takes a bite
mwx_surv_dog_think(dog)
{
    level endon("game_ended");
    dog endon("mwx_surv_dog_down");

    for (;;)
    {
        if (!isdefined(dog.mwx_surv_up) || !dog.mwx_surv_up)
            return;

        target = mwx_surv_dog_nearest_player(dog.origin);

        if (!isdefined(target))
        {
            dog.mwx_surv_anim = MWX_DOG_IDLE_ANIM;
            wait 0.5;
            continue;
        }

        d = distance(dog.origin, target.origin);

        if (d <= MWX_DOG_BITE_RANGE)
        {
            mwx_surv_dog_bite(dog, target);
            continue;
        }

        // run: a step of the dog's speed toward the player, kept on the ground. moveto is what H1
        // uses for script models; a step every 0.2 s keeps the dog on the player as he moves.
        dog.mwx_surv_anim = MWX_DOG_RUN_ANIM;
        step = dog.origin + vectornormalize(target.origin - dog.origin) * (dog.mwx_surv_movespeed * 160 * 0.2);
        ground = getgroundposition(step, 32);

        if (isdefined(ground))
            step = ground;

        dog.angles = (0, vectortoangles(target.origin - dog.origin)[1], 0);
        dog moveto(step, 0.2);
        wait 0.2;
    }
}

mwx_surv_dog_bite(dog, target)
{
    if (!isdefined(target) || !isalive(target))
        return;

    if (distance(dog.origin, target.origin) > MWX_DOG_BITE_RANGE + 48)
        return;

    dog.mwx_surv_anim = MWX_DOG_BITE_ANIM;
    dog.angles = (0, vectortoangles(target.origin - dog.origin)[1], 0);
    dog scriptmodelplayanim(MWX_DOG_BITE_ANIM);

    // the leap lands at the target: the bite is a melee hit with a stock MP melee weapon (H1 MP has
    // no dog_bite weapon asset - the single-player one is in no zone of this install)
    wait 0.15;
    target dodamage(MWX_DOG_BITE_DAMAGE, target.origin + (0, 0, 40), dog, dog, "MOD_MELEE",
        MWX_DOG_BITE_WEAPON);

    // the bite's own length, then the dog backs off a step so the player can shoot it
    length = getanimlength(MWX_DOG_BITE_ANIM);

    if (!isdefined(length) || length <= 0)
        length = 1.0;

    wait length;
    dog.mwx_surv_anim = MWX_DOG_RUN_ANIM;
}

// the damage watcher: one thread per dog, so a kill is counted exactly once (the chopper's pattern)
mwx_surv_dog_damage(dog)
{
    level endon("game_ended");
    dog endon("mwx_surv_dog_down");

    for (;;)
    {
        dog waittill("damage", damage, attacker);
        dog.health = 100000;

        if (!isdefined(attacker) || !isplayer(attacker) || !isdefined(damage) || damage <= 0)
            continue;

        attacker thread maps\mp\gametypes\_damagefeedback::updatedamagefeedback("standard");
        dog.mwx_surv_health = dog.mwx_surv_health - damage;

        if (dog.mwx_surv_health <= 0)
        {
            mwx_surv_dog_down(dog, attacker);
            return;
        }
    }
}

mwx_surv_dog_down(dog, attacker)
{
    dog.mwx_surv_up = 0;
    origin = dog.origin;
    type = dog.mwx_surv_type;
    dog notify("mwx_surv_dog_down");

    dog scriptmodelplayanim(MWX_DOG_DEATH_ANIM);
    playsoundatpos(origin, MWX_DOG_DEATH_SOUND);

    // the martyrdom dog takes the players around it with it (MW3's exploding dogs are this table's
    // dog_splode): the same scripted explosion the mode's martyrdom uses (survival_enemy.gsc;
    // proven 24 Dec - radiusdamage with a grenade weapon does hurt), 1 s after the death
    if (type == "dog_splode")
    {
        playsoundatpos(origin, "grenade_explode_default");
        level thread mwx_surv_dog_explode(origin);
    }

    if (isdefined(level.mwx_surv) && isdefined(level.mwx_surv.kills))
        level.mwx_surv.kills++;

    if (isdefined(attacker) && isplayer(attacker) && !isbot(attacker))
    {
        id = attacker getentitynumber();

        if (!isdefined(level.mwx_surv.money[id]))
            level.mwx_surv.money[id] = 0;

        level.mwx_surv.money[id] = level.mwx_surv.money[id] + MWX_DOG_KILL_MONEY;
    }

    // the body stays for the death animation, then it goes
    wait 2.0;
    dog delete();
    print("[survival] dog down (" + type + ")");
}

// the dog_splode explosion: one scripted blast at the spot (the mode's martyrdom numbers)
mwx_surv_dog_explode(origin)
{
    wait 1.0;
    radiusdamage(origin + (0, 0, 16), 200, 120, 20, undefined, "MOD_EXPLOSIVE", "h1_fraggrenade_mp");
}

// NOTE for the agent route (not used above): H1 MP can drive any animation set through an animclass -
// maps\mp\_vl_avatar.gsc spawns an agent with spawnagent(origin, angles), sets setanimclass
// ("vlobby_animclass") and plays setanimstate(<state>, <substate>). mwx_survival.ff ships the dog's
// own animclass (dog_animclass: state "dog_animstate", substates casual_idle, attack_idle, move_loop,
// move_start, move_stop, sharp_turn, wide_turn, walk, run, sprint, death, traverse_*), so the same
// calls would animate a dog agent. What is unproven offline: how an agent gets the dog's BODY (agents
// take their body from the character/costume system, and setmodel on an agent is untried) and whether
// H1's agent code accepts a state name of its own instead of the human ones ("idle", "move", "melee").
