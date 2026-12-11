#pragma once
#include "game/game.hpp"

#include <string>

namespace missing_assets
{
	// PT-FIX-3 item 7 (hard rule): in test mode every asset lookup that falls back to a default
	// asset is a miss. The log is permanent (mwx-logs\missing-assets.log, truncated at startup),
	// the status RPC reports the count and a test fails when it is not 0.
	bool enabled();
	void note(game::XAssetType type, const char* name);
	int count();
	const std::string& last();
	void reset();
}
