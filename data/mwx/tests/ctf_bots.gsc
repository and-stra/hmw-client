// MWX test: CTF with bots (BOT-BLOCK, 23 Dec 2026).
//
// H1 ships no ctf bot script, so before mwx_bots_ctf.gsc every bot kept the war think: nobody
// touched a flag and the score stayed 0 unless a human captured. This test lets the mode do the
// work - a BOT has to take a flag and a team has to score - and never moves a player itself.

#include mwx\tests\_test;

main()
{
    test_step("wait for spawned players");
    spawned = test_wait_players(4, 120);
    test_assert(spawned >= 4, "players spawned", ">=4", spawned);
    // the bots keep their weapons: with fire off both flags end up stolen and nobody can score

    test_step("our ctf think is installed");
    installed = 0;
    waited = 0;
    while (waited < 30 && !installed)
    {
        if (isdefined(level.bot_funcs) && isdefined(level.bot_funcs["gametype_think"]))
            installed = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(installed, "gametype_think is installed", "1", installed);

    test_step("the gametype created the flags");
    flags = 0;
    waited = 0;
    while (waited < 60 && !flags)
    {
        if (isdefined(level.teamflags) && isdefined(level.teamflags["allies"]) && isdefined(level.teamflags["axis"]))
            flags = 1;
        wait 0.5;
        waited = waited + 0.5;
    }
    test_assert(flags, "both team flags exist", "1", flags);

    test_step("a bot takes a flag");
    taken = 0;
    waited = 0;
    while (waited < 150 && !taken)
    {
        if (test_flag_carried_by_bot("allies") || test_flag_carried_by_bot("axis"))
            taken = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("allies flag status " + test_flag_status("allies") + ", axis " + test_flag_status("axis"));
    test_assert(taken, "a bot carried a flag", "1", taken);

    test_step("the mode scores");
    scored = 0;
    waited = 0;
    while (waited < 180 && !scored)
    {
        if (game["teamScores"]["allies"] > 0 || game["teamScores"]["axis"] > 0)
            scored = 1;
        wait 1;
        waited = waited + 1;
    }
    test_log("allies " + game["teamScores"]["allies"] + ", axis " + game["teamScores"]["axis"]);
    test_assert(scored, "a team scored", ">0", game["teamScores"]["allies"] + game["teamScores"]["axis"]);

    test_done(1);
}

// 0 base, 1 dropped, 2 carried (H1 ctf.gsc: onpickupflaghudstatus / ondropflaghudstatus)
test_flag_status(team)
{
    if (team == "allies")
    {
        if (isdefined(level.alliesflagstatus))
            return level.alliesflagstatus;
        return 0;
    }
    if (isdefined(level.axisflagstatus))
        return level.axisflagstatus;
    return 0;
}

test_flag_carried_by_bot(team)
{
    if (test_flag_status(team) != 2)
        return 0;

    num = -1;
    if (team == "allies" && isdefined(level.alliesflagcarrierclientnum))
        num = level.alliesflagcarrierclientnum;
    if (team == "axis" && isdefined(level.axisflagcarrierclientnum))
        num = level.axisflagcarrierclientnum;
    if (num < 0)
        return 0;

    foreach (player in level.players)
    {
        if (player getentitynumber() != num)
            continue;
        if (isai(player) && isalive(player))
            return 1;
    }
    return 0;
}
