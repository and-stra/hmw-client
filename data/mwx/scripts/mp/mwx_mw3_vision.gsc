// The look ("vision set") on the MW3 ports. A port starts without a valid one: H1 asks for the empty name "", which
// means "keep the last one", and there is none. The picture is fine until the game fades from or to another set, then it
// goes grey or black:
// - CF3-D1 (18 Dec): black screen after a Predator missile (the remote killstreaks switch to black_bw and back)
// - 20 Dec: solid grey screen for 1-2 s while a wounded player heals (fade from near_death_mp)
// - 20 Dec: white after an EMP, black after black_bw: the killstreaks end with "", which keeps their look
// So "" becomes "default" in the helpers the killstreaks use, and every player gets the "default" look (H1's colours, the same picture as before) once they are in the match; a call
// from the map script is too early, the client does not see it. The maps' own MW3 look is not used (user, 20 Dec).
// P19 (23 Dec): not while a remote killstreak is running - its "" is the "keep black_bw" the Chopper
// Gunner's grey view is built on (see mwx_visionsetnakedforplayer below).
init()
{
    // P33 (22 Dec, PLAYTEST-21DEC-FINDINGS): on every map, not only the port list. "Carnival" (the user's
    // name for the blue Predator view) is not in the switch below, so the helpers never installed there
    // and a remote killstreak's "" kept that map's own look (blue) on the camera. The helpers only turn
    // "" into "default", so they are harmless on a stock map - which keeps its own look.
    // Era mwr (tasks\ERA-CONTRACT.md): scripts\utility is HMW's own script (stock H1 has only
    // common_scripts\utility - checked against cod-gsc-source\H1-GSC), so the two helpers do not
    // exist there. The "" bug this fixes comes from HMW's remote killstreaks (Predator, Chopper
    // Gunner), which era mwr does not load; the per-spawn restore below stays.
    if ( scripts\mp\mwx_era::name() != "mwr" )
    {
        replacefunc(scripts\utility::_visionsetnaked, ::mwx_visionsetnaked);
        replacefunc(scripts\utility::_visionsetnakedforplayer, ::mwx_visionsetnakedforplayer);

        // v10 (PLAYTEST-24DEC item 3): the Predator view is blue on Quarry. HMW's remote missile sets
        // the missile cam vision to "" (keep - refs\dumps\hmw_files\maps\mp\h2_killstreaks\_remotemissile.gsc:340),
        // so the camera keeps the map's own look; stock H1 sets "missilecam" there
        // (cod-gsc-source\H1-GSC\maps\_remotemissile.gsc:47-54). And HMW reads game["thermal_vision"]
        // (set only by HMW's _hardpoints.gsc:103); a gametype that did not set it hands the streak "".
        if ( !isdefined( game["thermal_vision"] ) )
            game["thermal_vision"] = "thermal_mp";
    }

    level thread mwx_vision_connect();
    level thread mwx_vision_missilecam_connect();
}

// P19 (23 Dec): "" means "keep the last look" in stock H1, and two killstreaks rely on that on purpose:
// the Chopper Gunner, the Reaper and the AC-130 set black_bw and then "" so the black & white base stays
// for the whole streak (the thermal overlay on top is what the grey view is). Turning every "" into
// "default" replaced that base with H1's colours, so the Chopper Gunner lost its grey view. Only a ""
// outside a remote killstreak is the broken case (near death, EMP, a streak that ended): there the last
// look would stay forever. mwx_vision_restore below already puts "default" back after a streak, so
// keeping "" while isusingremote() is true leaves the end-of-streak case covered.
mwx_visionsetnaked(visionset, time)
{
    if (visionset == "")
        visionset = "default";
    visionsetnaked(visionset, time);
}

mwx_visionsetnakedforplayer(visionset, time)
{
    if (visionset == "" && !self maps\mp\_utility::isusingremote())
        visionset = "default";
    self visionsetnakedforplayer(visionset, time);
}

mwx_vision_connect()
{
    for (;;)
    {
        level waittill("connected", player);
        if (!isbot(player))
        {
            player thread mwx_vision_spawn();
            player thread mwx_vision_restore();
        }
    }
}

mwx_vision_spawn()
{
    self endon("disconnect");

    for (;;)
    {
        self waittill("spawned_player");
        wait 0.1;
        if (!isdefined(level.nukedetonated))
            self visionsetnakedforplayer("default", 0);
    }
}

mwx_vision_restore()
{
    self endon("disconnect");

    for (;;)
    {
        while (!self maps\mp\_utility::isusingremote())
            wait 0.25;

        while (self maps\mp\_utility::isusingremote())
            wait 0.05;

        self visionsetnakedforplayer("default", 0);
    }
}

// v10 (PLAYTEST-24DEC item 3): the Predator (MW2's remote missile) - the camera keeps the map's own look
// because HMW sets the missile cam vision to "" (keep). While a player flies the remote missile, put the
// stock missile cam vision back ("missilecam", cod-gsc-source\H1-GSC\maps\_remotemissile.gsc:47-54); the
// Chopper Gunner and the AC-130 are not touched (they set black_bw themselves, P19).
mwx_vision_missilecam_connect()
{
    for (;;)
    {
        level waittill("connected", player);
        if (!isbot(player))
            player thread mwx_vision_missilecam_watch();
    }
}

mwx_vision_missilecam_watch()
{
    self endon("disconnect");

    for (;;)
    {
        while (!isdefined(self.usingremote))
            wait 0.1;

        if (self.usingremote == "remotemissile")
        {
            wait 0.1;
            self visionsetmissilecamforplayer("missilecam", 0);
        }

        while (isdefined(self.usingremote))
            wait 0.1;
    }
}