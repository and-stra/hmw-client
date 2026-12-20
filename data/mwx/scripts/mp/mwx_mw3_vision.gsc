// The look ("vision set") on the MW3 ports. A port starts without a valid one: H1 asks for the empty name "", which
// means "keep the last one", and there is none. The picture is fine until the game fades from or to another set, then it
// goes grey or black:
// - CF3-D1 (18 Dec): black screen after a Predator missile (the remote killstreaks switch to black_bw and back)
// - 20 Dec: solid grey screen for 1-2 s while a wounded player heals (fade from near_death_mp)
// - 20 Dec: white after an EMP, black after black_bw: the killstreaks end with "", which keeps their look
// So "" becomes "default" in the helpers the killstreaks use, and every player gets the "default" look (H1's colours, the same picture as before) once they are in the match; a call
// from the map script is too early, the client does not see it. The maps' own MW3 look is not used (user, 20 Dec).
init()
{
    switch (getdvar("mapname"))
    {
    case "mp_aground_ss":
    case "mp_boardwalk":
    case "mp_burn_ss":
    case "mp_carbon":
    case "mp_cement":
    case "mp_courtyard_ss":
    case "mp_crosswalk_ss":
    case "mp_exchange":
    case "mp_hillside_ss":
    case "mp_interchange":
    case "mp_italy":
    case "mp_meteora":
    case "mp_moab":
    case "mp_morningwood":
    case "mp_nola":
    case "mp_overwatch":
    case "mp_park":
    case "mp_qadeem":
    case "mp_radar":
    case "mp_restrepo_ss":
    case "mp_roughneck":
    case "mp_shipbreaker":
    case "mp_six_ss":
    case "mp_terminal_cls":
    case "mp_village":
        replacefunc(scripts\utility::_visionsetnaked, ::mwx_visionsetnaked);
        replacefunc(scripts\utility::_visionsetnakedforplayer, ::mwx_visionsetnakedforplayer);
        level thread mwx_vision_connect();
        break;
    }
}

mwx_visionsetnaked(visionset, time)
{
    if (visionset == "")
        visionset = "default";
    visionsetnaked(visionset, time);
}

mwx_visionsetnakedforplayer(visionset, time)
{
    if (visionset == "")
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
