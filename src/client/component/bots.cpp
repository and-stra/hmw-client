#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "scheduler.hpp"
#include "network.hpp"
#include "party.hpp"
#include "scripting.hpp"

#include "game/game.hpp"
#include "game/scripting/execution.hpp"

#include <utils/hook.hpp>
#include <utils/string.hpp>
#include <utils/cryptography.hpp>
#include <utils/io.hpp>

namespace bots
{
	namespace
	{
		// the console ring buffer is drowned by load_timing during a map load (the reason the
		// "spawnBot added no bot" report had no line to read): keep the bot decisions in a file too
		void bots_log(const std::string& line)
		{
			console::info("%s\n", line.c_str());
			utils::io::write_file("mwx-logs/bots.log", line + "\n", true);
		}

		bool can_add(std::string* why = nullptr)
		{
			const auto clients = party::get_client_count();
			const auto max = game::svs_numclients ? *game::svs_numclients : 0;
			const auto sv = game::SV_Loaded();
			const auto vlobby = game::VirtualLobby_Loaded();

			if (clients < max && sv && !vlobby)
			{
				return true;
			}

			if (why)
			{
				*why = utils::string::va("clients %i/%i, sv_loaded %i, virtual_lobby %i",
					clients, max, sv ? 1 : 0, vlobby ? 1 : 0);
			}
			return false;
		}

		void bot_team_join(const int entity_num, bool spawnAtMe = false)
		{
			const game::scr_entref_t entref{static_cast<uint16_t>(entity_num), 0};
			scheduler::once([entref, spawnAtMe, entity_num]
			{
				scripting::notify(entref, "luinotifyserver", {"team_select", 2});
				scheduler::once([entref, spawnAtMe, entity_num]
				{
					auto* _class = utils::string::va("class%d", utils::cryptography::random::get_integer() % 5);
					scripting::notify(entref, "luinotifyserver", {"class_select", _class});

					if (spawnAtMe)
					{
						scheduler::once([entity_num]
						{
							auto botEntity = scripting::call("getentbynum", { entity_num }).as<scripting::entity>();
							auto host = scripting::call("getentbynum", { 0 }).as<scripting::entity>();
							auto hostOrigin = host.call("getorigin").as<scripting::vector>();
							botEntity.call("freezecontrols", { true });
							botEntity.call("setorigin", { hostOrigin });
						}, scheduler::pipeline::server, 2s);
					}

				}, scheduler::pipeline::server, 2s);
			}, scheduler::pipeline::server, 2s);
		}

		void spawn_bot(const int entity_num, bool spawnAtMe = false)
		{
			game::SV_SpawnTestClient(&game::g_entities[entity_num]);
			bots_log(utils::string::va("[bots] added bot num %i", entity_num));
			if (game::Com_GetCurrentCoDPlayMode() == game::CODPLAYMODE_CORE)
			{
				bot_team_join(entity_num, spawnAtMe);
			}
		}

		const char* get_random_bot_name();

		void add_bot()
		{
			std::string why;
			if (!can_add(&why))
			{
				bots_log("[bots] no bot: " + why);
				return;
			}

			const auto* const bot_name = get_random_bot_name();
			const auto* bot_ent = game::SV_AddBot(bot_name);

			if (bot_ent)
			{
				spawn_bot(bot_ent->s.number, false);
			}
			else
			{
				// the retry used to be silent forever: say it once per second of trying (10 tries)
				static int tries = 0;
				if (++tries % 10 == 1)
				{
					bots_log(utils::string::va("[bots] SV_AddBot('%s') returned null, retrying (try %i)", bot_name, tries));
				}

				scheduler::once([]
				{
					add_bot();
				}, scheduler::pipeline::server, 100ms);
			}
		}

		// spawnBot can arrive while the server is still loading (the map is up, SV_Loaded() is not):
		// keep the request and retry every 250 ms, `left` times (READY-ERA-1 item 9: the request used
		// to be dropped without a word)
		void spawn_bots_when_ready(const int count, const int left)
		{
			std::string why;

			if (!can_add(&why))
			{
				if (left > 0 && !game::VirtualLobby_Loaded())
				{
					scheduler::once([count, left]
					{
						spawn_bots_when_ready(count, left - 1);
					}, scheduler::pipeline::server, 250ms);
					return;
				}

				bots_log("[bots] no bot: " + why);
				return;
			}

			const auto num = std::min(count, game::svs_numclients ? *game::svs_numclients : 0);

			for (auto i = 0; i < num; i++)
			{
				scheduler::once(add_bot, scheduler::pipeline::server, 100ms * i);
			}
		}

		void add_bot_at_me()
		{
			if (!can_add())
			{
				return;
			}

			const auto* const bot_name = get_random_bot_name();
			const auto* bot_ent = game::SV_AddBot(bot_name);

			if (bot_ent)
			{
				spawn_bot(bot_ent->s.number, true);
			}
			else
			{
				scheduler::once([]
				{
					add_bot_at_me();
				}, scheduler::pipeline::server, 100ms);
			}
		}

#ifdef DEBUG
		void teleport_to_me(const int client)
		{
			auto botEntity = scripting::call("getentbynum", { client }).as<scripting::entity>();

			if (botEntity != NULL)
			{
				auto host = scripting::call("getentbynum", { 0 }).as<scripting::entity>();
				auto hostOrigin = host.call("getorigin").as<scripting::vector>();
				botEntity.call("freezecontrols", { true });
				botEntity.call("setorigin", { hostOrigin });
			}
			else
			{
				console::error("entity %d does not exist.", client);
			}
		}
#endif

		std::vector<std::string> bot_names{};
		bool bot_names_loaded = false;

		void load_bot_data()
		{
			// S17: our own made-up name list first (mwx/bots.txt, deployed from data/mwx), HMW's
			// optional file second; without either the engine's stock names are used
			std::string bots_content;
			if (!utils::io::read_file("mwx/bots.txt", &bots_content)
				&& !utils::io::read_file("hmw-mod/bots.txt", &bots_content))
			{
				return;
			}

			auto names = utils::string::split(bots_content, '\n');
			for (auto& name : names)
			{
				name = utils::string::replace(name, "\r", "");
				if (!name.empty())
				{
					bot_names.emplace_back(name);
				}
			}
		}
		
		size_t bot_id = 0;

		const char* get_random_bot_name()
		{
			if (!bot_names_loaded)
			{
				bot_names_loaded = true;
				load_bot_data();
			}

			// only use bot names once, no dupes in names
			if (!bot_names.empty() && bot_id < bot_names.size())
			{
				bot_id %= bot_names.size();
				const auto& entry = bot_names.at(bot_id++);
				return utils::string::va("%.*s", static_cast<int>(entry.size()), entry.data());
			}

			// no list (or every name used once): the engine's stock names
			return game::SV_BotGetRandomName();
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			command::add("spawnBot", [](const command::params& params)
			{
				auto num_bots = 1;
				if (params.size() == 2)
				{
					num_bots = atoi(params.get(1));
				}

				// READY-ERA-1 item 9: a spawnBot right after a map start landed before the server
				// was loaded and was dropped without a word. Wait for the server instead (20 s).
				spawn_bots_when_ready(num_bots, 80);
			});

#ifdef DEBUG
			command::add("spawnbotatme", [](const command::params& params)
			{
				if (!can_add())
				{
					return;
				}

				auto num_bots = 1;
				if (params.size() == 2)
				{
					num_bots = atoi(params.get(1));
				}
				num_bots = std::min(num_bots, *game::svs_numclients);

				for (auto i = 0; i < num_bots; i++)
				{
					scheduler::once(add_bot_at_me, scheduler::pipeline::server, 100ms * i);
				}
			});

			command::add("teleporttome", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					return;
				}

				auto client = atoi(params.get(1));

				if (client == 0)
				{
					console::debug("cannot teleport the host to themselves.");
					return;
				}

				if ((client + 1) > party::get_client_count())
				{
					console::debug("Entity does not exist.");
					return;
				}

				scheduler::once([client]
				{
					teleport_to_me(client);
				}, scheduler::pipeline::server, 100ms);
			});
#endif // DEBUG

			// Clear bot names and reset ID on game shutdown to allow new names to be added without restarting
			scripting::on_shutdown([](bool /*free_scripts*/, bool post_shutdown)
			{
				if (!post_shutdown)
				{
					bot_names.clear();
					bot_names_loaded = false;
					bot_id = 0;
				}
			});
		}
	};
}

REGISTER_COMPONENT(bots::component)
