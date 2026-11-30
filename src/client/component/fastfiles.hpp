#pragma once

#include "game/game.hpp"

namespace fastfiles
{
	bool exists(const std::string& zone, bool ignore_usermap = false);

	std::string get_current_fastfile();

	void enum_assets(const game::XAssetType type,
		const std::function<void(game::XAssetHeader)>& callback, const bool includeOverride);

	void close_fastfile_handles();

	const char* get_zone_name(const unsigned int index);

	// M6: release one loaded zone by name through the engine's own unload path (only that zone,
	// unlike XZoneInfo freeFlags which matches by flag). create_default = true replaces assets
	// that are still referenced with defaults instead of leaving dangling pointers.
	bool unload_zone(const char* name, bool create_default = true);

	// load one zone at runtime (same call the startup list uses; async, no sync threads)
	bool load_zone(const std::string& name, bool game = false);

	void set_usermap(const std::string& usermap);
	void clear_usermap();
	std::optional<std::string> get_current_usermap();
	bool usermap_exists(const std::string& name);
	bool is_stock_map(const std::string& name);

	void enum_asset_entries(const game::XAssetType type, const std::function<void(game::XAssetEntry*)>& callback, bool include_override);
}
