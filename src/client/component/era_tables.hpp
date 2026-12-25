#pragma once
#include "game/game.hpp"

#include <string>

// The era's own string tables as loose files: data\mwx\eras\<era>\mp\<table>.csv answers the lookup of
// "mp/<table>.csv" while that era runs (only names the era lists under "tables" in eras.json). They are
// MWR's stock tables (dumped from eng_patch_code_post_gfx_mp), which HMW's zones replace under the same
// name, so no zone holds them any more once the game runs.
namespace era_tables
{
	// `like` = the table that would answer otherwise: it tells which cell hash the engine uses.
	// nullptr when the era has no such file.
	game::StringTable* find(const std::string& era, const std::string& name, const game::StringTable* like);
}
