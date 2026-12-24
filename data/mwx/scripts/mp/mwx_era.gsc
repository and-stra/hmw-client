// STUB (branch era-mwr): the era lookup of tasks\ERA-CONTRACT.md.
//
// MAIN's tools\era\gen-era.py generates the real version from data\mwx\eras.json (same path) and
// replaces this file when the branches are merged. Until then the stub answers "hmw" - exactly
// today's behaviour - so every caller can already be written against the final names.
//
// Contract (tasks\ERA-CONTRACT.md):
//   name()          -> "hmw" | "mwr" | "mw2"
//   role(role)      -> the era's value for a role, or undefined (a mode with no answer is hidden)
//   list(what)      -> the era's list for a category ("guns_primary", "camos", ...)
//   mode_state(mode)-> "original" | "adapted" | "hidden"

name()
{
    era = getdvar("mwx_era");
    if (!isdefined(era) || era == "")
        return "hmw";
    return era;
}

role(role)
{
    return undefined;
}

list(what)
{
    return [];
}

mode_state(mode)
{
    return "original";
}
