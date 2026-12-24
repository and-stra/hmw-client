#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "era.hpp"
#include "era_classes.hpp"
#include "localized_strings.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/io.hpp>
#include <utils/string.hpp>

#include <atomic>

namespace era_classes
{
	namespace
	{
		// the engine's mpdata blob (patches.cpp names it); the classes live in it
		constexpr const char* mpdata = "h2mdta";

		std::string g_last_era = era::hmw;
		std::string g_loaded_era;   // "" = unknown: no successful read yet (3c point 2)
		std::atomic<int> g_access{static_cast<int>(access::read)};

		bool file_size(const std::string& path, size_t* size)
		{
			std::string data;
			if (!utils::io::file_exists(path) || !utils::io::read_file(path, &data))
			{
				return false;
			}

			*size = data.size();
			return true;
		}

		void append_log(const std::string& line)
		{
			static std::mutex mutex;
			const std::lock_guard lock(mutex);

			std::string existing;
			utils::io::read_file("mwx-logs/era-classes.log", &existing);
			if (existing.size() > 64 * 1024)
			{
				existing = existing.substr(existing.size() - 32 * 1024);
			}

			utils::io::write_file("mwx-logs/era-classes.log", existing + line + "\n", false);
		}
	}

	void set_access(const access mode)
	{
		g_access = static_cast<int>(mode);
	}

	access current_access()
	{
		return static_cast<access>(g_access.load());
	}

	const std::string& loaded_era()
	{
		return g_loaded_era;
	}

	void set_loaded_era(const std::string& era)
	{
		g_loaded_era = era;
	}

	// 3c point 3: once per session, before the first write of the live (era hmw) file, keep a copy -
	// three generations, so a bad save never leaves the user without his classes.
	void backup_live_file(const std::string& live)
	{
		static std::atomic_bool done{false};
		bool expected = false;
		if (!done.compare_exchange_strong(expected, true))
		{
			return;
		}

		if (!utils::io::file_exists(live))
		{
			return;
		}

		for (auto generation = 3; generation >= 1; --generation)
		{
			const auto from = generation == 1 ? live : live + utils::string::va(".bak%i", generation - 1);
			const auto to = live + utils::string::va(".bak%i", generation);
			if (utils::io::file_exists(from))
			{
				if (utils::io::file_exists(to))
				{
					utils::io::remove_file(to);
				}
				utils::io::move_file(from, to);
			}
		}

		console::info("[era] classes: kept a backup %s.bak1\n", live.c_str());
	}

	void log_access(const char* what, const std::string& path, const std::string& era, const size_t size)
	{
		const std::string line = utils::string::va("[era] classes: %s %s (era \"%s\", %zu B)", what,
			path.c_str(), era.c_str(), size);
		console::info("%s\n", line.c_str());
		append_log(line);
	}

	std::string profile_dir()
	{
		const std::string players2 = "players2";
		if (!utils::io::directory_exists(players2))
		{
			return {};
		}

		for (const auto& entry : utils::io::list_files(players2))
		{
			const auto dir = players2 + "/" + entry;
			if (!utils::io::directory_exists(dir))
			{
				continue;
			}

			if (utils::io::file_exists(dir + "/" + mpdata))
			{
				return dir;
			}
		}

		// a fresh install has no blob yet: the engine's regular path is the fallback
		return players2 + "/user";
	}

	std::string era_profile(const std::string& era)
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			return {};
		}

		// era hmw = the live file, every other era its own
		if (era == era::hmw)
		{
			return dir + "/" + mpdata;
		}

		return dir + "/era_" + era + "/" + mpdata;
	}

	// v16 point 1: READS follow the era the game runs as (that is how its classes get in), WRITES
	// follow the era whose blob is in memory (that is whose classes must be saved).
	std::string mpdata_path()
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			return {};
		}

		if (current_access() == access::write)
		{
			// 3c point 2: a write may only go to the file whose blob was READ last. Before any read the
			// era is unknown - then nothing is written into an existing profile; the one exception is a
			// fresh install (era hmw, no live file yet) which must be able to create its first profile.
			if (g_loaded_era.empty())
			{
				const auto live = dir + "/" + mpdata;
				if (era::current() == era::hmw && !utils::io::file_exists(live))
				{
					console::info("[era] classes: first profile of a fresh install -> %s\n", live.c_str());
					return live;
				}

				console::warn("[era] classes: write refused - no successful read of a profile yet "
					"(memory era unknown)\n");
				append_log("[era] classes: write refused, memory era unknown");
				return {};
			}

			const auto path = era_profile(g_loaded_era);
			if (g_loaded_era == era::hmw)
			{
				backup_live_file(path);
			}
			return path;
		}

		const auto era = era::current();
		if (era != era::hmw)
		{
			std::string era_path = dir;
			era_path += "/era_";
			era_path += era;
			era_path += "/";
			if (!utils::io::directory_exists(era_path))
			{
				// an empty folder: the engine writes a fresh profile there (the era's presets), it is
				// never seeded from the live file - that would copy another era's classes in
				utils::io::create_directory(era_path);
				console::info("[era] classes: %s starts with its own profile (no copy of era hmw)\n",
					era_path.c_str());
			}

			return era_path + mpdata;
		}

		return dir + "/" + mpdata;
	}

	void apply(const std::string& previous, const std::string& next)
	{
		// NOTHING is copied here: the engine reads and writes the era's own file (mpdata_path), the
		// live files stay era hmw's. This only reports.
		const auto path = era_profile(next);
		if (path.empty())
		{
			console::warn("era: classes: no players2 profile folder, the engine keeps its own path\n");
			return;
		}

		size_t size = 0;
		if (file_size(path, &size))
		{
			console::info("era: classes: \"%s\" uses %s (%zu B), memory still holds \"%s\"\n",
				next.c_str(), path.c_str(), size, g_loaded_era.c_str());
		}
		else
		{
			console::info("era: classes: \"%s\" has no profile yet - it starts with the era's presets "
				"(%s), memory still holds \"%s\"\n",
				next.c_str(), path.c_str(), g_loaded_era.c_str());
		}

		g_last_era = next;
	}

	void status()
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			console::print(console::con_type_info, "[era] classes: no players2 profile folder\n");
			return;
		}

		std::string line = utils::string::va(
			"[era] classes: era \"%s\", memory \"%s\", writes go to \"%s\"", era::current().c_str(),
			g_loaded_era.c_str(), era_profile(g_loaded_era).c_str());

		for (const auto* name : era::all)
		{
			size_t size = 0;
			const auto path = era_profile(name);
			if (file_size(path, &size))
			{
				line += utils::string::va(", %s %zu B", name, size);
			}
			else
			{
				line += utils::string::va(", %s -", name);
			}
		}

		line += "\n";
		console::print(console::con_type_info, "%s", line.c_str());
		utils::io::write_file("mwx-logs/era-classes.txt", line);
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// the era UI's own strings: registered here, not only from Lua (game:addlocalizedstring is
			// invisible to tools\zone-check\zone_check.py refs, which then reports a raw key in the UI)
			localized_strings::override("MWX_ERA_HELP", "ERA");
			localized_strings::override("MWX_ERA_LAN", "LAN GAME");
			localized_strings::override("MWX_ERA_LAN_DESC", "Join a game on this network (system link)");
			localized_strings::override("MWX_ERA_NO_MAPS", "No map of this game is installed");
			// survival-proto (behind mwx_survival 0) hints this when a player downs the chopper; the
			// reference lint reports an unregistered key as a raw string in the UI, so it lives here
			localized_strings::override("MWX_SURV_CHOPPER_DOWN", "Chopper down! +250");

			// a game started with +set mwx_era mwr: the first profile read is that era's, so memory is
			// that era from the start
			g_last_era = era::current();
			g_loaded_era = era::current();

			era::on_change([](const std::string& next)
			{
				apply(g_last_era, next);
			});

			command::add("mwx_era_classes", []()
			{
				status();
			});
		}
	};
}

REGISTER_COMPONENT(era_classes::component)
