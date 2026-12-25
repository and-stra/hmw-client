// MWX test: survival - the tables, the enemy types, the money and the three November faults.
// Runs on mp_crash with mwx_survival 1 (tests.json). It does not play 15 waves: it checks the
// building blocks and drives the wave 1 -> 2 transition itself.

#include mwx\tests\_test;
#include maps\mp\gametypes\_mwx_modes;
#include scripts\mp\survival_data;
#include scripts\mp\survival_enemy;

mwx_surv_test_humans()
{
    humans = [];

    foreach (player in level.players)
    {
        if (isdefined(player) && !isbot(player))
            humans[humans.size] = player;
    }

    return humans;
}

main()
{
    test_step("the tables");

    waves = mwx_surv_waves();
    test_assert(waves.size == 15, "waves 1-15 of the CSV", "15", waves.size);

    // the CSV's wave 1 (easy 7), wave 5 (regular 12), wave 15 (hardened 9 + chemical 3 + chopper 2)
    test_assert(waves[0][0][0][0] == "easy" && waves[0][0][0][1] == 7, "wave 1 = easy 7",
        "easy 7", waves[0][0][0][0] + " " + waves[0][0][0][1]);
    test_assert(waves[4][0][0][0] == "regular" && waves[4][0][0][1] == 12, "wave 5 = regular 12",
        "regular 12", waves[4][0][0][0] + " " + waves[4][0][0][1]);
    test_assert(waves[14][0].size == 3, "wave 15 has three groups", "3", waves[14][0].size);

    // the station unlocks: wave 1 weapons, 2 equipment, 3 support
    test_assert(waves[0][1] == 1 && waves[1][1] == 2 && waves[2][1] == 3, "station unlocks at 1/2/3",
        "1 2 3", waves[0][1] + " " + waves[1][1] + " " + waves[2][1]);

    types = mwx_surv_types();
    test_assert(isdefined(types["easy"]) && isdefined(types["hardened"]), "enemy types", "easy+hardened",
        isdefined(types["easy"]));
    test_assert(types["easy"][1] == 50 && types["hardened"][1] == 158, "health from the CSV", "50/158",
        types["easy"][1] + "/" + types["hardened"][1]);

    // placeholders resolve to a type that works and say so
    resolved = mwx_surv_spawn_type("dog_reg");
    test_assert(resolved[0] == "easy" && resolved[1] == 1, "a dog is a named placeholder",
        "easy+placeholder", resolved[0] + "+" + resolved[1]);

    // the juggernaut is a real type: an LMG, 1200 health, 0.6 speed, the era's own gun
    jug = types["jug_regular"];
    test_assert(isdefined(jug) && jug[1] == 1200 && jug[2] == 0.6, "the juggernaut: 1200 health, 0.6 speed",
        "1200/0.6", jug[1] + "/" + jug[2]);
    test_assert(jug[0] == "survival_weapon_juggernaut", "the juggernaut carries the era's LMG role",
        "survival_weapon_juggernaut", jug[0]);
    jug_weapon = scripts\mp\mwx_era::role("survival_weapon_juggernaut");
    test_assert(isdefined(jug_weapon) && jug_weapon != "none", "the era answers the juggernaut role",
        "a weapon ref", jug_weapon);
    shield = mwx_surv_spawn_type("jug_riotshield");
    test_assert(shield[0] == "jug_regular" && shield[1] == 1, "the riot-shield juggernaut is the same soldier",
        "jug_regular+placeholder", shield[0] + "+" + shield[1]);

    // ---- November fault 1: the agent slots ------------------------------------------------
    test_step("November fault 1: agent slots");

    maxagents = getdvar("scr_survival_maxagents");
    test_assert(maxagents == "24", "scr_survival_maxagents is set before the map load", "24", maxagents);

    // ---- November fault 3: a spawn never hands back the human -------------------------------
    test_step("November fault 3: the human is not an enemy");

    humans = mwx_surv_test_humans();
    test_assert(humans.size > 0, "a human player", ">0", humans.size);

    enemy = mwx_surv_spawn("easy", maps\mp\gametypes\survival::mwx_surv_spawn_origin(), (0, 0, 0), maps\mp\gametypes\survival::mwx_surv_enemy_team());
    test_assert(isdefined(enemy), "an enemy spawned", "entity", isdefined(enemy) ? "ok" : "none");

    if (isdefined(enemy))
    {
        test_assert(enemy != humans[0], "the spawned enemy is not the human", "bot/agent", enemy.name);
        test_assert(!isdefined(enemy.mwx_surv_seen), "no player was tagged as seen", "0",
            isdefined(enemy.mwx_surv_seen));

        // the type's own weapon and health (survival_data.gsc)
        weapon = scripts\mp\mwx_era::role("survival_weapon_easy");
        test_assert(!isdefined(weapon) || weapon == "none" || enemy hasweapon(scripts\mp\mwx_era_gunsets::mwx_era_weaponname(weapon)),
            "the enemy carries the era weapon", weapon, enemy getcurrentweapon());
    }

    // ---- November fault 2: the wave 1 -> 2 transition -------------------------------------
    test_step("November fault 2: wave 1 -> 2");

    // two waves of one enemy each, driven the way the mode does it
    reached = 0;

    for (i = 0; i < 2; i++)
    {
        e = mwx_surv_spawn("easy", maps\mp\gametypes\survival::mwx_surv_spawn_origin(), (0, 0, 0), maps\mp\gametypes\survival::mwx_surv_enemy_team());

        if (!isdefined(e))
            break;

        wait 0.5;
        e dodamage(1000, e.origin, humans[0], humans[0], "MOD_RIFLE_BULLET");

        waited = 0;
        while (mwx_surv_count_alive() > 0 && waited < 10)
        {
            wait 0.25;
            waited = waited + 0.25;
        }

        if (mwx_surv_count_alive() == 0)
            reached++;
    }

    test_assert(reached == 2, "the wave clear is seen twice (the November stall)", "2", reached);

    // ---- money ------------------------------------------------------------------------------
    test_step("money");

    player = humans[0];
    start = maps\mp\gametypes\survival::mwx_surv_money(player);
    maps\mp\gametypes\survival::mwx_surv_addmoney(player, 500);
    test_assert(maps\mp\gametypes\survival::mwx_surv_money(player) == start + 500, "money goes up", start + 500, maps\mp\gametypes\survival::mwx_surv_money(player));
    test_assert(maps\mp\gametypes\survival::mwx_surv_spend(player, 250), "money can be spent", "1", "1");
    test_assert(maps\mp\gametypes\survival::mwx_surv_money(player) == start + 250, "the price is taken", start + 250, maps\mp\gametypes\survival::mwx_surv_money(player));
    test_assert(!maps\mp\gametypes\survival::mwx_surv_spend(player, 999999), "cannot overspend", "0", "0");

    // ---- the HUD dvar -----------------------------------------------------------------------
    maps\mp\gametypes\survival::mwx_surv_hud();
    hud = getdvar("mwx_surv_hud");
    test_assert(isdefined(hud) && hud != "", "the HUD dvar is written", "text", hud);

    test_done(1);
}
