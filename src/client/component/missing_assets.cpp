#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "missing_assets.hpp"
#include "console.hpp"
#include "game/game.hpp"

#include <utils/io.hpp>

#include <mutex>
#include <set>
#include <string>

namespace missing_assets
{
	namespace
	{
		std::mutex mutex;
		std::set<std::string> seen;
		int misses = 0;
		std::string last_miss;
		// the post_unpack reset can run before the test-mode dvar exists, so the first note also
		// starts a fresh log (otherwise a run's misses are appended to the previous run's)
		bool log_started = false;

		bool test_mode()
		{
			const auto* dvar = game::Dvar_FindVar("mwx_test_mode");
			return dvar && dvar->current.enabled;
		}

		std::string line_for(game::XAssetType type, const char* name)
		{
			const auto* type_name = (type >= 0 && type < game::ASSET_TYPE_COUNT) ? game::g_assetNames[type] : "?";
			return std::string(type_name) + "," + (name ? name : "");
		}
	}

	bool enabled()
	{
		return test_mode();
	}

	void note(game::XAssetType type, const char* name)
	{
		std::lock_guard<std::mutex> _0(mutex);
		const auto line = line_for(type, name);
		if (!seen.insert(line).second)
		{
			return;
		}
		++misses;
		last_miss = line;
		utils::io::write_file("mwx-logs/missing-assets.log", line + "\n", log_started);
		log_started = true;
		console::warn("missing asset (default fallback): %s\n", line.data());
	}

	int count()
	{
		std::lock_guard<std::mutex> _0(mutex);
		return misses;
	}

	const std::string& last()
	{
		std::lock_guard<std::mutex> _0(mutex);
		return last_miss;
	}

	void reset()
	{
		std::lock_guard<std::mutex> _0(mutex);
		seen.clear();
		misses = 0;
		last_miss.clear();
		utils::io::write_file("mwx-logs/missing-assets.log", "", false);
		log_started = true;
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (!game::environment::is_mp())
			{
				return;
			}

			// a test-mode run starts with an empty log (the file is the proof for a removal)
			if (test_mode())
			{
				reset();
				console::info("missing assets: logging default-asset fallbacks to mwx-logs/missing-assets.log\n");
			}
		}
	};
}

REGISTER_COMPONENT(missing_assets::component)
