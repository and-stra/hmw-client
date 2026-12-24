// Era-aware hardpoint spawn hook (tasks\ERA-CONTRACT.md, MWR v3 item 4).
//
// Our ported maps (AW, MW3, WaW) and the hp mode set `level.getspawnpoint` to HMW's MW2-style
// hardpoint spawn (maps\mp\gametypes\hp::getspawnpointiw4). That function is HMW's own: the stock
// H1 hp.gsc (cod-gsc-source\H1-GSC\maps\mp\gametypes\hp.gsc) has no such function - HMW added it
// for its ported maps (refs\dumps\hmw_files\maps\mp\gametypes\hp.gsc:41).
//
// In era mwr the HMW layer is not loaded, so the stock hp script keeps its own level.getspawnpoint;
// this helper is a no-op there and assigns the HMW function everywhere else. One line per map
// script (`scripts\mp\mwx_hp_spawn::apply();`) instead of 86 copies of the assignment.

apply()
{
    if ( scripts\mp\mwx_era::name() == "mwr" )
        return;

    level.getspawnpoint = maps\mp\gametypes\hp::getspawnpointiw4;
}
