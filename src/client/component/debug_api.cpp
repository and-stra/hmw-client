#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "debug_api.hpp"
#include "debug_server.hpp"
#include "dvars.hpp"
#include "fastfiles.hpp"
#include "fps.hpp"
#include "logfile.hpp"
#include "scheduler.hpp"
#include "scripting.hpp"
#include "test_mode.hpp"
#include "ui_debug.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"
#include "game/scripting/execution.hpp"
#include "game/scripting/script_value.hpp"

#include "component/gsc/script_extension.hpp"
#include "component/gsc/script_loading.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

#include <algorithm>
#include <cctype>
#include <cstdlib>

// MWX: implementation of the test interface RPC methods (see docs/guides/mcp.md and docs/guides/testing.md).
//
// Game state is read on the game's threads; the debug server hands the calls over with
// debug_server::run_on. GSC access goes through small helper functions in
// data/mwx/tests/_debug.gsc, which are only loaded when the interface is used (never in a
// normal match).

namespace debug_api
{
	namespace
	{
		using json = nlohmann::json;
		const auto process_start = std::chrono::steady_clock::now();

		// ---------------------------------------------------------------- events

		struct event_t
		{
			std::uint64_t id{};
			std::uint64_t time_ms{};
			std::string type;
			std::string source;
			json data{};
		};

		std::mutex events_mutex;
		std::deque<event_t> event_buffer;
		std::uint64_t next_event_id = 1;
		constexpr std::size_t max_events = 5000;

		std::uint64_t last_event_id()
		{
			std::lock_guard _(events_mutex);
			return next_event_id - 1;
		}

		json event_since(const std::uint64_t id, const std::string& type_filter, const int limit)
		{
			std::lock_guard _(events_mutex);

			json result = json::array();
			for (const auto& event : event_buffer)
			{
				if (event.id <= id)
				{
					continue;
				}

				if (!type_filter.empty() && event.type != type_filter)
				{
					continue;
				}

				result.emplace_back(json{{"id", event.id}, {"time_ms", event.time_ms}, {"type", event.type},
					{"source", event.source}, {"data", event.data}});

				if (limit > 0 && static_cast<int>(result.size()) >= limit)
				{
					break;
				}
			}

			return result;
		}

		std::uint64_t process_time_ms()
		{
			return std::chrono::duration_cast<std::chrono::milliseconds>(
				std::chrono::steady_clock::now() - process_start).count();
		}

		void event_from_gsc(const std::string& type, const std::string& source, const std::string& data)
		{
			json parsed{};
			if (!data.empty())
			{
				try
				{
					parsed = json::parse(data);
				}
				catch (...)
				{
					parsed = json{{"text", data}};
				}
			}

			push_event(type, source, std::move(parsed));
		}

		std::vector<std::string> split_fields(const std::string& line, const char separator)
		{
			std::vector<std::string> fields;
			std::string current;
			for (const auto c : line)
			{
				if (c == separator)
				{
					fields.push_back(current);
					current.clear();
				}
				else
				{
					current.push_back(c);
				}
			}
			fields.push_back(current);
			return fields;
		}

		// games_mp.log lines: K;attacker;client;team;name;victim;client;team;name;weapon;damage;mod;hitloc
		void parse_game_log(const std::string& line)
		{
			if (line.size() < 2 || line[1] != ';')
			{
				return;
			}

			const auto fields = split_fields(line, ';');
			const auto at = [&](const std::size_t index) -> std::string
			{
				if (index >= fields.size())
				{
					return {};
				}

				auto value = fields[index];
				while (!value.empty() && (value.back() == '\n' || value.back() == '\r' || value.back() == ' '))
				{
					value.pop_back();
				}
				return value;
			};

			switch (line[0])
			{
			case 'K':
				push_event("kill", "game", json{
					{"attacker", {{"id", at(1)}, {"num", at(2)}, {"team", at(3)}, {"name", at(4)}}},
					{"victim", {{"id", at(5)}, {"num", at(6)}, {"team", at(7)}, {"name", at(8)}}},
					{"weapon", at(9)}, {"damage", at(10)}, {"means_of_death", at(11)}, {"hit_location", at(12)}
				});
				break;
			case 'D':
				push_event("damage", "game", json{
					{"victim", {{"id", at(1)}, {"num", at(2)}, {"team", at(3)}, {"name", at(4)}}},
					{"attacker", {{"id", at(5)}, {"num", at(6)}, {"team", at(7)}, {"name", at(8)}}},
					{"weapon", at(9)}, {"damage", at(10)}, {"means_of_death", at(11)}, {"hit_location", at(12)}
				});
				break;
			case 'J':
				push_event("join", "game", json{{"id", at(1)}, {"num", at(2)}, {"name", at(3)}});
				break;
			case 'Q':
				push_event("quit", "game", json{{"id", at(1)}, {"num", at(2)}, {"name", at(3)}});
				break;
			default:
				break;
			}
		}

		std::string variable_value_string(const scripting::script_value& value)
		{
			try
			{
				return value.to_string();
			}
			catch (...)
			{
				return {};
			}
		}

		void on_script_notify(const std::string& name, const unsigned int entity,
			const std::vector<scripting::script_value>& arguments)
		{
			json data{};
			data["entity"] = entity;

			if (!arguments.empty())
			{
				json args = json::array();
				for (const auto& argument : arguments)
				{
					args.emplace_back(variable_value_string(argument));
				}
				data["arguments"] = std::move(args);
			}

			if (name == "game_ended")
			{
				data["winner"] = arguments.empty() ? "" : variable_value_string(arguments.front());
				push_event("match_end", "script", std::move(data));
				return;
			}

			if (name == "joined_team")
			{
				push_event("team_change", "script", std::move(data));
				return;
			}

			if (name == "spawned_player" || name == "spawned")
			{
				push_event("spawn", "script", std::move(data));
				return;
			}

			if (name == "connected" || name == "disconnect")
			{
				push_event(name == "connected" ? "connect" : "disconnect", "script", std::move(data));
			}
		}

		void on_console(const int type, const std::string& message)
		{
			auto text = message;
			while (!text.empty() && (text.back() == '\n' || text.back() == '\r'))
			{
				text.pop_back();
			}

			if (text.empty())
			{
				return;
			}

			const auto lower = utils::string::to_lower(text);

			// errors also go to a file: the debug server can be the thing that is stuck (N15)
			if (type == console::con_type_error || type == console::con_type_warning
				|| lower.find("error") != std::string::npos)
			{
				utils::io::write_file("mwx-logs/console-errors.log",
					std::format("{} {}\n", std::chrono::system_clock::now(), text), true);
			}

			// test results are printed as "[mwx-test] {json}"
			if (text.starts_with("[mwx-test] "))
			{
				json data{};
				try
				{
					data = json::parse(text.substr(11));
				}
				catch (...)
				{
					data = json{{"text", text}};
				}

				if (data.is_object() && data.contains("event"))
				{
					const auto event_name = data.value("event", "test");
					data.erase("event");
					push_event(event_name, "test", std::move(data));
				}
				else
				{
					push_event("test_log", "test", std::move(data));
				}
				return;
			}

			if (lower.find("script error") != std::string::npos || lower.find("script runtime error") != std::string::npos)
			{
				push_event("script_error", "console", json{{"text", text}});
				return;
			}

			if (type == console::con_type_error)
			{
				push_event("console_error", "console", json{{"text", text}});
			}
			else if (type == console::con_type_warning)
			{
				push_event("console_warning", "console", json{{"text", text}});
			}
		}

		// ---------------------------------------------------------------- game state

		std::string dvar_string(const char* name)
		{
			auto* dvar = game::Dvar_FindVar(name);
			if (!dvar)
			{
				return {};
			}

			const auto* value = game::Dvar_ValueToString(dvar, true, dvar->current);
			return value ? value : "";
		}

		int player_count()
		{
			const auto* clients = *game::svs_clients;
			if (!clients || !*game::svs_numclients)
			{
				return 0;
			}

			auto count = 0;
			const auto max = std::min(*game::svs_numclients, 32);
			for (auto i = 0; i < max; ++i)
			{
				if (clients[i].header.state >= 5)
				{
					++count;
				}
			}

			return count;
		}

		bool in_game()
		{
			return !game::environment::is_dedi() && game::CL_IsCgameInitialized() && !game::VirtualLobby_Loaded();
		}

		bool main_menu()
		{
			if (game::environment::is_dedi())
			{
				return false;
			}

			const auto vlobby = game::VirtualLobby_Loaded();
			const auto lui = *game::hks::lua_state != nullptr;
			const auto db_ready = game::Sys_IsDatabaseReady2();
			return !in_game() && (vlobby || game::Com_InFrontend() || (lui && db_ready));
		}

		bool server_running()
		{
			const auto* dvar = game::Dvar_FindVar("sv_running");
			return dvar && dvar->current.enabled;
		}

		// ---------------------------------------------------------------- GSC access

		std::mutex gsc_call_mutex;
		std::mutex gsc_result_mutex;
		std::vector<std::string> gsc_results;
		std::string gsc_error;

		std::unordered_map<std::string, unsigned int> gsc_scripts;

		// N15: runtime loads in two different matches of one process still corrupt the script
		// variable table (the second match's exit spins at 0x508201; one match with any number of
		// loads is clean). Until the cause is found, only the first match with a load may load.
		int runtime_load_matches = 0;
		bool runtime_load_this_match = false;

		void reset_gsc_state()
		{
			std::lock_guard _(gsc_call_mutex);
			gsc_scripts.clear();
			runtime_load_this_match = false;

			std::lock_guard _2(gsc_result_mutex);
			gsc_results.clear();
			gsc_error.clear();
		}

		// CLEAN-STATE L17 experiment (temporary): snapshot the script globals around a runtime load
		struct l17_region { std::uintptr_t start; std::size_t size; };
		constexpr l17_region l17_regions[] = {{0xAC80000, 0x10000}, {0xB100000, 0x6C0000}};
		std::vector<std::vector<std::uint8_t>> l17_snapshot()
		{
			std::vector<std::vector<std::uint8_t>> out;
			for (const auto& r : l17_regions)
			{
				const auto* p = reinterpret_cast<const std::uint8_t*>(r.start + game::base_address);
				out.emplace_back(p, p + r.size);
			}
			return out;
		}
		void l17_diff(const char* what, const std::vector<std::vector<std::uint8_t>>& before)
		{
			auto* f = std::fopen("F:\\hmw-workspace\\tmp\\clean-state\\l17-trace.log", "a");
			if (!f) return;
			std::fprintf(f, "== %s\n", what);
			int lines = 0;
			for (auto i = 0u; i < std::size(l17_regions); ++i)
			{
				const auto* now = reinterpret_cast<const std::uint8_t*>(l17_regions[i].start + game::base_address);
				std::size_t j = 0;
				const auto n = l17_regions[i].size;
				while (j < n)
				{
					if (now[j] == before[i][j]) { ++j; continue; }
					const auto start = j;
					while (j < n && (now[j] != before[i][j] || (j + 8 < n && std::memcmp(now + j, before[i].data() + j, 8) != 0))) ++j;
					if (lines++ < 600)
					{
						std::fprintf(f, "  game+0x%llX len %zu  old", static_cast<unsigned long long>(l17_regions[i].start + start), j - start);
						for (auto k = start; k < j && k < start + 16; ++k) std::fprintf(f, " %02X", before[i][k]);
						std::fprintf(f, "  new");
						for (auto k = start; k < j && k < start + 16; ++k) std::fprintf(f, " %02X", now[k]);
						std::fprintf(f, "\n");
					}
				}
			}
			std::fprintf(f, "  (%d ranges)\n", lines);
			std::fclose(f);
		}

		bool ensure_script_loaded(const std::string& script)
		{
			if (gsc_scripts.contains(script))
			{
				return true;
			}

			// N15: loaded with the level (the _debug helper in a test run) - no runtime load
			if (gsc::is_level_script(script) && scripting::script_function_table.contains(script))
			{
				gsc_scripts[script] = 1;
				return true;
			}

			if (!runtime_load_this_match)
			{
				if (runtime_load_matches > 0)
				{
					throw std::runtime_error("gsc_eval already loaded scripts in an earlier match of this process; "
						"restart the client (a second match with runtime loads hangs at its exit, backlog N15)");
				}
				runtime_load_matches++;
				runtime_load_this_match = true;
			}

			// Scr_LoadScript only knows scripts from fastfiles; ProcessScript (0x50E340) is the
			// engine path that runs our find_script hook (which compiles the file from disk) and
			// registers its functions in scripting::script_function_table.
			// The compiler context only exists between Scr_BeginLoadScripts/Scr_EndLoadScripts,
			// so a runtime load needs its own begin/end around it.
			// N15: begin/end_runtime_compile give the load its own compile arrays (script_loading.cpp);
			// gsc_eval removes file::function links first, the arrays cannot see other files.
			const auto* l17_env = std::getenv("MWX_L17_MODE");
			const auto l17_snap = l17_env && std::string(l17_env) == "4";
			std::vector<std::vector<std::uint8_t>> l17_before;
			if (l17_snap) l17_before = l17_snapshot();
			if (l17_snap)
			{
				if (auto* f = std::fopen("F:\\hmw-workspace\\tmp\\clean-state\\l17-trace.log", "a"))
				{
					for (const auto& r : {l17_region{0xAC80000, 0x10000}, l17_region{0xB100000, 0x20000}, l17_region{0xB7A0000, 0x20000}})
					{
						for (std::size_t o = 0; o + 4 <= r.size; o += 2)
						{
							const auto v = *reinterpret_cast<const std::uint16_t*>(r.start + o + game::base_address);
							if (v == 0x113) std::fprintf(f, "  word 0x113 at game+0x%llX (align %llu)\n", static_cast<unsigned long long>(r.start + o), static_cast<unsigned long long>(o % 8));
						}
					}
					std::fprintf(f, "  scrVarPub 0xB110080..:");
					for (auto o = 0x80u; o < 0x110u; o += 4) std::fprintf(f, " %X=%X", 0xB110000 + o, *reinterpret_cast<const std::uint32_t*>(0xB110000 + o + game::base_address));
					std::fprintf(f, "\n");
					std::fclose(f);
				}
			}
			gsc::begin_runtime_compile();
			// CLEAN-STATE L17 experiment (temporary): MWX_L17_MODE=3 skips the engine load (begin/end only)
			if (const auto* l17 = std::getenv("MWX_L17_MODE"); !(l17 && std::string(l17) == "3"))
			{
				utils::hook::invoke<void>(0x50E340_b, script.data());
			}
			if (l17_snap) l17_diff("after load, before end", l17_before);
			gsc::end_runtime_compile();
			if (l17_snap) l17_diff("after end", l17_before);

			if (!scripting::script_function_table.contains(script))
			{
				return false;
			}

			gsc_scripts[script] = 1;
			return true;
		}

		// Runs <script>::<function>() and returns the strings it passed to mwx_result().
		bool run_gsc_function(const std::string& script, const std::string& function, std::vector<std::string>* results)
		{
			std::lock_guard _(gsc_call_mutex);

			{
				std::lock_guard _2(gsc_result_mutex);
				gsc_results.clear();
				gsc_error.clear();
			}

			if (!ensure_script_loaded(script))
			{
				std::lock_guard _2(gsc_result_mutex);
				gsc_error = "could not load the script '" + script + "' (compile error? see the console)";
				return false;
			}

			// CLEAN-STATE L17 experiment (temporary): MWX_L17_MODE=1 loads the script but does not run it
			if (const auto* mode = std::getenv("MWX_L17_MODE"); mode && std::string(mode) == "1")
			{
				console::info("[l17] mode 1: %s loaded, not run\n", script.data());
				return true;
			}

			try
			{
				const scripting::entity level{*game::levelEntityId};
				scripting::call_script_function(level, script, function, {});
			}
			catch (const std::exception& e)
			{
				std::lock_guard _2(gsc_result_mutex);
				gsc_error = e.what();
				return false;
			}

			std::lock_guard _2(gsc_result_mutex);
			if (!gsc_error.empty())
			{
				if (results) *results = gsc_results;
				return false;
			}

			if (results) *results = gsc_results;
			return true;
		}

		std::string get_gsc_error()
		{
			std::lock_guard _(gsc_result_mutex);
			return gsc_error;
		}

		// The GSC helper functions read their parameters from these string dvars (registered in
		// scheduler::once below): GSC has no way to take a variable argument list from C++.
		void set_arg(const int index, const std::string& value)
		{
			const auto name = "mwx_debug_arg" + std::to_string(index);
			game::Dvar_SetFromStringByNameFromSource(name.data(), value.data(), game::DVAR_SOURCE_INTERNAL);
		}

		// turns "return X;" into "mwx_result(X);", everything else is used as a function body
		std::string transform_eval_code(const std::string& code)
		{
			auto trimmed = code;
			while (!trimmed.empty() && std::isspace(static_cast<unsigned char>(trimmed.front())))
			{
				trimmed.erase(trimmed.begin());
			}
			while (!trimmed.empty() && std::isspace(static_cast<unsigned char>(trimmed.back())))
			{
				trimmed.pop_back();
			}

			if (trimmed.starts_with("return "))
			{
				auto expression = trimmed.substr(7);
				if (!expression.empty() && expression.back() == ';')
				{
					expression.pop_back();
				}
				return "mwx_result(" + expression + ");";
			}

			return code;
		}

		// ---------------------------------------------------------------- input

		struct look_override_t
		{
			bool active = false;
			float pitch = 0.f;
			float yaw = 0.f;
			std::chrono::steady_clock::time_point until{};
		};

		look_override_t look_override;
		std::mutex look_mutex;

		void apply_look_override()
		{
			look_override_t copy{};
			{
				std::lock_guard _(look_mutex);
				if (!look_override.active)
				{
					return;
				}

				if (std::chrono::steady_clock::now() >= look_override.until)
				{
					look_override.active = false;
					return;
				}

				copy = look_override;
			}

			if (game::environment::is_dedi())
			{
				return;
			}

			auto* client = game::g_entities[0].client;
			if (client)
			{
				client->ps.viewangles[0] = copy.pitch;
				client->ps.viewangles[1] = copy.yaw;
			}

			if (*game::playerState)
			{
				(*game::playerState)->viewangles[0] = copy.pitch;
				(*game::playerState)->viewangles[1] = copy.yaw;
			}
		}

		std::string negate_command(const std::string& cmd)
		{
			if (!cmd.empty() && cmd.front() == '+')
			{
				return "-" + cmd.substr(1);
			}
			if (!cmd.empty() && cmd.front() == '-')
			{
				return "+" + cmd.substr(1);
			}
			return {};
		}

		// The key that is bound to `command` (-1 when there is none). Injected key events take the
		// same path as real keyboard input (CL_KeyEvent), so they also work without focus, while
		// Cbuf commands are only executed by the active client.
		int find_key_for_command(const std::string& command)
		{
			const auto binding = game::Key_GetBindingForCmd(command.data());
			if (!binding)
			{
				return -1;
			}

			for (auto i = 0; i < 256; ++i)
			{
				if (game::playerKeys[0].keys[i].binding == binding)
				{
					return i;
				}
			}

			return -1;
		}

		void send_key(const int key, const bool down)
		{
			utils::hook::invoke<void>(0x135A70_b, 0, key, down ? 1 : 0); // CL_KeyEvent
		}
	}

	// -------------------------------------------------------------------- events

	void push_event(const std::string& type, const std::string& source, json data)
	{
		{
			std::lock_guard _(events_mutex);
			event_t event{};
			event.id = next_event_id++;
			event.time_ms = process_time_ms();
			event.type = type;
			event.source = source;
			event.data = std::move(data);

			event_buffer.emplace_back(std::move(event));
			while (event_buffer.size() > max_events)
			{
				event_buffer.pop_front();
			}
		}
	}

	json events(const json& params)
	{
		const auto since = params.value("since", static_cast<std::uint64_t>(0));
		const auto type = params.value("type", "");
		const auto limit = params.value("limit", 0);

		return json{{"cursor", last_event_id()}, {"events", event_since(since, type, limit)}};
	}

	// -------------------------------------------------------------------- wait

	namespace
	{
		bool evaluate_condition(const json& params, const std::uint64_t cursor, json* details)
		{
			const auto state = params.value("state", "");
			const auto argument = params.value("value", params.value("name", ""));
			const auto timeout_ignored = params.value("timeout_s", 120);
			(void)timeout_ignored;

			if (state == "running")
			{
				*details = json{{"reached", true}};
				return true;
			}

			if (state == "main_menu")
			{
				*details = json{{"reached", main_menu()}};
				return main_menu();
			}

			if (state == "in_game")
			{
				*details = json{{"reached", in_game()}};
				return in_game();
			}

			if (state == "server_running")
			{
				*details = json{{"reached", server_running()}};
				return server_running();
			}

			if (state == "map_loaded")
			{
				const auto map = dvar_string("mapname");
				const auto loaded = !map.empty() && (game::environment::is_dedi() ? server_running() : (in_game() || game::CL_IsCgameInitialized()));
				const auto reached = loaded && (argument.empty() || map == argument);
				*details = json{{"reached", reached}, {"map", map}};
				return reached;
			}

			if (state == "player_count")
			{
				const auto wanted = params.value("count", 1);
				const auto clients = player_count();
				const auto reached = params.contains("op") && params["op"] == "==" ? clients == wanted : clients >= wanted;
				*details = json{{"reached", reached}, {"players", clients}};
				return reached;
			}

			if (state == "dvar")
			{
				const auto name = params.value("name", "");
				const auto value = dvar_string(name.data());
				const auto expected = params.value("value", "");
				*details = json{{"name", name}, {"value", value}};
				return value == expected;
			}

			if (state == "event")
			{
				const auto type = params.value("type", "");
				const auto filter = params.value("filter", "");
				const auto new_events = event_since(cursor, type, 100);
				for (const auto& event : new_events)
				{
					if (filter.empty())
					{
						*details = event;
						return true;
					}

					const auto text = event["data"].dump();
					if (text.find(filter) != std::string::npos)
					{
						*details = event;
						return true;
					}
				}

				*details = json{{"reached", false}, {"new_events", static_cast<int>(new_events.size())}};
				return false;
			}

			*details = json{{"error", "unknown wait state: " + state}};
			return false;
		}
	}

	json wait(const json& params)
	{
		const auto timeout = std::clamp(params.value("timeout_s", 120), 1, 3600);
		const auto start = std::chrono::steady_clock::now();
		const auto cursor = last_event_id();
		const auto is_menu_condition = params.value("state", "") == "menu_open";
		const auto menu_name = params.value("name", params.value("value", ""));

		while (std::chrono::steady_clock::now() - start < std::chrono::seconds(timeout))
		{
			json details{};
			bool reached = false;

			if (is_menu_condition)
			{
				const auto answer = debug_server::run_on([menu_name]
				{
					return json{{"reached", ui_debug::is_menu_open(menu_name)}};
				}, scheduler::pipeline::lui, 3000ms);

				reached = answer.value("reached", false);
				details = answer;
			}
			else
			{
				// the lambda outlives a timeout in run_on, so everything it uses is copied
				const auto answer = debug_server::run_on([params, cursor]
				{
					json inner{};
					const auto ok = evaluate_condition(params, cursor, &inner);
					return json{{"reached", ok}, {"details", inner}};
				}, scheduler::pipeline::main, 3000ms);

				if (answer.contains("error"))
				{
					return answer;
				}

				reached = answer.value("reached", false);
				details = answer.contains("details") ? answer["details"] : json::object();
			}

			if (reached)
			{
				const auto took = std::chrono::duration_cast<std::chrono::milliseconds>(
					std::chrono::steady_clock::now() - start).count();
				return json{{"reached", true}, {"state", params.value("state", "")}, {"waited_ms", took},
					{"details", details}};
			}

			if (details.contains("error"))
			{
				return json{{"error", details["error"]}};
			}

			std::this_thread::sleep_for(100ms);
		}

		return json{{"error", "timeout waiting for " + params.value("state", "")}};
	}

	// -------------------------------------------------------------------- players / entities

	json players()
	{
		std::vector<std::string> results;
		if (!run_gsc_function("mwx/tests/_debug", "mwx_debug_players", &results) || results.empty())
		{
			return json{{"error", get_gsc_error().empty() ? "could not read the players (is a server running?)" : get_gsc_error()}};
		}

		auto parsed = json::parse(results[0], nullptr, false);
		if (parsed.is_discarded())
		{
			return json{{"error", "bad answer from _debug.gsc"}, {"raw", results[0]}};
		}

		return json{{"players", parsed}};
	}

	// EVENING-FIX-14DEC (14 Dec): the match state the e2e runners need (team score, node count,
	// objective probes), read from the level-loaded _debug.gsc. A gsc_eval compiles a fresh
	// _eval_N script per process and failed on 3 of 4 runs (backlog: runtime gsc_eval load).
	json level_info()
	{
		std::vector<std::string> results;
		if (!run_gsc_function("mwx/tests/_debug", "mwx_debug_level", &results) || results.empty())
		{
			return json{{"error", get_gsc_error().empty() ? "could not read the level (is a map loaded?)" : get_gsc_error()}};
		}

		auto parsed = json::parse(results[0], nullptr, false);
		if (parsed.is_discarded())
		{
			return json{{"error", "bad answer from _debug.gsc"}, {"raw", results[0]}};
		}

		return parsed;
	}

	// item 12: does an asset exist and is it not the empty default? (manifest runtime checks)
	json asset_pool(const json& params)
	{
		const auto type = static_cast<game::XAssetType>(params.value("type",
			static_cast<int>(game::ASSET_TYPE_MATERIAL)));
		auto count = 0;
		fastfiles::enum_assets(type, [&count](game::XAssetHeader) { count++; }, true);
		return json{{"type", static_cast<int>(type)}, {"count", count}, {"size", game::g_poolSize[type]},
			{"pool", reinterpret_cast<uint64_t>(game::g_assetPool[type])},
			{"elem_size", game::DB_GetXAssetTypeSize(type)}};
	}

	// PT-FIX-3 follow-up: read raw memory (the engine's per-asset-type records) for the pool
	// reallocation work. Read-only, capped at 4 KB, and the caller is the local debug server.
	json read_memory(const json& params)
	{
		const auto address = params.value("address", static_cast<uint64_t>(0));
		const auto size = std::clamp(params.value("size", 256), 1, 4096);
		auto* p = reinterpret_cast<const uint8_t*>(address);
		MEMORY_BASIC_INFORMATION mbi{};
		if (VirtualQuery(p, &mbi, sizeof(mbi)) == 0 || mbi.State != MEM_COMMIT ||
			(mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD)) != 0)
		{
			return json{{"address", address}, {"base", game::base_address}, {"error", "not readable"}};
		}
		json bytes = json::array();
		for (auto i = 0; i < size; ++i) { bytes.emplace_back(p[i]); }
		return json{{"address", address}, {"base", game::base_address}, {"size", size}, {"bytes", bytes}};
	}

	// PT-FIX-3 follow-up: scan committed memory in [start, end) for 8-byte values == value. Used to
	// find every place the engine caches the material pool pointer (the per-asset-type records).
	json find_qword(const json& params)
	{
		const auto start = params.value("start", static_cast<uint64_t>(0x140000000));
		const auto end = params.value("end", static_cast<uint64_t>(0x160000000));
		const auto value = params.value("value", static_cast<uint64_t>(0));
		json hits = json::array();
		auto address = start;
		while (address < end && hits.size() < 200)
		{
			MEMORY_BASIC_INFORMATION mbi{};
			if (VirtualQuery(reinterpret_cast<const void*>(address), &mbi, sizeof(mbi)) == 0)
			{
				break;
			}
			const auto region_end = reinterpret_cast<uint64_t>(mbi.BaseAddress) + mbi.RegionSize;
			if (mbi.State == MEM_COMMIT && (mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD)) == 0)
			{
				auto* p = reinterpret_cast<const uint64_t*>(address);
				const auto n = (std::min<uint64_t>(region_end, end) - address) / 8;
				for (uint64_t i = 0; i < n; ++i)
				{
					if (p[i] == value) { hits.emplace_back(address + i * 8); if (hits.size() >= 200) break; }
				}
			}
			address = region_end;
		}
		return json{{"start", start}, {"end", end}, {"value", value}, {"hits", hits}};
	}

	json asset_exists(const json& params)
	{
		const auto name = params.value("name", "");
		if (name.empty())
		{
			return json{{"error", "name is required"}};
		}

		const auto type = static_cast<game::XAssetType>(params.value("type",
			static_cast<int>(game::ASSET_TYPE_WEAPON)));
		const auto exists = game::DB_XAssetExists(type, name.c_str()) != 0;
		const auto is_default = exists && game::DB_IsXAssetDefault(type, name.c_str()) != 0;
		return json{{"exists", exists}, {"default", is_default}};
	}

	json ddl_dump(const json& params)
	{
		const auto with_members = params.value("members", true);
		const auto only_enum = params.value("enum", "");

		game::DDLContext context{};
		const auto stats_source = game::LiveStorage_GetActiveStatsSource(0);
		if (!game::CL_PlayerData_GetDDLBuffer(&context, 0, 0, stats_source) || !context.def)
		{
			return json{{"error", "no playerdata ddl"}};
		}

		json defs = json::array();
		for (const game::DDLDef* def = context.def; def != nullptr; def = def->next)
		{
			json entry{};
			entry["name"] = def->name != nullptr ? def->name : "";
			entry["version"] = def->version;

			json structs = json::array();
			for (auto s = 0; s < def->structCount; ++s)
			{
				const auto& structure = def->structList[s];
				json sj{};
				sj["name"] = structure.name != nullptr ? structure.name : "";
				json members = json::array();
				if (with_members)
				{
					for (auto m = 0; m < structure.memberCount; ++m)
					{
						const auto& member = structure.members[m];
						json mj{};
						mj["name"] = member.name != nullptr ? member.name : "";
						mj["type"] = member.type;
						mj["array"] = member.arraySize;
						mj["bits"] = member.bitSize;
						mj["enum"] = member.type == game::DDL_ENUM_TYPE ? member.enumIndex : -1;
						members.push_back(std::move(mj));
					}
				}
				sj["members"] = std::move(members);
				structs.push_back(std::move(sj));
			}
			entry["structs"] = std::move(structs);

			json enums = json::array();
			for (auto e = 0; e < def->enumCount; ++e)
			{
				const auto& enumeration = def->enumList[e];
				const std::string enum_name = enumeration.name != nullptr ? enumeration.name : "";
				if (!only_enum.empty() && enum_name != only_enum)
				{
					continue;
				}
				json members = json::array();
				for (auto m = 0; m < enumeration.memberCount; ++m)
				{
					const auto* member = enumeration.members[m];
					members.push_back(member != nullptr ? member : "");
				}
				enums.push_back(json{{"name", enum_name}, {"members", std::move(members)},
					{"hash_count", enumeration.hashTable.count}, {"hash_max", enumeration.hashTable.max},
					{"hashes", [&enumeration]
					{
						json hashes = json::array();
						for (auto i = 0; i < enumeration.hashTable.max && i < 400; ++i)
						{
							const auto& entry = enumeration.hashTable.list[i];
							hashes.push_back(json::array({entry.hash, entry.index}));
						}
						return hashes;
					}()}});
			}
			entry["enums"] = std::move(enums);
			defs.push_back(std::move(entry));
		}

		return json{{"defs", std::move(defs)}};
	}

	json entities(const json& params)	{
		const auto classname = params.value("classname", "");
		const auto targetname = params.value("targetname", "");
		const auto limit = std::clamp(params.value("limit", 64), 1, 1024);
		const auto origin = params.contains("origin") && params["origin"].is_array() && params["origin"].size() == 3;

		set_arg(0, classname);
		set_arg(1, targetname);
		set_arg(2, std::to_string(limit));

		if (origin)
		{
			set_arg(3, utils::string::va("%f %f %f", params["origin"][0].get<double>(),
				params["origin"][1].get<double>(), params["origin"][2].get<double>()));
			set_arg(4, std::to_string(params.value("radius", 500.f)));
		}
		else
		{
			set_arg(3, "");
			set_arg(4, "0");
		}

		std::vector<std::string> results;
		if (!run_gsc_function("mwx/tests/_debug", "mwx_debug_entities", &results) || results.empty())
		{
			return json{{"error", get_gsc_error().empty() ? "could not read the entities" : get_gsc_error()}};
		}

		auto parsed = json::parse(results[0], nullptr, false);
		if (parsed.is_discarded())
		{
			return json{{"error", "bad answer from _debug.gsc"}, {"raw", results[0]}};
		}

		return json{{"entities", parsed}};
	}

	json model_bounds(const json& params)
	{
		// XModel asset bounds (midPoint/halfSize), for the Prop Hunt prop list generator:
		// the script side cannot read xmodel bounds (getentitymodelbounds returns 0 for script
		// models) and spawning hundreds of models just to look at them needs a map load per batch.
		auto bounds_of = [](const std::string& name) -> json
		{
			if (name.empty())
			{
				return json{{"error", "empty model name"}};
			}

			const auto asset = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL, name.data(), false);
			const auto* model = asset.model;
			if (model == nullptr)
			{
				return json{{"model", name}, {"loaded", false}};
			}

			const auto& b = model->bounds;
			return json{
				{"model", name},
				{"loaded", true},
				{"mins", {b.midPoint[0] - b.halfSize[0], b.midPoint[1] - b.halfSize[1], b.midPoint[2] - b.halfSize[2]}},
				{"maxs", {b.midPoint[0] + b.halfSize[0], b.midPoint[1] + b.halfSize[1], b.midPoint[2] + b.halfSize[2]}},
				{"radius", model->radius},
				{"contents", model->contents},
			};
		};

		if (params.contains("models") && params["models"].is_array())
		{
			json result = json::array();
			for (const auto& entry : params["models"])
			{
				if (entry.is_string())
				{
					result.push_back(bounds_of(entry.get<std::string>()));
				}
			}
			return json{{"models", result}};
		}

		return bounds_of(params.value("model", ""));
	}

	json bots(const json& params)
	{
		const auto action = params.value("action", "");
		const auto count = std::clamp(params.value("count", 1), 1, 31);
		const auto num = params.value("num", -1);

		if (action == "spawn")
		{
			command::execute(utils::string::va("spawnBot %d", count), false);
			return json{{"queued", "spawnBot " + std::to_string(count)}};
		}

		if (action == "kick")
		{
			if (num < 0)
			{
				return json{{"error", "num is required for kick"}};
			}
			command::execute(utils::string::va("kick %d", num), false);
			return json{{"queued", "kick " + std::to_string(num)}};
		}

		if (action == "team")
		{
			if (num < 0)
			{
				return json{{"error", "num is required for team"}};
			}

			const auto team = params.value("team", "allies");
			const auto team_number = team == "axis" ? 2 : (team == "allies" ? 1 : (team == "spectator" ? 0 : 3));
			const game::scr_entref_t entref{static_cast<std::uint16_t>(num), 0};

			scheduler::once([entref, team_number]
			{
				scripting::notify(entref, "luinotifyserver", {"team_select", team_number});
			}, scheduler::pipeline::server);

			return json{{"queued", team}, {"num", num}};
		}

		if (action == "freeze" || action == "unfreeze")
		{
			set_arg(0, action);
			set_arg(1, std::to_string(num));

			std::vector<std::string> results;
			if (!run_gsc_function("mwx/tests/_debug", "mwx_debug_bots", &results) || results.empty())
			{
				return json{{"error", get_gsc_error().empty() ? "bot action failed" : get_gsc_error()}};
			}
			return json{{"result", results[0]}};
		}

		return json{{"error", "unknown bot action: " + action}};
	}

	// -------------------------------------------------------------------- gsc eval

	json gsc_eval(const json& params)
	{
		// diagnostics (N15): run an existing function without loading anything
		if (params.contains("call"))
		{
			const auto call = params.value("call", "");
			const auto sep = call.find("::");
			if (sep == std::string::npos)
			{
				return json{{"ok", false}, {"error", "call must be file::function"}};
			}

			try
			{
				const scripting::entity level{*game::levelEntityId};
				const auto value = scripting::call_script_function(level, call.substr(0, sep), call.substr(sep + 2), {});
				return json{{"ok", true}, {"result", value.to_string()}};
			}
			catch (const std::exception& e)
			{
				return json{{"ok", false}, {"error", e.what()}};
			}
		}

		auto code = params.value("code", "");
		if (code.empty())
		{
			return json{{"error", "code is required"}};
		}

		if (!game::SV_Loaded() && !game::CL_IsCgameInitialized())
		{
			return json{{"error", "no script VM running (start a map first)"}};
		}

		// N15: a call to a function that does not exist fails the link step, which is an
		// ERR_SCRIPT_DROP out of the match from inside the server frame (the match ends and the
		// client never gets back to the menu). Check every file::function call first.
		{
			static const std::regex far_call(R"(([A-Za-z0-9_\\/]+)::([A-Za-z0-9_]+))");
			for (auto it = std::sregex_iterator(code.begin(), code.end(), far_call); it != std::sregex_iterator(); ++it)
			{
				auto file = utils::string::to_lower((*it)[1].str());
				std::replace(file.begin(), file.end(), '\\', '/');
				const auto function = utils::string::to_lower((*it)[2].str());

				const auto script = scripting::script_function_table.find(file);
				if (script == scripting::script_function_table.end())
				{
					return json{{"ok", false}, {"error", "script '" + file + "' is not loaded in this match"}};
				}

				if (!script->second.contains(function))
				{
					return json{{"ok", false}, {"error", "unknown function '" + file + "::" + function + "'"}};
				}
			}

			// no cross-file links in a runtime script: call through a function pointer instead
			std::string rewritten;
			auto last = code.cbegin();
			for (auto it = std::sregex_iterator(code.begin(), code.end(), far_call); it != std::sregex_iterator(); ++it)
			{
				auto file = utils::string::to_lower((*it)[1].str());
				std::replace(file.begin(), file.end(), '\\', '/');
				const auto function = utils::string::to_lower((*it)[2].str());

				rewritten.append(last, code.cbegin() + it->position());
				rewritten += "[[ mwx_func(\"" + file + "\", \"" + function + "\") ]]";
				last = code.cbegin() + it->position() + it->length();
			}
			rewritten.append(last, code.cend());
			code = rewritten;
		}

		static std::atomic<std::uint32_t> eval_counter{0};
		const auto name = "mwx/tests/_eval_" + std::to_string(eval_counter++);

		const std::string eval_function = "mwx_eval";
		const auto script = eval_function + "()\n{\n" + transform_eval_code(code) + "\n}\n";

		utils::io::create_directory("mwx/tests");
		const auto path = name + ".gsc";
		if (!utils::io::write_file(path, script))
		{
			return json{{"error", "could not write " + path}};
		}

		// diagnostics (N15): load the script without running it
		if (params.value("load_only", false))
		{
			std::lock_guard _(gsc_call_mutex);
			const auto loaded = ensure_script_loaded(name);
			utils::io::remove_file(path);
			return json{{"ok", loaded}, {"result", loaded ? "loaded" : "not loaded"}};
		}

		std::vector<std::string> results;
		const auto ok = run_gsc_function(name, eval_function, &results);

		utils::io::remove_file(path);

		if (!ok)
		{
			return json{{"ok", false}, {"error", get_gsc_error().empty() ? "the script did not run" : get_gsc_error()},
				{"script", script}};
		}

		json value{};
		if (results.empty())
		{
			value = nullptr;
		}
		else if (results.size() == 1)
		{
			value = results[0];
		}
		else
		{
			value = results;
		}

		return json{{"ok", true}, {"result", value}};
	}

	json perf()
	{
		json result{};
		result["uptime_ms"] = process_time_ms();
		result["fps"] = fps::get_fps();
		result["frame_ms"] = fps::get_fps() > 0 ? 1000.0 / fps::get_fps() : 0.0;
		result["map"] = dvar_string("mapname");
		result["gametype"] = dvar_string("g_gametype");
		result["players"] = player_count();
		result["in_game"] = in_game();
		result["server_running"] = server_running();

		PROCESS_MEMORY_COUNTERS counters{};
		counters.cb = sizeof(counters);
		if (GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters)))
		{
			result["working_set_mb"] = static_cast<double>(counters.WorkingSetSize) / (1024.0 * 1024.0);
			result["private_mb"] = static_cast<double>(counters.PagefileUsage) / (1024.0 * 1024.0);
		}

		std::string load_log{};
		utils::io::read_file("mwx-logs/load_times.log", &load_log);
		if (const auto pos = load_log.rfind("==== MWX start"); pos != std::string::npos)
		{
			load_log = load_log.substr(pos);
		}
		result["load_times"] = load_log;

		return result;
	}

	json last_crash()
	{
		json result{};
		result["found"] = false;

		if (!utils::io::directory_exists("minidumps"))
		{
			return result;
		}

		std::string newest{};
		std::filesystem::file_time_type newest_time{};
		for (const auto& file : utils::io::list_files("minidumps"))
		{
			if (!file.ends_with(".zip"))
			{
				continue;
			}

			const auto path = std::filesystem::path(file);
			const auto time = std::filesystem::last_write_time(path);
			if (newest.empty() || time > newest_time)
			{
				newest = file;
				newest_time = time;
			}
		}

		if (newest.empty())
		{
			return result;
		}

		result["found"] = true;
		result["dump"] = newest;
		result["size"] = static_cast<std::uint64_t>(utils::io::file_size(newest));

		const auto time = std::chrono::system_clock::now() +
			(newest_time - std::filesystem::file_time_type::clock::now());
		const auto time_t = std::chrono::system_clock::to_time_t(time);
		std::tm local{};
		localtime_s(&local, &time_t);
		result["time"] = utils::string::va("%04d-%02d-%02d %02d:%02d:%02d", local.tm_year + 1900,
			local.tm_mon + 1, local.tm_mday, local.tm_hour, local.tm_min, local.tm_sec);

		// the crash handler also writes the info text next to the dump (see exception.cpp)
		std::string info{};
		if (utils::io::read_file("mwx-logs/last_crash.txt", &info))
		{
			// only if it belongs to the newest dump
			if (info.find(newest) != std::string::npos)
			{
				result["info"] = info;
			}
		}

		return result;
	}

	// -------------------------------------------------------------------- input

	json input(const json& params)
	{
		const auto action = params.value("action", "");
		auto cmd = params.value("command", "");
		const auto duration = std::clamp(params.value("ms", 200), 1, 60000);

		if (action == "press" || action == "tap")
		{
			if (cmd.empty())
			{
				return json{{"error", "command is required"}};
			}

			const auto key = find_key_for_command(cmd);
			if (key >= 0)
			{
				send_key(key, true);
				scheduler::once([key] { send_key(key, false); }, scheduler::pipeline::main,
					std::chrono::milliseconds(duration));
				return json{{"queued", cmd}, {"key", key}};
			}

			command::execute(cmd, false);
			const auto release = negate_command(cmd);
			if (!release.empty())
			{
				scheduler::once([release] { command::execute(release, false); }, scheduler::pipeline::main,
					std::chrono::milliseconds(duration));
			}
			return json{{"queued", cmd}};
		}

		if (action == "hold" || action == "move")
		{
			if (cmd.empty())
			{
				cmd = action == "move" ? "+forward" : "";
			}
			if (cmd.empty())
			{
				return json{{"error", "command is required"}};
			}

			const auto key = find_key_for_command(cmd);
			if (key >= 0)
			{
				send_key(key, true);
				scheduler::once([key] { send_key(key, false); }, scheduler::pipeline::main,
					std::chrono::milliseconds(duration));
				return json{{"held", cmd}, {"key", key}, {"ms", duration}};
			}

			command::execute(cmd, false);
			const auto release = negate_command(cmd);
			if (!release.empty())
			{
				scheduler::once([release] { command::execute(release, false); }, scheduler::pipeline::main,
					std::chrono::milliseconds(duration));
			}
			return json{{"held", cmd}, {"ms", duration}};
		}

		if (action == "release")
		{
			if (cmd.empty())
			{
				return json{{"error", "command is required"}};
			}

			const auto key = find_key_for_command(cmd);
			if (key >= 0)
			{
				send_key(key, false);
				return json{{"released", cmd}, {"key", key}};
			}

			command::execute(cmd, false);
			return json{{"released", cmd}};
		}

		if (action == "look")
		{
			auto pitch = static_cast<float>(params.value("pitch", 0.0));
			auto yaw = static_cast<float>(params.value("yaw", 0.0));

			if (params.contains("look_at") && params["look_at"].is_array() && params["look_at"].size() == 3)
			{
				auto* client = game::g_entities[0].client;
				if (!client)
				{
					return json{{"error", "no local player"}};
				}

				const auto x = params["look_at"][0].get<double>() - client->ps.origin[0];
				const auto y = params["look_at"][1].get<double>() - client->ps.origin[1];
				const auto z = params["look_at"][2].get<double>() - client->ps.origin[2];
				const auto distance = std::sqrt(x * x + y * y);

				yaw = static_cast<float>(std::atan2(y, x) * 180.0 / 3.14159265358979323846);
				pitch = static_cast<float>(-std::atan2(z, distance) * 180.0 / 3.14159265358979323846);
			}

			{
				std::lock_guard _(look_mutex);
				look_override.active = true;
				look_override.pitch = pitch;
				look_override.yaw = yaw;
				look_override.until = std::chrono::steady_clock::now() +
					std::chrono::milliseconds(params.value("ms", 250));
			}

			apply_look_override();
			return json{{"look", true}, {"pitch", pitch}, {"yaw", yaw}};
		}

		if (action == "stop")
		{
			{
				std::lock_guard _(look_mutex);
				look_override.active = false;
			}
			command::execute("-forward", false);
			command::execute("-back", false);
			command::execute("-moveleft", false);
			command::execute("-moveright", false);
			command::execute("-attack", false);
			command::execute("-speed", false);
			return json{{"stopped", true}};
		}

		return json{{"error", "unknown input action: " + action}};
	}

	// -------------------------------------------------------------------- component

	namespace
	{
		void mwx_result(const gsc::function_args& args)
		{
			std::lock_guard _(gsc_result_mutex);
			for (auto i = 0u; i < args.size(); ++i)
			{
				gsc_results.push_back(args[i].to_string());
			}
		}

		void mwx_event(const gsc::function_args& args)
		{
			const auto type = args.size() > 0 ? args[0].as<std::string>() : "event";
			const auto data = args.size() > 1 ? args[1].as<std::string>() : "";
			const auto source = args.size() > 2 ? args[2].as<std::string>() : "gsc";
			event_from_gsc(type, source, data);
		}

		void mwx_test_log(const gsc::function_args& args)
		{
			// GSC side prints test state; this keeps it structured in the event stream too
			const auto data = args.size() > 0 ? args[0].as<std::string>() : "";
			event_from_gsc("test_log", "gsc", data);
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// QUEUE-19 N21: the debug API exists for the debug server / test runners.
			if (!test_mode::is_test_run())
			{
				console::info("[debug] debug api off (not a -mwx-test run)\n");
				return;
			}

			console::add_sink(on_console);
			scripting::add_notify_callback(on_script_notify);
			scripting::on_shutdown([](bool, bool post_shutdown)
			{
				if (post_shutdown)
				{
					reset_gsc_state();
				}
			});

			// the builtins do not exist in H1: they can only be added after the GSC compiler
			// context was initialised (once per script load)
			gsc::on_context_ready([]
			{
				gsc::function::add("mwx_result", [](const gsc::function_args& args)
				{
					mwx_result(args);
					return scripting::script_value{};
				});

				// mwx_func("maps/mp/_utility", "isreallyalive") -> function pointer. gsc_eval rewrites
				// file::function calls into [[ mwx_func(...) ]](...) because a script loaded at runtime
				// cannot link against other files: the engine frees its loaded-scripts table at the
				// end of the load phase (N15).
				gsc::function::add("mwx_func", [](const gsc::function_args& args) -> scripting::script_value
				{
					if (args.size() < 2)
					{
						throw std::runtime_error("mwx_func(file, function)");
					}

					const auto file = args[0].as<std::string>();
					const auto name = args[1].as<std::string>();
					const auto script = scripting::script_function_table.find(file);
					if (script == scripting::script_function_table.end() || !script->second.contains(name))
					{
						throw std::runtime_error("unknown function " + file + "::" + name);
					}

					return scripting::script_value{scripting::function{script->second.at(name)}};
				});

				// the move speed scale of a player (playerState.moveSpeedScaleMultiplier), which
				// setmovespeedscale writes and GSC cannot read back otherwise
				gsc::function::add("mwx_movespeedscale", [](const gsc::function_args& args) -> scripting::script_value
				{
					if (args.size() < 1)
					{
						return scripting::script_value{0.f};
					}

					const scripting::entity entity{args[0].as<scripting::entity>()};
					const auto ref = entity.get_entity_reference();
					if (ref.classnum != 0 || ref.entnum >= 32)
					{
						return scripting::script_value{0.f};
					}

					const auto& client = (*game::svs_clients)[ref.entnum];
					if (!client.gentity || !client.gentity->client)
					{
						return scripting::script_value{0.f};
					}

					return scripting::script_value{client.gentity->client->ps.moveSpeedScaleMultiplier};
				});

				gsc::function::add("mwx_event", [](const gsc::function_args& args)
				{
					mwx_event(args);
					return scripting::script_value{};
				});

				gsc::function::add("mwx_test_log", [](const gsc::function_args& args)
				{
					mwx_test_log(args);
					return scripting::script_value{};
				});
			});

			logfile::add_line_callback([](const std::string& line)
			{
				parse_game_log(line);
			});

			scheduler::loop(apply_look_override, scheduler::pipeline::main);

			scheduler::once([]
			{
				dvars::register_string("mwx_test", "", game::DVAR_FLAG_NONE,
					"Run the test script mwx/tests/<name>.gsc at map start (see docs/guides/testing.md)");

				for (auto i = 0; i < 6; ++i)
				{
					const auto name = "mwx_debug_arg" + std::to_string(i);
					dvars::register_string(name.data(), "", game::DVAR_FLAG_NONE,
						"Parameter of the MWX debug interface (internal)");
				}
			}, scheduler::pipeline::main);
		}

		void pre_destroy() override
		{
		}
	};
}

REGISTER_COMPONENT(debug_api::component)

