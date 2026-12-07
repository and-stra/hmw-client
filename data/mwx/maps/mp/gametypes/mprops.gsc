// MWX: Mad Props as a real gametype (g_gametype "mprops"). Until 7 Dec it was war.gsc loaded under
// the ref's name (gamemodes.cpp script_alias), which used war's match-rules setup: a private match
// gave it Team Deathmatch's rules (unlimited lives, 75 score) and fixed round values it never read.
// The game logic is still H1's: war.gsc's callbacks + _hodgepodge (scr_game_hodgepodgeMode 9).
// Private match: the options menu (ui_scripts/gamemodes) offers the time limit with this mode's
// defaults; everything that defines the mode stays fixed here.

main()
{
    if (getdvar("mapname") == "mp_background")
        return;

    // _hodgepodge::init reads these when the game starts (gamemodes.cpp also sets them before the
    // map load and resets them for every other gametype)
    setdvar("scr_game_hodgepodgeMode", 9);
    setdvar("scr_game_madprops", 1);

    maps\mp\gametypes\_globallogic::init();
    maps\mp\gametypes\_callbacksetup::setupcallbacks();
    maps\mp\gametypes\_globallogic::setupcallbacks();

    if (isusingmatchrulesdata())
    {
        level.initializematchrules = ::initializematchrules;
        [[level.initializematchrules]]();
        level thread maps\mp\_utility::reinitializematchrulesonmigration();
    }
    else
    {
        maps\mp\_utility::registerroundswitchdvar(level.gametype, 1, 0, 9);
        maps\mp\_utility::registertimelimitdvar(level.gametype, 4);
        maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
        maps\mp\_utility::registerroundlimitdvar(level.gametype, 4);
        maps\mp\_utility::registerwinlimitdvar(level.gametype, 3);
        maps\mp\_utility::registernumlivesdvar(level.gametype, 4);
        maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
        level.matchrules_damagemultiplier = 0;
        level.matchrules_vampirism = 0;
    }

    level.teambased = 1;
    level.classicgamemode = 1;
    level.onstartgametype = maps\mp\gametypes\war::onstartgametype;
    level.getspawnpoint = maps\mp\gametypes\war::getspawnpoint;
    level.onnormaldeath = maps\mp\gametypes\war::onnormaldeath;

    if (level.matchrules_damagemultiplier || level.matchrules_vampirism)
        level.modifyplayerdamage = maps\mp\gametypes\_damage::gamemodemodifyplayerdamage;

    game["dialog"]["gametype"] = "team_deathmtch";
    game["strings"]["overtime_hint"] = &"MP_FIRST_BLOOD";
}

initializematchrules()
{
    // time limit from the private match options
    maps\mp\_utility::setcommonrulesfrommatchrulesdata();
    // fixed for this mode: no score limit, 4 lives per round, no killstreaks
    setdynamicdvar("scr_" + level.gametype + "_scorelimit", 0);
    maps\mp\_utility::registerscorelimitdvar(level.gametype, 0);
    setdynamicdvar("scr_" + level.gametype + "_numlives", 4);
    maps\mp\_utility::registernumlivesdvar(level.gametype, 4);
    setdynamicdvar("scr_game_hardpoints", 0);
    setdynamicdvar("scr_" + level.gametype + "_roundswitch", 1);
    maps\mp\_utility::registerroundswitchdvar(level.gametype, 1, 0, 9);
    setdynamicdvar("scr_" + level.gametype + "_roundlimit", 4);
    maps\mp\_utility::registerroundlimitdvar(level.gametype, 4);
    setdynamicdvar("scr_" + level.gametype + "_winlimit", 3);
    maps\mp\_utility::registerwinlimitdvar(level.gametype, 3);
    setdynamicdvar("scr_" + level.gametype + "_halftime", 0);
    maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
}