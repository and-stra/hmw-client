// MWX: the outline of a sentry that is being carried (CF4-1).
//
// The model already switches to its red twin where the sentry cannot stand, but the outline is set once when the
// sentry is made (_weapons::updateHudOutline, colour 1 = green) and stayed green. Same loop as HMW's _autosentry.gsc
// plus the outline: red (0) at a bad spot, green (1) otherwise. Covers the remote sentry too.

init()
{
    // scripts/mp also load in the frontend (virtual lobby); only run for a real map
    mapname = getdvar("mapname");
    if (mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background")
        return;

    // Era mwr (tasks\ERA-CONTRACT.md): the remote sentry is HMW's autosentry streak and its script
    // is not loaded there.
    if (scripts\mp\mwx_era::name() == "mwr")
        return;

    replacefunc(maps\mp\h2_killstreaks\_autosentry::updatesentryplacement, ::mwx_update_sentry_placement);
}

mwx_update_sentry_placement(sentry)
{
    self endon("death");
    self endon("disconnect");
    level endon("game_ended");

    sentry endon("placed");
    sentry endon("death");

    sentry.canbeplaced = true;
    last = -1; // force the first update

    for (;;)
    {
        placement = self canplayerplacesentry(1, 22);

        sentry.origin = placement["origin"];
        sentry.angles = placement["angles"];
        sentry.canbeplaced = self isonground() && placement["result"];

        if (sentry.canbeplaced != last)
        {
            if (sentry.canbeplaced)
            {
                sentry setmodel(level.sentrysettings[sentry.sentrytype].modelplacement);
                sentry hudoutlineenableforclient(self, 1, 0);
                self forceusehinton(&"MP_TURRET_PLACE");
            }
            else
            {
                sentry setmodel(level.sentrysettings[sentry.sentrytype].modelplacementfailed);
                self forceusehinton(&"MP_TURRET_CANNOT_PLACE");
            }
        }

        // every pass: updateHudOutline turns it green again when a player joins a team
        if (!sentry.canbeplaced)
            sentry hudoutlineenableforclient(self, 0, 0);

        last = sentry.canbeplaced;
        wait 0.05;
    }
}
