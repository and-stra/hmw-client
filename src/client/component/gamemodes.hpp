#pragma once
#include "game/game.hpp"

#include <string>

namespace gamemodes
{
	struct mode
	{
		const char* ref;
		const char* base;
		int hodgepodge;
		int madprops;
		const char* name;
		const char* desc;
	};

	// The virtual party game modes in one place.
	const mode* find(const std::string& ref);

	// Sets scr_game_hodgepodgeMode / scr_game_madprops / mwx_gamemode for a g_gametype value and,
	// for the party modes, the scr_<ref>_* rule dvars from H1's setupdvars() before the map loads
	// (war.gsc registers its watched dvars with these values).
	void apply_gametype(const char* gametype);

	// Appends the virtual refs to maps/mp/gametypes/_gametypes.txt.
	game::RawFile* patch_rawfile(game::RawFile* original);

	// Appends one row per virtual mode to mp/gameTypesTable.csv.
	game::StringTable* patch_stringtable(game::StringTable* original);

	// M6: forget the patched copies, so the next lookup rebuilds the whitelist and the gametype
	// table from the current mod manifest (mods::get_gametypes()).
	void invalidate();
}
