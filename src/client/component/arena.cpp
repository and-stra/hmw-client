#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "arena.hpp"

#include "game/game.hpp"

#include "filesystem.hpp"
#include "console.hpp"
#include "localized_strings.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/memory.hpp>

#include <cctype>
#include <filesystem>
#include <map>
#include <mutex>
#include <set>
#include <string>

#define MAX_ARENAS 128

// PT-FIX-3 follow-up item 1: HMW's basemaps.arena has 75 entries (the separators are non-ASCII),
// so the engine's 64-slot arena list was full before any usermap and the AW maps never got an
// arena. Own a 128-slot array and point the three engine reads at it (AW-FIX-1.md "Architecture").

namespace arena
{
	namespace
	{
		std::recursive_mutex arena_mutex;
		// AWFIX: usermaps parsed since the last full arena (re)load, so a map load does not add the
		// same arena twice
		std::set<std::string> parsed_usermaps;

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

		std::string to_lower(const std::string& value)
		{
			std::string result = value;
			for (auto& c : result)
			{
				c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
			}
			return result;
		}

		// the .arena text is `{ map "mp_x" longname "MPUI_X" ... }` blocks; keep every block by its
		// map value so a lookup does not have to know the engine's infostring layout
		void parse_arena_values(const std::string& text)
		{
			arena_values block{};
			size_t i = 0;
			const auto commit = [&block]()
			{
				const auto map = block.find("map");
				if (map != block.end() && !map->second.empty())
				{
					custom_values[to_lower(map->second)] = block;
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

		bool parse_arena(const std::string& path)
		{
			std::lock_guard<std::recursive_mutex> _0(arena_mutex);

			std::string buffer{};
			if (filesystem::read_file(path, &buffer) && !buffer.empty())
			{
				parse_arena_values(buffer);
				*game::ui_num_arenas += game::GameInfo_ParseArenas(buffer.data(), MAX_ARENAS - *game::ui_num_arenas,
					&arena_infos[*game::ui_num_arenas]);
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
			parse_arena_values(std::string(rawfile_buffer, len));
			*game::ui_num_arenas += game::GameInfo_ParseArenas(rawfile_buffer, MAX_ARENAS - *game::ui_num_arenas,
				&arena_infos[*game::ui_num_arenas]);
			return true;
		}

		void load_arenas_stub()
		{
			*game::ui_num_arenas = 0;
			*game::ui_arena_buf_pos = 0;
			{
				std::lock_guard<std::recursive_mutex> _0(arena_mutex);
				parsed_usermaps.clear();
				custom_values.clear();
			}

			parse_arena("mp/basemaps.arena");
			console::info("arena: %d after basemaps\n", *game::ui_num_arenas);

			// PT-FIX-3 follow-up item 1: every installed usermap (HMW's basemaps are 75, so the
			// 64-slot list was full before any usermap; 75 + ~50 <= 128)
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
						load_usermap_arena(entry.path().filename().string());
					}
				}
			}
			console::info("arena: %d after usermaps\n", *game::ui_num_arenas);

			// the current map, if its arena was not parsed above
			const auto mapname = game::Dvar_FindVar("ui_mapname");
			if (mapname && mapname->current.string)
			{
				load_usermap_arena(mapname->current.string);
			}

			console::info("arena: %d arena(s) loaded (buffer pos %d)\n", *game::ui_num_arenas,
				*game::ui_arena_buf_pos);
		}

		// GameInfo_GetMapCustom(key, mapname): the engine's map-info list, else the arena text we
		// parsed (dedicated servers never build the list)
		const char* get_map_custom_stub(const char* key, const char* mapname)
		{
			const auto* result = get_map_custom_hook.invoke<const char*>(key, mapname);
			if ((result && *result) || !key || !*key || !mapname || !*mapname)
			{
				return result;
			}

			std::lock_guard<std::recursive_mutex> _0(arena_mutex);
			if (*game::ui_num_arenas == 0)
			{
				// dedicated server: nothing loaded the arena list yet
				load_arenas_stub();
			}

			const auto map = custom_values.find(to_lower(mapname));
			if (map != custom_values.end())
			{
				const auto value = map->second.find(to_lower(key));
				if (value != map->second.end())
				{
					return value->second.c_str();
				}
			}

			return result;
		}
	}

	void load_usermap_arena(const std::string& map)
	{
		if (map.empty())
		{
			return;
		}

		{
			std::lock_guard<std::recursive_mutex> _0(arena_mutex);
			if (parsed_usermaps.contains(map))
			{
				return;
			}
			parsed_usermaps.insert(map);
		}

		const auto path = "hmw-usermaps/"s + map + "/" + map + ".arena";
		const auto ok = parse_arena(path);
		console::info("arena: usermap arena %s %s\n", path.data(), ok ? "loaded" : "missing");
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
		}
	};
}

REGISTER_COMPONENT(arena::component)
