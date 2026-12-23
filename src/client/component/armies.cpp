#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include "console.hpp"
#include "armies.hpp"
#include "stock_weapons.hpp"

#include <utils/memory.hpp>

#include <cstring>
#include <cctype>
#include <vector>
#include <string>
#include <mutex>

// MWX: the WaW armies of the 23 WaW ports (SIDE-DAY2 item 2) - 4 armies x 5 classes of 3P body,
// 3P head and 1P hands, added to mp/costumemodeltable.csv the way MWR's own rows work.
//
// Why the table and not a model call: H1 never sets a player's body from script (`setmodel` on a
// player does nothing in MP); the engine resolves the body/head/hands from the costume table on
// every spawn (`_teams.gsc::applycostume` -> `setcostumemodels(costume, weapon, team)`). The row
// groups are the filter: group1 = the map's `environment`, group2 = ally/!ally, group3 = the
// weapon class, group4 = !female. H1's ghillie hands are the same shape (category gloves,
// group3 sniper, viewmodel viewhands_*_ghillie_mp_camo), so a per-class hands swap is stock.
//
// The 23 ports answer `waw_pacific` / `waw_europe` for getmapcustom("environment") (arena.cpp),
// which is what keeps these rows off the stock maps: a stock map's environment is desert /
// woodland / urban, so none of the rows below can match there.
namespace armies
{
	namespace
	{
		constexpr auto costume_table = "mp/costumemodeltable.csv";

		utils::memory::allocator allocator;

		// 0-based columns of mp/costumemodeltable.csv:
		// 0 model, 1 category, 2 idIndex, 3 primaryid, 4 collision, 5 transient override,
		// 6 lobmodel, 7 viewmodel, 8 worldmat, 9 viewmat, 10..17 group1..8, 18 wetmodel,
		// 19 wetviewmodel, 20 productionLevel
		constexpr int col_model = 0;
		constexpr int col_category = 1;
		constexpr int col_id_index = 2;
		constexpr int col_primary_id = 3;
		constexpr int col_collision = 4;
		constexpr int col_lob_model = 6;
		constexpr int col_viewmodel = 7;
		constexpr int col_group1 = 10;
		constexpr int col_group2 = 11;
		constexpr int col_group3 = 12;
		constexpr int col_group4 = 13;
		constexpr int col_production = 20;

		struct army_def
		{
			const char* faction;      // the faction table ref the arenas name
			const char* key;          // short key for the log line
			const char* model_prefix; // char_<army>_player_
			const char* environment;  // group1: the map's environment for this pairing
			const char* side;         // group2: "ally" / "!ally"
			const char* hands;        // gloves row viewmodel
			const char* hands_sniper; // the ghillie hands of the rifle class, or nullptr
		};

		// WaW's own pairings (its map scripts): marines vs japanese in the Pacific,
		// russian vs german in Europe. The 23 arenas name exactly these faction refs.
		constexpr army_def army_defs[] =
		{
			{"marines_waw", "usa", "char_usa_raider_player_", "waw_pacific", "ally",
				"viewmodel_usa_marine_arms", nullptr},
			{"japanese", "jap", "char_jap_impinf_player_", "waw_pacific", "!ally",
				"viewmodel_jap_infantry_arms", "viewmodel_jap_infantry_ghillie_arms"},
			{"russian", "rus", "char_rus_guard_player_", "waw_europe", "ally",
				"viewmodel_rus_guard_arms", nullptr},
			{"german", "ger", "char_ger_hnrgd_player_", "waw_europe", "!ally",
				"viewmodel_ger_waffen_rolledup_arms", nullptr},
		};

		struct class_def
		{
			const char* weapon_class; // MWR's weapon class, the value of group3
			const char* waw_class;    // WaW's character class in the model name
		};

		// WaW has 5 character classes; MWR's 5 primary weapon classes map onto them 1:1
		// (WaW's cqb is the shotgun class, its rifle the bolt-action/sniper class).
		constexpr class_def class_defs[] =
		{
			{"assault", "assault"},
			{"shotgun", "cqb"},
			{"lmg", "lmg"},
			{"sniper", "rifle"},
			{"smg", "smg"},
		};

		// The 23 WaW ports and the army pairing of each (the arenas' allieschar/axischar; the same
		// table gen-waw-arenas.py writes from WaW's own map scripts). Only the environment is
		// answered here - the factions themselves come from the arena.
		struct map_def
		{
			const char* map;
			const char* environment;
		};

		constexpr map_def map_defs[] =
		{
			{"mp_waw_airfield", "waw_pacific"},
			{"mp_waw_asylum", "waw_europe"},
			{"mp_waw_bgate", "waw_europe"},
			{"mp_waw_castle", "waw_pacific"},
			{"mp_waw_courtyard", "waw_pacific"},
			{"mp_waw_docks", "waw_pacific"},
			{"mp_waw_dome", "waw_europe"},
			{"mp_waw_downfall", "waw_europe"},
			{"mp_waw_drum", "waw_pacific"},
			{"mp_waw_hangar", "waw_pacific"},
			{"mp_waw_kneedeep", "waw_pacific"},
			{"mp_waw_kwai", "waw_pacific"},
			{"mp_waw_makin", "waw_pacific"},
			{"mp_waw_makin_day", "waw_pacific"},
			{"mp_waw_nachtfeuer", "waw_europe"},
			{"mp_waw_outskirts", "waw_europe"},
			{"mp_waw_roundhouse", "waw_europe"},
			{"mp_waw_seelow", "waw_europe"},
			{"mp_waw_shrine", "waw_pacific"},
			{"mp_waw_stalingrad", "waw_europe"},
			{"mp_waw_suburban", "waw_europe"},
			{"mp_waw_subway", "waw_europe"},
			{"mp_waw_vodka", "waw_europe"},
		};

		bool equals_ignore_case(const char* a, const char* b)
		{
			if (!a || !b)
			{
				return false;
			}

			while (*a && *b)
			{
				if (std::tolower(static_cast<unsigned char>(*a)) != std::tolower(static_cast<unsigned char>(*b)))
				{
					return false;
				}
				++a;
				++b;
			}

			return *a == '\0' && *b == '\0';
		}

		// one row to append; empty text = leave the cell empty
		struct new_row
		{
			std::string model;
			std::string category;
			std::string viewmodel;
			std::string environment;
			std::string side;
			std::string weapon_class;
			std::string gender;
			bool collision;
		};

		std::vector<new_row> build_rows()
		{
			std::vector<new_row> rows;

			for (const auto& army : army_defs)
			{
				for (const auto& cls : class_defs)
				{
					// the 3P body and head of that army's class (shirt = body, head = head)
					rows.push_back({army.model_prefix + std::string("body_") + cls.waw_class, "shirt",
						"", army.environment, army.side, cls.weapon_class, "!female", true});
					rows.push_back({army.model_prefix + std::string("head_") + cls.waw_class, "head",
						"", army.environment, army.side, cls.weapon_class, "", false});
				}

				// the 1P hands of the army (gloves = viewhands, every class), and the ghillie
				// hands for the rifle class where WaW has its own pair
				rows.push_back({"tag_origin", "gloves", army.hands, army.environment, army.side,
					"", "", false});
				if (army.hands_sniper)
				{
					rows.push_back({"tag_origin", "gloves", army.hands_sniper, army.environment, army.side,
						"sniper", "", false});
				}
			}

			return rows;
		}

		struct cached_table
		{
			game::StringTable* original = nullptr;
			game::StringTable* result = nullptr;
			bool done = false;
		} cache;

		std::mutex cache_mutex;

		game::StringTable* build_stringtable(game::StringTable* original)
		{
			if (!original->name || original->columnCount < 21 || original->rowCount < 1)
			{
				return nullptr;
			}

			const auto hash = stock_weapons::find_hash(original);
			if (!hash)
			{
				console::warn("armies: cannot work out the cell hash of %s, not adding\n", costume_table);
				return nullptr;
			}

			const auto cols = original->columnCount;
			const auto old_rows = original->rowCount;

			const auto row_of = [&](const char* model) -> int
			{
				for (auto r = 0; r < old_rows; ++r)
				{
					const auto* id = original->values[static_cast<size_t>(r) * cols + col_model].string;
					if (id && std::strcmp(id, model) == 0)
					{
						return r;
					}
				}
				return -1;
			};

			const auto rows = build_rows();

			std::vector<const new_row*> missing;
			for (const auto& row : rows)
			{
				if (row_of(row.model.data()) < 0)
				{
					missing.push_back(&row);
				}
			}

			if (missing.empty())
			{
				return nullptr;
			}

			const auto new_rows = old_rows + static_cast<int>(missing.size());

			auto* result = allocator.allocate<game::StringTable>();
			*result = *original;
			result->rowCount = new_rows;
			result->values = allocator.allocate_array<game::StringTableCell>(static_cast<size_t>(cols) * new_rows);
			std::memcpy(result->values, original->values, sizeof(game::StringTableCell) * cols * old_rows);

			for (size_t n = 0; n < missing.size(); ++n)
			{
				const auto& row = *missing[n];
				const auto base = static_cast<size_t>(old_rows + static_cast<int>(n)) * static_cast<size_t>(cols);

				const auto put = [&](int column, const char* text)
				{
					auto& cell = result->values[base + static_cast<size_t>(column)];
					cell.string = allocator.duplicate_string(text ? text : "");
					cell.hash = static_cast<int>(hash(cell.string));
				};

				for (auto c = 0; c < cols; ++c)
				{
					put(c, "");
				}

				put(col_model, row.model.data());
				put(col_category, row.category.data());
				put(col_id_index, "1");
				put(col_primary_id, "1");
				put(col_collision, row.collision ? "1" : "0");
				put(col_lob_model, "");
				put(col_viewmodel, row.viewmodel.data());
				put(col_group1, row.environment.data());
				put(col_group2, row.side.data());
				put(col_group3, row.weapon_class.data());
				put(col_group4, row.gender.data());
				put(col_production, "Gold");
			}

			console::info("armies: added %zu WaW costume row(s) to %s (%i -> %i rows)\n",
				missing.size(), costume_table, old_rows, new_rows);

			return result;
		}
	}

	game::StringTable* patch_stringtable(game::StringTable* original)
	{
		if (!original || !original->name || !equals_ignore_case(original->name, costume_table))
		{
			return original;
		}

		std::lock_guard<std::mutex> lock(cache_mutex);
		if (cache.original != original)
		{
			cache.original = original;
			cache.result = nullptr;
			cache.done = false;
		}

		if (cache.done)
		{
			return cache.result ? cache.result : original;
		}

		cache.result = build_stringtable(original);
		cache.done = true;
		return cache.result ? cache.result : original;
	}

	const char* environment_for_map(const char* mapname)
	{
		if (!mapname || !*mapname)
		{
			return nullptr;
		}

		for (const auto& map : map_defs)
		{
			if (equals_ignore_case(map.map, mapname))
			{
				return map.environment;
			}
		}

		return nullptr;
	}

	const char* army_for_faction(const char* faction)
	{
		if (!faction || !*faction)
		{
			return nullptr;
		}

		for (const auto& army : army_defs)
		{
			if (equals_ignore_case(army.faction, faction))
			{
				return army.key;
			}
		}

		return nullptr;
	}
}
