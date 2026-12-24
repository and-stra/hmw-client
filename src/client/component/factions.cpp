#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include "console.hpp"
#include "factions.hpp"
#include "localized_strings.hpp"
#include "stock_weapons.hpp"

#include <utils/memory.hpp>

#include <cstring>
#include <cctype>
#include <vector>
#include <string>
#include <mutex>

// MWX: faction names for the ported Advanced Warfare maps (see factions.hpp).
// AW's MP maps use two factions: "marines" (allies) and "opfor" (axis). HMW's
// mp/factionTable.csv knows opfor but (at least in the tables the ports load) not marines,
// so the allies header on the scoreboard and the team-selection screen stayed empty.
namespace factions
{
	namespace
	{
		constexpr auto faction_table = "mp/factionTable.csv";

		utils::memory::allocator allocator;

		struct faction_row
		{
			const char* ref;          // ref used by the AW map scripts
			const char* template_ref; // existing row whose icons/colors/sounds are copied
			const char* name;         // localized full name (column 1)
			const char* short_name;   // localized short name (column 2)
			// X19 tail (PARALLEL-1 P1): the AW faction's own art and stings. Empty = keep the
			// template's value. Columns are mp/factiontable.csv's 0-based ones (header a0..u20):
			// 5 emblem material, 6 soft emblem material, 7 voice prefix (GSC appends "1mc_"),
			// 8 spawn music alias, 9 victory music alias, 17 head icon material.
			const char* emblem;
			const char* emblem_soft;  // column 6: the HUD team bar uses the soft emblem
			const char* voice_prefix;
			const char* spawn_music;
			const char* victory_music;
			const char* head_icon;
			const char* crate;        // column 18: the HQ/Drop Zone crate model
		};

		constexpr faction_row faction_rows[] =
		{
			// v16 (user decision, 24 Dec: the map's own armies): the two stock MWR allies' rows get
			// MWR's own art and voice (the stock mp/factionTable.csv values), not the tf141
			// template - the HUD emblem, the team bar (soft emblem), the head icon and the
			// announcer were HMW's MW2 ones. Every name is in an always-loaded zone
			// (code_post_gfx_mp / common_mp).
			// v17: the stock maps' axis rows, MWR-only refs (the arena answers them for the 24 stock
			// maps): `opfor`/`russian` stay HMW's MW2 rows for the ports.
			{"opfor_mwr", "opfor", "MP_OPFOR_NAME", "MPUI_OPFOR_SHORT", "h1_faction_opfor",
				"h1_faction_opfor_soft", "AB_", "mp_spawn_opfor", "mp_victory_opfor",
				"h1_headicon_opfor", ""},
			{"russian_mwr", "russian", "MP_SPETSNAZ_NAME", "MPUI_SPETSNAZ_SHORT", "h1_faction_russian",
				"h1_faction_russian_soft", "RU_", "mp_spawn_soviet", "mp_victory_soviet",
				"h1_headicon_russian", ""},
			{"marines", "tf141", "MP_MARINES_NAME", "MPUI_MARINES_SHORT", "h1_faction_marines",
				"h1_faction_marines_soft", "US_", "mp_spawn_usa", "mp_victory_usa",
				"h1_headicon_marines", ""},
			{"sas", "tf141", "MP_SAS_NAME", "MPUI_SAS_SHORT", "h1_faction_sas",
				"h1_faction_sas_soft", "UK_", "mp_spawn_sas", "mp_victory_sas",
				"h1_headicon_sas", "com_plasticcase_sas"},
			// X19 (11 Dec): the 30 AW arenas name Atlas vs Sentinel. HMW's mp/factionTable.csv
			// (hmw_pre_gfx, the only zone that ships it) has no rows for them, so the engine's
			// material lookup came back empty and asked for `material,_soft` (mwx-logs\
			// missing-assets.log, mp_dam). The rows copy HMW's own soldier factions: Atlas = delta
			// (Delta Force, gign stings), Sentinel = gign (the last stock row, its sounds/icons).
			// 13 Dec (PARALLEL-1 P1): AW's own emblem/head icon (faction_128_atlas/_sentinel, part
			// `aw_factions` in mwx_ui) and stings (at_/se_spawn_music, at_/se_victory_music - H1's
			// loaded common_mp already ships them, audio in soundfile46.pak). The head icon is the
			// same 128px material H1 uses for its own rows.
			{"atlas", "delta", "MP_ATLAS", "MP_ATLAS_SHORT_NAME", "faction_128_atlas", "", "",
				"at_spawn_music", "at_victory_music", "faction_128_atlas", "com_plasticcase_atlas"},
			{"sentinel", "gign", "MP_SENTINEL", "MP_SENTINEL_SHORT_NAME", "faction_128_sentinel", "", "",
				"se_spawn_music", "se_victory_music", "faction_128_sentinel", "com_plasticcase_sentinel"},
			// WAW-PILOT-1-18 (user, 22 Dec): the 23 WaW maps name marines/japanese (Pacific) and
			// russian/german (Europe), so those rows exist now - way 2 of
			// handoff\PROPOSAL-WAW-FACTIONS.md, WaW's own 64x64 flag icons (hudicon_*_ctf_flag,
			// staged as 2d materials in part `mwx_factions_waw`), the art unchanged. The AW maps
			// keep the `marines` row and its template emblem, so the WaW allies get their own row
			// (`marines_waw`) instead of changing `marines`.
			// WAW-ARMIES (22 Dec): the sound columns. WaW has per-faction music (`mp_spawn_*`,
			// `mp_victory_*` in its localized map zones) and per-faction announcer sets
			// (`US_/JP_/RU_/GE_1mc_<event>`). Ours ship as `waw_spawn_<ref>`/`waw_victory_<ref>`
			// (part `waw_armies_sound`) and as `<prefix>1mc_<event>`: column 7 is the voice prefix
			// H1's `_music_and_dialog::init` appends "1mc_" to. UW_/JW_/RW_/GW_ because WaW's own
			// US_/RU_ prefixes are H1's stock announcer sets and must not be replaced. WaW has no
			// line for ~36 of H1's 80 events; `scripts\mp\_waw_armies.gsc` keeps the template
			// voice for those (soundexists fallback), so nothing is silent.
			{"marines_waw", "tf141", "MP_MARINES_NAME", "MPUI_MARINES_SHORT",
				"hudicon_american_ctf_flag", "", "UW_", "waw_spawn_marines_waw", "waw_victory_marines_waw",
				"hudicon_american_ctf_flag"},
			{"japanese", "opfor", "MP_JAPANESE_NAME", "MPUI_JAPANESE_SHORT",
				"hudicon_japanese_ctf_flag", "", "JW_", "waw_spawn_japanese", "waw_victory_japanese",
				"hudicon_japanese_ctf_flag"},
			{"russian", "spetsnaz", "MP_RUSSIAN_NAME", "MPUI_RUSSIAN_SHORT",
				"hudicon_russian_ctf_flag", "", "RW_", "waw_spawn_russian", "waw_victory_russian",
				"hudicon_russian_ctf_flag"},
			{"german", "opfor", "MP_GERMAN_NAME", "MPUI_GERMAN_SHORT",
				"hudicon_german_ctf_flag", "", "GW_", "waw_spawn_german", "waw_victory_german",
				"hudicon_german_ctf_flag"},
		};

		// The column value a row overrides, or nullptr to keep the template's.
		const char* column_override(const faction_row& row, int column)
		{
			const char* value = nullptr;
			switch (column)
			{
			case 5: value = row.emblem; break;
			case 6: value = row.emblem_soft; break;
			case 7: value = row.voice_prefix; break;
			case 8: value = row.spawn_music; break;
			case 9: value = row.victory_music; break;
			case 17: value = row.head_icon; break;
			case 18: value = row.crate; break;
			default: break;
			}

			return value && *value ? value : nullptr;
		}

		// P3/P10/P21 (23 Dec, docs\subsystems\ports\faction-table.md): HMW's own MW3 rows name
		// assets that no zone ships or that belong to another faction, so the game falls back to
		// H1's default art/audio or to the first row's crate. Every value below is an asset the
		// zones do ship (checked against asset_listing and the zone index):
		//   africa: spawn/win music were mp_spawn_rumw3/mp_victory_rumw3 (absent, the aliases are
		//     mp_spawn_africa/mp_victory_africa), flag prop_flag_rumw3 (absent, prop_flag_africa),
		//     head icon faction_128_ic (Inner Circle's art), crate empty (com_plasticcase_africa),
		//     column 20 MP_rumw3_NAME (no such string; every other row repeats column 1).
		//   pmcmw3: flag prop_flag_pmcmw3 (absent, prop_flag_pmc), head icon faction_128_ic,
		//     crate empty (com_plasticcase_pmcmw3), column 20 MP_pmcmw3_NAME.
		//   ic/delta/gign: flag prop_flag_<faction> (absent, prop_flag_ic/delta/gign), crate empty
		//     (com_plasticcase_<faction>), column 20 MP_<faction>_NAME.
		// atlas/sentinel (added below) copy delta/gign, so they get the same crate and flag.
		struct faction_patch
		{
			const char* ref;
			int column;
			const char* value;
		};

		constexpr faction_patch row_patches[] =
		{
			{"africa", 8, "mp_spawn_africa"},
			{"africa", 9, "mp_victory_africa"},
			{"africa", 10, "prop_flag_africa"},
			{"africa", 11, "prop_flag_africa_carry"},
			{"africa", 17, "faction_128_af"},
			{"africa", 18, "com_plasticcase_africa"},
			{"africa", 20, "MP_rumw3"},
			{"pmcmw3", 10, "prop_flag_pmc"},
			{"pmcmw3", 11, "prop_flag_pmc_carry"},
			{"pmcmw3", 17, "faction_128_pmc"},
			{"pmcmw3", 18, "com_plasticcase_pmcmw3"},
			{"pmcmw3", 20, "MP_pmcmw3"},
			{"ic", 10, "prop_flag_ic"},
			{"ic", 11, "prop_flag_ic_carry"},
			{"ic", 18, "com_plasticcase_ic"},
			{"ic", 20, "MP_ic"},
			{"delta", 10, "prop_flag_delta"},
			{"delta", 11, "prop_flag_delta_carry"},
			{"delta", 18, "com_plasticcase_delta"},
			{"delta", 20, "MP_delta"},
			{"gign", 10, "prop_flag_gign"},
			{"gign", 11, "prop_flag_gign_carry"},
			{"gign", 18, "com_plasticcase_gign"},
			{"gign", 20, "MP_gign"},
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

		struct cached_table
		{
			game::StringTable* original = nullptr;
			game::StringTable* result = nullptr;
			bool done = false;
		} cache;

		std::mutex cache_mutex;

		game::StringTable* build_stringtable(game::StringTable* original)
		{
			if (!original->name || original->columnCount < 3 || original->rowCount < 1)
			{
				return nullptr;
			}

			const auto hash = stock_weapons::find_hash(original);
			if (!hash)
			{
				console::warn("factions: cannot work out the cell hash of %s, not adding\n", faction_table);
				return nullptr;
			}

			const auto cols = original->columnCount;
			const auto old_rows = original->rowCount;

			const auto row_of = [&](const char* ref) -> int
			{
				for (auto r = 0; r < old_rows; ++r)
				{
					const auto* id = original->values[static_cast<size_t>(r) * cols].string;
					if (id && std::strcmp(id, ref) == 0)
					{
						return r;
					}
				}
				return -1;
			};

			std::vector<faction_row> rows;
			for (const auto& row : faction_rows)
			{
				if (row_of(row.ref) < 0)
				{
					rows.push_back(row);
				}
			}

			if (rows.empty())
			{
				return nullptr;
			}

			const auto new_rows = old_rows + static_cast<int>(rows.size());

			auto* result = allocator.allocate<game::StringTable>();
			*result = *original;
			result->rowCount = new_rows;
			result->values = allocator.allocate_array<game::StringTableCell>(static_cast<size_t>(cols) * new_rows);
			std::memcpy(result->values, original->values, sizeof(game::StringTableCell) * cols * old_rows);

			// patch the rows that already exist (the MW3 factions HMW added with wrong assets)
			auto patched = 0;
			for (const auto& patch : row_patches)
			{
				const auto row = row_of(patch.ref);
				if (row < 0 || patch.column < 0 || patch.column >= cols)
				{
					continue;
				}

				auto& cell = result->values[static_cast<size_t>(row) * cols + patch.column];
				cell.string = allocator.duplicate_string(patch.value);
				cell.hash = static_cast<int>(hash(patch.value));
				patched++;
			}

			if (patched)
			{
				console::info("factions: patched %d cell(s) of %s (MW3 flags, crates, stings, head icons)\n",
					patched, faction_table);
			}

			for (size_t n = 0; n < rows.size(); ++n)
			{
				const auto& row = rows[n];
				auto template_row = row_of(row.template_ref);
				if (template_row < 0)
				{
					template_row = row_of("opfor");
				}
				if (template_row < 0)
				{
					template_row = 0; // any row is better than none for icons/colors
				}

				for (auto c = 0; c < cols; ++c)
				{
					// copy from `result`, not `original`: the template row may already carry one
					// of the row_patches values (delta's/gign's crate and flag for atlas/sentinel)
					const auto& src = result->values[static_cast<size_t>(template_row) * cols + c];
					const char* text = src.string ? src.string : "";
					if (c == 0)
					{
						text = row.ref;
					}
					else if (c == 1)
					{
						text = row.name;
					}
					else if (c == 2)
					{
						text = row.short_name;
					}
					else if (const auto* override_text = column_override(row, c))
					{
						text = override_text;
					}

					auto& cell = result->values[static_cast<size_t>(old_rows + static_cast<int>(n)) * cols + c];
					cell.string = allocator.duplicate_string(text);
					cell.hash = static_cast<int>(hash(text));
				}

				console::info("factions: added %s (template %s) to %s\n", row.ref,
					original->values[static_cast<size_t>(template_row) * cols].string, faction_table);
			}

			return result;
		}
	}

	game::StringTable* patch_stringtable(game::StringTable* original)
	{
		if (!original || !original->name || !equals_ignore_case(original->name, faction_table))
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

	void invalidate()
	{
		std::lock_guard<std::mutex> lock(cache_mutex);
		cache = {};
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// The AW maps' faction refs; the values match MWR's own faction strings.
			localized_strings::override("MP_MARINES_NAME", "Marines");
			localized_strings::override("MPUI_MARINES_SHORT", "Marines");
			localized_strings::override("MP_MARINES_ELIMINATED", "Marines eliminated");
			localized_strings::override("MP_MARINES_FORFEITED", "Marines forfeited");
			localized_strings::override("MP_SAS_NAME", "SAS");
			localized_strings::override("MPUI_SAS_SHORT", "SAS");
			localized_strings::override("MP_ATLAS", "Atlas");
			localized_strings::override("MP_ATLAS_SHORT_NAME", "Atlas");
			localized_strings::override("MP_SENTINEL", "Sentinel");
			localized_strings::override("MP_SENTINEL_SHORT_NAME", "Sentinel");
			// WAW-PILOT-1-18: the WaW factions. The names are WaW's own (its localized table:
			// GAME_MARINES "Marines", CLASS_JAPANESE_CLASSES "Imperial Army Classes",
			// CLASS_RUSSIAN_CLASSES "The Red Army Classes", CLASS_GERMAN_CLASSES "Wehrmacht
			// Classes"); no zone ships these keys, so they are ours.
			localized_strings::override("MP_JAPANESE_NAME", "Imperial Army");
			localized_strings::override("MPUI_JAPANESE_SHORT", "Japanese");
			localized_strings::override("MP_JAPANESE_ELIMINATED", "Imperial Army eliminated");
			localized_strings::override("MP_JAPANESE_FORFEITED", "Imperial Army forfeited");
			localized_strings::override("MP_RUSSIAN_NAME", "Red Army");
			localized_strings::override("MPUI_RUSSIAN_SHORT", "Russians");
			localized_strings::override("MP_RUSSIAN_ELIMINATED", "Red Army eliminated");
			localized_strings::override("MP_RUSSIAN_FORFEITED", "Red Army forfeited");
			localized_strings::override("MP_GERMAN_NAME", "Wehrmacht");
			localized_strings::override("MPUI_GERMAN_SHORT", "Germans");
			localized_strings::override("MP_GERMAN_ELIMINATED", "Wehrmacht eliminated");
			localized_strings::override("MP_GERMAN_FORFEITED", "Wehrmacht forfeited");
			// MW3 retail faction rows the ported arenas now name (COD Wiki per map).
			localized_strings::override("MP_delta", "Delta Force");
			localized_strings::override("MPUI_delta_SHORT", "Delta Force");
			localized_strings::override("MP_delta_ELIMINATED", "Delta Force eliminated");
			localized_strings::override("MP_delta_FORFEITED", "Delta Force forfeited");
			localized_strings::override("MP_ic", "Inner Circle");
			localized_strings::override("MPUI_ic_SHORT", "Inner Circle");
			localized_strings::override("MP_ic_ELIMINATED", "Inner Circle eliminated");
			localized_strings::override("MP_ic_FORFEITED", "Inner Circle forfeited");
			localized_strings::override("MP_pmcmw3", "Private Military Company");
			localized_strings::override("MPUI_pmcmw3_SHORT", "PMC");
			localized_strings::override("MP_pmcmw3_ELIMINATED", "PMC eliminated");
			localized_strings::override("MP_pmcmw3_FORFEITED", "PMC forfeited");
			localized_strings::override("MP_rumw3", "Africa Militia");
			localized_strings::override("MPUI_rumw3_SHORT", "Africa Militia");
			localized_strings::override("MP_rumw3_ELIMINATED", "Africa Militia eliminated");
			localized_strings::override("MP_rumw3_FORFEITED", "Africa Militia forfeited");
			localized_strings::override("MP_SPETSNAZ_NAME", "Spetsnaz");
			localized_strings::override("MPUI_SPETSNAZ_SHORT", "Spetsnaz");
		}
	};
}

REGISTER_COMPONENT(factions::component)
