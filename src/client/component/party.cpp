#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "party.hpp"
#include "lan.hpp"
#include "console.hpp"
#include "command.hpp"
#include "network.hpp"
#include "scheduler.hpp"
#include "server_list.hpp"
#include "download.hpp"
#include "era.hpp"
#include "fastfiles.hpp"
//#include "mods.hpp"
#include "experimental.hpp"

#include "game/dvars.hpp"
#include "game/game.hpp"
#include "game/ui_scripting/execution.hpp"

#include "steam/steam.hpp"

#include "utils/hash.hpp"

#include <utils/properties.hpp>
#include <utils/string.hpp>
#include <utils/info_string.hpp>
#include <utils/cryptography.hpp>
#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/http.hpp>

#include <mongoose.h>
#include <json.hpp>

#include <zlib.h>
#include <tcp/hmw_tcp_utils.hpp>
#include <voice/voice_chat_globals.hpp>
#include <voice/hmw_voice_chat.hpp>

namespace party
{
	namespace
	{
		connection_state server_connection_state{};

		struct
		{
			game::netadr_s host{};
			utils::info_string info_string{};
		} saved_info_response;

		const game::dvar_t* sv_say_name = nullptr;

		void perform_game_initialization()
		{
			command::execute("onlinegame 1", true);
			command::execute("xstartprivateparty", true);
			command::execute("xblive_privatematch 1", true);
			command::execute("startentitlements", true);
		}

		void connect_to_party(const game::netadr_s& target, const std::string& mapname, const std::string& gametype)
		{
			if (game::Live_SyncOnlineDataFlags(0) != 0)
			{
				// initialize the game after onlinedataflags is 32 (workaround)
				if (game::Live_SyncOnlineDataFlags(0) == 32)
				{
					scheduler::once([=]()
					{
						command::execute("xstartprivateparty", true);
						command::execute("disconnect", true); // 32 -> 0

						connect_to_party(target, mapname, gametype);
					}, scheduler::pipeline::main, 1s);
					return;
				}
				else
				{
					scheduler::once([=]()
					{
						connect_to_party(target, mapname, gametype);
					}, scheduler::pipeline::main, 1s);
					return;
				}
			}

			perform_game_initialization();

			if (game::VirtualLobby_Loaded())
			{
				// exit from virtuallobby
				utils::hook::invoke<void>(0x13C9C0_b, 1);
			}

			if (!fastfiles::is_stock_map(mapname))
			{
				fastfiles::set_usermap(mapname);
			}

			// CL_ConnectFromParty
			char session_info[0x100] = {};
			utils::hook::invoke<void>(0x12DFF0_b, 0, session_info, &target, mapname.data(), gametype.data());
		}

		const char* get_didyouknow_stub(void* table, int row, int column)
		{
			if (server_connection_state.motd.empty())
			{
				return utils::hook::invoke<const char*>(0x5A0AC0_b, table, row, column);
			}
			return utils::string::va("%s", server_connection_state.motd.data());
		}

		void disconnect()
		{
			if (!game::VirtualLobby_Loaded())
			{
				if (game::CL_IsCgameInitialized())
				{
					// CL_AddReliableCommand
					utils::hook::invoke<void>(0x12B810_b, 0, "disconnect");
					// CL_WritePacket
					utils::hook::invoke<void>(0x13D490_b, 0);
				}
				// CL_Disconnect
				utils::hook::invoke<void>(0x12F080_b, 0);
			}
		}

		utils::hook::detour cl_disconnect_hook;

		void cl_disconnect_stub(int show_main_menu) // possibly bool
		{
			party::clear_sv_motd();
			if (!game::VirtualLobby_Loaded())
			{
				fastfiles::clear_usermap();
			}

			// clear voice chat mute list
		    hmw_voice_chat::Client::cl_clear_muted_list();

			cl_disconnect_hook.invoke<void>(show_main_menu);
		}

		std::unordered_map<std::string, std::string> hash_cache;

		std::string get_file_hash(const std::string& file)
		{
			const auto iter = hash_cache.find(file);
			if (iter != hash_cache.end())
			{
				return iter->second;
			}

			const auto hash = utils::hash::get_file_hash(file);
			if (!hash.empty())
			{
				hash_cache.insert(std::make_pair(file, hash));
			}

			return hash;
		}

		std::string get_usermap_file_path(const std::string& mapname, const std::string& extension)
		{
			return std::format("hmw-usermaps\\{}\\{}{}", mapname, mapname, extension);
		}

		// generate hashes so they are cached
		void generate_hashes(const std::string& mapname)
		{
			// usermap
			for (const auto& file : usermap_files)
			{
				const auto path = get_usermap_file_path(mapname, file.extension);
				get_file_hash(path);
			}

			// mod
			const auto fs_game = get_dvar_string("fs_game");
			if (!fs_game.empty())
			{
				for (const auto& file : mod_files)
				{
					const auto path = std::format("{}\\mod{}", fs_game, file.extension);
					get_file_hash(path);
				}
			}
		}


		void close_joining_popups()
		{
			if (game::Menu_IsMenuOpenAndVisible(0, "popup_acceptinginvite"))
			{
				command::execute("lui_close popup_acceptinginvite", false);
			}
			if (game::Menu_IsMenuOpenAndVisible(0, "generic_waiting_popup_"))
			{
				command::execute("lui_close generic_waiting_popup_", false);
			}
		}


		void set_new_map(const char* mapname, const char* gametype, game::msg_t* msg)
		{
			utils::hook::invoke<void>(0x27A040_b);
			
			if (!fastfiles::is_stock_map(mapname))
			{
				fastfiles::set_usermap(mapname);
			}

			auto* clc = game::clientConnections[0];
			if (clc != nullptr && clc->serverAddress.type == game::NA_LOOPBACK)
			{
				utils::hook::invoke<void>(0x13AAD0_b, mapname, gametype);
				return;
			}

			for (const auto& file : usermap_files)
			{
				char buffer[0x100] = { 0 };
				const std::string source_hash = game::MSG_ReadStringLine(msg,
					buffer, static_cast<unsigned int>(sizeof(buffer)));

				const auto path = get_usermap_file_path(mapname, file.extension);
				const auto hash = get_file_hash(path);

				if ((!source_hash.empty() && hash != source_hash) || (source_hash.empty() && !file.optional))
				{
					command::execute("disconnect");
					scheduler::once([]
						{
							connect(server_connection_state.host);
						}, scheduler::pipeline::main);
					return;
				}
			}

			utils::hook::invoke<void>(0x13AAD0_b, mapname, gametype);
		}

		void loading_new_map_cl_stub(utils::hook::assembler& a)
		{
			a.pushad64();
			a.mov(r8, rdi);
			a.call_aligned(set_new_map);
			a.popad64();

			a.mov(al, 1);
			a.jmp(0x12FCAA_b);
		}

		std::string current_sv_mapname;

		void sv_spawn_server_stub(const char* map, void* a2, void* a3, void* a4, void* a5)
		{
			if (!fastfiles::is_stock_map(map))
			{
				fastfiles::set_usermap(map);
			}

			hash_cache.clear();
			current_sv_mapname = map;

			if (game::environment::is_dedi())
			{
				generate_hashes(map);
			}

			utils::hook::invoke<void>(0x54BBB0_b, map, a2, a3, a4, a5);
		}

		utils::hook::detour net_out_of_band_print_hook;
		void net_out_of_band_print_stub(game::netsrc_t sock, game::netadr_s* addr, const char* data)
		{
			if (!std::strstr(data, "loadingnewmap"))
			{
				return net_out_of_band_print_hook.invoke<void>(sock, addr, data);
			}
			
			std::string buffer{};
			const auto line = [&](const std::string& data_)
			{
				buffer.append(data_);
				buffer.append("\n");
			};

			const auto* sv_gametype = game::Dvar_FindVar("g_gametype");
			line("loadingnewmap");
			line(current_sv_mapname);
			line(sv_gametype->current.string);

			const auto is_usermap = fastfiles::usermap_exists(current_sv_mapname);
			for (const auto& file : usermap_files)
			{
				if (is_usermap)
				{
					const auto filename = get_usermap_file_path(current_sv_mapname, file.extension);
					const auto hash = get_file_hash(filename);
					line(hash);
				}
				else
				{
					line("");
				}
			}

			net_out_of_band_print_hook.invoke<void>(sock, addr, buffer.data());
		}
	}

	std::string get_www_url()
	{
		return saved_info_response.info_string.get("sv_wwwBaseUrl");
	}

	void user_download_response(bool response)
	{
	}

	void menu_error(const std::string& error)
	{
		console::error("%s\n", error.data());

		close_joining_popups();

		utils::hook::invoke<void>(0x17D770_b, error.data(), "MENU_NOTICE"); // Com_SetLocalizedErrorMessage
		*reinterpret_cast<int*>(0x2ED2F78_b) = 1;
	}

	void clear_sv_motd()
	{
		server_connection_state.motd.clear();
	}

	int get_client_num_by_name(const std::string& name)
	{
		for (auto i = 0; !name.empty() && i < *game::svs_numclients; ++i)
		{
			if (game::g_entities[i].client)
			{
				char client_name[16] = {0};
				strncpy_s(client_name, game::g_entities[i].client->name, sizeof(client_name));
				game::I_CleanStr(client_name);

				if (client_name == name)
				{
					return i;
				}
			}
		}
		return -1;
	}

	game::netadr_s& get_target()
	{
		return server_connection_state.host;
	}

	void reset_server_connection_state()
	{
		server_connection_state = {};
	}

	int get_client_count()
	{
		auto count = 0;
		const auto* svs_clients = *game::svs_clients;
		if (svs_clients == nullptr)
		{
			return count;
		}

		for (auto i = 0; i < *game::svs_numclients; ++i)
		{
			if (svs_clients[i].header.state >= 1)
			{
				++count;
			}
		}

		return count;
	}

	int get_bot_count()
	{
		auto count = 0;
		const auto* svs_clients = *game::svs_clients;
		if (svs_clients == nullptr)
		{
			return count;
		}

		for (auto i = 0; i < *game::svs_numclients; ++i)
		{
			if (svs_clients[i].header.state >= 1 &&
				game::SV_BotIsBot(i))
			{
				++count;
			}
		}

		return count;
	}

	int getinfo_callback(size_t total, size_t value)
	{

		return 0;
	}

	void connect_to_server_tcp(std::string infoJson, const game::netadr_s& target) {
		scheduler::once([=]()
			{
				nlohmann::json jsonObject = nlohmann::json::parse(infoJson);

				// MWX: the info now comes from the UDP getInfo answer (lan::to_json); keep it as an info string too
				utils::info_string info{};
				for (const auto& [key, value] : jsonObject.items())
				{
					if (value.is_string())
					{
						info.set(key, value.get<std::string>());
					}
				}

				if (server_connection_state.host != target)
				{
					connecting_to_server = false;
					menu_error("Connection failed: Invalid host.");
					return;
				}

				saved_info_response = {};
				saved_info_response.host = target;
				saved_info_response.info_string = info;

				// ERA-SPLIT: a LAN guest takes the host's era by itself. No menu reload here: the
				// lobby is being built and would be rebuilt under the join.
				{
					const auto host_era = info.get("mwx_era");
					if (era::valid(host_era) && host_era != era::current())
					{
						// The era is more than a name: its gun files have to be loaded and the menu is
						// rebuilt. So this join ends here and starts again when the era is ready.
						console::info("[era] the host runs era \"%s\", loading it before the join\n", host_era.c_str());
						connecting_to_server = false;
						era::set(host_era, true);
						scheduler::schedule([target, started = std::chrono::steady_clock::now()]
						{
							if (era::switching() && std::chrono::steady_clock::now() - started < 60s)
							{
								return scheduler::cond_continue;
							}
							party::connect(target);
							return scheduler::cond_end;
						}, scheduler::pipeline::main, 500ms);
						return;
					}
				}


				std::string protocol = jsonObject["protocol"];
				if (std::atoi(protocol.c_str()) != PROTOCOL) {
					connecting_to_server = false;
					menu_error("Connection failed: Invalid protocol.");
					return;
				}

				std::string gamename = jsonObject["gamename"];
				if (gamename != "HMW"s) {
					connecting_to_server = false;
					menu_error("Connection failed: Invalid gamename.");
					return;
				}

				// MWX: both PCs must run the same client build (different builds = different
				// game modes, scripts and patches -> crashes or broken matches)
				const std::string server_version = jsonObject.value("gameversion", "");
				const auto our_version = hmw_tcp_utils::get_version();
				if (!server_version.empty() && server_version != our_version) {
					const auto* ignore_version = game::Dvar_FindVar("mwx_ignore_version");
					if (!ignore_version || !ignore_version->current.enabled) {
						connecting_to_server = false;
						menu_error(utils::string::va("Version mismatch! Server: %s | Yours: %s\n"
							"Update MWX on both PCs (or set mwx_ignore_version 1).",
							server_version.data(), our_version.data()));
						return;
					}
					console::warn("Joining a server with a different MWX version (%s, yours %s)\n",
						server_version.data(), our_version.data());
				}

				std::string playmode = jsonObject["playmode"];
				if (game::CodPlayMode(std::atoi(playmode.c_str())) != game::Com_GetCurrentCoDPlayMode()) {
					connecting_to_server = false;
					menu_error("Connection failed: Invalid playmode.");
					return;
				}

				std::string sv_running = jsonObject["sv_running"];
				bool running = sv_running == "1" ? true : false;
				if (!running) {
					connecting_to_server = false;
					menu_error("Connection failed: Server not running.");
					return;
				}

				std::string mapname = jsonObject["mapname"];
				if (mapname.empty()) {
					connecting_to_server = false;
					menu_error("Connection failed: Invalid map.");
					return;
				}

				std::string gametype = jsonObject["gametype"];
				if (gametype.empty()) {
					connecting_to_server = false;
					menu_error("Connection failed: Invalid gametype.");
					return;
				}

				server_connection_state.base_url = jsonObject.value("sv_wwwBaseUrl", "");

				// @Aphrodite Causes halt on main thread when connecting and throws warnings in build console...
				if (hmw_tcp_utils::GameServer::download_files_tcp(target, jsonObject, false)) {
					// MWX: map/mod files differ from the server's (no downloads on LAN) or a restart reconnects
					connecting_to_server = false;
					return;
				}

				server_connection_state.motd = jsonObject.value("sv_motd", "");
				std::string maxclients = jsonObject.value("sv_maxclients", "0");
				server_connection_state.max_clients = std::stoi(maxclients);

				connecting_to_server = false;
				voice_chat_globals::set_voice_message_shown_state(false);
				connect_to_party(target, mapname, gametype);
			}, scheduler::pipeline::main);

	}

	std::string get_file_hash(const std::string& file)
	{
		const auto iter = hash_cache.find(file);
		if (iter != hash_cache.end())
		{
			return iter->second;
		}

		const auto hash = utils::hash::get_file_hash(file);
		if (!hash.empty())
		{
			hash_cache.insert(std::make_pair(file, hash));
		}

		return hash;
	}

	std::string get_usermap_file_path(const std::string& mapname, const std::string& extension)
	{
		return std::format("hmw-usermaps\\{}\\{}{}", mapname, mapname, extension);
	}

	std::string get_dvar_string(const std::string& dvar)
	{
		auto* dvar_value = game::Dvar_FindVar(dvar.data());
		if (dvar_value && dvar_value->current.string)
		{
			return dvar_value->current.string;
		}

		return {};
	}

	int get_dvar_int(const std::string& dvar)
	{
		auto* dvar_value = game::Dvar_FindVar(dvar.data());
		if (dvar_value && dvar_value->current.integer)
		{
			return dvar_value->current.integer;
		}

		return -1;
	}

	bool get_dvar_bool(const std::string& dvar)
	{
		auto* dvar_value = game::Dvar_FindVar(dvar.data());
		if (dvar_value && dvar_value->current.enabled)
		{
			return dvar_value->current.enabled;
		}

		return false;
	}

	// X3 (10 Dec): LAN player cards. The lobby card is drawn from the online party service in the
	// retail client; MWX has no service, so every card is the white default. Each client announces
	// its three ids (mwx_card_patch/backing/background) to the server, the server keeps the last
	// entry per player name and answers with the whole table, and the answer is published in the
	// `mwx_cards` string dvar for data\mwx\ui_scripts\lobby_card. An entry is
	// "name\x1fpatch\x1fbacking\x1fbackground"; the table joins the entries with \x1e.
	constexpr auto cards_entry_separator = '\x1e';
	constexpr auto cards_field_separator = '\x1f';

	std::mutex cards_mutex;
	std::unordered_map<std::string, std::string> cards_entries;

	int card_int(const char* name)
	{
		const auto* dvar = game::Dvar_FindVar(name);
		return dvar ? dvar->current.integer : 0;
	}

	std::string cards_local_entry()
	{
		const auto name = get_dvar_string("name");
		if (name.empty() || name.find(cards_field_separator) != std::string::npos)
		{
			return {};
		}

		// the xuid is the stable key (two LAN players can pick the same name); the LUI side gets the
		// same hex form from Lobby.GetMemberXuid and falls back to the name when it does not match
		const auto xuid = utils::string::va("%llX", steam::SteamUser()->GetSteamID().bits);

		std::string entry = xuid;
		entry.push_back(cards_field_separator);
		entry.append(name);
		entry.push_back(cards_field_separator);
		entry.append(std::to_string(card_int("mwx_card_patch")));
		entry.push_back(cards_field_separator);
		entry.append(std::to_string(card_int("mwx_card_backing")));
		entry.push_back(cards_field_separator);
		entry.append(std::to_string(card_int("mwx_card_background")));
		return entry;
	}

	std::string cards_name_of(const std::string& entry)
	{
		// the entry is "xuid\x1fname\x1fpatch\x1fbacking\x1fbackground": key by the xuid, else the name
		const auto first = entry.find(cards_field_separator);
		if (first == std::string::npos)
		{
			return {};
		}

		const auto key = entry.substr(0, first);
		if (key != "0" && !key.empty())
		{
			return key;
		}

		const auto second = entry.find(cards_field_separator, first + 1);
		return entry.substr(first + 1, second == std::string::npos ? std::string::npos : second - first - 1);
	}

	void cards_store(const std::string& entry)
	{
		const auto name = cards_name_of(entry);
		if (name.empty())
		{
			return;
		}

		std::lock_guard lock(cards_mutex);
		cards_entries[name] = entry;
	}

	std::string cards_table()
	{
		std::lock_guard lock(cards_mutex);
		std::string table;

		for (const auto& [name, entry] : cards_entries)
		{
			if (!table.empty())
			{
				table.push_back(cards_entry_separator);
			}
			table.append(entry);
		}

		return table;
	}

	void connect(const game::netadr_s& target)
	{

		if (connecting_to_server) {
			console::info("Already connecting to a server please wait...");
			return;
		}

		connecting_to_server = true;

		connect_tcp(target);
	}

	void connect_tcp(const game::netadr_s& target) {

		command::execute("lui_open_popup popup_acceptinginvite", false);

		server_connection_state.host = target;
		server_connection_state.challenge = utils::cryptography::random::get_challenge();
		server_connection_state.hostDefined = true;

		// MWX: ask the server for its info over UDP (getInfo), off the main thread
		scheduler::once([target]()
		{
			const auto response = lan::query(target);
			if (!response.has_value())
			{
				scheduler::once([]()
				{
					menu_error("Connection failed: Failed to get response from server.");
					connecting_to_server = false;
				}, scheduler::pipeline::main);
				return;
			}

			connect_to_server_tcp(lan::to_json(*response).dump(), target);
		}, scheduler::pipeline::network);
	}

	void start_map(const std::string& mapname, bool dev)
	{
		if (game::Live_SyncOnlineDataFlags(0) > 32)
		{
			scheduler::once([=]()
			{
				start_map(mapname, dev);
			}, scheduler::pipeline::main, 1s);
		}
		else
		{
			if (!game::SV_MapExists(mapname.data()))
			{
				console::info("Map '%s' doesn't exist.\n", mapname.data());
				return;
			}

			auto* current_mapname = game::Dvar_FindVar("mapname");
			if (current_mapname && utils::string::to_lower(current_mapname->current.string) ==
				utils::string::to_lower(mapname) && (game::SV_Loaded() && !game::VirtualLobby_Loaded()))
			{
				console::info("Restarting map: %s\n", mapname.data());
				command::execute("map_restart", false);
				return;
			}

			if (!game::environment::is_dedi())
			{
				if (game::SV_Loaded())
				{
					const auto* args = "Leave";
					game::UI_RunMenuScript(0, &args);
				}

				perform_game_initialization();
			}

			console::info("Starting map: %s\n", mapname.data());
			auto* gametype = game::Dvar_FindVar("g_gametype");
			if (gametype && gametype->current.string)
			{
				command::execute(utils::string::va("ui_gametype %s", gametype->current.string), true);
			}
			command::execute(utils::string::va("ui_mapname %s", mapname.data()), true);


			command::execute((dev ? "sv_cheats 1" : "sv_cheats 0"), true);

			const auto* args = "StartServer";
			game::UI_RunMenuScript(0, &args);
		}
	}

	connection_state get_server_connection_state()
	{
		return server_connection_state;
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			scheduler::once([]()
			{
				dvars::register_bool("mwx_ignore_version", false, game::DVAR_FLAG_NONE,
					"Allow joining a LAN server that runs a different MWX version");
				// R7: the local player card (patch/backing/background ids). The lobby card reads
				// them through the MWX ui_script wrapper; the getInfo answer carries the host's
				// values so a LAN client can show the host's card too.
				dvars::register_int("mwx_card_patch", 0, 0, 1000000, game::DVAR_FLAG_NONE,
					"Player card patch (emblem) id");
				dvars::register_int("mwx_card_backing", 0, 0, 1000000, game::DVAR_FLAG_NONE,
					"Player card patch backing id");
				dvars::register_int("mwx_card_background", 0, 0, 1000000, game::DVAR_FLAG_NONE,
					"Player card background id");
				// X3 (10 Dec): the LAN card table the lobby wrapper reads (see cards_table()).
				dvars::register_string("mwx_cards", "", game::DVAR_FLAG_NONE,
					"LAN player cards: name\\x1fpatch\\x1fbacking\\x1fbackground per player, \\x1e separated");
			}, scheduler::pipeline::main);

			// clear motd & usermap
			cl_disconnect_hook.create(0x12F080_b, cl_disconnect_stub);

			if (game::environment::is_mp())
			{
				// show custom drop reason
				utils::hook::nop(0x12EF4E_b, 13);
				utils::hook::jump(0x12EF4E_b, utils::hook::assemble([](utils::hook::assembler& a)
				{
					a.mov(rdx, rsi);
					a.mov(ecx, 2);
					a.jmp(0x12EF27_b);
				}), true);

				command::add("disconnect", disconnect);
			}

			// enable custom kick reason in GScr_KickPlayer
			utils::hook::set<uint8_t>(0xE423D_b, 0xEB);

			// allow custom didyouknow based on sv_motd
			utils::hook::call(0x1A8A3A_b, get_didyouknow_stub);

			// add usermaphash to loadingnewmap command
			utils::hook::jump(0x12FA68_b, utils::hook::assemble(loading_new_map_cl_stub), true);
			utils::hook::call(0x54CC98_b, sv_spawn_server_stub);
			net_out_of_band_print_hook.create(game::NET_OutOfBandPrint, net_out_of_band_print_stub);

			command::add("map", [](const command::params& argument)
			{
				if (argument.size() != 2)
				{
					return;
				}

				start_map(argument[1], false);
			});

			command::add("devmap", [](const command::params& argument)
			{
				if (argument.size() != 2)
				{
					return;
				}

				party::start_map(argument[1], true);
			});

			command::add("map_restart", []()
			{
				if (!game::SV_Loaded() || game::VirtualLobby_Loaded())
				{
					return;
				}

				*reinterpret_cast<int*>(0xB7B8E60_b) = 1; // sv_map_restart
				*reinterpret_cast<int*>(0xB7B8E64_b) = 1; // sv_loadScripts
				*reinterpret_cast<int*>(0xB7B8E68_b) = 0; // sv_migrate

				utils::hook::invoke<void>(0x54BD50_b); // SV_CheckLoadGame
			});

			command::add("fast_restart", []()
			{
				if (game::SV_Loaded() && !game::VirtualLobby_Loaded())
				{
					game::SV_FastRestart(0);
				}
			});

			command::add("reconnect", [](const command::params& argument)
			{
				if (!server_connection_state.hostDefined)
				{
					console::info("Cannot connect to server.\n");
					return;
				}

				if (game::CL_IsCgameInitialized())
				{
					command::execute("disconnect");
					command::execute("reconnect");
				}
				else
				{
					connect(server_connection_state.host);
				}
			});

			command::add("connect", [](const command::params& argument)
			{
				if (argument.size() != 2)
				{
					return;
				}

				game::netadr_s target{};
				if (game::NET_StringToAdr(argument[1], &target))
				{
					connect(target);
				}
			});

			command::add("kickClient", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					console::info("usage: kickClient <num>, <reason>(optional)\n");
					return;
				}

				if (!game::SV_Loaded() || game::VirtualLobby_Loaded())
				{
					return;
				}

				std::string reason;
				if (params.size() > 2)
				{
					reason = params.join(2);
				}
				if (reason.empty())
				{
					reason = "EXE_PLAYERKICKED";
				}

				const auto client_num = atoi(params.get(1));
				if (client_num < 0 || client_num >= *game::svs_numclients)
				{
					return;
				}

				scheduler::once([client_num, reason]()
				{
					game::SV_KickClientNum(client_num, reason.data());
				}, scheduler::pipeline::server);
			});

			command::add("kick", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					console::info("usage: kick <name>, <reason>(optional)\n");
					return;
				}

				if (!game::SV_Loaded() || game::VirtualLobby_Loaded())
				{
					return;
				}

				std::string reason;
				if (params.size() > 2)
				{
					reason = params.join(2);
				}
				if (reason.empty())
				{
					reason = "EXE_PLAYERKICKED";
				}

				const std::string name = params.get(1);
				if (name == "all"s)
				{
					for (auto i = 0; i < *game::svs_numclients; ++i)
					{
						scheduler::once([i, reason]()
						{
							game::SV_KickClientNum(i, reason.data());
						}, scheduler::pipeline::server);
					}
					return;
				}

				const auto client_num = get_client_num_by_name(name);
				if (client_num < 0 || client_num >= *game::svs_numclients)
				{
					return;
				}

				scheduler::once([client_num, reason]()
				{
					game::SV_KickClientNum(client_num, reason.data());
				}, scheduler::pipeline::server);
			});

			scheduler::once([]()
			{
				sv_say_name = dvars::register_string("sv_sayName", "console", game::DvarFlags::DVAR_FLAG_NONE, "Custom name for RCON console");
			}, scheduler::pipeline::main);

			command::add("tell", [](const command::params& params)
			{
				if (params.size() < 3)
				{
					return;
				}

				const auto client_num = atoi(params.get(1));
				const auto message = params.join(2);
				const auto* const name = sv_say_name->current.string;

				game::SV_GameSendServerCommand(client_num, game::SV_CMD_CAN_IGNORE,
				                               utils::string::va("%c \"%s: %s\"", 84, name, message.data()));
				console::info("%s -> %i: %s\n", name, client_num, message.data());
			});

			command::add("tellraw", [](const command::params& params)
			{
				if (params.size() < 3)
				{
					return;
				}

				const auto client_num = atoi(params.get(1));
				const auto message = params.join(2);

				game::SV_GameSendServerCommand(client_num, game::SV_CMD_CAN_IGNORE,
				                               utils::string::va("%c \"%s\"", 84, message.data()));
				console::info("%i: %s\n", client_num, message.data());
			});

			command::add("say", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					return;
				}

				const auto message = params.join(1);
				const auto* const name = sv_say_name->current.string;

				game::SV_GameSendServerCommand(
					-1, game::SV_CMD_CAN_IGNORE, utils::string::va("%c \"%s: %s\"", 84, name, message.data()));
				console::info("%s: %s\n", name, message.data());
			});

			command::add("sayraw", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					return;
				}

				const auto message = params.join(1);

				game::SV_GameSendServerCommand(-1, game::SV_CMD_CAN_IGNORE,
				                               utils::string::va("%c \"%s\"", 84, message.data()));
				console::info("%s\n", message.data());
			});

			command::add("hash", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					return;
				}

				const auto hash = party::get_file_hash(params.get(1));
				console::info("hash output: %s\n", hash.data());
			});

			// X3 (10 Dec): a client announces its card; the server remembers it and answers with the
			// whole table, which the client publishes in `mwx_cards` for the lobby wrapper.
			network::on("mwxCards", [](const game::netadr_s& target, const std::string& data)
			{
				cards_store(data);
				cards_store(cards_local_entry());
				const auto table = cards_table();

				// the host's own lobby reads the same dvar, so publish the table here too
				scheduler::once([table]()
				{
					game::Dvar_SetFromStringByNameFromSource("mwx_cards", table.data(),
						game::DVAR_SOURCE_INTERNAL);
				}, scheduler::pipeline::main);

				network::send(target, "cardsResponse", table, '\n');
			});

			network::on("cardsResponse", [](const game::netadr_s&, const std::string& data)
			{
				scheduler::once([data]()
				{
					game::Dvar_SetFromStringByNameFromSource("mwx_cards", data.data(),
						game::DVAR_SOURCE_INTERNAL);
				}, scheduler::pipeline::main);
			});

			// the client side of the same exchange: one announce every few seconds while connected
			// (the host has no target address, its own card comes from the dvars directly)
			if (!game::environment::is_dedi())
			{
				scheduler::loop([]()
				{
					const auto& target = get_target();
					if (!target.port)
					{
						return;
					}

					const auto entry = cards_local_entry();
					if (!entry.empty())
					{
						network::send(target, "mwxCards", entry, '\n');
					}
				}, scheduler::pipeline::main, 3s);
			}

			network::on("getInfo", [](const game::netadr_s& target, const std::string& data)
				{
					const auto mapname = get_dvar_string("mapname");

					utils::info_string info;
					info.set("challenge", data);
					info.set("gamename", "HMW");
					info.set("gameversion", hmw_tcp_utils::get_version());
					info.set("hostname", get_dvar_string("sv_hostname"));
					const auto mwx_gamemode = get_dvar_string("mwx_gamemode");
				info.set("gametype", mwx_gamemode.empty() ? get_dvar_string("g_gametype") : mwx_gamemode);
					info.set("sv_motd", get_dvar_string("sv_motd"));
					info.set("xuid", utils::string::va("%llX", steam::SteamUser()->GetSteamID().bits));
					info.set("mapname", mapname);
					info.set("isPrivate", get_dvar_string("g_password").empty() ? "0" : "1");
					info.set("clients", utils::string::va("%i", get_client_count()));
					info.set("bots", utils::string::va("%i", get_bot_count()));
					info.set("sv_maxclients", utils::string::va("%i", *game::svs_numclients));
					info.set("protocol", utils::string::va("%i", PROTOCOL));
					info.set("playmode", utils::string::va("%i", game::Com_GetCurrentCoDPlayMode()));
					info.set("sv_running", utils::string::va("%i", get_dvar_bool("sv_running") && !game::VirtualLobby_Loaded()));
					info.set("dedicated", utils::string::va("%i", get_dvar_bool("dedicated")));
					info.set("sv_wwwBaseUrl", get_dvar_string("sv_wwwBaseUrl"));

					// ERA-SPLIT: the host's era, so a LAN client and the server browser know it before
					// they join (the client adopts it in connect_to_server_tcp)
					info.set("mwx_era", era::current());

					// R7: the host's player card ids (the client-side lobby wrapper reads them)
					const auto card_int = [](const char* name)
					{
						const auto* dvar = game::Dvar_FindVar(name);
						return dvar ? std::to_string(dvar->current.integer) : std::string("0");
					};
					info.set("mwx_card_patch", card_int("mwx_card_patch"));
					info.set("mwx_card_backing", card_int("mwx_card_backing"));
					info.set("mwx_card_background", card_int("mwx_card_background"));

					if (!fastfiles::is_stock_map(mapname))
					{
						for (const auto& file : usermap_files)
						{
							const auto path = party::get_usermap_file_path(mapname, file.extension);
							const auto hash = party::get_file_hash(path);
							info.set(file.name, hash);
						}
					}

					const auto fs_game = get_dvar_string("fs_game");
					info.set("fs_game", fs_game);

					if (!fs_game.empty())
					{
						for (const auto& file : mod_files)
						{
							const auto hash = party::get_file_hash(utils::string::va("%s/mod%s",
								fs_game.data(), file.extension.data()));
							info.set(file.name, hash);
						}
					}

					network::send(target, "infoResponse", info.build(), '\n');
				});
		}
	};
}

REGISTER_COMPONENT(party::component)
