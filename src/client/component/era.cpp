#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"
#include "command.hpp"
#include "dvars.hpp"
#include "era.hpp"
#include "era_zones.hpp"
#include "scheduler.hpp"
#include "ui_scripting.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/flags.hpp>
#include <utils/io.hpp>
#include <utils/nt.hpp>
#include <utils/string.hpp>
#include <utils/concurrency.hpp>

#include <algorithm>
#include <map>
#include <memory>

// ERA-SPLIT frame (E1, 24 Dec 2026). Owner: MAIN (F:\hmw-client-era, branch era-split).
//
// One table (data\mwx\eras.json joined with data\mwx\eras\*.json), one dvar (mwx_era) and the
// lookup filter the run-time switch needs: a name that both layers have (stock MWR and HMW's) is
// answered by the copy of the current era. Nothing is unloaded at a switch.
namespace era
{
	namespace
	{
		struct era_state
		{
			std::string name;
			std::string prefix; // "mwr/": the era's own copy in our zone
			std::unordered_set<std::string> lua;
			std::unordered_set<std::string> gsc;
			std::unordered_set<std::string> tables;
		};

		// The whole joined table and the per-era lists, rebuilt by reload(). The era_state objects
		// never move once published: old ones are kept in the garbage list so a lookup that races a
		// reload can never read freed memory.
		nlohmann::json g_table;
		std::string g_path;
		std::atomic<bool> g_loaded{false};

		std::mutex g_mutex;
		std::vector<std::unique_ptr<era_state>> g_states;
		std::vector<std::unique_ptr<era_state>> g_garbage;
		std::atomic<const era_state*> g_current{nullptr};

		utils::concurrency::container<std::map<int, std::function<void(const std::string&)>>> g_callbacks;
		std::atomic<int> g_next_token{1};

		game::dvar_t* g_dvar = nullptr;
		std::atomic<bool> g_applying_dvar{false};

		// post_load runs before the game is unpacked: console::print jumps through the game's printf,
		// which is still protected there (execute fault at 0x0). Everything load() has to say waits
		// here until post_unpack flushes it.
		struct pending_line
		{
			int type;
			std::string text;
		};

		std::atomic<bool> g_log_ready{false};
		std::vector<pending_line> g_pending;

		std::atomic<int> g_filter_hits{0};
		std::atomic<int> g_copy_misses{0};

		void log_line(const int type, std::string text)
		{
			if (g_log_ready)
			{
				console::print(type, "%s", text.c_str());
				return;
			}

			g_pending.push_back({type, std::move(text)});
		}

		std::string to_lower(std::string value)
		{
			std::transform(value.begin(), value.end(), value.begin(),
				[](const unsigned char c) { return static_cast<char>(std::tolower(c)); });
			return value;
		}

		// Objects merge key by key; arrays and scalars replace. A fragment only overrides what it
		// names, so the other workers never have to repeat the frame's fields.
		void merge(nlohmann::json& into, const nlohmann::json& from)
		{
			if (!into.is_object() || !from.is_object())
			{
				into = from;
				return;
			}

			for (const auto& [key, value] : from.items())
			{
				if (into.contains(key) && into[key].is_object() && value.is_object())
				{
					merge(into[key], value);
				}
				else
				{
					into[key] = value;
				}
			}
		}

		std::string data_folder()
		{
			static const std::string folder = (utils::nt::library{}.get_folder() / "mwx").string();
			return folder;
		}

		bool read_json(const std::string& path, nlohmann::json& out)
		{
			std::string buffer;
			if (!utils::io::read_file(path, &buffer) || buffer.empty())
			{
				return false;
			}

			auto parsed = nlohmann::json::parse(buffer, nullptr, false);
			if (parsed.is_discarded() || !parsed.is_object())
			{
				log_line(console::con_type_error, "era: " + path + " is not a json object");
				return false;
			}

			out = std::move(parsed);
			return true;
		}

		// A fragment is {"mwr": {...}} or {"eras": {"mwr": {...}}}; anything else merges into the
		// root (e.g. a fragment that only sets "frame").
		void merge_fragment(nlohmann::json& table, const nlohmann::json& fragment)
		{
			for (const auto& [key, value] : fragment.items())
			{
				if (key == "eras" && value.is_object())
				{
					merge(table["eras"], value);
					continue;
				}

				if (value.is_object() && (key == hmw || key == mwr || key == mw2))
				{
					merge(table["eras"][key], value);
					continue;
				}

				merge(table[key], value);
			}
		}

		void add_names(std::unordered_set<std::string>& set, const nlohmann::json& value)
		{
			if (value.is_string())
			{
				set.insert(to_lower(value.get<std::string>()));
			}
			else if (value.is_array())
			{
				for (const auto& entry : value)
				{
					if (entry.is_string())
					{
						set.insert(to_lower(entry.get<std::string>()));
					}
				}
			}
		}

		std::unique_ptr<era_state> build_state(const std::string& name, const nlohmann::json& data)
		{
			auto state = std::make_unique<era_state>();
			state->name = name;
			state->prefix = name + "/";

			if (name == hmw || !data.is_object())
			{
				// today's behaviour: nothing skipped, every lookup plain
				return state;
			}

			if (data.contains("lua_skip")) add_names(state->lua, data["lua_skip"]);
			if (data.contains("gsc_skip")) add_names(state->gsc, data["gsc_skip"]);

			if (data.contains("tables"))
			{
				const auto& tables = data["tables"];
				if (tables.is_object())
				{
					for (const auto& [table, source] : tables.items())
					{
						// a table entry names the copy the era answers with; only a table that
						// really has its own copy is filtered
						if (source.is_string() && to_lower(source.get<std::string>()) == "stock")
						{
							state->tables.insert(to_lower(table));
						}
					}
				}
				else
				{
					add_names(state->tables, tables);
				}
			}

			return state;
		}

		const era_state* find_state(const std::string& name)
		{
			std::lock_guard _0(g_mutex);
			for (const auto& state : g_states)
			{
				if (state->name == name)
				{
					return state.get();
				}
			}
			return nullptr;
		}

		void notify(const std::string& name)
		{
			// the Lua side: MWXEra.OnChange subscribers (generated ui_scripts\era). Never while LUI
			// is (re)loading - Engine.* from a chunk crashed at 0x1400BCB13.
			if (ui_scripting::lui_running() && !ui_scripting::is_loading())
			{
				std::string error;
				if (!ui_scripting::eval(
					"if MWXEra_Changed then MWXEra_Changed(\""s + name + "\") end", nullptr, &error))
				{
					console::warn("era: the Lua change callback failed: %s\n", error.c_str());
				}
			}

			std::vector<std::function<void(const std::string&)>> callbacks;
			g_callbacks.access([&](std::map<int, std::function<void(const std::string&)>>& map)
			{
				for (const auto& [token, callback] : map)
				{
					callbacks.push_back(callback);
				}
			});

			for (const auto& callback : callbacks)
			{
				try
				{
					callback(name);
				}
				catch (const std::exception& e)
				{
					console::error("era: a change callback failed: %s\n", e.what());
				}
			}
		}

		// The era the player left the game in; mw2 on the first start. Era hmw is out of the menu since
		// 25 Dec 2026 (user: only MWR and MW2 for now) and starts with +set mwx_era hmw only.
		const char* last_era_file = "players2/mwx_last_era.txt";

		bool remembers_era()
		{
			// a test client or player 2 must not change what the player finds at the next start
			return !game::environment::is_dedi() && !utils::flags::has_flag("mwx-test") &&
				!utils::flags::has_flag("ss_role");
		}

		std::string start_era()
		{
			// +set mwx_era X, read here because the zones of the start need it before a dvar exists
			const std::string line = GetCommandLineA();
			for (const auto* key : {"+set mwx_era ", "+set\" \"mwx_era\" \"", "\"+set\" \"mwx_era\" "})
			{
				if (const auto at = line.find(key); at != std::string::npos)
				{
					const auto from = at + std::strlen(key);
					const auto name = line.substr(from, line.find_first_of(" \"", from) - from);
					if (valid(name))
					{
						return name;
					}
				}
			}

			if (game::environment::is_dedi())
			{
				return hmw;
			}

			std::string name;
			if (remembers_era() && utils::io::read_file(last_era_file, &name) && valid(name) && name != hmw)
			{
				return name;
			}
			return mw2;
		}

		bool load()
		{
			const auto base = data_folder() + "/eras.json";
			nlohmann::json table;
			table["eras"] = nlohmann::json::object();
			for (const auto* name : all)
			{
				table["eras"][name] = nlohmann::json::object();
			}

			if (!read_json(base, table))
			{
				log_line(console::con_type_error,
					"era: " + base + " is missing or unreadable; every era stays hmw");
				return false;
			}

			if (!table.contains("eras") || !table["eras"].is_object())
			{
				log_line(console::con_type_error,
					"era: " + base + " has no \"eras\" object; every era stays hmw");
				return false;
			}

			// the fragments override the frame's own fields: a fragment only names what it changes
			nlohmann::json fragments;
			fragments["eras"] = nlohmann::json::object();

			const auto fragment_folder = data_folder() + "/eras";
			std::vector<std::string> files;
			std::error_code error;
			for (const auto& entry : std::filesystem::directory_iterator(fragment_folder, error))
			{
				if (entry.is_regular_file() && entry.path().extension() == ".json")
				{
					files.push_back(entry.path().string());
				}
			}
			std::sort(files.begin(), files.end());

			for (const auto& file : files)
			{
				nlohmann::json fragment;
				if (!read_json(file, fragment))
				{
					log_line(console::con_type_warning, "era: fragment " + file + " skipped");
					continue;
				}
				merge_fragment(fragments, fragment);
			}

			for (const auto* name : all)
			{
				if (fragments["eras"].contains(name))
				{
					merge(table["eras"][name], fragments["eras"][name]);
				}
			}

			std::vector<std::unique_ptr<era_state>> states;
			for (const auto* name : all)
			{
				states.push_back(build_state(name, table["eras"][name]));
			}

			{
				std::lock_guard _0(g_mutex);
				g_garbage.insert(g_garbage.end(),
					std::make_move_iterator(g_states.begin()), std::make_move_iterator(g_states.end()));
				g_states = std::move(states);
				g_table = std::move(table);
				g_path = base;
			}

			// after a reload the current era must point at its new state (the old one is kept alive
			// in the garbage list, so a racing lookup stays safe but stale)
			// the first load: the era of this start, so that its zones - and only those - load
			const std::string current_name = g_current.load() ? current() : start_era();
			if (const auto* state = find_state(current_name))
			{
				g_current = state;
			}
			else if (const auto* state = find_state(hmw))
			{
				g_current = state;
			}

			g_loaded = true;

			log_line(console::con_type_info, "era: " + base + " loaded (" + std::to_string(count) +
				" era(s), current \"" + current() + "\")");
			for (const auto* name : all)
			{
				const auto& data = era::data(name);
				log_line(console::con_type_info, "era: " + std::string(name) + ": lua_skip " +
					std::to_string(data.value("lua_skip", nlohmann::json::array()).size()) +
					", gsc_skip " + std::to_string(data.value("gsc_skip", nlohmann::json::array()).size()) +
					", tables " + std::to_string(data.contains("tables") && data["tables"].is_object()
						? data["tables"].size() : 0));
			}

			return true;
		}

		const std::unordered_set<std::string>* list_for(const era_state& state, const std::string& kind)
		{
			if (kind == "lua")
			{
				return &state.lua;
			}
			if (kind == "gsc" || kind == "scriptfile")
			{
				return &state.gsc;
			}
			if (kind == "table" || kind == "stringtable")
			{
				return &state.tables;
			}
			return nullptr;
		}

		// ERA-SPLIT: the era changes at run time - the menu Lua is reloaded behind the picture (the
		// LUI restart we know from vid_restart, without the renderer restart); no zone is unloaded.
		// Only in the frontend: in a match the era is read at the next start anyway (GSC loads per
		// match) and a LUI restart there would be wrong.
		std::atomic<bool> g_switching = false;

		void reload_menu_soon()
		{
			if (game::environment::is_dedi())
			{
				return;
			}

			g_switching = true;
			scheduler::once([]()
			{
				if (!ui_scripting::lui_running() || ui_scripting::is_loading())
				{
					g_switching = false;
					console::info("[era] no menu to reload (LUI is not running)\n");
					return;
				}

				if (game::CL_IsCgameInitialized() && !game::VirtualLobby_Loaded())
				{
					g_switching = false;
					console::info("[era] in a match: the menu takes the era at the next start\n");
					return;
				}

				const auto start = game::Sys_Milliseconds();
				era_zones::apply(current(), [start]()
				{
					ui_scripting::restart([start]()
					{
						g_switching = false;
						scheduler::once([]
						{
							era_zones::allow_virtual_lobby();
						}, scheduler::pipeline::main, 1s);
						console::info("[era] the menu took the era in %i ms\n",
							game::Sys_Milliseconds() - start);
					});
				});
			}, scheduler::pipeline::main);
		}

		void on_dvar_changed(game::dvar_value* value)
		{
			if (!value || !value->string || !*value->string || g_applying_dvar)
			{
				return;
			}

			const std::string requested = value->string;
			if (!valid(requested) || requested == current())
			{
				return;
			}

			set(requested);
		}

		class component final : public component_interface
		{
		public:
			void post_load() override
			{
				// before the first zone loads: the lookup filter has to know the era. A dedicated
				// server loads zones too (its GSC and tables are the era's), so it reads the table
				// like a client; only the menu parts below are client-only.
				load();
			}

			void post_unpack() override
			{
				// the game is unpacked: what load() had to say can be printed now
				g_log_ready = true;
				for (const auto& line : g_pending)
				{
					console::print(line.type, "%s", line.text.c_str());
				}
				g_pending.clear();

				// a string dvar cannot be registered in post_unpack (MT_AllocIndex, script string)
				scheduler::once([]()
				{
					g_dvar = dvars::register_string("mwx_era", current().c_str(), game::DVAR_FLAG_NONE,
						"The era the game runs as: mwr | mw2 (hmw: tests only)");
					dvars::callback::on_new_value("mwx_era", on_dvar_changed);

					// the in-game check of the frame: era, where the table came from, how often the
					// lookup filter answered (era hmw: 0)
					command::add("mwx_era_status", []()
					{
						const auto line = utils::string::va(
							"[era] era \"%s\", table \"%s\" (%s), filter hits %i, skipped names without a copy %i\n",
							current().c_str(), path().c_str(), loaded() ? "loaded" : "missing", filter_hits(),
							copy_misses());
						console::print(console::con_type_info, "%s", line);
						// the machine-readable copy the hmw = no difference test reads
						utils::io::write_file("mwx-logs/era-status.txt", line);
					});

					// +set mwx_era mwr on the command line is applied before the dvar exists
					command::read_startup_variable("mwx_era");
					if (const auto* dvar = game::Dvar_FindVar("mwx_era");
						dvar && dvar->current.string && *dvar->current.string &&
						valid(dvar->current.string) && dvar->current.string != current())
					{
						set(dvar->current.string);
					}
				}, scheduler::pipeline::main);
			}
		};
	}

	bool valid(const std::string& name)
	{
		for (const auto* entry : all)
		{
			if (name == entry)
			{
				return true;
			}
		}
		return false;
	}

	bool switching()
	{
		return g_switching;
	}

	const std::string& current()
	{
		const auto* state = g_current.load();
		static const std::string fallback = hmw;
		return state ? state->name : fallback;
	}

	const nlohmann::json& table()
	{
		return g_table;
	}

	const nlohmann::json& data()
	{
		return data(current());
	}

	const nlohmann::json& data(const std::string& name)
	{
		static const nlohmann::json empty = nlohmann::json::object();
		if (!g_table.contains("eras") || !g_table["eras"].is_object() ||
			!g_table["eras"].contains(name))
		{
			return empty;
		}
		return g_table["eras"][name];
	}

	bool set(const std::string& name, const bool reload_menu)
	{
		if (!valid(name))
		{
			console::warn("era: \"%s\" is not an era (hmw | mwr | mw2)\n", name.c_str());
			return false;
		}

		const auto* state = find_state(name);
		if (!state)
		{
			console::error("era: \"%s\" has no data; the era stays \"%s\"\n", name.c_str(),
				current().c_str());
			return false;
		}

		const auto* previous = g_current.exchange(state);
		if (previous == state)
		{
			return true;
		}

		console::info("era: \"%s\" -> \"%s\"\n", previous ? previous->name.c_str() : hmw,
			name.c_str());

		if (g_dvar && (!g_dvar->current.string || g_dvar->current.string != name))
		{
			g_applying_dvar = true;
			game::Dvar_SetFromStringByNameFromSource("mwx_era", name.c_str(),
				game::DVAR_SOURCE_INTERNAL);
			g_applying_dvar = false;
		}

		if (remembers_era() && name != hmw)
		{
			utils::io::write_file(last_era_file, name, false);
		}

		notify(name);
		if (reload_menu)
		{
			reload_menu_soon();
		}
		return true;
	}

	int on_change(std::function<void(const std::string&)> callback)
	{
		const auto token = g_next_token++;
		g_callbacks.access([&](std::map<int, std::function<void(const std::string&)>>& map)
		{
			map[token] = std::move(callback);
		});
		return token;
	}

	void remove(const int token)
	{
		g_callbacks.access([&](std::map<int, std::function<void(const std::string&)>>& map)
		{
			map.erase(token);
		});
	}

	std::string lookup_name(const std::string& kind, const std::string& name)
	{
		const auto* state = g_current.load();
		if (!state || state->name == hmw || name.empty())
		{
			return {};
		}

		const auto key = to_lower(name);

		const auto* list = list_for(*state, kind);
		if (list)
		{
			return list->contains(key) ? state->prefix + name : std::string{};
		}

		// a rawfile can be a lua script or a table; the lookup only knows the asset type
		if (kind == "rawfile")
		{
			if (state->lua.contains(key) || state->tables.contains(key))
			{
				return state->prefix + name;
			}
		}

		return {};
	}

	bool overrides(const std::string& kind, const std::string& name)
	{
		return !lookup_name(kind, name).empty();
	}

	std::vector<std::string> skip_names(const std::string& kind)
	{
		std::vector<std::string> names;

		const auto* state = g_current.load();
		if (!state || state->name == hmw)
		{
			return names;
		}

		auto add = [&names](const std::unordered_set<std::string>& set)
		{
			names.insert(names.end(), set.begin(), set.end());
		};

		if (kind == "rawfile")
		{
			add(state->lua);
			add(state->tables);
		}
		else if (const auto* list = list_for(*state, kind))
		{
			add(*list);
		}

		return names;
	}

	bool reload()
	{
		return load();
	}

	std::string path()
	{
		return g_path;
	}

	bool loaded()
	{
		return g_loaded.load();
	}

	void note_filter_hit()
	{
		++g_filter_hits;
	}

	int filter_hits()
	{
		return g_filter_hits.load();
	}

	void note_copy_miss()
	{
		++g_copy_misses;
	}

	int copy_misses()
	{
		return g_copy_misses.load();
	}
}

REGISTER_COMPONENT(era::component)
