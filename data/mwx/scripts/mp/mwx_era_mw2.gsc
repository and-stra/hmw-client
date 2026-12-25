// MWX era mw2: the MW2 rules HMW does not carry itself (SIDE, era-mw2, 24 Dec 2026).
//
// What this file owns (SIDE.md item 2: "what HMW does differently from MW2 (kill counts, pro
// effects, death streak rules): scripts for era mw2 only"):
//   1. killstreak kill counts - MW2's numbers, set as the scr_killstreak_kills_* dvars that HMW's
//      _hardpoints::init reads (HMW-GSC/maps/mp/gametypes/_hardpoints.gsc:88-102), plus a rewrite of
//      level.hardpointitems when the table was already built. HMW's own defaults are the same 15
//      numbers (same file, same lines), so in a match this changes nothing today - it exists so the
//      era's numbers are the ones that win, and so an era with other numbers needs no code.
//   2. pro perks - MW2's pro effect belongs to the base perk (all perks are unlocked in an era,
//      ERA-SPLIT E1). HMW's table maps base -> pro with MW3's pairing; this gives the pro ref the
//      era names for every base perk the player actually has, on every spawn.
//   3. death streaks - MW2 grants them after N deaths *in a row* (Painkiller/Combat High 3,
//      Copycat/Martyrdom/Final Stand 4). The count is tracked here (deaths since the last kill) and
//      a deathstreak perk the class code granted too early is taken back.
//
// Era gate: era "hmw" (default) and "mwr" return at once, so nothing here runs outside the MW2 era.
// loadoutDeathStreak: HMW applies the class' death streak on the spawn after a death
// (HMW-GSC/scripts/mp_patches/custom_weapons.gsc:238-254); the gate above can only take a perk back,
// never grant one the class code skipped - that is enough while HMW's own gate is looser or equal.
#include scripts\mp\mwx_era;

#define MWX_MW2_MAX_PERKS 3

init()
{
    if (name() != "mw2")
        return;

    if (isdefined(level.mwx_mw2_ready))
        return;
    level.mwx_mw2_ready = 1;

    build_tables();
    set_streak_kills();
    level thread watch_players();
    thread probe_feel();
}

// v11 item 4: what of the era's feel is wired and what is only a table row. The values live in
// data\mwx\eras\mw2.json -> feel and reports\ERA\feel.tsv; this probe prints which hooks this build
// really has, so MAIN can read it from the console (games_mp.log) instead of guessing:
//   * announcer/dialog: game["dialog"] keys per streak, side and inbound direction
//     (HMW _killstreaks::initKillstreakData fills them from its streak table)
//   * kill texts and medals: rows of mp/splashTable.csv (HMW _hud_message.gsc:501)
//   * the lua splash switch scr_lua_splashes (HMW _hud_message.gsc:500)
//   * the hit marker toggle cg_drawDamageFeedbackOption (client dvar, no look)
// Everything else in the feel table is engine/UI (hit marker look, HUD parts) or localize (era name)
// and is MAIN's, not a script.
probe_feel()
{
    wait 2;
    splashes = 0;
    foreach (ref in ["kill_1", "kill_2", "kill_3", "kill_4", "kill_5", "killstreak", "medal"])
    {
        if (tablelookuprownum("mp/splashTable.csv", 0, ref) >= 0)
            splashes = splashes + 1;
    }

    dialogs = 0;
    for (i = 0; i < level.mwx_mw2_streak_ref.size; i++)
    {
        ref = level.mwx_mw2_streak_ref[i];
        if (isdefined(game["dialog"]["allies_friendly_" + ref + "_inbound"]) &&
            isdefined(game["dialog"]["axis_enemy_" + ref + "_inbound"]))
            dialogs = dialogs + 1;
    }

    println("^2[mwx era mw2] feel: splash rows " + splashes + "/7, streak dialogs " +
        dialogs + "/" + level.mwx_mw2_streak_ref.size + ", scr_lua_splashes " +
        getdvarint("scr_lua_splashes", -1) + ", hit marker toggle " +
        getdvarint("cg_drawDamageFeedbackOption", -1) + " (see reports/ERA/feel.tsv)");

    // L (REPLY-ERA-SHOTS-1): MAIN looked for the line in the client console, but println goes to the
    // server log (hmw-mod\logs\games_mp.log). Print it to every player as well, so it is visible in
    // the match without opening the log.
    foreach (player in level.players)
    {
        if (isdefined(player) && isplayer(player))
        {
            player iprintlnbold("^2[mwx era mw2] feel: splash " + splashes + "/7, dialogs " +
                dialogs + "/" + level.mwx_mw2_streak_ref.size + ", splashes dvar " +
                getdvarint("scr_lua_splashes", -1));
        }
    }
}

// The era's tables, once per match (data\mwx\eras\mw2.json is the source; keep both in step).
build_tables()
{
    level.mwx_mw2_streak_ref = [];
    level.mwx_mw2_streak_dvar = [];
    level.mwx_mw2_streak_kills = [];

    add_streak("radar_mp", "scr_killstreak_kills_uav", 3);
    add_streak("counter_radar_mp", "scr_killstreak_kills_counter_uav", 4);
    add_streak("airdrop_marker_mp", "scr_killstreak_kills_airdrop", 4);
    add_streak("sentry_mp", "scr_killstreak_kills_sentry", 5);
    add_streak("predator_mp", "scr_killstreak_kills_predator", 5);
    add_streak("airstrike_mp", "scr_killstreak_kills_precision_airstrike", 6);
    add_streak("harrier_airstrike_mp", "scr_killstreak_kills_harrier", 7);
    add_streak("helicopter_mp", "scr_killstreak_kills_heli", 7);
    add_streak("airdrop_mega_marker_mp", "scr_killstreak_kills_airdrop_mega", 8);
    add_streak("stealth_airstrike_mp", "scr_killstreak_kills_stealth", 9);
    add_streak("pavelow_mp", "scr_killstreak_kills_pavelow", 9);
    add_streak("chopper_gunner_mp", "scr_killstreak_kills_chopper", 11);
    add_streak("ac130_mp", "scr_killstreak_kills_ac130", 11);
    add_streak("emp_mp", "scr_killstreak_kills_emp", 15);
    add_streak("nuke_mp", "scr_killstreak_kills_nuke", 25);

    // MW2's three perk slots, base ref -> pro ref (era file: perks + perk_pro)
    level.mwx_mw2_perk = [];
    level.mwx_mw2_pro = [];
    level.mwx_mw2_perk[0] = [];
    level.mwx_mw2_perk[0][level.mwx_mw2_perk[0].size] = "specialty_longersprint";
    level.mwx_mw2_perk[0][level.mwx_mw2_perk[0].size] = "specialty_fastreload";
    level.mwx_mw2_perk[0][level.mwx_mw2_perk[0].size] = "specialty_scavenger";
    level.mwx_mw2_perk[0][level.mwx_mw2_perk[0].size] = "specialty_bling";
    level.mwx_mw2_perk[0][level.mwx_mw2_perk[0].size] = "specialty_onemanarmy";
    level.mwx_mw2_perk[1] = [];
    level.mwx_mw2_perk[1][level.mwx_mw2_perk[1].size] = "specialty_lightweight";
    level.mwx_mw2_perk[1][level.mwx_mw2_perk[1].size] = "specialty_hardline";
    level.mwx_mw2_perk[1][level.mwx_mw2_perk[1].size] = "specialty_radarimmune";
    level.mwx_mw2_perk[2] = [];
    level.mwx_mw2_perk[2][level.mwx_mw2_perk[2].size] = "specialty_extendedmelee";
    level.mwx_mw2_perk[2][level.mwx_mw2_perk[2].size] = "specialty_bulletaccuracy";
    level.mwx_mw2_perk[2][level.mwx_mw2_perk[2].size] = "specialty_autospot";
    level.mwx_mw2_perk[2][level.mwx_mw2_perk[2].size] = "specialty_quieter";
    level.mwx_mw2_perk[2][level.mwx_mw2_perk[2].size] = "specialty_detectexplosive";

    level.mwx_mw2_pro["specialty_longersprint"] = "specialty_fastmantle";
    level.mwx_mw2_pro["specialty_fastreload"] = "specialty_quickswap";
    level.mwx_mw2_pro["specialty_scavenger"] = "specialty_extraammo";
    level.mwx_mw2_pro["specialty_bling"] = "specialty_secondarybling";
    level.mwx_mw2_pro["specialty_onemanarmy"] = "specialty_omaquickchange";
    level.mwx_mw2_pro["specialty_lightweight"] = "specialty_stalker";
    level.mwx_mw2_pro["specialty_hardline"] = "specialty_rollover";
    level.mwx_mw2_pro["specialty_radarimmune"] = "specialty_spygame";
    level.mwx_mw2_pro["specialty_extendedmelee"] = "specialty_falldamage";
    level.mwx_mw2_pro["specialty_bulletaccuracy"] = "specialty_holdbreath";
    level.mwx_mw2_pro["specialty_autospot"] = "specialty_fastsprintrecovery";
    level.mwx_mw2_pro["specialty_quieter"] = "specialty_delaymine";
    level.mwx_mw2_pro["specialty_detectexplosive"] = "specialty_selectivehearing";

    // MW2 death streaks: ref + the deaths in a row they need (era file: deathstreaks)
    level.mwx_mw2_ds_ref = [];
    level.mwx_mw2_ds_deaths = [];
    add_deathstreak("specialty_combathigh", 3);      // MW2's Painkiller
    add_deathstreak("specialty_copycat", 4);
    add_deathstreak("specialty_grenadepulldeath", 4); // Martyrdom
    add_deathstreak("specialty_finalstand", 4);
}

add_streak(ref, dvar_name, kills)
{
    level.mwx_mw2_streak_ref[level.mwx_mw2_streak_ref.size] = ref;
    level.mwx_mw2_streak_dvar[level.mwx_mw2_streak_dvar.size] = dvar_name;
    level.mwx_mw2_streak_kills[level.mwx_mw2_streak_kills.size] = kills;
}

add_deathstreak(ref, deaths)
{
    level.mwx_mw2_ds_ref[level.mwx_mw2_ds_ref.size] = ref;
    level.mwx_mw2_ds_deaths[level.mwx_mw2_ds_deaths.size] = deaths;
}

// The dvars are read by _hardpoints::init; this runs in the load pass, before the gametype starts.
set_streak_kills()
{
    for (i = 0; i < level.mwx_mw2_streak_ref.size; i++)
    {
        setdvar(level.mwx_mw2_streak_dvar[i], level.mwx_mw2_streak_kills[i]);
    }
    thread late_streak_kills();
}

// A gametype that already built level.hardpointitems keeps its values; rewrite them from the era.
late_streak_kills()
{
    waited = 0;
    while (waited < 30 && !isdefined(level.hardpointitems))
    {
        wait 0.5;
        waited = waited + 0.5;
    }
    if (!isdefined(level.hardpointitems))
        return;

    for (i = 0; i < level.mwx_mw2_streak_ref.size; i++)
    {
        level.hardpointitems[level.mwx_mw2_streak_ref[i]] = level.mwx_mw2_streak_kills[i];
    }
}

watch_players()
{
    for (;;)
    {
        level waittill("connected", player);
        player thread player_rules();
    }
}

player_rules()
{
    self endon("disconnect");
    self.mwx_mw2_deaths = 0;

    self thread count_deaths();
    self thread count_kills();

    for (;;)
    {
        self waittill("spawned_player");
        wait 0.05;
        self apply_pro_perks();
        // The death of the last life can be reported AFTER this spawn (count_deaths counts the
        // "death" notify), so enforcing at once took the streak back on the spawn that reaches the
        // count: painkiller "perk stays at 3 deaths" and copycat "at 4 deaths" read no (25 Dec,
        // era_mw2_ds_*). A short wait lets the death land first; a normal death has already landed
        // and this changes nothing.
        wait 0.25;
        self enforce_deathstreaks();
    }
}

count_deaths()
{
    self endon("disconnect");
    for (;;)
    {
        self waittill("death");
        self.mwx_mw2_deaths = self.mwx_mw2_deaths + 1;
    }
}

count_kills()
{
    self endon("disconnect");
    for (;;)
    {
        self waittill("killed_enemy");
        self.mwx_mw2_deaths = 0;
    }
}

apply_pro_perks()
{
    for (slot = 0; slot < MWX_MW2_MAX_PERKS; slot++)
    {
        perks = level.mwx_mw2_perk[slot];
        if (!isdefined(perks))
            continue;
        for (i = 0; i < perks.size; i++)
        {
            base = perks[i];
            if (!self maps\mp\_utility::_hasperk(base))
                continue;
            pro = level.mwx_mw2_pro[base];
            if (!isdefined(pro) || self maps\mp\_utility::_hasperk(pro))
                continue;
            self maps\mp\_utility::giveperk(pro, 0);
        }
    }
}

enforce_deathstreaks()
{
    for (i = 0; i < level.mwx_mw2_ds_ref.size; i++)
    {
        ref = level.mwx_mw2_ds_ref[i];
        if (!self maps\mp\_utility::_hasperk(ref))
            continue;
        if (self.mwx_mw2_deaths >= level.mwx_mw2_ds_deaths[i])
            continue;
        self maps\mp\_utility::_unsetperk(ref);
    }
}
