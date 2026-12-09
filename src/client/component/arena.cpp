#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "arena.hpp"

#include "game/game.hpp"

#include "filesystem.hpp"
#include "console.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/memory.hpp>

#include <filesystem>
#include <mutex>
#include <set>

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

		bool parse_arena(const std::string& path)
		{
			std::lock_guard<std::recursive_mutex> _0(arena_mutex);

			std::string buffer{};
			if (filesystem::read_file(path, &buffer) && !buffer.empty())
			{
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
			if (!game::environment::is_mp())
			{
				return;
			}

			// load custom arenas
			utils::hook::jump(0x4DE030_b, load_arenas_stub);

			// PT-FIX-3 follow-up item 1: the three engine reads of ui_arena_infos (lea, 7 bytes,
			// disp32 at +3) point at our 128-slot array instead of the engine's char*[64]
			utils::hook::inject(0x4DE4A9_b + 3, &arena_infos);
			utils::hook::inject(0x4DE553_b + 3, &arena_infos);
			utils::hook::inject(0x4DE57B_b + 3, &arena_infos);
		}
	};
}

REGISTER_COMPONENT(arena::component)
