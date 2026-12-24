// MWX S17: bots look and equip like players (POLISH-PLAN section 5).
//
// Today a bot always ends up on the class the client's bot component picked at connect
// (`bots.cpp`: `class_select class0..class4`) and on `class0` after the bot script's own class
// choice: `maps\mp\bots\_bots.gsc::bot_set_loadout_class()` asks
// `_bots_personality::bot_setup_callback_class()`, which only returns "callback" when H1's CSV bot
// loadout system has loadout sets - and its table `mp/botClassTable.csv` is not in any zone we load
// (asset_listing\h1: only `mp/bottemplatetable.csv`, hmw_files). So `level.botloadoutsets` stays
// empty, `bot_setup_loadout_callback()` returns 0, every bot plays the same stock default class.
//
// This script installs our own class callback instead, but only where H1 leaves the bot on
// "class0": a mode that hands out its own weapon (`level.bypassclasschoicefunc`: oic, gun, infect,
// aon, sas, sharpshooter, oldschool, the hodgepodge modes) or a gametype bot script that chooses
// the class (`level.bots_gametype_handles_class_choice`) keeps exactly what it had.
//
// What a bot gets, per spawn (H1's own callback rules kept: 90 % the same loadout, new after death
// and a difficulty/personality change):
//   - a random CAC gun: every ref `mp/statstable.csv` lists (column 4) that our class validators
//     accept (`_class::isvalidprimary` / `isvalidsecondary`, i.e. HMW's list plus the MWR DLC and
//     mwx guns from scripts\mp\mwr_weapons.gsc). The match table holds every one of them: the
//     precache registers the selectable names first (`weapon.cpp`, mp/customweapons.csv +
//     mp/statstable.csv), the budget of 245 only drops killstreak/level names behind them.
//   - only attachments `_utility::getweaponattachmentarrayfromstats()` returns for that gun and
//     `_class::isvalidattachkit()` accepts, gated by the kit's own bot columns (attachkits.csv
//     column 13 "BotDifficulty"), so a recruit never carries an ACOG (H1's difficulty logic).
//   - a camo from HMW's `isvalidcamo` whitelist (camo016..camo058, toxicwaste, gold, golddiamond),
//     half of the bots, primary and secondary independently.
//   - perks per slot from `_perks::validateperk`'s own slot lists, and the two grenades from HMW's
//     `isvalidequipment` / `isvalidoffhand` lists (semtex, throwing knife, claymore, C4, tactical
//     insertion, blast shield / flash, stun, smoke).
//   - difficulty: a gun whose statstable row does not list the bot's difficulty is not picked
//     (same source H1's `init_bot_weap_statstable` uses); the difficulty itself is untouched.
//
// The callsign/emblem half is `mwx_bot_apply_card()`: a random calling card and emblem row for the
// bot's player card plus the two "apply to weapon/character" flags H1's getloadout reads for an
// agent. Nothing is written to playerdata (see the comment on that function).

main()
{
	// _bots.gsc sets self.classcallback to this function after our watcher saw the bot (it waits for the
	// CSV loadouts first), so setting the field was a race we lost: replace the function itself
	replacefunc( maps\mp\bots\_bots_loadout::bot_loadout_class_callback, ::mwx_bot_class_callback );
}

init()
{
	// scripts/mp also load in the frontend (virtual lobby); only run for a real map
	mapname = getdvar( "mapname" );
	if ( mapname == "" || mapname == "mp_vlobby_room" || mapname == "mp_background" )
		return;

	level thread mwx_bots_loadout_install();
}

mwx_bots_loadout_install()
{
	level endon( "game_ended" );

	// level.bot_funcs is built by maps\mp\bots\_bots.gsc::setup_callbacks() in the gametype main
	while ( !isdefined( level.bot_funcs ) )
		wait 0.5;

	maps\mp\bots\_bots_util::bot_waittill_bots_enabled();

	mwx_bots_build_tables();

	mwx_bots_log( "[mwx-botloadout] " + getdvar( "mapname" ) + ": " + level.mwx_bot_primary.size +
		" primary / " + level.mwx_bot_secondary.size + " secondary CAC gun(s), " +
		level.mwx_bot_camo.size + " camo(s)" );

	level thread mwx_bots_watch();
}

// A bot's class is chosen before its spawn: _bots.gsc::bot_think() runs bot_set_loadout_class()
// (self.bot_class = "class0" without H1's CSV bot loadout sets), notifies class_select with it, and
// only then does _playerlogic::spawnplayer() call giveloadout()/applyloadout(). So the callback has
// to be in place before that notify: every new bot gets bot_class "callback" as soon as it appears
// in level.players, which the shipped code then uses unchanged.
mwx_bots_watch()
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 0.05;

		// the mode hands out its own weapon/loadout (oic, gun, infect, aon, sas, sharpshooter,
		// oldschool, the hodgepodge modes, gunfight, hunted) or its bot script picks the class
		if ( isdefined( level.bypassclasschoicefunc ) || isdefined( level.custom_giveloadout )
			|| ( isdefined( level.bots_gametype_handles_class_choice ) && level.bots_gametype_handles_class_choice ) )
			return;

		foreach ( player in level.players )
		{
			if ( !isdefined( player ) || !isai( player ) )
				continue;

			// a default class picked behind our back (HMW's spawnbot sends class0..class4, before or after
			// this loop saw the bot): ours counts from its next spawn
			if ( isdefined( player.mwx_bot_class ) )
			{
				if ( isdefined( player.mwx_bot_ours ) && isdefined( player.pers["class"] ) && issubstr( player.pers["class"], "class" ) )
				{
					player.pers["class"] = "callback";
					player.class = "callback";
				}
				continue;
			}

			player.mwx_bot_class = 1;
			player thread mwx_bot_apply_card();

			// a mode function or a gametype bot script already decided this bot's class
			if ( isdefined( player.override_class_function ) )
				continue;

			if ( isdefined( player.bot_class ) && player.bot_class != "class0" )
				continue;

			player.mwx_bot_ours = 1;
			player.classcallback = ::mwx_bot_class_callback;
			player.bot_class = "callback";
		}
	}
}

// called from HMW's getloadout for class "callback"; arg = "force a new loadout" (usually undefined)
mwx_bot_class_callback( newloadout )
{
	if ( !maps\mp\_utility::is_true( newloadout ) && isdefined( self.pers["mwxBotLoadout"] )
		&& randomfloat( 1.0 ) > 0.1 )
		return self.pers["mwxBotLoadout"];

	difficulty = maps\mp\bots\_bots_loadout::bot_loadout_get_difficulty();

	loadout = [];
	primary = mwx_bots_pick_gun( level.mwx_bot_primary, level.mwx_bot_primary_diff, difficulty );
	secondary = mwx_bots_pick_gun( level.mwx_bot_secondary, level.mwx_bot_secondary_diff, difficulty );

	// no table (a zone without statstable): keep the stock class, never return undefined
	// (getloadout errors on a callback that returns nothing)
	if ( primary == "" || secondary == "" )
	{
		mwx_bots_log( "[mwx-botloadout] no CAC gun table, " + self.name + " keeps its class" );
		loadout["loadoutPrimary"] = maps\mp\gametypes\_class::table_getweapon( level.classtablename, 0, 0 );
		loadout["loadoutSecondary"] = maps\mp\gametypes\_class::table_getweapon( level.classtablename, 0, 1 );
		loadout["loadoutPrimaryAttachKit"] = "none";
		loadout["loadoutPrimaryFurnitureKit"] = "none";
		loadout["loadoutPrimaryCamo"] = "none";
		loadout["loadoutPrimaryReticle"] = "none";
		loadout["loadoutSecondaryAttachKit"] = "none";
		loadout["loadoutSecondaryFurnitureKit"] = "none";
		loadout["loadoutSecondaryCamo"] = "none";
		loadout["loadoutSecondaryReticle"] = "none";
		loadout["loadoutPerk1"] = "specialty_null";
		loadout["loadoutPerk2"] = "specialty_null";
		loadout["loadoutPerk3"] = "specialty_null";
		loadout["loadoutEquipment"] = "specialty_null";
		loadout["loadoutOffhand"] = "none";
		loadout["loadoutMelee"] = "none";
		self.pers["mwxBotLoadout"] = loadout;
		return loadout;
	}

	primarykit = mwx_bots_pick_attachment( primary, difficulty );
	secondarykit = mwx_bots_pick_attachment( secondary, difficulty );

	loadout["loadoutPrimary"] = primary;
	loadout["loadoutPrimaryAttachKit"] = primarykit;
	loadout["loadoutPrimaryFurnitureKit"] = "none";
	loadout["loadoutPrimaryCamo"] = mwx_bots_pick_camo();
	loadout["loadoutPrimaryReticle"] = "none";
	loadout["loadoutSecondary"] = secondary;
	loadout["loadoutSecondaryAttachKit"] = secondarykit;
	loadout["loadoutSecondaryFurnitureKit"] = "none";
	loadout["loadoutSecondaryCamo"] = mwx_bots_pick_camo();
	loadout["loadoutSecondaryReticle"] = "none";

	// perk slot 1 is lost when a launcher or a foregrip sits on the gun (getloadout clears it and
	// prints an infraction); do what the class would have done
	if ( primarykit == "gl" || primarykit == "grip" || secondarykit == "gl" || secondarykit == "grip" )
		loadout["loadoutPerk1"] = "specialty_null";
	else
		loadout["loadoutPerk1"] = mwx_bots_pick_perk( 0 );

	loadout["loadoutPerk2"] = mwx_bots_pick_perk( 1 );
	loadout["loadoutPerk3"] = mwx_bots_pick_perk( 2 );

	loadout["loadoutEquipment"] = mwx_bots_pick_from( level.mwx_bot_lethal, "specialty_null" );
	loadout["loadoutOffhand"] = mwx_bots_pick_from( level.mwx_bot_tactical, "none" );

	if ( loadout["loadoutEquipment"] == loadout["loadoutOffhand"] )
		loadout["loadoutEquipment"] = "specialty_null";

	loadout["loadoutMelee"] = "none";

	// a gametype that post-processes bot loadouts keeps its say
	if ( isdefined( level.bot_funcs ) && isdefined( level.bot_funcs["gametype_loadout_modify"] ) )
		loadout = self[[level.bot_funcs["gametype_loadout_modify"]]]( loadout );

	self.pers["mwxBotLoadout"] = loadout;

	if ( !isdefined( self.mwx_bot_logged ) )
	{
		self.mwx_bot_logged = 1;
		mwx_bots_log( "[mwx-botloadout] " + self.name + " (" + difficulty + "): " + primary +
			( primarykit != "none" ? "+" + primarykit : "" ) + " / " + secondary +
			( secondarykit != "none" ? "+" + secondarykit : "" ) + " / " + loadout["loadoutPerk1"] +
			"," + loadout["loadoutPerk2"] + "," + loadout["loadoutPerk3"] + " / " +
			loadout["loadoutEquipment"] + "," + loadout["loadoutOffhand"] );
	}

	return loadout;
}

// one random calling card + emblem per bot (both tables are stock, always loaded through hmw_pre_gfx)
//
// The card fields are what _playercards.gsc sets for a real player; in a match the scoreboard reads
// callingCardIndex/emblemPatchIndex from the client's playerdata instead (_scoreboard.gsc), and a
// bot's playerdata is not its own (H1 only writes bots' pers), so nothing is written there: a wrong
// write would land in the host's profile. The two "apply emblem" flags are read by H1's getloadout
// for agents, so the weapon/character emblem itself does follow the bot.
mwx_bot_apply_card()
{
	level endon( "game_ended" );
	self endon( "disconnect" );

	card = 0;
	cards = tablegetrowcount( "mp/callingcards.csv" );
	if ( cards > 1 )
		card = randomint( cards );

	emblem = 0;
	emblems = tablegetrowcount( "mp/emblemsorbackings.csv" );
	if ( emblems > 1 )
		emblem = randomint( emblems );

	self.mwx_bot_card = 1;
	self.playercardbackground = card;
	self.playercardpatch = emblem;

	self.pers["shouldApplyEmblemToWeapon"] = common_scripts\utility::cointoss();
	self.pers["shouldApplyEmblemToCharacter"] = common_scripts\utility::cointoss();

	mwx_bots_log( "[mwx-botloadout] " + self.name + ": calling card " + card + ", emblem " + emblem );
}

// ---------------------------------------------------------------- tables

mwx_bots_build_tables()
{
	level.mwx_bot_primary = [];
	level.mwx_bot_secondary = [];
	level.mwx_bot_primary_diff = [];
	level.mwx_bot_secondary_diff = [];
	level.mwx_bot_attachment = [];
	level.mwx_bot_attachment_diff = [];

	// statstable column 4 is the weapon ref the class tables name; column 58 the difficulties the
	// bots' own weapon pool lists it for (init_bot_weap_statstable reads the same two)
	rows = tablegetrowcount( "mp/statstable.csv" );
	for ( i = 1; i < rows; i++ )
	{
		ref = tablelookupbyrow( "mp/statstable.csv", i, 4 );
		if ( !isdefined( ref ) || ref == "" )
			continue;
		if ( isdefined( level.mwx_bot_primary_diff[ref] ) || isdefined( level.mwx_bot_secondary_diff[ref] ) )
			continue;

		diff = tablelookupbyrow( "mp/statstable.csv", i, 58 );
		if ( !isdefined( diff ) )
			diff = "";

		// the class validators also accept HMW's dummy "inspect" weapon; a bot with it cannot shoot
		if ( ref == "h2_inspect" )
			continue;

		if ( maps\mp\gametypes\_class::isvalidprimary( ref, 0 ) )
		{
			level.mwx_bot_primary[level.mwx_bot_primary.size] = ref;
			level.mwx_bot_primary_diff[ref] = diff;
		}
		else if ( maps\mp\gametypes\_class::isvalidsecondary( ref, 0, 0 ) )
		{
			level.mwx_bot_secondary[level.mwx_bot_secondary.size] = ref;
			level.mwx_bot_secondary_diff[ref] = diff;
		}
	}

	// era mwr (ERA-CONTRACT): only the era's guns, so a bot never spawns with HMW's h2_* row
	if ( scripts\mp\mwx_era::name() != "hmw" )
	{
		level.mwx_bot_primary = mwx_bots_era_guns( level.mwx_bot_primary );
		level.mwx_bot_secondary = mwx_bots_era_guns( level.mwx_bot_secondary );
	}

	// HMW's isvalidcamo whitelist (custom_weapons.gsc), validated again at pick time
	level.mwx_bot_camo = ["none"];
	if ( scripts\mp\mwx_era::name() != "hmw" )
	{
		// era (ERA-CONTRACT): the era's own camo list, not HMW's whitelist
		level.mwx_bot_camo = mwx_bots_era_list( "camos", level.mwx_bot_camo );
	}
	else
	{
	for ( i = 16; i <= 54; i++ )
		level.mwx_bot_camo[level.mwx_bot_camo.size] = "camo" + mwx_bots_pad3( i );
	level.mwx_bot_camo[level.mwx_bot_camo.size] = "toxicwaste";
	for ( i = 56; i <= 58; i++ )
		level.mwx_bot_camo[level.mwx_bot_camo.size] = "camo" + mwx_bots_pad3( i );
	level.mwx_bot_camo[level.mwx_bot_camo.size] = "gold";
	level.mwx_bot_camo[level.mwx_bot_camo.size] = "golddiamond";
	}

	// HMW's isvalidequipment / isvalidoffhand lists (custom_weapons.gsc)
	if ( scripts\mp\mwx_era::name() != "hmw" )
	{
		// era: the stock MWR lethal/tactical rows only (no h2_semtex, no iw9_throwknife)
		level.mwx_bot_lethal = mwx_bots_era_list( "lethal", ["h1_fraggrenade_mp"] );
		level.mwx_bot_tactical = mwx_bots_era_list( "tactical", ["h1_flashgrenade_mp"] );
	}
	else
	{
	level.mwx_bot_lethal = ["h1_fraggrenade_mp", "h2_semtex_mp", "iw9_throwknife_mp",
		"h1_claymore_mp", "h1_c4_mp", "specialty_tacticalinsertion", "specialty_blastshield"];
	level.mwx_bot_tactical = ["h1_flashgrenade_mp", "h1_concussiongrenade_mp", "h1_smokegrenade_mp"];
	}

	// _perks::validateperk's slot lists; the pick filters through validateperk again, so a mode
	// with scr_game_perks 0 still gets specialty_null
	level.mwx_bot_perks = [];
	level.mwx_bot_perks[0] = ["specialty_detectexplosive", "specialty_fraggrenade", "rpg_mp", "c4_mp",
		"specialty_extraammo", "specialty_specialgrenade", "claymore_mp"];
	level.mwx_bot_perks[1] = ["specialty_radarimmune", "specialty_rof", "specialty_fastreload",
		"specialty_armorvest", "specialty_bulletdamage", "specialty_twoprimaries",
		"specialty_explosivedamage"];
	level.mwx_bot_perks[2] = ["specialty_parabolic", "specialty_quieter", "specialty_holdbreath",
		"specialty_grenadepulldeath", "specialty_bulletaccuracy", "specialty_longersprint",
		"specialty_pistoldeath", "specialty_bulletpenetration"];
}

mwx_bots_pick_gun( list, diffs, difficulty )
{
	if ( !isdefined( list ) || list.size == 0 )
		return "";

	// keep the difficulty pools of the statstable, fall back to the whole list
	allowed = [];
	foreach ( ref in list )
	{
		diff = diffs[ref];
		if ( isdefined( diff ) && diff != "" && !mwx_bots_difficulty_allows( diff, difficulty ) )
			continue;
		allowed[allowed.size] = ref;
	}

	if ( allowed.size == 0 )
		return list[randomint( list.size )];

	return allowed[randomint( allowed.size )];
}

// the kits getweaponattachmentarrayfromstats() lists for this gun and isvalidattachkit accepts, gated by the
// kit's own BotDifficulty column (attachkits.csv 13) - H1's attachment difficulty, not a new one
mwx_bots_pick_attachment( ref, difficulty )
{
	if ( !isdefined( level.mwx_bot_attachment[ref] ) )
	{
		kits = [];
		all = maps\mp\_utility::getweaponattachmentarrayfromstats( ref );
		if ( isdefined( all ) )
		{
			foreach ( kit in all )
			{
				if ( !isdefined( kit ) || kit == "" || kit == "none" )
					continue;
				if ( !maps\mp\gametypes\_class::isvalidattachkit( kit, ref, 0 ) )
					continue;

				level.mwx_bot_attachment_diff[ref + "_" + kit] = tablelookup( "mp/attachkits.csv", 1, kit, 13 );
				kits[kits.size] = kit;
			}
		}

		level.mwx_bot_attachment[ref] = kits;
	}

	allowed = [];
	foreach ( kit in level.mwx_bot_attachment[ref] )
	{
		diff = level.mwx_bot_attachment_diff[ref + "_" + kit];
		if ( isdefined( diff ) && diff != "" && !mwx_bots_difficulty_allows( diff, difficulty ) )
			continue;
		allowed[allowed.size] = kit;
	}

	if ( allowed.size == 0 )
		return "none";

	return allowed[randomint( allowed.size )];
}

mwx_bots_pick_camo()
{
	if ( randomint( 100 ) < 50 )
		return "none";

	if ( !isdefined( level.mwx_bot_camo ) || level.mwx_bot_camo.size == 0 )
		return "none";

	camo = level.mwx_bot_camo[randomint( level.mwx_bot_camo.size )];
	if ( !maps\mp\gametypes\_class::isvalidcamo( camo, 0 ) )
		return "none";

	return camo;
}

mwx_bots_pick_perk( slot )
{
	if ( !isdefined( level.mwx_bot_perks ) || !isdefined( level.mwx_bot_perks[slot] ) )
		return "specialty_null";

	list = level.mwx_bot_perks[slot];
	perk = maps\mp\perks\_perks::validateperk( slot, list[randomint( list.size )] );
	if ( !isdefined( perk ) )
		return "specialty_null";

	return perk;
}

mwx_bots_pick_from( list, fallback )
{
	if ( !isdefined( list ) || list.size == 0 )
		return fallback;

	item = list[randomint( list.size )];

	// the two lists above are HMW's own whitelists, but a mode can still refuse one
	if ( !maps\mp\gametypes\_class::isvalidequipment( item, 0 )
		&& !maps\mp\gametypes\_class::isvalidoffhand( item, 0 ) )
		return fallback;

	return item;
}

// "recruit|regular|hardened|veteran" (or a personality list) against the bot's difficulty
mwx_bots_difficulty_allows( list, difficulty )
{
	if ( !isdefined( difficulty ) || difficulty == "" || difficulty == "default" )
		return 1;

	return common_scripts\utility::array_contains( strtok( list, "| " ), difficulty );
}

mwx_bots_pad3( number )
{
	if ( number < 10 )
		return "00" + number;
	if ( number < 100 )
		return "0" + number;

	return "" + number;
}

// Era (tasks\ERA-CONTRACT.md): the era's own list for a category (camos, lethal, tactical, ...), or
// the fallback when the era has none (era hmw answers an empty list for everything).
mwx_bots_era_list( what, fallback )
{
	list = scripts\mp\mwx_era::list( what );
	if ( !isdefined( list ) || list.size == 0 )
		return fallback;

	return list;
}

// Era: keep only the guns the era offers. The statstable rows carry HMW's h2_* guns as well, and a
// bot with a gun that is not loaded spawns without a weapon.
mwx_bots_era_guns( list )
{
	allowed = [];
	foreach ( cls in ["assault", "smg", "lmg", "sniper", "shotgun", "marksman"] )
	{
		refs = scripts\mp\mwx_era::list( "guns_primary_" + cls );
		foreach ( ref in refs )
			allowed[ref] = 1;
	}
	foreach ( cls in ["pistol", "launcher", "melee", "shotgun", "special"] )
	{
		refs = scripts\mp\mwx_era::list( "guns_secondary_" + cls );
		foreach ( ref in refs )
			allowed[ref] = 1;
	}

	kept = [];
	foreach ( ref in list )
	{
		if ( isdefined( allowed[ref] ) )
			kept[kept.size] = ref;
	}

	return kept;
}

mwx_bots_log( line )
{
	print( line );
	logprint( line );
}
