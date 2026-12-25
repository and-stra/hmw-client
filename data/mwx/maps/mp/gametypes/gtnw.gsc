/********************************
 * MWX: Global Thermonuclear War (g_gametype gtnw).
 *
 * HMW's gametype table lists gtnw (MPUI_GTNW = "Global Thermal Nuclear War") but ships no
 * maps/mp/gametypes/gtnw script in any zone, so selecting it dropped the server with
 * "Could not find label in script 'maps/mp/gametypes/gtnw'" (docs/history/hmw-diff.md).
 * This is the MW2 gametype (COD-GSC-Source/IW4-GSC/maps/mp/gametypes/gtnw.gsc) ported to H1:
 * team deathmatch scoring plus a central nuke site. A team that holds the site alone fills its
 * nuke charge (scr_gtnw_charge, default 100 points at scr_gtnw_rate per second); at 100 the
 * tactical nuke of that team's holder goes off and ends the match (HMW's _nuke handles
 * level.gtnw, see maps/mp/h2_killstreaks/_nuke.gsc tryUseNuke).
 *
 * MW2's version needs a `gtnw_zone` prefab that MWR maps do not have: the site is placed at
 * level.mapcenter instead, or on a `gtnw_zone` targetname when a map ships one.
 ********************************/

#include common_scripts\utility;
#include maps\mp\_utility;

main() {
  if (getdvar("mapname") == "mp_background") {
    return;
  }

  maps\mp\gametypes\_globallogic::init();
  maps\mp\gametypes\_callbacksetup::setupcallbacks();
  maps\mp\gametypes\_globallogic::setupcallbacks();

  if (isusingmatchrulesdata()) {
    level.initializematchrules = ::initializematchrules;
    [[level.initializematchrules]]();
    level thread maps\mp\_utility::reinitializematchrulesonmigration();
  } else {
    maps\mp\_utility::registerroundswitchdvar(level.gametype, 0, 0, 9);
    maps\mp\_utility::registertimelimitdvar(level.gametype, 10);
    maps\mp\_utility::registerscorelimitdvar(level.gametype, 75);
    maps\mp\_utility::registerroundlimitdvar(level.gametype, 1);
    maps\mp\_utility::registerwinlimitdvar(level.gametype, 1);
    maps\mp\_utility::registernumlivesdvar(level.gametype, 0);
    maps\mp\_utility::registerhalftimedvar(level.gametype, 0);
    level.matchrules_damagemultiplier = 0;
    level.matchrules_vampirism = 0;
  }

  level.teambased = 1;
  level.classicgamemode = 1;
  level.objectivebased = 1;
  level.gtnw = 1;
  level.onstartgametype = ::onstartgametype;
  level.getspawnpoint = ::getspawnpoint;
  level.onnormaldeath = ::onnormaldeath;

  if (level.matchrules_damagemultiplier || level.matchrules_vampirism) {
    level.modifyplayerdamage = maps\mp\gametypes\_damage::gamemodemodifyplayerdamage;
  }

  game["dialog"]["gametype"] = "team_deathmtch";
  game["dialog"]["offense_obj"] = "capture_objs";
  game["dialog"]["defense_obj"] = "defend_objs";
  game["strings"]["overtime_hint"] = &"MP_TACTICAL_NUKE";
}

initializematchrules() {
  maps\mp\_utility::setcommonrulesfrommatchrulesdata();
  setdynamicdvar("scr_gtnw_roundswitch", 0);
  maps\mp\_utility::registerroundswitchdvar("gtnw", 0, 0, 9);
  setdynamicdvar("scr_gtnw_roundlimit", 1);
  maps\mp\_utility::registerroundlimitdvar("gtnw", 1);
  setdynamicdvar("scr_gtnw_winlimit", 1);
  maps\mp\_utility::registerwinlimitdvar("gtnw", 1);
  setdynamicdvar("scr_gtnw_halftime", 0);
  maps\mp\_utility::registerhalftimedvar("gtnw", 0);
}

onstartgametype() {
  setclientnamemode("auto_change");

  if (!isDefined(game["switchedsides"])) {
    game["switchedsides"] = 0;
  }

  if (game["switchedsides"]) {
    oldAttackers = game["attackers"];
    game["attackers"] = game["defenders"];
    game["defenders"] = oldAttackers;
  }

  maps\mp\_utility::setobjectivetext("allies", &"MP_TACTICAL_NUKE");
  maps\mp\_utility::setobjectivetext("axis", &"MP_TACTICAL_NUKE");
  maps\mp\_utility::setobjectivescoretext("allies", &"MP_TACTICAL_NUKE");
  maps\mp\_utility::setobjectivescoretext("axis", &"MP_TACTICAL_NUKE");

  level.gtnwChargeLimit = maps\mp\_utility::getintproperty("scr_gtnw_charge", 100);
  level.gtnwRate = maps\mp\_utility::getfloatproperty("scr_gtnw_rate", 1);
  level.gtnwRadius = maps\mp\_utility::getfloatproperty("scr_gtnw_radius", 300);
  level.gtnwCharge = [];
  level.gtnwCharge["allies"] = 0;
  level.gtnwCharge["axis"] = 0;

  thread setupnukesite();
}

setupnukesite() {
  site = getent("gtnw_zone", "targetname");

  if (!isDefined(site)) {
    // MW2 places the site on a gtnw_zone prefab MWR maps do not have. The middle domination
    // flag is the map centre on every stock map; a map without flags uses the first spawn.
    flags = getentarray("flag_primary", "targetname");

    if (isDefined(flags) && flags.size > 0) {
      site = flags[int(flags.size / 2)];
    }
  }

  if (!isDefined(site)) {
    for (i = 0; i < 600; i++) {
      foreach (player in level.players) {
        if (isDefined(player) && isalive(player)) {
          site = player;
          break;
        }
      }

      if (isDefined(site)) {
        break;
      }

      wait 0.1;
    }
  }

  if (!isDefined(site)) {
    // no centre to use: the mode stays team deathmatch, no site to hold
    level.gtnwsite = undefined;
    return;
  }

  level.gtnwsite = site;
  level thread monitorsite();
}

monitorsite() {
  level endon("game_ended");

  for (;;) {
    if (isDefined(level.nukeincoming) && level.nukeincoming) {
      wait(1);
      continue;
    }

    allies = 0;
    axis = 0;

    foreach (player in level.players) {
      if (!isDefined(player) || !isalive(player)) {
        continue;
      }

      if (distance(player.origin, level.gtnwsite.origin) > level.gtnwRadius) {
        continue;
      }

      if (player.pers["team"] == "allies") {
        allies++;
      } else if (player.pers["team"] == "axis") {
        axis++;
      }
    }

    if (allies > 0 && axis == 0) {
      charge("allies", level.gtnwRate);
    } else if (axis > 0 && allies == 0) {
      charge("axis", level.gtnwRate);
    }

    wait(1);
  }
}

charge(team, amount) {
  level.gtnwCharge[team] = level.gtnwCharge[team] + amount;

  if (level.gtnwCharge[team] >= level.gtnwChargeLimit) {
    level.gtnwCharge[team] = level.gtnwChargeLimit;
    thread nuke(team);
    return;
  }

  // a splash at every quarter, so a team sees the charge without a custom HUD
  quarter = level.gtnwChargeLimit / 4;
  if (quarter > 0 && (level.gtnwCharge[team] % quarter) < amount) {
    foreach (player in level.players) {
      if (isDefined(player) && player.pers["team"] == team) {
        player maps\mp\gametypes\_hud_message::splashnotify(&"MP_TACTICAL_NUKE");
      }
    }
  }
}

nuke(team) {
  if (isDefined(level.nukeincoming) && level.nukeincoming) {
    return;
  }

  level.nukeincoming = 1;
  level.gtnwwinner = team;

  holder = undefined;
  foreach (player in level.players) {
    if (!isDefined(player) || !isalive(player)) {
      continue;
    }
    if (player.pers["team"] != team) {
      continue;
    }
    if (distance(player.origin, level.gtnwsite.origin) > level.gtnwRadius) {
      continue;
    }
    holder = player;
    break;
  }

  if (!isDefined(holder)) {
    foreach (player in level.players) {
      if (isDefined(player) && isalive(player) && player.pers["team"] == team) {
        holder = player;
        break;
      }
    }
  }

  if (!isDefined(holder)) {
    thread maps\mp\gametypes\_gamelogic::endgame(team, &"MP_TACTICAL_NUKE");
    return;
  }

  // The nuke sequence is HMW's _nuke script (role nuke_script: the eras that load it). An era
  // without it (era mwr: MWR has three fixed streaks and no nuke) ends the match for the team that
  // holds the site instead - the stock H1 way, one code path for every era (no era name here).
  if (scripts\mp\mwx_era::role("nuke_script") != "1") {
    thread maps\mp\gametypes\_gamelogic::endgame(team, &"MP_TACTICAL_NUKE");
    return;
  }

  holder maps\mp\h2_killstreaks\_nuke::tryUseNuke(1, 0);
}

onnormaldeath(victim, attacker, lifeId) {
  if (!isDefined(attacker) || !isDefined(attacker.pers["team"])) {
    return;
  }

  level maps\mp\gametypes\_gamescore::giveteamscoreforobjective(attacker.pers["team"], 1);

  if (game["state"] == "postgame" && game["teamScores"][attacker.pers["team"]] > game["teamScores"][level.otherteam[attacker.pers["team"]]]) {
    attacker.finalkill = 1;
  }
}

getspawnpoint() {
  team = self.pers["team"];

  if (game["switchedsides"]) {
    team = maps\mp\_utility::getotherteam(team);
  }

  if (level.usestartspawns && level.ingraceperiod) {
    spawnPoint = maps\mp\gametypes\_spawnlogic::getbeststartspawn("mp_tdm_spawn_" + team + "_start");
  } else {
    spawnPoints = maps\mp\gametypes\_spawnlogic::getteamspawnpoints(team);
    spawnPoint = maps\mp\gametypes\_spawnscoring::getspawnpoint_awayfromenemies(spawnPoints, team);
  }

  maps\mp\gametypes\_spawnlogic::recon_set_spawnpoint(spawnPoint);
  return spawnPoint;
}
