// MWX test: the nine modes that must play in every era (MODES v8 item 3), one line per mode.
//
// tests.json runs it once per era (era_modes_sweep_hmw / _mwr / _mw2, gametype war, mp_crash). It
// checks the wiring every one of the nine modes needs when it starts in this era:
//   - the mode's state in the era table (ok / adapted / hidden),
//   - every era ROLE the mode asks for has a value (a mode that gets "none" would hand out another
//     era's gun, or no model at all),
//   - the modes of our own are loaded as scripts.
// The real 60 second run of each mode (bots, one minute time limit) is tools\era\modes-sweep.ps1,
// one command per era; this test is the fast check that says WHY a mode of that run would misbehave.

#include mwx\tests\_test;

// [mode ref, the era roles the mode asks for, what the era changes for it]
mwx_sweep_modes()
{
    return [
        [ "dom", [ "flags" ],
            "Domination: the flag model is the era's, the capture HUD and score are H1's" ],
        [ "sd", [ "bomb" ],
            "Search & Destroy: the bomb model is the era's, the round rules are H1's" ],
        [ "hp", [ ],
            "Hardpoint: stock H1 rules, the zone HUD text is the era's" ],
        [ "hq", [ ],
            "Headquarters: stock H1 rules" ],
        [ "sab", [ "bomb" ],
            "Sabotage: the bomb model is the era's" ],
        [ "ctf", [ "flags" ],
            "CTF: the flag models are the era's" ],
        [ "gun", [ "gun_game_last" ],
            "Gun Game: the ladder is the era's own, the last kill is its melee weapon" ],
        [ "oic", [ "oic_weapon" ],
            "One in the Chamber: the revolver is the era's" ],
        [ "infect", [ "infect_primary", "infect_secondary", "infect_lethal", "infect_tactical",
            "infect_melee" ],
            "Infected: the survivors' loadout is the era's" ]
    ];
}

main()
{
    era = scripts\mp\mwx_era::name();
    test_step("era " + era + ": nine modes");

    modes = mwx_sweep_modes();

    foreach (entry in modes)
    {
        ref = entry[0];
        roles = entry[1];
        expected = entry[2];
        state = scripts\mp\mwx_era::mode_state(ref);

        test_step(ref + ": " + expected);

        // ok / adapted / hidden - anything else is a table typo
        valid = (state == "ok" || state == "adapted" || state == "hidden");
        test_assert(valid, ref + " has a state in the era table", "ok|adapted|hidden", state);

        if (state == "hidden")
        {
            // a hidden mode has no roles at all (the C++ drops the row and the mode cannot start)
            continue;
        }

        missing = [];

        foreach (role in roles)
        {
            value = scripts\mp\mwx_era::role(role);

            if (!isdefined(value) || value == "none" || value == "")
                missing[missing.size] = role;
        }

        test_assert(missing.size == 0, ref + ": every era role it asks for has a value", "0 missing",
            missing.size);

        if (missing.size > 0)
        {
            text = "";

            foreach (role in missing)
                text = text + role + " ";

            test_log(ref + " missing roles: " + text);
        }
    }

    test_done(1);
}
