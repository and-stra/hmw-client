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

namespace era_classes
{
	namespace
	{
		// the engine's mpdata blob (patches.cpp names it); the classes live in it
		constexpr const char* mpdata = "h2mdta";

		std::string g_last_era = era::hmw;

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

		// mirrors bdStorage::get_user_file_path: era hmw = the live file, every other era its own
		if (era == era::hmw)
		{
			return dir + "/" + mpdata;
		}

		return dir + "/era_" + era + "/" + mpdata;
	}

	void apply(const std::string& previous, const std::string& next)
	{
		// NOTHING is copied here (v15 point 1): the engine reads and writes the era's own file
		// (bdStorage::get_user_file_path), the live files stay era hmw's. This only reports.
		const auto path = era_profile(next);
		if (path.empty())
		{
			console::warn("era: classes: no players2 profile folder, the engine keeps its own path\n");
			return;
		}

		size_t size = 0;
		if (file_size(path, &size))
		{
			console::info("era: classes: \"%s\" uses %s (%zu B)\n", next.c_str(), path.c_str(), size);
		}
		else
		{
			console::info("era: classes: \"%s\" has no profile yet - it starts with the era's presets "
				"(%s), era \"%s\" keeps %s\n",
				next.c_str(), path.c_str(), previous.c_str(), era_profile(previous).c_str());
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

		std::string line = utils::string::va("[era] classes: era \"%s\" uses \"%s\"", era::current().c_str(),
			era_profile(era::current()).c_str());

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

			// a game started with +set mwx_era mwr uses that era's profile from the first frame
			g_last_era = era::current();
			apply(era::hmw, era::current());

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
