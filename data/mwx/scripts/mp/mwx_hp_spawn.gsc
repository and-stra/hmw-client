// Era-aware hardpoint spawn hook (tasks\ERA-CONTRACT.md, MWR v3 item 4).
//
// Our ported maps (AW, MW3, WaW) and the hp mode set `level.getspawnpoint` to HMW's MW2-style
// hardpoint spawn (maps\mp\gametypes\hp::getspawnpointiw4). That function is HMW's own: the stock
// H1 hp.gsc (cod-gsc-source\H1-GSC\maps\mp\gametypes\hp.gsc) has no such function - HMW added it
// for its ported maps (refs\dumps\hmw_files\maps\mp\gametypes\hp.gsc:41).
//
// In era mwr the HMW layer is not loaded, so the stock hp script keeps its own level.getspawnpoint;
// this helper then leaves it alone (the era answers role hp_hmw_layer "none"). One path for every
// era: one line per map script (`scripts\mp\mwx_hp_spawn::apply();`) instead of 86 copies.

apply()
{
    // role hp_hmw_layer: "1" when the era loads HMW's hp.gsc (its own getspawnpointiw4), "none" when
    // it loads the stock H1 one (era mwr) - one path for every era, the era's data decides.
    if ( scripts\mp\mwx_era::role( "hp_hmw_layer" ) == "1" )
        level.getspawnpoint = maps\mp\gametypes\hp::getspawnpointiw4;
}
