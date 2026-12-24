#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "arena.hpp"
#include "armies.hpp"

#include "game/game.hpp"

#include "filesystem.hpp"
#include "console.hpp"
#include "localized_strings.hpp"
#include "dvars.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/memory.hpp>

#include <cctype>
#include <cstring>
#include <filesystem>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <utility>
#include <vector>

#define MAX_ARENAS 128

// PT-FIX-3 follow-up item 1: HMW's basemaps.arena has 75 entries (the separators are non-ASCII),
// so the engine's 64-slot arena list was full before any usermap and the AW maps never got an
// arena. Own a 128-slot array and point the three engine reads at it (AW-FIX-1.md "Architecture").

namespace arena
{
	namespace
	{
		// CLEAN-STATE C2 (14 Dec): one reload at a time, and no lookup during a reload. MenuSmoke run1-27201.log
		// had two reloads interleaved ("75 after basemaps" then "76 after basemaps", "128 after usermaps"
		// twice): load_arenas_stub reset the count to 0 outside the lock, a GetMapCustom on another thread saw 0
		// and started a second reload (the old "dedicated server" branch ran on clients too), both wrote the
		// shared engine arena buffer and mp_rust's envmod lookup read a neighbouring field ("Customization:
		// Unknown environment group: loadscreen_mp_rust" / its gametype line / its description).
		// Timed: a lookup that cannot get the lock in 2 s logs and goes on (never a lock-order hang).
		using arena_mutex_t = std::recursive_timed_mutex;
		arena_mutex_t arena_mutex;
		// AWFIX: usermaps parsed since the last full arena (re)load, so a map load does not add the
		// same arena twice
		// ARENA-LAZY (option D, 14 Dec): this is now the set of usermaps handed to the ENGINE list -
		// only the current/selected one(s). Every installed usermap is in custom_values instead.
		std::set<std::string> parsed_usermaps;
		// ARENA-LAZY: installed usermaps (hmw-usermaps/<map>/<map>.arena exists), lower case
		std::set<std::string> installed_usermaps;
		int base_arenas = 0;      // engine entries after basemaps.arena
		int on_demand_arenas = 0; // usermap arenas handed to the engine since the last reload

		// PT-FIX-3 follow-up item 1: HMW's basemaps.arena has 75 entries (the separators are
		// non-ASCII, a plain regex counts 18), so the engine's 64-slot list is already full before
		// any usermap. Own the array at 128 and point the three engine reads at it
		// (AW-FIX-1.md "Architecture": lea 0x4DE4A9/0x4DE553/0x4DE57B, 7 bytes, disp32 at +3).
		char* arena_infos[MAX_ARENAS] = {};

		// PT-FIX-3 follow-up item 1 (10 Dec): the engine's map-info list (built from arena_infos by
		// UI_BuildMapInfos 0x4DE430) is only built when the frontend asks for it, so in a dedicated
		// server process it stays empty and `getmapcustom()` returns "" for every map (the gametype
		// then falls back to game["allies"] = marines). Keep the arena key/values ourselves and
		// answer GetMapCustom (0x4DDCF0) when the engine has nothing.
		using arena_values = std::map<std::string, std::string>;
		std::map<std::string, arena_values> custom_values;   // lower-case map name -> lower-case key -> value
		utils::hook::detour get_map_custom_hook;

		// EVENING-FIX-14DEC (14 Dec): the engine keeps the char* this hook returns for as long as the
		// customization screen lives, but load_arenas_stub() clears custom_values on every arena
		// reload (a party start reloads) - the engine then read freed memory that the next parse had
		// already reused (MenuSmoke: "Customization: Unknown environment group: <a stock mp_rust
		// field>"). Every value handed to the engine lives here instead: never cleared, and a
		// std::set node keeps its address (insert of an equal string returns the existing node).
		std::set<std::string> interned_values;

		// one line per (key, map) the fallback answered - the old log could not say which map or key
		// went through the fallback path
		std::set<std::pair<std::string, std::string>> fallback_logged;

		std::string to_lower(const std::string& value)
		{
			std::string result = value;
			for (auto& c : result)
			{
				c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
			}
			return result;
		}

		const char* intern_value(const std::string& value)
		{
			std::lock_guard<arena_mutex_t> _0(arena_mutex);
			return interned_values.insert(value).first->c_str();
		}

		// the .arena text is `{ map "mp_x" longname "MPUI_X" ... }` blocks; keep every block by its
		// map value so a lookup does not have to know the engine's infostring layout. `blocks`
		// collects the map of every block in file order (the cap check compares it with what the
		// engine took).
		void parse_arena_values(const std::string& text, std::vector<std::string>* blocks)
		{
			arena_values block{};
			size_t i = 0;
			const auto commit = [&block, blocks]()
			{
				const auto map = block.find("map");
				if (map != block.end() && !map->second.empty())
				{
					custom_values[to_lower(map->second)] = block;
				}
				if (blocks && !block.empty())
				{
					blocks->push_back(map != block.end() && !map->second.empty() ? map->second : "<no map>"s);
				}
				block.clear();
			};

			while (i < text.size())
			{
				const auto c = static_cast<unsigned char>(text[i]);
				if (c == '{')
				{
					block.clear();
					++i;
					continue;
				}
				if (c == '}')
				{
					commit();
					++i;
					continue;
				}
				if (std::isspace(c))
				{
					++i;
					continue;
				}

				const auto key_start = i;
				while (i < text.size() && (std::isalnum(static_cast<unsigned char>(text[i])) || text[i] == '_'))
				{
					++i;
				}
				if (i == key_start)
				{
					++i;
					continue;
				}

				const auto key = to_lower(text.substr(key_start, i - key_start));
				while (i < text.size() && std::isspace(static_cast<unsigned char>(text[i])))
				{
					++i;
				}
				if (i >= text.size() || text[i] != '"')
				{
					continue;
				}

				const auto value_start = ++i;
				while (i < text.size() && text[i] != '"')
				{
					++i;
				}
				block[key] = text.substr(value_start, i - value_start);
				if (i < text.size())
				{
					++i;
				}
			}

			commit();
		}

		// the engine list is ui_arena_infos[128] and the UI list stops at 128 as well (cmp eax, 0x80 at
		// 0x4DE9EA). GameInfo_ParseArenas parses from the start of the buffer, so the blocks it did
		// not take are the tail of the file: with 75 basemaps + 53 usermaps we are AT the cap and the
		// late maps (alphabetically mp_village ...) are dropped silently.
		void report_cap(const std::string& path, const std::vector<std::string>& blocks, const int added)
		{
			if (added < 0 || static_cast<size_t>(added) >= blocks.size())
			{
				return;
			}

			std::string dropped{};
			for (auto i = static_cast<size_t>(added); i < blocks.size(); ++i)
			{
				if (!dropped.empty())
				{
					dropped += ", ";
				}
				dropped += blocks[i];
			}

			console::info("arena: cap %d reached, dropped: %s (%s)\n", MAX_ARENAS, dropped.data(), path.data());
		}

		bool parse_arena(const std::string& path)
		{
			std::lock_guard<arena_mutex_t> _0(arena_mutex);

			std::string buffer{};
			if (filesystem::read_file(path, &buffer) && !buffer.empty())
			{
				std::vector<std::string> blocks;
				parse_arena_values(buffer, &blocks);
				const auto added = game::GameInfo_ParseArenas(buffer.data(), MAX_ARENAS - *game::ui_num_arenas,
					&arena_infos[*game::ui_num_arenas]);
				*game::ui_num_arenas += added;
				report_cap(path, blocks, added);
				return true;
			}

			if (!game::DB_XAssetExists(game::ASSET_TYPE_RAWFILE, path.data()) ||
				game::DB_IsXAssetDefault(game::ASSET_TYPE_RAWFILE, path.data()))
			{
				return false;
			}

			const auto rawfile = game::DB_FindXAssetHeader(game::ASSET_TYPE_RAWFILE, path.data(), 0).rawfile;
			const auto len = game::DB_GetRawFileLen(rawfile);

			const auto rawfile_buffer = utils::memory::get_allocator()->allocate_array<char>(len);
			const auto _1 = gsl::finally([&]
			{
				utils::memory::get_allocator()->free(rawfile_buffer);
			});

			game::DB_GetRawBuffer(rawfile, rawfile_buffer, len);
			std::vector<std::string> blocks;
			parse_arena_values(std::string(rawfile_buffer, len), &blocks);
			const auto added = game::GameInfo_ParseArenas(rawfile_buffer, MAX_ARENAS - *game::ui_num_arenas,
				&arena_infos[*game::ui_num_arenas]);
			*game::ui_num_arenas += added;
			report_cap(path, blocks, added);
			return true;
		}

		void load_arenas_stub()
		{
			std::lock_guard<arena_mutex_t> _0(arena_mutex);
			console::info("arena: reload on thread %u\n", GetCurrentThreadId());
			*game::ui_num_arenas = 0;
			*game::ui_arena_buf_pos = 0;
			parsed_usermaps.clear();
			custom_values.clear();

			parse_arena("mp/basemaps.arena");
			base_arenas = *game::ui_num_arenas;
			on_demand_arenas = 0;
			console::info("arena: %d after basemaps\n", *game::ui_num_arenas);

			// ARENA-LAZY (option D, user 14 Dec): the engine list is 128 slots (cmp eax,0x80 at 0x4DE9EA,
			// ~90 refs) and 75 basemaps + every installed usermap filled it - the alphabetically late maps
			// were dropped. Every usermap arena goes into OUR store (custom_values: factions, envmod,
			// gametypes - get_map_custom_stub answers from it); the engine gets only the current/selected
			// usermap (load_usermap_arena: here, on a ui_mapname change, and at the usermap's zone load).
			// The MW3/AW tabs are Lua lists with their own name + card and never read the engine list.
			installed_usermaps.clear();
			{
				std::error_code ec;
				if (std::filesystem::is_directory("hmw-usermaps", ec))
				{
					for (const auto& entry : std::filesystem::directory_iterator("hmw-usermaps", ec))
					{
						if (!entry.is_directory())
						{
							continue;
						}
						const auto map = entry.path().filename().string();
						// CLEAN-NIGHT step 2.1: WaW is parked (mwx_waw_maps, default off) - its
						// arenas are not indexed, so they never reach the engine list either.
						if (!armies::waw_maps_enabled() && to_lower(map).rfind("mp_waw_", 0) == 0)
						{
							continue;
						}
						std::string buffer{};
						if (filesystem::read_file("hmw-usermaps/"s + map + "/" + map + ".arena", &buffer) &&
							!buffer.empty())
						{
							parse_arena_values(buffer, nullptr);
							installed_usermaps.insert(to_lower(map));
						}
					}
				}
			}
			console::info("arena: %zu usermap arena(s) indexed (not in the engine list)\n",
				installed_usermaps.size());

			// the current map
			const auto mapname = game::Dvar_FindVar("ui_mapname");
			if (mapname && mapname->current.string)
			{
				load_usermap_arena(mapname->current.string);
			}

			console::info("arena: engine %d (base %d + on-demand %d, buffer pos %d)\n", *game::ui_num_arenas,
				base_arenas, on_demand_arenas, *game::ui_arena_buf_pos);
		}

		// GameInfo_GetMapCustom(key, mapname): the engine's map-info list, else the arena text we
		// parsed (dedicated servers never build the list)
		// CLEAN-STATE C2 (14 Dec): "Customization: Unknown environment group: <mp_rust field>" survived
		// the interning (MenuSmoke 19:53, `loadscreen_mp_rust`, no fallback line) - the engine's own
		// map-info answer is the suspect. One line per (key, map) and one per value change.
		std::map<std::pair<std::string, std::string>, std::string> answers_logged;
		std::mutex answers_mutex; // not arena_mutex: also called after a timed-out try_lock

		void log_answer(const char* key, const char* mapname, const char* result, const char* source)
		{
			if (!key || !mapname)
			{
				return;
			}

			std::lock_guard<std::mutex> _0(answers_mutex);
			const auto entry = std::make_pair(std::string(key), std::string(mapname));
			const std::string value = result ? result : "<null>";
			const auto previous = answers_logged.find(entry);
			if (previous != answers_logged.end() && previous->second == value)
			{
				return;
			}

			console::info("arena: getmapcustom %s %s -> '%s' (%s%s, thread %u, arenas %d)\n", key, mapname,
				value.data(), source, previous != answers_logged.end() ? ", CHANGED" : "", GetCurrentThreadId(),
				*game::ui_num_arenas);
			answers_logged[entry] = value;
		}

		// v16: the stock MWR maps' own two factions and environment (the stock game's
		// mp/basemaps.arena, dumped). HMW's hmw_pre_gfx ships an 18-entry basemaps.arena that does
		// not list most stock maps, and the engine's lookup then answers ANOTHER map's row -
		// `[mwx-faction] mp_crash: allies=rangers axis=opfor` while the stock arena says
		// marines/opfor. That is the HUD's "RANGER" on a stock map (the faction row decides the
		// team name, the emblem and the announcer). The stock value wins here for the three keys
		// the arena owns. v17: the axis refs are `opfor_mwr`/`russian_mwr`, MWR-only copies of the
		// stock rows, because `opfor`/`russian` are also the MW2/MW3 ports' faction refs and those
		// keep HMW's MW2 art - a stock map now shows MWR's own art on both sides.
		struct stock_arena_def
		{
			const char* map;
			const char* allies;
			const char* axis;
			const char* environment;
		};

		constexpr stock_arena_def stock_arenas[] =
		{
			{"mp_convoy", "marines", "opfor_mwr", "desert"},
			{"mp_backlot", "marines", "opfor_mwr", "desert"},
			{"mp_bloc", "sas", "russian_mwr", "woodland"},
			{"mp_bog", "marines", "opfor_mwr", "desert"},
			{"mp_broadcast", "marines", "opfor_mwr", "desert"},
			{"mp_carentan", "sas", "russian_mwr", "urban"},
			{"mp_countdown", "sas", "russian_mwr", "woodland"},
			{"mp_crash", "marines", "opfor_mwr", "desert"},
			{"mp_creek", "sas", "russian_mwr", "woodland"},
			{"mp_crossfire", "marines", "opfor_mwr", "desert"},
			{"mp_citystreets", "marines", "opfor_mwr", "desert"},
			{"mp_farm", "sas", "russian_mwr", "woodland"},
			{"mp_killhouse", "sas", "russian_mwr", "urban"},
			{"mp_overgrown", "sas", "russian_mwr", "woodland"},
			{"mp_pipeline", "sas", "russian_mwr", "woodland"},
			{"mp_shipment", "sas", "russian_mwr", "urban"},
			{"mp_showdown", "marines", "opfor_mwr", "desert"},
			{"mp_strike", "marines", "opfor_mwr", "desert"},
			{"mp_vacant", "sas", "russian_mwr", "urban"},
			{"mp_cargoship", "sas", "russian_mwr", "urban"},
			{"mp_crash_snow", "marines", "opfor_mwr", "desert"},
			{"mp_farm_spring", "sas", "russian_mwr", "woodland"},
			{"mp_bog_summer", "marines", "opfor_mwr", "desert"},
			{"mp_vlobby_room", "sas", "russian_mwr", "urban"},
		};

		const char* stock_arena_value(const char* key, const char* mapname)
		{
			const auto wanted = to_lower(key);
			const auto map = to_lower(mapname);
			for (const auto& arena : stock_arenas)
			{
				if (map != arena.map)
				{
					continue;
				}

				if (wanted == "allieschar")
				{
					return arena.allies;
				}
				if (wanted == "axischar")
				{
					return arena.axis;
				}
				if (wanted == "environment")
				{
					return arena.environment;
				}
				return nullptr;
			}

			return nullptr;
		}

		const char* get_map_custom_stub(const char* key, const char* mapname)
		{
			std::unique_lock<arena_mutex_t> lock(arena_mutex, std::defer_lock);
			if (!lock.try_lock_for(2s))
			{
				console::warn("arena: getmapcustom %s %s waited 2 s for an arena reload (thread %u) - reading unlocked\n",
					key ? key : "", mapname ? mapname : "", GetCurrentThreadId());
			}

			const auto* result = get_map_custom_hook.invoke<const char*>(key, mapname);
			// CLEAN-NIGHT 3b (24 Dec): an installed usermap's own arena wins over the engine list.
			// The engine list can hold an older entry for the same map name (HMW's own basemaps carry
			// mp_village with tf141/militia): the engine answers the first match, so the port's
			// arena (loaded on demand, appended at the end) never won and the match ran with the
			// wrong factions - `[mwx-faction] mp_village: allies=tf141 axis=militia` while the
			// arena file says pmcmw3/africa. Stock maps are not in custom_values, so nothing changes
			// for them.
			if (key && *key && mapname && *mapname)
			{
				const auto map = custom_values.find(to_lower(mapname));
				if (map != custom_values.end())
				{
					const auto value = map->second.find(to_lower(key));
					if (value != map->second.end() && (!result || !*result || std::strcmp(result, value->second.c_str()) != 0))
					{
						log_answer(key, mapname, value->second.c_str(), "usermap arena");
						return intern_value(value->second);
					}
				}
			}

			// v16: a stock MWR map answers its own factions/environment, whatever the engine's
			// mixed arena list says (see stock_arenas)
			if (key && *key && mapname && *mapname)
			{
				if (const auto* stock = stock_arena_value(key, mapname))
				{
					if (!result || !*result || std::strcmp(result, stock) != 0)
					{
						log_answer(key, mapname, stock, "stock arena");
						return intern_value(stock);
					}
				}
			}

			if ((result && *result) || !key || !*key || !mapname || !*mapname)
			{
				log_answer(key, mapname, result, "engine");
				return result;
			}

			if (*game::ui_num_arenas == 0 && game::environment::is_dedi())
			{
				// dedicated server: nothing loaded the arena list yet (a client loads it through the engine)
				load_arenas_stub();
			}

			const auto map = custom_values.find(to_lower(mapname));
			if (map != custom_values.end())
			{
				const auto value = map->second.find(to_lower(key));
				if (value != map->second.end())
				{
					const auto entry = std::make_pair(to_lower(key), to_lower(mapname));
					if (fallback_logged.insert(entry).second)
					{
						console::info("arena: fallback %s %s -> %s\n", entry.first.data(), entry.second.data(),
							value->second.data());
					}

					// EVENING-FIX-14DEC: never a pointer into custom_values (cleared on every reload)
					return intern_value(value->second);
				}
			}

			// SIDE-DAY2 item 2: the 23 WaW ports carry no `environment` key, so the engine's costume
			// lookup (mp/costumemodeltable.csv, group1 = environment) has nothing to match and every
			// WaW map would draw a stock MWR body. Answer the pairing's own environment here; the
			// costume rows armies.cpp adds only carry `waw_pacific`/`waw_europe`, so stock maps keep
			// their own bodies.
			if (to_lower(key) == "environment")
			{
				if (const auto* waw_environment = armies::environment_for_map(mapname))
				{
					const auto entry = std::make_pair(to_lower(key), to_lower(mapname));
					if (fallback_logged.insert(entry).second)
					{
						console::info("arena: fallback %s %s -> %s (WaW armies)\n", entry.first.data(),
							entry.second.data(), waw_environment);
					}

					return intern_value(waw_environment);
				}
			}

			return result;
		}
	}

	std::string faction_for_map(const std::string& map, bool allies)
	{
		if (map.empty())
		{
			return {};
		}

		const auto* value = get_map_custom_stub(allies ? "allieschar" : "axischar", map.c_str());
		return value ? std::string(value) : std::string{};
	}

	void load_usermap_arena(const std::string& map)
	{
		if (map.empty())
		{
			return;
		}

		{
			std::lock_guard<arena_mutex_t> _0(arena_mutex);
			if (parsed_usermaps.contains(map))
			{
				return;
			}
			parsed_usermaps.insert(map);
		}

		const auto path = "hmw-usermaps/"s + map + "/" + map + ".arena";
		const auto before = *game::ui_num_arenas;
		const auto ok = parse_arena(path);
		if (ok && *game::ui_num_arenas > before)
		{
			std::lock_guard<arena_mutex_t> _0(arena_mutex);
			on_demand_arenas += *game::ui_num_arenas - before;
			// ARENA-LAZY: the map-info table (lobby name/card/faction preview, built by UI_BuildMapInfos
			// 0x4DE430 from the arena list) does not know an arena added after its build - the lobby card
			// drew a checkerboard. Mark it dirty: the next map-info reader rebuilds it (that rebuild
			// reloads the arenas through load_arenas_stub, which hands ui_mapname's usermap over again).
			*game::ui_map_infos_dirty = 1;
		}
		console::info("arena: usermap arena %s %s (engine %d = base %d + on-demand %d)\n", path.data(),
			ok ? "loaded" : "missing", *game::ui_num_arenas, base_arenas, on_demand_arenas);
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// PT-FIX-3 follow-up item 1 (10 Dec): a dedicated server is launcher::mode::server, not
			// multiplayer - it needs the arena list too (getmapcustom feeds the gametype factions)
			if (!game::environment::is_mp() && !game::environment::is_dedi())
			{
				return;
			}

			// load custom arenas
			utils::hook::jump(0x4DE030_b, load_arenas_stub);

			// X19 (10 Dec): the AW maps' arenas name the AW factions (atlas/sentinel), which HMW's
			// mp/factiontable.csv already carries (HMW soldier models + the gign stings) but whose
			// text keys no zone ships. Stock AW text.
			localized_strings::override("MP_ATLAS", "ATLAS");
			localized_strings::override("MP_ATLAS_SHORT_NAME", "ATLAS");
			localized_strings::override("MP_ATLAS_ELIMINATED", "ELIMINATED");
			localized_strings::override("MP_ATLAS_FORFEITED", "FORFEITED");
			localized_strings::override("MP_SENTINEL", "SENTINEL");
			localized_strings::override("MP_SENTINEL_SHORT_NAME", "SENTINEL");
			localized_strings::override("MP_SENTINEL_ELIMINATED", "ELIMINATED");
			localized_strings::override("MP_SENTINEL_FORFEITED", "FORFEITED");

			// PT-FIX-3 follow-up item 1: the three engine reads of ui_arena_infos (lea, 7 bytes,
			// disp32 at +3) point at our 128-slot array instead of the engine's char*[64]
			utils::hook::inject(0x4DE4A9_b + 3, &arena_infos);
			utils::hook::inject(0x4DE553_b + 3, &arena_infos);
			utils::hook::inject(0x4DE57B_b + 3, &arena_infos);

			// PT-FIX-3 follow-up item 1 (10 Dec): dedicated servers never build the map-info list
			get_map_custom_hook.create(0x4DDCF0_b, get_map_custom_stub);

			// ARENA-LAZY: a map picked in the lobby (ui_mapname) gets its engine arena right away, so the
			// lobby name / loadscreen readers find it before the next arena reload
			dvars::callback::on_new_value("ui_mapname", [](game::dvar_value* value)
			{
				if (!value || !value->string || !*value->string)
				{
					return;
				}

				const std::string map = value->string;
				{
					std::lock_guard<arena_mutex_t> _0(arena_mutex);
					if (!installed_usermaps.contains(to_lower(map)))
					{
						return;
					}
				}
				load_usermap_arena(map);
			});
		}
	};
}

REGISTER_COMPONENT(arena::component)
