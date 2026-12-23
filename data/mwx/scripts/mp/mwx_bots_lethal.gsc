// MWX: bots and the throwing knife (BOT-BLOCK B1, 23 Dec 2026).
//
// Playtest 6 Dec and vanilla HMW alike: bots never throw the throwing knife. The knife is a lethal
// (equipment) weapon, and the engine's bot grenade logic only throws grenade-class weapons - the
// `encourage_grenade_use` flag aon.gsc already sets for bots is not enough. In AON the knife is the
// only real weapon a bot has, and in SAS / Infected it is the ranged option the mode is built on.
//
// The rule (a port of the shape of H1's own trap-item throw in _bots_strategy.gsc, which calls
// BotThrowGrenade( origin, action ) for a lethal the bot carries):
//   * the bot's lethal (getlethalweapon()) is a throwing knife,
//   * it still has one (clip or stock > 0),
//   * an enemy is alive, visible and inside MWX_KNIFE_RANGE,
//   * at most one throw per MWX_KNIFE_COOLDOWN ms.
// Then `self botthrowgrenade( origin, "attack" )` - the bot-native throw, so the engine plays the
// animation, the arc and the projectile; the mode's own knife logic does the damage.
//
// Off with `set mwx_bots_knife 0`. Installed from scripts/mp init() for every gametype (AON, SAS,
// Infected, Gridiron's carriers ... any mode that puts the knife in the lethal slot).

#define MWX_KNIFE_RANGE 900
#define MWX_KNIFE_COOLDOWN 3000

init()
{
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	level thread mwx_knife_install();
}

mwx_knife_install()
{
	level endon( "game_ended" );

	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();
	wait 1.0;

	level thread mwx_knife_watch();
}

mwx_knife_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 1.0;

		if ( getdvarint( "mwx_bots_knife", 1 ) == 0 )
			continue;

		foreach ( player in level.players )
		{
			if ( !isai( player ) || !isalive( player ) )
				continue;

			if ( !isdefined( player.mwx_knife_watch ) )
				player thread mwx_knife_bot();
		}
	}
}

mwx_knife_bot()
{
	self.mwx_knife_watch = 1;
	self endon( "death" );
	self endon( "disconnect" );

	for ( ;; )
	{
		wait 0.5;

		if ( !isdefined( self.team ) )
			continue;

		lethal = self getlethalweapon();
		if ( !isdefined( lethal ) || !issubstr( lethal, "throwknife" ) )
			continue;

		if ( self getweaponammoclip( lethal ) <= 0 && self getweaponammostock( lethal ) <= 0 )
			continue;

		if ( isdefined( self.mwx_knife_next ) && gettime() < self.mwx_knife_next )
			continue;

		target = mwx_knife_target();
		if ( !isdefined( target ) )
			continue;

		self botthrowgrenade( target.origin, "attack" );
		self.mwx_knife_next = gettime() + MWX_KNIFE_COOLDOWN;

		if ( !isdefined( level.mwx_knife_first ) )
		{
			level.mwx_knife_first = 1;
			line = "[mwx-knife] " + getdvar( "mapname" ) + " " + getdvar( "g_gametype" ) + ": a bot threw the knife at " + target.origin;
			print( line );
			logprint( line );
		}
	}
}

// the nearest enemy the bot can actually see (a knife is a straight-line throw)
mwx_knife_target()
{
	best = undefined;
	bestd = 1000000;

	foreach ( player in level.players )
	{
		if ( !isdefined( player.team ) || player.team == self.team )
			continue;
		if ( !isalive( player ) )
			continue;

		d = distance( self.origin, player.origin );
		if ( d >= bestd || d > MWX_KNIFE_RANGE )
			continue;

		if ( !mwx_knife_cansee( player.origin ) )
			continue;

		bestd = d;
		best = player;
	}

	return best;
}

mwx_knife_cansee( point )
{
	start = self.origin + ( 0, 0, 48 );
	trace = bullettrace( start, point + ( 0, 0, 16 ), 0, self );
	return trace["fraction"] >= 0.95;
}
