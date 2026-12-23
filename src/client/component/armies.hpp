#pragma once
#include "game/game.hpp"


namespace armies
{
	// MWX: the four WaW armies of the 23 WaW ports (SIDE-DAY2 item 2).
	//
	// MWR picks a player's 3P body, 3P head and 1P hands from mp/costumemodeltable.csv: every row
	// carries the groups the player must match (environment, side, weapon class, gender) and the
	// model columns (model = body/head, viewmodel = the hands). H1's own ghillie rows prove the
	// mechanism: category `gloves`, group3 `sniper`, viewmodel `viewhands_h1_sas_woodland_ghillie_mp_camo`.
	// The WaW armies are added the same way: category shirt = body, head = head, gloves = hands,
	// group1 = the map's environment (`waw_pacific` / `waw_europe`, answered by arena.cpp for the
	// 23 ports), group2 = the side, group3 = the weapon class (WaW's cqb -> MWR's shotgun,
	// WaW's rifle -> MWR's sniper).
	game::StringTable* patch_stringtable(game::StringTable* original);

	// The environment the 23 WaW ports answer for `getmapcustom("environment")`, so the costume
	// rows above only match on those maps (a stock map keeps its own environment and its own
	// bodies). nullptr for every other map.
	const char* environment_for_map(const char* mapname);

	// "marines_waw"/"japanese"/"russian"/"german" -> the army key used in the model names, or
	// nullptr when the faction is not a WaW army. For the GSC log line.
	const char* army_for_faction(const char* faction);
}
