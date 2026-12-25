#pragma once
#include "game/game.hpp"


namespace armies
{
	// MWX: the WaW armies of the 23 WaW ports (SIDE-DAY2 item 2) and the AW soldiers of the 30 AW
	// ports (DAY3-SIDE item 2).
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

	// the zone's own table behind a patched costume table (any other table: itself)
	const game::StringTable* original_stringtable(const game::StringTable* table);

	// The environment the 23 WaW ports and the 30 AW ports answer for `getmapcustom("environment")`
	// (`waw_pacific` / `waw_europe` / `aw_soldiers`), so the costume rows above only match on those
	// maps (a stock map keeps its own environment and its own bodies). nullptr for every other map.
	const char* environment_for_map(const char* mapname);

	// CLEAN-NIGHT step 2.1 (23 Dec 2026): WaW is parked behind one switch, default off. The WORLD AT
	// WAR tab (data\mwx\ui_scripts\waw_maps reads the same dvar), the mp_waw_* entries of
	// mwx_usermaps and their arenas all ask here. The code stays; `mwx_waw_maps 1` brings it back.
	bool waw_maps_enabled();

	// "marines_waw"/"japanese"/"russian"/"german" -> the army key used in the model names ("usa",
	// "jap", "rus", "ger"), "atlas"/"sentinel" for the AW armies, or nullptr when the faction is not
	// one of ours. For the GSC log line.
	const char* army_for_faction(const char* faction);
}
