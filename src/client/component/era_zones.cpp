#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "asset_journal.hpp"
#include "command.hpp"
#include "console.hpp"
#include "era.hpp"
#include "era_zones.hpp"
#include "fastfiles.hpp"
#include "load_timing.hpp"
#include "memory.hpp"
#include "scheduler.hpp"
#include "weapon.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/hook.hpp>
#include <utils/memory.hpp>
#include <utils/string.hpp>

// Every era loads only the zones it needs (user, 25 Dec 2026: "loading only the necessary zones is very
// important, else we cannot have other eras"; no restart of the game or the renderer at a switch).
//
// The switch happens in the main menu, where no level is loaded: the zones only the old era needs are
// unloaded through the engine's own group free (DB_LoadXAssets with freeFlags), the
// missing ones are loaded in the background, and the menu Lua restarts when the database is idle.
//
// The split so far (memory from the load trace, 25 Dec): mwx_mw2_rifles 195 MB, mwx_mw2_smg_lmg_sniper
// 800 MB and mwx_mw2_secondaries 585 MB hold only Modern Warfare 2 guns; mwx_weapons (1239 MB) holds
// MWR's DLC guns next to the MW3 / Ghosts / AW guns of HMW's mix. work\era-split has the finer split.
namespace era_zones
{
	namespace
	{
		std::vector<std::string> loaded;
		bool busy = false;

		// The marker of the era's set. The engine frees zones by these group flags only (0x39B210): it
		// waits for the renderer, unloads the assets, takes the zones off its memory stack from the top
		// and closes the gap in the zone list. DB_UnloadXZones alone (the MODS path) skips the last two:
		// the stack has room for 32 entries, 28 are used after the start, and the second switch ended
		// in "out of memory (7)" (25 Dec).
		//
		// It must be the ONLY flag of these zones: the engine first ORs the flags of every zone that
		// matches freeFlags and then frees every zone that has any of them (0x397673, 0x397701). With
		// DB_ZONE_COMMON next to it the whole base went ("Could not load default asset ... surfacefx").

		game::dvar_t* enabled_dvar = nullptr;

		// the dvar is registered on the main pipeline, the startup list is needed before that
		bool enabled()
		{
			return !enabled_dvar || enabled_dvar->current.enabled;
		}

		std::string join(const std::vector<std::string>& list)
		{
			std::string result;
			for (const auto& name : list)
			{
				result.append(result.empty() ? "" : " ").append(name);
			}
			return result.empty() ? "-" : result;
		}

		// $perLocalClient (the client's and the snapshot's state, 0.7 MB): the engine takes it from the low
		// zone stack when a map loads, that is on top of the era's set, and keeps it until the next map.
		// Freeing the set in the menu after a match sets the stack back below it and the new set is
		// loaded over the live client (25 Dec, crash 0x12D8B6). It gets a place of its own.
		struct
		{
			alignas(128) char data[0x100000];
			std::size_t used;
		} client_memory;

		void client_memory_begin(const char*, int)
		{
			client_memory.used = 0;
		}

		void* client_memory_alloc(const std::size_t size, const unsigned int, const int)
		{
			const auto start = (client_memory.used + 127) & ~static_cast<std::size_t>(127);
			if (start + size > sizeof(client_memory.data))
			{
				game::Sys_Error("era_zones: client memory too small (%zu + %zu)", start, size);
			}

			client_memory.used = start + size;
			return client_memory.data + start;
		}

		// After a match the menu runs on top of the virtual lobby: a live map whose soldier holds a gun of
		// the era's set. It ends before the set goes. The steps are the engine's own (0x13CA55-0x13CADC, the
		// end of the lobby before a real map); a menu that needs the lobby starts it again.
		void close_virtual_lobby()
		{
			if (!*game::virtualLobby_loaded)
			{
				return;
			}

			const auto* sv_running = *reinterpret_cast<game::dvar_t**>(0x2E6EDE0_b);
			if (sv_running && sv_running->current.enabled)
			{
				*reinterpret_cast<bool*>(0x2DE3658_b) = true; // the server is to end
			}

			utils::hook::invoke<void>(0x41F760_b);
			*reinterpret_cast<bool*>(0x2E6EC9E_b) = false;
			utils::hook::invoke<void>(0x17EA10_b);
			utils::hook::invoke<void>(0x12E770_b, 0); // CL_Disconnect
			utils::hook::invoke<void>(0x4F86D0_b); // the server thread stops ...
			utils::hook::invoke<void>(0x4F7B70_b);
			*reinterpret_cast<bool*>(0x2DCFE10_b) = false;
			utils::hook::invoke<void>(0x4F7C70_b);
			utils::hook::invoke<void>(0x13AB70_b, 0);
			utils::hook::invoke<void>(0x5543A0_b, "EXE_SERVERKILLED");
			utils::hook::invoke<void>(0x17D180_b);
			utils::hook::invoke<void>(0x135600_b);
			utils::hook::invoke<void>(0x157E10_b);
			*game::virtualLobby_loaded = false;
		}

		// the engine frees a zone by setting the stack back to its start: nothing may lie above the set
		std::string above_set()
		{
			const auto& low = game::g_mem->prim[game::PHYS_ALLOC_LOW];
			const auto count = std::min(low.allocListCount, 32u);
			auto first = count;
			for (auto i = 0u; i < count; ++i)
			{
				const auto* name = low.allocList[i].name;
				const auto ours = name && std::find(loaded.begin(), loaded.end(), name) != loaded.end();
				if (ours && first == count)
				{
					first = i;
				}
				else if (!ours && first != count)
				{
					return name ? name : "(freed)";
				}
			}

			return {};
		}

		// load `zones` as the era's set; free_old = the engine frees the present set first, in one call
		void load(const std::vector<std::string>& zones, const bool free_old)
		{
			auto* allocator = utils::memory::get_allocator();
			auto* info = allocator->allocate_array<game::XZoneInfo>(zones.size() + 1);
			const auto _ = gsl::finally([&]
			{
				allocator->free(info);
			});

			auto count = 0u;
			for (const auto& zone : zones)
			{
				if (!fastfiles::exists(zone))
				{
					console::error("[era zones] no zone file %s\n", zone.data());
					continue;
				}

				info[count].name = zone.data();
				info[count].allocFlags = game::DB_ZONE_ERA | game::DB_ZONE_LOW;
				info[count].freeFlags = free_old ? game::DB_ZONE_ERA : 0;
				++count;
			}

			if (count > 0)
			{
				game::DB_LoadXAssets(info, count, game::DBSyncMode::DB_LOAD_ASYNC_NO_SYNC_THREADS);
			}
		}
	}

	std::vector<std::string> set_for(const std::string& era)
	{
		// inside the set the order of the old startup list: a name in two zones resolves to the later one
		std::vector<std::string> zones{};
		const auto all = !enabled() || (era != "mwr" && era != "mw2");
		if (all || era == "mw2")
		{
			zones.emplace_back("mwx_mw2_rifles");
			zones.emplace_back("mwx_mw2_smg_lmg_sniper");
			zones.emplace_back("mwx_mw2_secondaries");
			// ERAFILES (25 Dec): the three HMW MW2 attachments era mw2 lost with mwx_weapons
			// (iw5silencerar / iw5silencersmg / iw5heartbeat: "Unknown attachment"). era hmw keeps
			// exactly the zones it had, so this is added for era mw2 only.
			if (!all)
			{
				zones.emplace_back("mwx_mw2_plus");
			}
		}

		if (all || era == "mwr")
		{
			zones.emplace_back("mwx_weapons");
			// ERAFILES (25 Dec): what era mwr lacks without the mwx_mw2_* zones - the MWR patch
			// guns (PKM, Ranger, D-25S, .44 Magnum), the three MWR sniper scope attachments
			// (barrettscope / m21scope / m40a3scope) and the MWR art HMW kept in hmw_smg.
			if (!all)
			{
				zones.emplace_back("mwx_mwr");
			}
		}

		return zones;
	}

	std::vector<std::string> list_for(const std::string& era)
	{
		// shared zones first, the era's set on top of the engine's zone memory stack
		std::vector<std::string> zones{"mwx_ui", "mwx_gameplay", "mwx_attachments", "mwx_factions"};
		const auto set = set_for(era);
		zones.insert(zones.end(), set.begin(), set.end());
		return zones;
	}

	int alloc_flags(const std::string& zone)
	{
		static const std::unordered_set<std::string> shared{"mwx_ui", "mwx_gameplay", "mwx_attachments", "mwx_factions"};
		// a mod's zone lies above the set and overrides it: it goes and comes with the set
		return shared.contains(zone) ? game::DB_ZONE_COMMON | game::DB_ZONE_CUSTOM
			// LOW: with ERA alone the set lies on the HIGH stack above the menu's zones, and the engine's
			// zone free (0x5A5410) sets the stack back to the START of the freed zone without a look at what
			// lies above: the next map load wrote over the era's guns (25 Dec, crash 0x3667C3)
			: game::DB_ZONE_ERA | game::DB_ZONE_LOW;
	}

	void set_loaded(const std::vector<std::string>& zones)
	{
		loaded.clear();
		for (const auto& zone : zones)
		{
			if (alloc_flags(zone) & game::DB_ZONE_ERA)
			{
				loaded.push_back(zone);
			}
		}
	}

	void apply(const std::string& era, std::function<void()> done)
	{
		if (busy)
		{
			// a second switch during the load: the running one looks at the era again when it is done
			return;
		}

		auto wanted = set_for(era);
		if (!loaded.empty() && loaded.back() == "mod")
		{
			wanted.emplace_back("mod");
		}

		if (wanted == loaded)
		{
			done();
			return;
		}

		const auto above = above_set();
		if (!above.empty())
		{
			console::error("[era zones] %s lies above the era's zones, they stay as they are\n", above.data());
			load_timing::log_line("[era zones] REFUSED, above the set: " + above);
			memory::log_zone_memory("refused");
			done();
			return;
		}

		busy = true;
		const auto start = game::Sys_Milliseconds();
		load_timing::log_line(utils::string::va("[era zones] %s: free %s | load %s", era.data(),
			join(loaded).data(), join(wanted).data()));
		memory::log_zone_memory("before");

		close_virtual_lobby();

		// everything the client kept from the old zones (tables, attachments, era copies)
		load_timing::log_line(utils::string::va("[era zones] %zu change(s) in loaded assets taken back",
			asset_journal::undo()));
		fastfiles::drop_asset_caches();
		load(wanted, !loaded.empty());
		loaded = wanted;

		scheduler::schedule([start, era, done = std::move(done)]
		{
			if (!game::Sys_IsDatabaseReady2())
			{
				return scheduler::cond_continue;
			}

			busy = false;
			auto entries = 0, names = 0;
			fastfiles::enum_assets(game::ASSET_TYPE_ATTACHMENT, [&entries](game::XAssetHeader) { ++entries; }, true);
			fastfiles::enum_assets(game::ASSET_TYPE_ATTACHMENT, [&names](game::XAssetHeader) { ++names; }, false);
			load_timing::log_line(utils::string::va("[era zones] attachments: %i of %i places, %i different (limit 255)",
				entries, game::g_poolSize[game::ASSET_TYPE_ATTACHMENT], names));
			weapon::patch_frontend_defs();
			memory::log_zone_memory("after");
			load_timing::log_line(utils::string::va("[era zones] %s ready: %i ms, zone slots %u",
				era.data(), game::Sys_Milliseconds() - start, *game::g_zoneCount));

			if (era::current() != era)
			{
				apply(era::current(), done);
				return scheduler::cond_end;
			}

			done();
			return scheduler::cond_end;
		}, scheduler::pipeline::main, 100ms);
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (!game::environment::is_dedi())
			{
				utils::hook::call(0x12BF2E_b, client_memory_begin);
				utils::hook::call(0x12BF3F_b, client_memory_alloc);
				utils::hook::call(0x12BF8C_b, client_memory_alloc);
				utils::hook::call(0x12BFB8_b, client_memory_alloc);
				utils::hook::nop(0x12BFD9_b, 5); // PMem_EndAlloc
				utils::hook::nop(0x1324F9_b, 5); // PMem_Free in CL_ShutdownMemory
			}

			command::add("mwx_vlobby_close", []
			{
				close_virtual_lobby();
			});

			scheduler::once([]
			{
				enabled_dvar = dvars::register_bool("mwx_era_zones", true, game::DVAR_FLAG_NONE,
					"Load only the content zones of the current era (0 = every era keeps all zones)");
			}, scheduler::pipeline::main);
		}
	};
}

REGISTER_COMPONENT(era_zones::component)
