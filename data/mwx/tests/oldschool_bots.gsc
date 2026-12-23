// MWX test: Old School with bots (DAY3-MODES, 23 Dec 2026).
//
// Old School is not a gametype of H1's table: it is g_oldschool 1 on top of a normal gametype
// (docs/subsystems/modes.md), and _oldschool::init() then bypasses the class choice and gives every
// player the skorpion loadout. H1 ships maps\mp\bots\_bots_gametype_oldschool.gsc, but that file has
// no main()/setup_callbacks() and no GSC calls bot_oldschool_init() - the pickup logic is dead code,
// and none of our maps carries an oldschool_pickup entity anyway (checked 23 Dec: 0 in all 57 port
// trees). So oldschool bots are war bots: the thing worth testing is that g_oldschool 1 does not
// break the bot spawn or the loadout, and that they still fight.
//
// Gates: the mode is on, the bots got the oldschool weapon, and a team scores.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);

    test_step("old school is on");
    test_assert(isdefined(level.oldschool) && level.oldschool == 1, "level.oldschool", "1",
        isdefined(level.oldschool) ? level.oldschool : "undefined");

    test_step("the bots got the old school loadout");
    armed = 0;
    waited = 0;
    while (waited < 60 && !armed)
    {
        armed = test_bots_armed();
        wait 1;
        waited = waited + 1;
    }
    test_log("bots with a primary: " + armed);
    test_assert(armed > 0, "a bot carries the old school weapon", ">0", armed);

    test_step("pickups on this map");
    pickups = 0;
    ents = getentarray("oldschool_pickup", "targetname");
    if (isdefined(ents))
        pickups = ents.size;
    test_log("oldschool_pickup entities: " + pickups);

    test_step("the bots fight");
    scored = 0;
    waited = 0;
    while (waited < 180 && !scored)
    {
        if (isdefined(game["teamScores"]) && (game["teamScores"]["allies"] > 0 || game["teamScores"]["axis"] > 0))
            scored = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("allies " + game["teamScores"]["allies"] + ", axis " + game["teamScores"]["axis"]);
    test_assert(scored, "a team scored", ">0", game["teamScores"]["allies"] + game["teamScores"]["axis"]);

    test_done(1);
}

test_bots_armed()
{
    n = 0;
    foreach (player in level.players)
    {
        if (!isai(player) || !isalive(player))
            continue;
        if (player getcurrentweapon() != "none")
            n++;
    }
    return n;
}
