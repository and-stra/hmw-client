#pragma once

#include <string>

namespace arena
{
	// MWX (AWFIX): parse a usermap's .arena file into the engine's arena list. The stock hook reads
	// the arena of the map named in ui_mapname when the frontend loads its arena list, which is empty
	// before a map is picked, so a usermap's arena (factions, gametype list, description, image) was
	// never loaded. Called again when a usermap is opened for a map load.
	void load_usermap_arena(const std::string& map);
}