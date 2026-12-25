#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"
#include "load_timing.hpp"

#include <utils/string.hpp>

#include "game/dvars.hpp"

#include "arena.hpp"
#include "console.hpp"
#include "armies.hpp"
#include "armies_port_data.hpp"
#include "stock_weapons.hpp"

#include <utils/hook.hpp>
#include <utils/memory.hpp>

#include <algorithm>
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
	// CLEAN-NIGHT step 2.1 (23 Dec 2026): set in post_unpack, read by waw_maps_enabled().
	static game::dvar_t* waw_maps_dvar = nullptr;

	namespace
	{
		constexpr auto costume_table = "mp/costumemodeltable.csv";

		// the class order of port_armies (armies_port_data.hpp)
		constexpr const char* port_classes[] = {"assault", "smg", "lmg", "shotgun", "sniper"};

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

		// AW's own pairings: every AW port names Atlas (allies) vs Sentinel (axis). AW's MP soldier
		// is not one model: the game assembles the 3P soldier from items, but AW ships complete
		// faction soldier bodies and heads (atlas_pmc_* in seoul, sentinel_body_* in sanfran), one
		// set per weapon class for Atlas and three bodies/heads for Sentinel. The 30 AW arenas carry
		// `environment "urban"` etc., which a stock MWR map also uses, so the rows are scoped by
		// `aw_soldiers` instead - arena.cpp answers that for the 30 AW ports (environment_for_map).
		struct aw_class_def
		{
			const char* weapon_class;
			const char* body;
			const char* head;
		};

		constexpr aw_class_def atlas_classes[] =
		{
			{"assault", "atlas_pmc_assault_gideon", "head_m_gen_asi_kang_atlas_pmc"},
			{"shotgun", "atlas_pmc_body", "head_m_gen_asi_kang_atlas_pmc"},
			{"lmg", "atlas_pmc_body", "head_m_gen_cau_clark_atlas_pmc"},
			{"sniper", "atlas_pmc_smg_asi", "head_m_gen_cau_young_atlas_pmc"},
			{"smg", "atlas_pmc_smg", "head_m_gen_cau_barton_atlas_pmc"},
		};

		constexpr aw_class_def sentinel_classes[] =
		{
			{"assault", "sentinel_body_a", "sentinel_head_a"},
			{"shotgun", "sentinel_body_b", "sentinel_head_b"},
			{"lmg", "sentinel_body_c", "sentinel_head_c"},
			{"sniper", "sentinel_body_c", "sentinel_head_c"},
			{"smg", "sentinel_body_b", "sentinel_head_b"},
		};

		struct aw_army_def
		{
			const char* faction;
			const char* side;         // group2: "ally" / "!ally"
			const char* hands;        // gloves row viewmodel
			const aw_class_def* classes;
			size_t class_count;
		};

		constexpr aw_army_def aw_armies[] =
		{
			{"atlas", "ally", "mwx_viewhands_atlas", atlas_classes,
				sizeof(atlas_classes) / sizeof(atlas_classes[0])},
			{"sentinel", "!ally", "viewhands_player_sentinel", sentinel_classes,
				sizeof(sentinel_classes) / sizeof(sentinel_classes[0])},
		};

		constexpr auto aw_environment = "aw_soldiers";

		// The Atlas/Sentinel models (part `aw_soldiers` of mwx_factions) are not in the shipped zone yet.
		// Until they are, the AW ports keep the bodies of their own environment: rows that name missing
		// models gave default characters on every AW map (mp_dam, 23 Dec). Same switch in mwx_armies.gsc.
		constexpr auto aw_soldiers_shipped = false;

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
			// the 30 AW ports: Atlas vs Sentinel, both from AW's own soldier models
			{"mp_bigben2", aw_environment},
			{"mp_blackbox", aw_environment},
			{"mp_climate_3", aw_environment},
			{"mp_clowntown3", aw_environment},
			{"mp_comeback", aw_environment},
			{"mp_dam", aw_environment},
			{"mp_detroit", aw_environment},
			{"mp_fracture", aw_environment},
			{"mp_greenband", aw_environment},
			{"mp_highrise2", aw_environment},
			{"mp_instinct", aw_environment},
			{"mp_kremlin", aw_environment},
			{"mp_lab2", aw_environment},
			{"mp_lair", aw_environment},
			{"mp_laser2", aw_environment},
			{"mp_levity", aw_environment},
			{"mp_liberty", aw_environment},
			{"mp_lost", aw_environment},
			{"mp_perplex_1", aw_environment},
			{"mp_prison", aw_environment},
			{"mp_recovery", aw_environment},
			{"mp_refraction", aw_environment},
			{"mp_sector17", aw_environment},
			{"mp_seoul2", aw_environment},
			{"mp_solar", aw_environment},
			{"mp_spark", aw_environment},
			{"mp_terrace", aw_environment},
			{"mp_torqued", aw_environment},
			{"mp_urban", aw_environment},
			{"mp_venus", aw_environment},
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

		bool starts_with_ignore_case(const char* text, const char* prefix)
		{
			if (!text || !prefix)
			{
				return false;
			}

			while (*prefix)
			{
				if (!*text || std::tolower(static_cast<unsigned char>(*text))
					!= std::tolower(static_cast<unsigned char>(*prefix)))
				{
					return false;
				}
				++text;
				++prefix;
			}

			return true;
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
					army.hands_sniper ? "!sniper" : "", "", false});
				if (army.hands_sniper)
				{
					rows.push_back({"tag_origin", "gloves", army.hands_sniper, army.environment, army.side,
						"sniper", "", false});
				}
			}

			// v18 (user: factions belong to the map): only the TWO armies of the map that is loading
			// go into the table - the engine registers at most 256 shirt and 32 gloves models per
			// table (MODES: "too many gloves models registered: limit 32" / "too many shirt models:
			// limit 256" with the v15 block that added all 13 armies at once). Stock rows stay, so
			// the lobby/CAC preview keeps the stock models; a map with no port army adds nothing.
			{
				const auto* map_dvar = game::Dvar_FindVar("mapname");
				const std::string map = (map_dvar && map_dvar->current.string) ? map_dvar->current.string : "";

				const auto add_army = [&](const std::string& ref, const char* side)
				{
					if (ref.empty())
					{
						return 0;
					}

					for (const auto& army : port_armies)
					{
						if (ref != army.army)
						{
							continue;
						}

						for (size_t c = 0; c < 5; ++c)
						{
							rows.push_back({army.body[c], "shirt", "", army.army, side, port_classes[c],
								"!female", true});
							rows.push_back({army.head[c], "head", "", army.army, side, port_classes[c],
								"", false});
						}

						rows.push_back({"tag_origin", "gloves", army.hands, army.army, side, "", "", false});
						return 1;
					}

					return 0;
				};

				const auto allies = add_army(arena::faction_for_map(map, true), "ally");
				const auto axis = add_army(arena::faction_for_map(map, false), "!ally");
				if (allies || axis)
				{
					console::info("armies: %s adds %d + %d port army(ies)\n", map.data(), allies, axis);

				}
			}

			// AW's Atlas and Sentinel: 5 bodies + 5 heads each, plus the faction's own 1P hands
			for (const auto& army : aw_armies)
			{
				if (!aw_soldiers_shipped)
				{
					break;
				}

				for (size_t c = 0; c < army.class_count; ++c)
				{
					const auto& cls = army.classes[c];
					rows.push_back({cls.body, "shirt", "", aw_environment, army.side,
						cls.weapon_class, "!female", true});
					rows.push_back({cls.head, "head", "", aw_environment, army.side,
						cls.weapon_class, "", false});
				}

				rows.push_back({"tag_origin", "gloves", army.hands, aw_environment, army.side,
					"", "", false});
			}

			// MWR's own hands for MWR's own maps (they stream in with the costume, zones mp_viewarm_*)
			struct stock_hands_row { const char* environment; const char* side; const char* hands; };
			constexpr stock_hands_row stock_hands[] = {
				{"desert", "ally", "viewhands_h1_usmc_desert_mp_camo"},
				{"snow", "ally", "viewhands_h1_usmc_desert_mp_camo"},
				{"woodland", "ally", "viewhands_h1_sas_woodland_mp_camo"},
				{"woodland", "!ally", "viewhands_h1_spetsnaz_mp_camo"},
				{"urban", "ally", "viewhands_h1_sas_ct_mp_camo"},
				{"urban", "!ally", "viewhands_h1_spetsnaz_urban_mp_camo"},
			};
			for (const auto& row : stock_hands)
			{
				rows.push_back({"tag_origin", "gloves", row.hands, row.environment, row.side, "!sniper", "", false});
			}

			return rows;
		}

		struct cached_table
		{
			game::StringTable* original = nullptr;
			game::StringTable* result = nullptr;
			std::string map;   // v18: the port armies depend on the map that loads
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

			// a row counts as present only when all the cells that identify it match: every stock
			// gloves row has the model `tag_origin`, so the model name alone says nothing
			const auto has_row = [&](const new_row& row)
			{
				for (auto r = 0; r < old_rows; ++r)
				{
					const auto matches = [&](const int column, const std::string& text)
					{
						const auto* cell = original->values[static_cast<size_t>(r) * cols + column].string;
						return text == (cell ? cell : "");
					};

					if (matches(col_model, row.model) && matches(col_category, row.category)
						&& matches(col_viewmodel, row.viewmodel) && matches(col_group1, row.environment)
						&& matches(col_group2, row.side) && matches(col_group3, row.weapon_class))
					{
						return true;
					}
				}
				return false;
			};

			// v14 (user decision, 24 Dec): factions belong to the MAP, never to the era. HMW's table
			// carries MW2 army rows (Rangers, TF141, SEALs, OpFor-MW2, Spetsnaz-MW2, Militia) under
			// the stock MWR environments, so a stock MWR map (Crash, Backlot, ...) picked a MW2 body
			// instead of its own army. Those rows move to `mw2_<env>`, the key our script answers for
			// the maps HMW ships as Modern Warfare 2 ports (custom_teams playercostume_stub): a MW2
			// map keeps its MW2 army, a stock MWR map gets MWR's own four armies.
			const auto is_mw2_army_model = [](const char* model)
			{
				if (!model || !*model)
				{
					return false;
				}

				static constexpr const char* prefixes[] =
				{
					"body_h2_", "head_h2_", "viewhands_h2_", "globalviewhands_", "viewhands_tf141",
					"viewhands_rangers", "viewhands_udt",
				};

				for (const auto* prefix : prefixes)
				{
					if (starts_with_ignore_case(model, prefix))
					{
						return true;
					}
				}

				return false;
			};

			const auto cell_text = [&](const int row, const int column) -> const char*
			{
				const auto* text = original->values[static_cast<size_t>(row) * cols + column].string;
				return text ? text : "";
			};

			const auto is_stock_environment = [](const char* environment)
			{
				return equals_ignore_case(environment, "desert") || equals_ignore_case(environment, "urban")
					|| equals_ignore_case(environment, "woodland") || equals_ignore_case(environment, "snow");
			};

			constexpr const char* stock_environments[] = {"desert", "urban", "woodland", "snow"};

			const auto is_mw2_army_hands = [](const char* viewmodel)
			{
				for (const auto* hands : {"viewhands_rangers", "viewhands_udt", "viewhands_tf141",
					"globalViewhands_mw2_airborne", "globalViewhands_mw2_militia"})
				{
					if (equals_ignore_case(viewmodel, hands))
					{
						return true;
					}
				}

				return false;
			};
			constexpr const char* costume_classes[] = {"assault", "smg", "lmg", "shotgun", "sniper"};

			// every row that is an MW2 army row in a stock environment moves to mw2_<env>
			std::vector<int> retagged;
			for (auto r = 0; r < old_rows; ++r)
			{
				// the hands too: HMW gives MWR's own maps the hands of its MW2 armies (Crash: Rangers on a
				// USMC body, drawn with torn textures), 25 Dec
				if (is_stock_environment(cell_text(r, col_group1)) && (is_mw2_army_model(cell_text(r, col_model))
					|| is_mw2_army_hands(cell_text(r, col_viewmodel))))
				{
					retagged.push_back(r);
				}
			}

			// the classes each mw2_<env>/<side> already covers (shirt and head separately)
			const auto covered = [&](const std::string& environment, const char* side, const char* weapon_class,
				const char* category)
			{
				for (const auto r : retagged)
				{
					if (environment == std::string("mw2_") + cell_text(r, col_group1)
						&& equals_ignore_case(cell_text(r, col_group2), side)
						&& equals_ignore_case(cell_text(r, col_group3), weapon_class)
						&& equals_ignore_case(cell_text(r, col_category), category))
					{
						return true;
					}
				}
				return false;
			};

			// the stock MWR row of that (environment, side, class) - the body the map would show
			// without the MW2 rows; it is copied under mw2_<env> so a sniper/shotgun keeps a body
			const auto stock_row = [&](const char* environment, const char* side, const char* weapon_class,
				const char* category) -> int
			{
				for (auto r = 0; r < old_rows; ++r)
				{
					if (!is_mw2_army_model(cell_text(r, col_model))
						&& equals_ignore_case(cell_text(r, col_group1), environment)
						&& equals_ignore_case(cell_text(r, col_group2), side)
						&& equals_ignore_case(cell_text(r, col_group3), weapon_class)
						&& equals_ignore_case(cell_text(r, col_category), category)
						// the male row (group4 empty or !female), not the female/named variant
						&& (!*cell_text(r, col_group4) || equals_ignore_case(cell_text(r, col_group4), "!female")))
					{
						return r;
					}
				}
				return -1;
			};

			// one appended row: either a new_row of ours, or a copy of a stock row under mw2_<env>
			struct appended_row
			{
				const new_row* fresh = nullptr;
				int source = -1;
				std::string environment;
			};

			std::vector<appended_row> appended;

			const auto rows = build_rows();
			for (const auto& row : rows)
			{
				if (!has_row(row))
				{
					appended.push_back({&row, -1, {}});
				}
			}

			const auto row_present = [&](const char* model, const char* category, const std::string& environment,
				const char* side, const char* weapon_class)
			{
				for (auto r = 0; r < old_rows; ++r)
				{
					if (equals_ignore_case(cell_text(r, col_model), model)
						&& equals_ignore_case(cell_text(r, col_category), category)
						&& environment == cell_text(r, col_group1)
						&& equals_ignore_case(cell_text(r, col_group2), side)
						&& equals_ignore_case(cell_text(r, col_group3), weapon_class))
					{
						return true;
					}
				}
				return false;
			};

			auto cloned = 0;
			for (const auto* environment : stock_environments)
			{
				for (const auto* side : {"ally", "!ally"})
				{
					const auto key = std::string("mw2_") + environment;
					for (const auto* weapon_class : costume_classes)
					{
						for (const auto* category : {"shirt", "head"})
						{
							if (covered(key, side, weapon_class, category))
							{
								continue;
							}

							const auto source = stock_row(environment, side, weapon_class, category);
							if (source < 0 || row_present(cell_text(source, col_model), category, key, side, weapon_class))
							{
								continue;
							}

							appended.push_back({nullptr, source, key});
							++cloned;
						}
					}
				}
			}

			if (appended.empty() && retagged.empty())
			{
				return nullptr;
			}

			// v18: a table that comes back already carrying OUR rows (the engine can hand the patched
			// table back on a reload) must not grow again - the engine registers at most 256 shirt and
			// 32 gloves models, and a second copy of our rows breaks that (MODES: "too many gloves
			// models registered: limit 32" / "too many shirt models: limit 256"). Drop every row whose
			// group1 is a key our own code writes, then append the fresh set.
			const auto is_our_environment = [](const char* environment)
			{
				if (!environment || !*environment)
				{
					return false;
				}

				for (const auto& army : port_armies)
				{
					if (equals_ignore_case(environment, army.army))
					{
						return true;
					}
				}

				return equals_ignore_case(environment, "waw_pacific")
					|| equals_ignore_case(environment, "waw_europe")
					|| equals_ignore_case(environment, aw_environment)
					|| starts_with_ignore_case(environment, "mw2_");
			};

			std::vector<int> kept;
			kept.reserve(static_cast<size_t>(old_rows));
			for (auto r = 0; r < old_rows; ++r)
			{
				if (!is_our_environment(cell_text(r, col_group1)))
				{
					kept.push_back(r);
				}
			}

			const auto base_rows = static_cast<int>(kept.size());
			const auto new_rows = base_rows + static_cast<int>(appended.size());

			auto* result = allocator.allocate<game::StringTable>();
			*result = *original;
			result->rowCount = new_rows;
			result->values = allocator.allocate_array<game::StringTableCell>(static_cast<size_t>(cols) * new_rows);
			for (size_t n = 0; n < kept.size(); ++n)
			{
				std::memcpy(result->values + n * static_cast<size_t>(cols),
					original->values + static_cast<size_t>(kept[n]) * static_cast<size_t>(cols),
					sizeof(game::StringTableCell) * static_cast<size_t>(cols));
			}

			// the retag: group1 of an MW2 army row becomes mw2_<env> (at its new row position)
			for (const auto r : retagged)
			{
				const auto position = static_cast<size_t>(std::find(kept.begin(), kept.end(), r) - kept.begin());
				auto& cell = result->values[position * cols + col_group1];
				const auto text = std::string("mw2_") + cell_text(r, col_group1);
				cell.string = allocator.duplicate_string(text.data());
				cell.hash = static_cast<int>(hash(cell.string));
			}

			for (size_t n = 0; n < appended.size(); ++n)
			{
				const auto& entry = appended[n];
				const auto base = static_cast<size_t>(base_rows + static_cast<int>(n)) * static_cast<size_t>(cols);

				const auto put = [&](int column, const char* text)
				{
					auto& cell = result->values[base + static_cast<size_t>(column)];
					cell.string = allocator.duplicate_string(text ? text : "");
					cell.hash = static_cast<int>(hash(cell.string));
				};

				for (auto c = 0; c < cols; ++c)
				{
					put(c, entry.source >= 0 ? cell_text(entry.source, c) : "");
				}

				if (entry.source >= 0)
				{
					put(col_group1, entry.environment.data());
					continue;
				}

				const auto& row = *entry.fresh;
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

			console::info("armies: %zu row(s) added, %zu MW2 row(s) moved to mw2_<env> (%d cloned), %i -> %i rows\n",
				appended.size() - static_cast<size_t>(cloned), retagged.size(), cloned, base_rows, new_rows);

			return result;
		}
	}

	namespace
	{
		// The costume parser only accepts group names it has registered itself: 0x63300 fills a hash
		// list with the 16 stock groups (ally, female, the weapon classes, urban, woodland, ...) and an
		// unknown name in the table is a Sys_Error. Our environments go through the same function,
		// after the stock ones so their indices stay. The row mask holds 64 groups.
		void register_groups_stub()
		{
			utils::hook::invoke<void>(0x63300_b);

			// v14: the costume key of a Modern Warfare 2 map (custom_teams playercostume_stub)
			for (const auto* group : {"waw_pacific", "waw_europe", aw_environment,
				"mw2_desert", "mw2_urban", "mw2_woodland", "mw2_snow"})
			{
				utils::hook::invoke<int>(0x63230_b, group);
			}

			// v15: one group per port army (the map arena's faction ref)
			for (const auto& army : port_armies)
			{
				utils::hook::invoke<int>(0x63230_b, army.army);
			}
		}
	}

	game::StringTable* patch_stringtable(game::StringTable* original)
	{
		if (!original || !original->name || !equals_ignore_case(original->name, costume_table))
		{
			return original;
		}

		const auto* map_dvar = game::Dvar_FindVar("mapname");
		const std::string map = (map_dvar && map_dvar->current.string) ? map_dvar->current.string : "";

		std::lock_guard<std::mutex> lock(cache_mutex);
		if (cache.original != original || cache.map != map)
		{
			cache.original = original;
			cache.map = map;
			cache.result = nullptr;
			cache.done = false;

			const auto* ui_map_dvar = game::Dvar_FindVar("ui_mapname");
			load_timing::log_line(utils::string::va("[armies] costume table asked for map \"%s\" (ui_mapname \"%s\")",
				map.data(), ui_map_dvar && ui_map_dvar->current.string ? ui_map_dvar->current.string : ""));
		}

		if (cache.done)
		{
			return cache.result ? cache.result : original;
		}

		cache.result = build_stringtable(original);
		cache.done = true;
		return cache.result ? cache.result : original;
	}

	const game::StringTable* original_stringtable(const game::StringTable* table)
	{
		if (!table || !table->name || !equals_ignore_case(table->name, costume_table))
		{
			return table;
		}

		std::lock_guard<std::mutex> lock(cache_mutex);
		return cache.original ? cache.original : table;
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
				if (!aw_soldiers_shipped && equals_ignore_case(map.environment, aw_environment))
				{
					return nullptr;
				}
				return map.environment;
			}
		}

		return nullptr;
	}

	// CLEAN-NIGHT step 2.1 (23 Dec 2026): the one WaW switch. Registered in post_unpack; every reader
	// (fastfiles, arena, ui_scripts/waw_maps) sees "off" until then, which is the default.
	bool waw_maps_enabled()
	{
		return waw_maps_dvar != nullptr && waw_maps_dvar->current.enabled;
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

		for (const auto& army : aw_armies)
		{
			if (equals_ignore_case(army.faction, faction))
			{
				return army.faction;
			}
		}

		return nullptr;
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			utils::hook::call(0x62BB2_b, register_groups_stub);

			// CLEAN-NIGHT step 2.1 (user, 23 Dec: WaW is parked): one switch, default off. Off keeps
			// the WORLD AT WAR tab out of the map menu (ui_scripts/waw_maps), the mp_waw_* entries out
			// of mwx_usermaps and their arenas out of the arena store. The code stays on disk.
			waw_maps_dvar = dvars::register_bool("mwx_waw_maps", false, game::DVAR_FLAG_SAVED,
				"Load the 23 World at War ports (map tab, usermaps, arenas)");
		}
	};
}

REGISTER_COMPONENT(armies::component)
