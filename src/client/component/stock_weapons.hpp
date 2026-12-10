#pragma once
#include "game/game.hpp"

#include <string>

namespace stock_weapons
{
	using hash_fn = unsigned int (*)(const char*);

	// Detects the cell hash used by a string table (nullptr when none matches).
	hash_fn find_hash(const game::StringTable* table);

	// WEAPONS-1/QUEUE-19: the refs this client adds to the Create-a-Class (the MWR DLC/CoD4
	// guns, the MWR melee set and the five unreleased HMW DLC guns). The playerdata Weapon
	// enum extension gives a slot only to these (ddl_weapon_enum.cpp).
	bool in_cac_scope(const std::string& ref);

	// Appends the stock MWR (h1_*) weapon rows to HMW's weapon tables
	// (mp/statstable.csv, mp/customweapons.csv) for the weapons whose files are
	// loaded. Returns the table to use (the original when nothing is added).
	game::StringTable* patch(game::StringTable* original);

	// PT-FIX-3: gives the camotable rows of the loot camos their statstable GUID (the CAC camo
	// tabs filter by it). Call after the override replaced the table.
	game::StringTable* patch_camo_table(game::StringTable* table);
}
