#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include "attach_kits.hpp"
#include "console.hpp"
#include "localized_strings.hpp"
#include "stock_weapons.hpp"

#include <utils/memory.hpp>

#include <cctype>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

// Columns of mp/attachkits.csv (HMW): 0 id, 1 ref, 2-5 attach1-4, 6 weapon classes, 7 GUID,
// 8 name, 9 description, 10 image, 11 kit type, 12 bot personality, 13 bot difficulty,
// 14-21 stats, 22 kit type 2, 23 lootdrop ("Gold" = always offered).
//
// The class stores the kit as its numeric id (Cac.SetCacConfig(..., "attachKit", <id>)), and
// getloadout turns it back into the attachment name with tablelookup(ref -> attach1), so a new
// row needs a free id and nothing else. HMW's ids end at 34; ours follow (35-44), inside the
// range stock MWR's own table used (ids up to 40) so the class field can hold them.
namespace attach_kits
{
	namespace
	{
		constexpr auto table_name = "mp/attachkits.csv";
		constexpr auto first_id = 35;

		utils::memory::allocator allocator;

		struct kit_row
		{
			const char* ref;          // kit ref (col 1) - the CAC and the class use it
			const char* attach1;      // the attachment asset (must be in the weapon def's list)
			const char* attach2;      // a second attachment the kit always adds (gl -> glpre)
			const char* classes;      // weapon classes the kit is offered for (col 6)
			const char* template_ref; // HMW row whose text/icon/GUID/stats are copied
			const char* name;         // nullptr = the template's name (col 8)
			const char* desc;         // nullptr = the template's description (col 9)
			const char* image;        // nullptr = the template's icon (col 10)
		};

		// The attachments the MWR DLC defs list (dump\hmw_mwr_weapons\weapons\h1_*_mp.json) that
		// HMW has no kit for. acogmwr/reflexmwr exist in HMW's table already.
		constexpr kit_row kit_rows[] =
		{
			{"silencermwr", "silencermwr", "", "ast smg lmg snp sht pst", "silencerar", nullptr, nullptr, nullptr},
			{"gripmwr", "gripmwr", "", "ast smg lmg sht", "foregrip", "MPUI_GRIP", nullptr, nullptr},
			{"glmwr", "glmwr", "glpremwr", "ast", "gl", nullptr, nullptr, nullptr},
			{"holosightmwr", "holosightmwr", "", "ast smg lmg sht", "holo", nullptr, nullptr, nullptr},
			{"reflexvarmwr", "reflexvarmwr", "", "ast smg lmg sht", "reflex", "MPUI_RED_DOT_SIGHT_VAR", nullptr, nullptr},
			{"thermalmwr", "thermalmwr", "", "ast smg lmg snp", "thermal", nullptr, nullptr, nullptr},
			{"xmagmwr", "xmagmwr", "", "ast smg lmg snp sht pst", "xmag", nullptr, nullptr, nullptr},
			// Q21B (7 Dec, option A): the MWR sensor retired - MWR cut the heartbeat sensor, its screen
			// is a blank plate (reports\Q21B-hb\CHECKPOINT-Q21B-hb1). Every heartbeat gun now uses HMW's
			// MW2 `heartbeat` kit (id 28), so this row keeps its id but is offered for no weapon class.
			{"heartbeatmwr", "heartbeatmwr", "", "", "heartbeat", nullptr, nullptr, nullptr},
			{"masterkeymwr", "masterkeymwr", "masterkeypremwr", "ast", "sho", nullptr, nullptr, nullptr},
			{"longbarrelmwr", "longbarrelmwr", "", "ast smg lmg snp sht pst", "fmj", "MPUI_MWX_LONGBARREL", "PERKS_DESC_MWX_LONGBARREL", nullptr},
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
			const auto cols = original->columnCount;
			const auto old_rows = original->rowCount;
			if (cols < 24 || old_rows < 2)
			{
				console::warn("attach_kits: %s has %i columns, %i rows - not the HMW layout, not adding\n",
					table_name, cols, old_rows);
				return nullptr;
			}

			const auto hash = stock_weapons::find_hash(original);
			if (!hash)
			{
				console::warn("attach_kits: cannot work out the cell hash of %s, not adding\n", table_name);
				return nullptr;
			}

			const auto cell = [&](const int row, const int col) -> const char*
			{
				const auto* s = original->values[static_cast<size_t>(row) * cols + col].string;
				return s ? s : "";
			};

			const auto row_of = [&](const char* ref) -> int
			{
				for (auto r = 1; r < old_rows; ++r)
				{
					if (std::strcmp(cell(r, 1), ref) == 0)
					{
						return r;
					}
				}
				return -1;
			};

			std::vector<const kit_row*> rows;
			for (const auto& row : kit_rows)
			{
				if (row_of(row.ref) < 0)
				{
					rows.push_back(&row);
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

			for (size_t n = 0; n < rows.size(); ++n)
			{
				const auto& row = *rows[n];
				auto template_row = row_of(row.template_ref);
				if (template_row < 0)
				{
					template_row = row_of("reflexmwr");
				}
				if (template_row < 0)
				{
					template_row = 1;
				}

				const auto id = std::to_string(first_id + static_cast<int>(n));
				for (auto c = 0; c < cols; ++c)
				{
					const char* text = cell(template_row, c);
					switch (c)
					{
					case 0: text = id.data(); break;
					case 1: text = row.ref; break;
					case 2: text = row.attach1; break;
					case 3: text = row.attach2; break;
					case 4:
					case 5: text = ""; break;
					case 6: text = row.classes; break;
					case 8: if (row.name) text = row.name; break;
					case 9: if (row.desc) text = row.desc; break;
					case 10: if (row.image) text = row.image; break;
					default: break;
					}

					auto& out = result->values[static_cast<size_t>(old_rows + static_cast<int>(n)) * cols + c];
					out.string = allocator.duplicate_string(text);
					out.hash = static_cast<int>(hash(text));
				}
			}

			console::info("attach_kits: added %i MWR attachment kits to %s (ids %i-%i)\n",
				static_cast<int>(rows.size()), table_name, first_id, first_id + static_cast<int>(rows.size()) - 1);

			// X20: HMW's heartbeat kit lists only the classes MW2 used, and the CAC reads this
			// column, so the SMGs, shotguns and pistols never saw the kit.
			const auto heartbeat_row = row_of("heartbeat");
			if (heartbeat_row >= 0)
			{
				auto& classes = result->values[static_cast<size_t>(heartbeat_row) * cols + 6];
				classes.string = allocator.duplicate_string("ast smg lmg snp sht pst");
				classes.hash = static_cast<int>(hash(classes.string));
				console::info("attach_kits: heartbeat kit offered for every gun class\n");
			}

			return result;
		}
	}

	game::StringTable* patch_stringtable(game::StringTable* original)
	{
		if (!original || !original->name || !equals_ignore_case(original->name, table_name))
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
		if (!cache.done)
		{
			cache.result = build_stringtable(original);
			cache.done = true;
		}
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
			// MWR has no CAC text for the long barrel (it was a loot-variant part there)
			localized_strings::override("MPUI_MWX_LONGBARREL", "Long Barrel");
			localized_strings::override("PERKS_DESC_MWX_LONGBARREL", "Increased range.");

			// PT-FIX-2: HMW's mp/attachkits.csv names the stock MWR attachment strings, but
			// HMW's patch_ui_mp replaced the zone that carried them, so the CAC showed the raw
			// tokens (bin\hmw-parity.ps1: the only 8 untranslated display names). Stock MWR text.
			localized_strings::override("MPUI_GRENADELAUNCHER", "Grenade Launcher");
			localized_strings::override("MPUI_FOREGRIP", "Foregrip");
			localized_strings::override("MPUI_RED_DOT_SIGHT", "Red Dot Sight");
			localized_strings::override("MPUI_SILENCER", "Silencer");
			localized_strings::override("MPUI_ACOG_SCOPE", "ACOG Scope");
			localized_strings::override("MPUI_FMJ", "FMJ");
			localized_strings::override("MPUI_THERMAL", "Thermal");
			localized_strings::override("MPUI_HEARTBEAT", "Heartbeat Sensor");
		}
	};
}

REGISTER_COMPONENT(attach_kits::component)
