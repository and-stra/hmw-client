// MWX CF3-D1 (18 Dec): black screen after a Predator missile on the MW3 ports.
// The remote killstreaks switch to the "black_bw"/thermal vision set and back (thermalvisionoff).
// On a map whose own vision file is an MW3 one the picture stays black after that, and the engine
// ignores a vision set that is already active. Changing it once brings the picture back, so every
// player gets "default" and then the map's own vision set when the remote view ends.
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
        level thread mwx_vision_connect();
        break;
    }
}

mwx_vision_connect()
{
    for (;;)
    {
        level waittill("connected", player);
        if (!isbot(player))
            player thread mwx_vision_restore();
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
        wait 0.1;
        self visionsetnakedforplayer(getdvar("mapname"), 0);
    }
}
