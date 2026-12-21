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
    // P33 (22 Dec, PLAYTEST-21DEC-FINDINGS): on every map, not only the port list. "Carnival" (the user's
    // name for the blue Predator view) is not in the switch below, so the helpers never installed there
    // and a remote killstreak's "" kept that map's own look (blue) on the camera. The helpers only turn
    // "" into "default", so they are harmless on a stock map - which keeps its own look.
    replacefunc(scripts\utility::_visionsetnaked, ::mwx_visionsetnaked);
    replacefunc(scripts\utility::_visionsetnakedforplayer, ::mwx_visionsetnakedforplayer);
    level thread mwx_vision_connect();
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
