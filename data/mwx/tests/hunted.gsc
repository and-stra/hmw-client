// MWX test: Hunted. Every player starts with the pistol and no reserve ammo, a crate gives a weapon
// with one magazine, and a kill scores for the killer's team.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 150);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    test_hold_bots();

    test_step("the start pistol");
    alive = undefined;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        alive = player;
        break;
    }
    test_assert(isdefined(alive), "an alive player", "player", "none");

    pistol = 0;
    stock = -1;
    current = "none";
    if (isdefined(alive))
    {
        current = alive getcurrentweapon();
        // ERA-CONTRACT E5b: the start pistol is the era's role hunted_pistol (era hmw = h2_m9)
        if (issubstr(current, test_role("hunted_pistol")))
            pistol = 1;
        stock = alive getweaponammostock(current);
    }
    test_assert(pistol, "the player carries the start pistol (role hunted_pistol)", test_role("hunted_pistol"), current);
    test_assert(stock == 0, "the pistol has no reserve ammo", "0", stock);

    test_step("a crate gives a weapon with one magazine");
    maps\mp\gametypes\hunted::mwxhunteddrop();

    waited = 0;
    while (waited < 15 && (!isdefined(level.hu_crates) || level.hu_crates.size == 0))
    {
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(isdefined(level.hu_crates) && level.hu_crates.size > 0, "a crate dropped", "1",
        isdefined(level.hu_crates) ? level.hu_crates.size : 0);

    if (isdefined(level.hu_crates) && level.hu_crates.size > 0 && isdefined(alive))
    {
        crate = level.hu_crates[0];
        alive setorigin(crate.origin + (0, 0, 16));

        waited = 0;
        while (waited < 10 && (!isdefined(alive.hu_hasprimary) || !alive.hu_hasprimary))
        {
            wait 0.5;
            waited = waited + 0.5;
        }

        got = 0;
        if (isdefined(alive.hu_hasprimary) && alive.hu_hasprimary)
            got = 1;
        test_assert(got, "the crate gave a weapon", "1", got);

        weapon = "none";
        if (isdefined(alive.hu_primary))
            weapon = alive.hu_primary;
        test_log("crate weapon: " + weapon);
        test_assert(weapon != "none" && !issubstr(weapon, test_role("hunted_pistol")), "the crate weapon is not the pistol", "a crate weapon", weapon);

        stock = -1;
        if (weapon != "none")
            stock = alive getweaponammostock(weapon);
        test_assert(stock == 0, "the crate weapon has one magazine only", "0", stock);
    }

    test_step("a kill scores for the killer's team");
    killer = undefined;
    victim = undefined;
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;
        if (!isdefined(killer))
        {
            killer = player;
            continue;
        }
        if (player.team != killer.team)
            victim = player;
    }

    if (isdefined(killer) && isdefined(victim))
    {
        before = game["teamScores"][killer.team];
        test_kill(victim, killer, test_role("hunted_pistol"));
        wait 1.5;
        delta = game["teamScores"][killer.team] - before;
        test_assert(delta == 1, "the kill scored one for the killer's team", "1", delta);
    }
    else
        test_assert(0, "a killer and a victim", "2 players", "none");

    test_done(1);
}
