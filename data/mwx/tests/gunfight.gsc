// MWX test: Gunfight. One shared loadout on every player, one life per round (a dead player does not
// come back), and the overtime flag spawns where the mode placed it.
//
// The round *end* (elimination / capture / health tiebreak) restarts the map, which would kill this
// test's thread, so the test checks the rules that end it instead; the live gate is gridiron-style:
// a bot run that ends rounds (reports\NIGHT-MODES-gunfight-hunted-review.md).

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 150);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("one shared loadout");
    loadout = "none";
    if (isdefined(game["gf_loadout"]) && isdefined(game["gf_loadout"]["primary"]))
        loadout = game["gf_loadout"]["primary"];
    test_assert(loadout != "none", "a loadout was picked", "a weapon", loadout);

    // ERA-CONTRACT E5b: an era with its own gun list builds the pool from that era's guns
    era_primaries = scripts\mp\mwx_era::list("gunfight_primary");
    if (isdefined(era_primaries) && era_primaries.size > 0)
    {
        inlist = 0;
        foreach (ref in era_primaries)
        {
            if (issubstr(loadout, ref))
                inlist = 1;
        }
        test_assert(inlist, "the loadout is one of the era guns (list gunfight_primary)", "era ref", loadout);
    }

    // the weapon is streamed in after the spawn (loadweapons), so give it a moment
    wait 5;
    shared = 1;
    held = 0;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        held++;
        if (!player hasweapon(loadout))
            shared = 0;
    }
    test_assert(held >= 4, "players in the round", ">=4", held);
    test_assert(shared, "every player has the shared primary", "1", shared);

    test_step("one life per round");
    alive = undefined;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        alive = player;
        break;
    }
    test_assert(isdefined(alive), "an alive player", "player", "none");

    lives = -1;
    if (isdefined(alive) && isdefined(alive.pers["lives"]))
        lives = alive.pers["lives"];
    test_assert(lives == 0, "the spawn used the one life", "0", lives);

    // a dead player of the other team stays dead (the team keeps one more player, so the round goes on)
    victim = undefined;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player) || !isdefined(alive))
            continue;
        if (player.team != alive.team)
        {
            victim = player;
            break;
        }
    }

    if (isdefined(victim))
    {
        test_kill(victim, alive, loadout);
        wait 1;
        test_assert(!isalive(victim), "the killed player is down", "0", isalive(victim));

        waited = 0;
        while (waited < 6)
        {
            wait 0.5;
            waited = waited + 0.5;
        }
        test_assert(!isalive(victim), "no respawn in the round", "0", isalive(victim));
    }
    else
        test_assert(0, "an enemy to kill", "player", "none");

    test_step("the overtime flag");
    maps\mp\gametypes\gunfight::mwxgunfightovertime();

    waited = 0;
    while (waited < 10 && !isdefined(level.gf_flag))
    {
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(isdefined(level.gf_flag), "the overtime flag spawned", "1", isdefined(level.gf_flag));

    atspot = 0;
    if (isdefined(level.gf_flag) && isdefined(level.gf_flagorigin) && distance(level.gf_flag.origin, level.gf_flagorigin) < 48)
        atspot = 1;
    test_assert(atspot, "the flag sits on its spot", "1", atspot);

    test_done(1);
}
