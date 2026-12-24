// Era mw2 perk effects that no engine flag covers (MWR v7 item 2/3).
//
// Stopping Power Pro (MW2: more bullet damage against enemy killstreaks and vehicles) and Danger
// Close Pro (MW2: more explosive damage from your own killstreaks) are script effects - MW2 itself
// does them in the damage path, not in a perk flag (IW4-GSC/maps/mp/perks/_perks.gsc:278 is the
// Danger Close killstreak branch). Both are applied here through level.modifyplayerdamage, the hook
// the gametypes use for damage changes (H1-GSC/maps/mp/gametypes/_damage.gsc gamemodemodifyplayerdamage),
// chained after whatever the gametype installed.
//
// The two perks exist only in the era mw2 table (mw2/mp/perktable.csv); era hmw and era mwr return at
// once, so nothing changes there.
//
// Marathon (unlimited sprint) needs no script: the era table points that row's engine ref at
// specialty_marathon, the engine's own perk (reports\ERA\engine-perks.txt), instead of HMW's
// specialty_marathoniw5 (a longer sprint).

#include scripts\mp\mwx_era;

init()
{
    if ( scripts\mp\mwx_era::name() != "mw2" )
        return;

    level thread mwx_era_perks_install();
}

mwx_era_perks_install()
{
    // the gametype sets level.modifyplayerdamage in its main(); wait for it, then chain
    wait 1;

    level.mwx_era_damage_prev = level.modifyplayerdamage;
    level.modifyplayerdamage = ::mwx_era_damage;

    level thread mwx_era_perks_watch();
}

mwx_era_perks_watch()
{
    for ( ;; )
    {
        level waittill( "connected", player );
        player thread mwx_era_perks_player();
    }
}

mwx_era_perks_player()
{
    self endon( "disconnect" );

    for ( ;; )
    {
        self waittill( "spawned_player" );
        wait 0.1;

        // the pro version follows its base perk, the way HMW grants the pro refs of its own table
        // (the engine ref of a pro perk only turns the base effect on)
        if ( self maps\mp\_utility::_hasperk( "specialty_bulletdamage" )
            && !self maps\mp\_utility::_hasperk( "specialty_bulletdamage_pro" ) )
            self maps\mp\_utility::giveperk( "specialty_bulletdamage_pro", 0 );

        if ( self maps\mp\_utility::_hasperk( "specialty_explosivedamage" )
            && !self maps\mp\_utility::_hasperk( "specialty_explosivedamage_pro" ) )
            self maps\mp\_utility::giveperk( "specialty_explosivedamage_pro", 0 );
    }
}

// attacker, victim, damage, ... (the 8 arguments of _damage::gamemodemodifyplayerdamage)
mwx_era_damage( attacker, victim, damage, inflictor, weapon, mod, direction, hitloc )
{
    if ( isdefined( level.mwx_era_damage_prev ) )
        damage = [[level.mwx_era_damage_prev]]( attacker, victim, damage, inflictor, weapon, mod, direction, hitloc );

    if ( !isdefined( attacker ) || !isplayer( attacker ) || !isdefined( damage ) )
        return damage;

    // Stopping Power Pro: a player shooting an enemy killstreak or vehicle does more damage.
    // MW2 has no number in the script; the same 1.4 the base perk uses is applied once.
    if ( !isplayer( victim ) && isdefined( victim.owner ) && attacker maps\mp\_utility::_hasperk( "specialty_bulletdamage_pro" ) )
        damage = damage * 1.4;

    // Danger Close Pro: explosive damage from the attacker's own killstreak (airstrike, helicopter,
    // sentry) against a player. iskillstreakweapon() tells a streak weapon from a held one.
    else if ( isplayer( victim ) && maps\mp\_utility::iskillstreakweapon( weapon )
        && attacker maps\mp\_utility::_hasperk( "specialty_explosivedamage_pro" ) )
        damage = damage * 1.4;

    return damage;
}
