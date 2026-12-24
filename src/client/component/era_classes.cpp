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
		// the engine's two profile blobs (patches.cpp renames its own names to these)
		constexpr const char* profile_files[] = {"h2mdta", "h2mcdta"};

		std::string g_last_era = era::hmw;

		bool ends_with(const std::string& value, const std::string& suffix)
		{
			return value.size() >= suffix.size() &&
				value.compare(value.size() - suffix.size(), suffix.size(), suffix) == 0;
		}

		// tmp + rename: a crash must never leave half a profile behind
		bool write_atomic(const std::string& path, const std::string& data)
		{
			const auto tmp = path + ".tmp";
			if (!utils::io::write_file(tmp, data, false))
			{
				console::error("era: classes: cannot write %s\n", tmp.c_str());
				return false;
			}

			if (utils::io::file_exists(path))
			{
				utils::io::remove_file(path);
			}

			if (!utils::io::move_file(tmp, path))
			{
				console::error("era: classes: cannot rename %s -> %s\n", tmp.c_str(), path.c_str());
				return false;
			}

			return true;
		}

		bool copy_file(const std::string& from, const std::string& to)
		{
			if (!utils::io::file_exists(from))
			{
				return false;
			}

			std::string data;
			if (!utils::io::read_file(from, &data))
			{
				console::error("era: classes: cannot read %s\n", from.c_str());
				return false;
			}

			return write_atomic(to, data);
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

			if (utils::io::file_exists(dir + "/h2mdta"))
			{
				return dir;
			}
		}

		// a fresh install has no blob yet: the engine's regular path is the fallback
		return players2 + "/user";
	}

	std::string era_file(const std::string& era, const char* file)
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			return {};
		}

		return dir + "/era_" + era + "." + file;
	}

	void apply(const std::string& previous, const std::string& next)
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			console::warn("era: classes: no players2 profile folder, classes stay as they are\n");
			return;
		}

		if (!utils::io::directory_exists(dir))
		{
			utils::io::create_directory(dir);
		}

		// 1. keep the classes of the era we leave (era hmw included: that is the user's own file)
		auto saved = 0;
		for (const auto* file : profile_files)
		{
			if (copy_file(dir + "/" + file, era_file(previous, file)))
			{
				++saved;
			}
		}

		// 2. load the era we enter, when it has its own classes
		auto loaded = 0;
		for (const auto* file : profile_files)
		{
			const auto source = era_file(next, file);
			if (utils::io::file_exists(source) && copy_file(source, dir + "/" + file))
			{
				++loaded;
			}
		}

		console::info("era: classes: \"%s\" saved (%i file(s)), \"%s\" loaded (%i file(s)) in %s\n",
			previous.c_str(), saved, next.c_str(), loaded, dir.c_str());

		if (loaded == 0)
		{
			console::info("era: classes: \"%s\" has no classes yet, it starts from \"%s\"\n",
				next.c_str(), previous.c_str());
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

		std::string line = utils::string::va("[era] classes: profile \"%s\", era \"%s\"", dir.c_str(),
			era::current().c_str());

		for (const auto* file : profile_files)
		{
			for (const auto* name : era::all)
			{
				const auto path = era_file(name, file);
				if (utils::io::file_exists(path))
				{
					const auto data = utils::io::read_file(path);
					line += utils::string::va(", %s.%s %zu B", name, file, data.size());
				}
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

			// a game started with +set mwx_era mwr must load that era's classes as well
			const auto* dvar = game::Dvar_FindVar("mwx_era");
			if (dvar && dvar->current.string && *dvar->current.string &&
				era::valid(dvar->current.string) && dvar->current.string != era::hmw)
			{
				apply(era::hmw, dvar->current.string);
			}

			g_last_era = era::current();

			era::on_change([](const std::string& next)
			{
				// era::set already moved current(); g_last_era is the one we leave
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
