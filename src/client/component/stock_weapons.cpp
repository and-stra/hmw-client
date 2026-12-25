#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "asset_journal.hpp"
#include "console.hpp"
#include "attach_probe.hpp"
#include "era.hpp"
#include "game/game.hpp"

#include "stock_weapons.hpp"
#include "stock_weapons_data.hpp"

#include <utils/memory.hpp>
#include <utils/string.hpp>

#include <cctype>
#include <cstring>
#include <algorithm>
#include <functional>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace stock_weapons
{
	// ATTACH-FIT-1 (22 Dec): the approved kit adds and removals of tasks\ATTACH-PROPOSAL.md after its
	// "User decisions" (grip stays on the SMGs, AK-74u/MP5 included; Model 1887/Ranger keep FMJ +
	// akimbo; M60E4/SAW/R700 lose the silencer; the MWR pistol tack knives). A gun whose def lives in
	// an HMW zone (the stock MWR guns HMW ships as h1_*, and every h2_* gun) gets the def and the stat
	// row patched when it loads - the CAC offers a kit only when the def lists all of its attachments,
	// and draws no bars when the stat row does not list the kit.
	namespace
	{
		constexpr attachment_fix attachment_add_rows[] =
		{
			// MWR (HMW's def): the class roles the proposal adds (def add + stat row).
			{"h1_ak47", "reflexvarmwr", "reflexvarmwr", ""},
			{"h1_aprast", "masterkeymwr", "masterkeymwr", "masterkeypremwr"},
			{"h1_ak74u", "gripmwr", "gripmwr", ""},
			{"h1_mp5", "reflexvarmwr", "reflexvarmwr", ""},
			{"h1_mp5", "gripmwr", "gripmwr", ""},

			// HMW guns: the kit ref differs from the attachment asset (acogh2 -> acog).
			{"h2_aac", "fmj", "fmj", ""},
			// SIDE-ATTACH-FIX-2 (22 Dec): the thermal kit left h2_cm901 and h2_g36c - its ADS is a
			// white screen on both (attachment asset, material, overlay, zoom and the def ADS fields
			// are identical to the stock-good h2_ak47/h2_m4; the difference is the ported AR model
			// and its `_thermal_ads` animation, which put the scope around the ADS camera). The user's
			// rule: a kit that cannot be mounted cleanly is not offered. See attachment_remove_rows.
			{"h2_fn2000", "reflex", "reflex", ""},
			{"h2_mp5", "thermal", "thermal", ""},
			{"h2_mp5", "fastfire", "fastfire", ""},
			{"h2_mp5", "akimbo", "akimbo", ""},
			{"h2_mp7", "fastfire", "fastfire", ""},
			{"h2_mp7", "akimbo", "akimbo", ""},
			{"h2_pm9", "thermal", "thermal", ""},
			{"h2_pm9", "fastfire", "fastfire", ""},
			{"h2_pm9", "akimbo", "akimbo", ""},
			{"h2_aug", "acogh2", "acog", ""},
			{"h2_pkm", "holo", "holo", ""},
			{"h2_pkm", "foregrip", "foregrip", ""},
			{"h2_pkm", "xmag", "xmag", ""},
			{"h2_pkm", "fmj", "fmj", ""},
			{"h2_m40a3", "xmag", "xmag", ""},
			{"h2_ksg", "foregrip", "foregrip", ""},
			{"h2_winchester1200", "xmag", "xmag", ""},
			{"h2_beretta393", "tacknifeberetta393", "tacknifeberetta393", ""},
			{"h2_colt45", "tacknifecolt45", "tacknifecolt45", ""},
			{"h2_coltanaconda", "xmag", "xmag", ""},
			{"h2_deserteagle", "silencerpistol", "silencerpistol", ""},
			{"h2_deserteagle", "xmag", "xmag", ""},
			{"h2_fmg9", "tacknifefmg9", "tacknifefmg9", ""},
			{"h2_glock", "tacknifeglock", "tacknifeglock", ""},
			{"h2_mp412", "xmag", "xmag", ""},
			{"h2_pp2000", "akimbo", "akimbo", ""},
			{"h2_pp2000", "tacknifepp2000", "tacknifepp2000", ""},
			{"h2_tmp", "tacknifetmp", "tacknifetmp", ""},
		};

		// MW2-GAPS (25 Dec): the 14 MW2 attachment pairs era mw2 was missing - the under-barrel
		// shotgun on 6 of the 9 assault rifles, the grenade launcher on 4 of them and the heartbeat
		// sensor on all 4 LMGs (reports\CONTENT\mw2-missing.md s5). Every one of them mounts: the
		// attachment models exist and the guns carry the tag (hmw-workbench attachment_fit_report,
		// viewmodel and world: tag_m203 / tag_shotgun / tag_heartbeat on all ten rifles and LMGs), so
		// this is a def + stat-row job, not new art. Applied only while the era is mw2, so era hmw
		// keeps exactly the kits it has today (the user's rule); the era's own list is generated from
		// this table by tools\era-mw2\gen-mw2-json.py.
		constexpr attachment_fix attachment_add_rows_mw2[] =
		{
			{"h2_m4", "sho", "sho", "shopre"},
			{"h2_m16", "sho", "sho", "shopre"},
			{"h2_masada", "sho", "sho", "shopre"},
			{"h2_famas", "sho", "sho", "shopre"},
			{"h2_tavor", "sho", "sho", "shopre"},
			{"h2_fn2000", "sho", "sho", "shopre"},
			{"h2_famas", "gl", "gl", "glpre"},
			{"h2_tavor", "gl", "gl", "glpre"},
			{"h2_fal", "gl", "gl", "glpre"},
			{"h2_fn2000", "gl", "gl", "glpre"},
			// the def already gets the sensor through X20 (fastfiles.cpp) and the kit is offered for
			// every class (attach_kits.cpp); the rows are here for the stat row, which is the third
			// gate and the one the 7 Dec CAC dump could not answer for the LMGs.
			{"h2_sa80", "heartbeat", "heartbeat", ""},
			{"h2_rpd", "heartbeat", "heartbeat", ""},
			{"h2_mg4", "heartbeat", "heartbeat", ""},
			{"h2_aug", "heartbeat", "heartbeat", ""},
		};

		// Kits that leave a gun (decision 8 and the grip-rule removals of the two MWR rifles): the def
		// entry and the stat row cell both go, so the CAC neither offers nor lists them.
		constexpr attachment_fix attachment_remove_rows[] =
		{
			{"h1_aprast", "gripmwr", "gripmwr", ""},
			{"h1_augast", "gripmwr", "gripmwr", ""},
			{"h1_m60e4", "silencermwr", "silencermwr", ""},
			{"h1_saw", "silencermwr", "silencermwr", ""},
			{"h1_remington700", "silencermwr", "silencermwr", ""},
			{"h1_remington700", "heartbeat", "heartbeat", ""},
			// SIDE-ATTACH-FIX-2: the thermal kit on the two ported ARs (see attachment_add_rows)
			{"h2_cm901", "thermal", "thermal", ""},
			{"h2_g36c", "thermal", "thermal", ""},
		};
	}

	const attachment_fix* attachment_adds(int& count)
	{
		count = static_cast<int>(sizeof(attachment_add_rows) / sizeof(attachment_add_rows[0]));
		return attachment_add_rows;
	}

	// MW2-GAPS: the era mw2 pairs (see attachment_add_rows_mw2). Kept separate from the shared table
	// so era hmw and era mwr keep the kits they have today.
	const attachment_fix* attachment_adds_mw2(int& count)
	{
		if (era::current() != era::mw2)
		{
			count = 0;
			return nullptr;
		}
		count = static_cast<int>(sizeof(attachment_add_rows_mw2) / sizeof(attachment_add_rows_mw2[0]));
		return attachment_add_rows_mw2;
	}

	const attachment_fix* attachment_removes(int& count)
	{
		count = static_cast<int>(sizeof(attachment_remove_rows) / sizeof(attachment_remove_rows[0]));
		return attachment_remove_rows;
	}

	namespace
	{
		struct cached
		{
			game::StringTable* original;
			game::StringTable* result;
			int last_try;
			bool done;
		};

		std::mutex tables_mutex;
		std::unordered_map<std::string, cached> tables;
		game::StringTable* patched_stats = nullptr;
		utils::memory::allocator allocator;

		unsigned int hash_djb2(const char* s)
		{
			unsigned int h = 5381;
			for (; *s; ++s) h = h * 33 + static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s)));
			return h;
		}

		unsigned int hash_fnv1a(const char* s)
		{
			unsigned int h = 0x811C9DC5u;
			for (; *s; ++s) { h ^= static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s))); h *= 0x1000193u; }
			return h;
		}

		unsigned int hash_sdbm(const char* s)
		{
			unsigned int h = 0;
			for (; *s; ++s) h = static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s))) + (h << 6) + (h << 16) - h;
			return h;
		}

		unsigned int hash_31(const char* s)
		{
			unsigned int h = 0;
			for (; *s; ++s) h = h * 31 + static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s)));
			return h;
		}

		// The cell hash the engine uses is found by checking candidates against
		// the table's own cells; nothing is added when none of them matches.
		hash_fn find_hash_internal(const game::StringTable* table)
		{
			const hash_fn candidates[] = { hash_djb2, hash_fnv1a, hash_sdbm, hash_31 };
			const auto cells = table->columnCount * table->rowCount;
			for (const auto fn : candidates)
			{
				auto checked = 0;
				auto ok = true;
				for (auto i = 0; i < cells && checked < 200; ++i)
				{
					const auto& cell = table->values[i];
					if (!cell.string || !cell.string[0])
					{
						continue;
					}
					++checked;
					if (static_cast<unsigned int>(cell.hash) != fn(cell.string))
					{
						ok = false;
						break;
					}
				}
				if (ok && checked > 0)
				{
					return fn;
				}
			}
			return nullptr;
		}

		bool weapon_loaded(const std::string& ref)
		{
			const auto name = ref + "_mp";
			return game::DB_XAssetExists(game::ASSET_TYPE_WEAPON, name.data()) != 0 &&
				!game::DB_IsXAssetDefault(game::ASSET_TYPE_WEAPON, name.data());
		}

		// P32 (22 Dec): the attachkit rows of our kits (ak_<kit>) are not weapons - weapon_loaded()
		// would skip them, and the CAC asks the statstable for "ak_<kit>" for the attribute bars.
		bool is_attachkit_row(const std::string& ref)
		{
			return ref.rfind("ak_", 0) == 0;
		}

		bool row_exists(const game::StringTable* table, const char* ref)
		{
			for (auto r = 0; r < table->rowCount; ++r)
			{
				const auto text = table->values[static_cast<size_t>(r) * table->columnCount + 4].string;
				if (text && _stricmp(text, ref) == 0)
				{
					return true;
				}
			}
			return false;
		}

		// WEAPONS-1 (3 Dec): the Create-a-Class scope (docs/subsystems/weapons/mwr.md, D1): the 11 MWR DLC
		// guns, the 8 CoD4 guns HMW does not offer and the MWR melee weapons. Every other header
		// row (h1_ak47, h1_ak74u, h1_rpg, ... - guns HMW already offers as h2_*) stays in the
		// statstable but gets no customweapons row: it was listed next to HMW's own copy (the
		// AK-74U and RPG-7 twice, an MWR AK-47 at the top of the assault list).
		// QUEUE-19 (4 Dec): the unreleased HMW DLC guns (h2_mp7/fmg9/pm9/mp412) are in scope too -
		// HMW's mp/customweapons.csv has no row for them, so their rows come from the stock table
		// (stock_weapons_data.hpp) like the h1_* ones. N36: h2_bizon removed (placeholder copy of
		// the PM-9; user, 5 Dec).
		// Mirrored in data/mwx/ui_scripts/cac_weapons/__init__.lua (in_scope); the definition is
		// outside this anonymous namespace (stock_weapons::in_cac_scope) for ddl_weapon_enum.cpp.

		// mp/customweapons.csv is (name, class, type); the type is the Cac.Weapons group
		// (Primary/Secondary/Lethal/Tactical). The statstable rows only carry the class.
		const char* customweapon_type(const char* weapon_class)
		{
			if (!weapon_class)
			{
				return "";
			}

			if (!std::strcmp(weapon_class, "weapon_assault") ||
				!std::strcmp(weapon_class, "weapon_smg") ||
				!std::strcmp(weapon_class, "weapon_sniper") ||
				!std::strcmp(weapon_class, "weapon_heavy") ||
				!std::strcmp(weapon_class, "weapon_shotgun"))
			{
				return "Primary";
			}

			if (!std::strcmp(weapon_class, "equipment_lethal"))
			{
				return "Lethal";
			}

			if (!std::strcmp(weapon_class, "equipment_tactical"))
			{
				return "Tactical";
			}

			// pistols, machine pistols, secondary shotguns, launchers and melee
			return "Secondary";
		}

		bool id_exists(const game::StringTable* table, const char* id)
		{
			for (auto r = 0; r < table->rowCount; ++r)
			{
				const auto text = table->values[static_cast<size_t>(r) * table->columnCount].string;
				if (text && std::strcmp(text, id) == 0)
				{
					return true;
				}
			}
			return false;
		}

		// F6 (6 Dec): a weapon with no attachment support gets an empty kit list in its statstable row,
		// so the CAC does not offer a kit the model has no rail/tag for. Columns 11..24 are the 14 kit
		// columns (acogmwr .. xmagmwr); the row is patched in place (build() copies it when it appends
		// rows, and the original is what the class code reads when nothing is appended).
		void clear_attachment_columns(game::StringTable* table, const char* ref, int first, int last)
		{
			for (auto row = 0; row < table->rowCount; ++row)
			{
				const auto& id = table->values[static_cast<size_t>(row) * table->columnCount + 4];
				if (!id.string || std::strcmp(id.string, ref) != 0)
				{
					continue;
				}

				for (auto col = first; col <= last && col < table->columnCount; ++col)
				{
					auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
					cell.string = "";
					cell.hash = 0;
				}

				console::info("stock weapons: %s: attachment columns %i..%i cleared\n", ref, first, last);
				return;
			}
		}

		// ATTACH-FIT-1 (22 Dec): the statstable row of a gun lists the kits its CAC list offers; a kit
		// the row does not list has no stats, and one it lists but the def lost is a dead row entry
		// (P32). The rows of the stock MWR guns and of HMW's own guns are HMW's (a later same-id row
		// is not appended), so the approved add/remove table is applied to the loaded table in place,
		// like clear_attachment_columns. Kit columns are 11..24.
		void patch_stat_attachments(game::StringTable* table)
		{
			auto count = 0;
			const auto hash = find_hash_internal(table);
			auto added = 0;
			const auto apply_adds = [&](const attachment_fix* fixes, int n)
			{
				for (auto f = 0; f < n; ++f)
				{
					const auto& fix = fixes[f];
					for (auto row = 0; row < table->rowCount; ++row)
					{
						const auto& ref = table->values[static_cast<size_t>(row) * table->columnCount + 4];
						if (!ref.string || _stricmp(ref.string, fix.gun) != 0)
						{
							continue;
						}

						auto present = false;
						auto free_col = -1;
						for (auto col = 11; col <= 24 && col < table->columnCount; ++col)
						{
							const auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
							if (cell.string && _stricmp(cell.string, fix.kit) == 0)
							{
								present = true;
							}
							else if (free_col < 0 && (!cell.string || !cell.string[0]))
							{
								free_col = col;
							}
						}
						if (present || free_col < 0)
						{
							break;
						}

						auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + free_col];
						cell.string = const_cast<char*>(fix.kit);
						cell.hash = hash ? static_cast<int>(hash(fix.kit)) : 0;
						console::info("stock weapons: %s: stat row lists the kit %s\n", fix.gun, fix.kit);
						++added;
						break;
					}
				}
			};
			apply_adds(attachment_adds(count), count);
			apply_adds(attachment_adds_mw2(count), count);

			const auto* removes = attachment_removes(count);
			auto removed = 0;
			for (auto f = 0; f < count; ++f)
			{
				const auto& fix = removes[f];
				for (auto row = 0; row < table->rowCount; ++row)
				{
					const auto& ref = table->values[static_cast<size_t>(row) * table->columnCount + 4];
					if (!ref.string || _stricmp(ref.string, fix.gun) != 0)
					{
						continue;
					}

					for (auto col = 11; col <= 24 && col < table->columnCount; ++col)
					{
						auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
						if (cell.string && _stricmp(cell.string, fix.kit) == 0)
						{
							cell.string = "";
							cell.hash = 0;
							console::info("stock weapons: %s: stat row drops the kit %s\n", fix.gun, fix.kit);
							++removed;
						}
					}
					break;
				}
			}

			if (added || removed)
			{
				console::info("stock weapons: statstable kit columns: %i added, %i removed\n", added, removed);
			}
		}

		// PT-FIX-3 item 5: the CAC camo tabs (CLASSIC/SOLID/POLYATOMIC/ELEMENTAL/BONUS) are loot
		// categories and the stock filter (Cac.ItemsForProdLevel) looks the camo's loot GUID up in
		// the statstable GUID column (49) and compares that row's ProdLevel (66) with the tab. HMW's
		// camo rows all share the sentinels -1..-4, so the lookup always lands on one arbitrary row
		// and every tab showed the whole list (the solid colors appeared in CLASSIC). Give each camo
		// row its own GUID (the ref) and the camotable the same value in its per-class GUID columns
		// (12..17, patched in patch_camo_table after the override).
		std::unordered_map<std::string, std::string> camo_guids;
		std::unordered_map<std::string, std::string> sentinel_guids; // "-1" -> "camo024"

		// PT-FIX-3 follow-up 4 (user decision, 9 Dec): the elemental camos are removed from the CAC.
		// The 8 rows and their indices stay (saved classes store the index), but they get no loot
		// GUID and a non-empty hidden category (an empty string crashes the engine's type marking,
		// 0x1403A6C71), and their camotable suffix is pointed at the "none" camo's suffix so a class
		// saved with one renders without camo.
		bool is_elemental_camo(const char* ref)
		{
			static constexpr const char* refs[] = {
				"camo048", "camo049", "camo050", "camo051", "camo052", "camo053", "camo057", "toxicwaste"
			};
			for (const auto* entry : refs)
			{
				if (std::strcmp(ref, entry) == 0)
				{
					return true;
				}
			}
			return false;
		}

		void assign_camo_guids(game::StringTable* table)
		{
			if (table->columnCount <= 66)
			{
				return;
			}

			const auto hash = find_hash_internal(table);
			auto fixed = 0;
			for (auto row = 0; row < table->rowCount; ++row)
			{
				auto& cls = table->values[static_cast<size_t>(row) * table->columnCount + 2];
				auto& ref = table->values[static_cast<size_t>(row) * table->columnCount + 4];
				auto& prod = table->values[static_cast<size_t>(row) * table->columnCount + 66];
				if (!cls.string || std::strcmp(cls.string, "weaponcamo") != 0 ||
					!ref.string || !ref.string[0] || !prod.string || !prod.string[0])
				{
					continue;
				}

				if (is_elemental_camo(ref.string))
				{
					// no GUID (no tab), non-empty hidden category (never an empty string)
					prod.string = const_cast<char*>("Hidden");
					prod.hash = hash ? static_cast<int>(hash("Hidden")) : 0;
					continue;
				}

				auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + 49];
				if (cell.string && cell.string[0] == '-' && sentinel_guids.find(cell.string) == sentinel_guids.end())
				{
					// the sentinel a camo without its own row can point at (camo058..camo062)
					sentinel_guids[cell.string] = ref.string;
				}
				cell.string = ref.string;
				cell.hash = hash ? static_cast<int>(hash(ref.string)) : 0;
				camo_guids[ref.string] = ref.string;
				++fixed;
			}

			// The HMW camo without a statstable row borrows a row of its own category.
			camo_guids["golddiamond"] = "camo039"; // ReflectiveSolid
			// toxicwaste is removed (follow-up 4): no GUID

			console::info("stock weapons: %i camo row(s) got their own loot GUID\n", fixed);
		}

		// W7 (7 Dec): MWR-style CAC icons for HMW's guns. HMW's h2m_weapon_* materials load before our
		// zones, and a later same-name asset does not replace them, so mwx_factions ships them as
		// mwx_h2m_weapon_*; the icon column (6) is pointed at those when they are loaded.
		// QUEUE-21 part 3: the same for HMW's own image names of four guns (CM901, M320, MP412, P226).
		bool is_hmw_icon_cell(const char* name)
		{
			if (std::strncmp(name, "h2m_weapon_", 11) == 0)
			{
				return true;
			}
			static constexpr const char* extra[] = {"weapon_cm901", "weapon_m320", "weapon_mp412", "weapon_p226", "weapon_l118a"};
			for (const auto* entry : extra)
			{
				if (std::strcmp(name, entry) == 0)
				{
					return true;
				}
			}
			return false;
		}

		void use_mwx_icons(game::StringTable* table)
		{
			constexpr auto icon_column = 6;
			if (table->columnCount <= icon_column)
			{
				return;
			}

			const auto hash = find_hash_internal(table);
			static std::unordered_map<std::string, std::string> names;
			auto changed = 0;
			for (auto row = 0; row < table->rowCount; ++row)
			{
				auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + icon_column];
				if (!cell.string || !is_hmw_icon_cell(cell.string))
				{
					continue;
				}

				auto& name = names[cell.string];
				if (name.empty())
				{
					name = std::string("mwx_") + cell.string;
				}
				if (!game::DB_XAssetExists(game::ASSET_TYPE_MATERIAL, name.data()))
				{
					continue;
				}

				cell.string = name.data();
				cell.hash = hash ? static_cast<int>(hash(cell.string)) : cell.hash;
				++changed;
			}

			if (changed)
			{
				console::info("stock weapons: %i CAC icons -> mwx_*\n", changed);
			}
		}

		game::StringTable* build(game::StringTable* original, const std::string& name, bool* complete)
		{
			const auto is_stats = name == "mp/statstable.csv";
			// MWX: HMW's current statstable has 67 columns; the stock rows carry one extra empty
			// trailing column, which is simply cut off (everything before it lines up).
			constexpr int table_columns = 67;
			if (is_stats && original->columnCount != table_columns)
			{
				// MWX: dump the real table once so the missing column can be identified
				static bool dumped = false;
				if (!dumped)
				{
					dumped = true;
					CreateDirectoryA("mwx-logs", nullptr);
					if (FILE* f = fopen("mwx-logs/statstable_dump.csv", "w"))
					{
						for (auto r = 0; r < original->rowCount; ++r)
						{
							for (auto c = 0; c < original->columnCount; ++c)
							{
								const auto& cell = original->values[static_cast<size_t>(r) * original->columnCount + c];
								fprintf(f, "%s\"%s\"", c ? "," : "", cell.string ? cell.string : "");
							}
							fputc('\n', f);
						}
						fclose(f);
					}
				}
				console::warn("stock weapons: %s has %i columns (need %i), not adding\n",
					name.data(), original->columnCount, table_columns);
				return nullptr;
			}
			if (!is_stats && original->columnCount < 1)
			{
				return nullptr;
			}

			const auto hash = find_hash_internal(original);
			if (!hash)
			{
				console::warn("stock weapons: cannot work out the cell hash of %s, not adding\n", name.data());
				return nullptr;
			}

			// item 12: the ported rows (MWR DLC/CoD4 guns and melee weapons) are switched by
			// hmw_weapons; off means no ported row at all - the rows and their statstable
			// entries both stay out (a row without its stats shows as a blank line).
			const auto* mwr_weapons_dvar = game::Dvar_FindVar("hmw_weapons");
			const bool mwr_weapons_on = !mwr_weapons_dvar || mwr_weapons_dvar->current.enabled;

			// The switch gates our Create-a-Class *rows* only. The statstable entries are added
			// for every loaded weapon either way: HMW's own rows for the same weapons (the MWR
			// melee list, h1_ak47, ...) read their name and stats from them - skipping those
			// left the rows behind as blank lines (STABLE-1 run B).
			const auto add_this_table = mwr_weapons_on || is_stats;

			std::vector<int> add;
			std::vector<std::string> missing;
			for (auto i = 0; i < row_count; ++i)
			{
				if (!add_this_table)
				{
					continue;
				}

				const std::string ref = rows[i][4];
				if (is_stats && is_attachkit_row(ref))
				{
					// P32: an attachkit row is not a weapon (no def to wait for, and its id is ours):
					// it is added as soon as the table has no row of that ref.
					if (!row_exists(original, ref.c_str()))
					{
						add.push_back(i);
					}
					continue;
				}
				if (is_stats && id_exists(original, rows[i][0]))
				{
					// The weapon id is already used by an HMW weapon. For the HMW DLC rows this
					// is their own statstable row (QUEUE-19): the stats are already there, so
					// nothing is missing - do not keep the table rebuilding every 2 s.
					continue;
				}
				// HMW's own customweapons.csv already lists most of the MWR melee weapons and
				// several stock guns; its rows carry the right preview model, ours carried a
				// placeholder (the duplicated shovel icons). Keep HMW's row, drop ours.
				if (!is_stats && id_exists(original, ref.c_str()))
				{
					continue;
				}
				if (!is_stats && !in_cac_scope(ref))
				{
					continue;
				}
				if (weapon_loaded(ref))
				{
					add.push_back(i);
				}
				else
				{
					// An out-of-scope row whose asset is not in the loaded zones (the 4 MWR rows
					// HMW offers as h2_* and the 2 AW pilot guns) is expected to be absent. It must
					// not count as "missing": the table would then rebuild every 2 s, and every
					// rebuild allocates a new table (a slow leak). In-scope rows still wait for
					// their zone (a weapon zone that loads later).
					// QUEUE-19 N3: a Create-a-Class row (customweapons) of a weapon whose asset is
					// not loaded is hidden, not "missing" - HMW's own customweapons.csv has no row
					// for the five DLC guns, so an install without the hmw_dlc part would otherwise
					// show them as untranslated rows with the default preview.
					if (!is_stats)
					{
						continue;
					}
					if (is_stats && !in_cac_scope(ref))
					{
						continue;
					}
					missing.push_back(ref);
				}
			}

			if (add.empty())
			{
				return nullptr;
			}

			const auto cols = original->columnCount;
			const auto old_rows = original->rowCount;

			// The customweapons row order is the CAC display order. Put our weapons at the
			// top of their list (AW before MWR), otherwise they sit past the visible rows.
			const bool prepend = !is_stats && name == "mp/customweapons.csv";
			if (prepend)
			{
				std::stable_sort(add.begin(), add.end(), [](int a, int b)
				{
					const std::string ra = rows[a][4];
					const std::string rb = rows[b][4];
					const bool aw_a = ra.rfind("iw5_", 0) == 0;
					const bool aw_b = rb.rfind("iw5_", 0) == 0;
					return aw_a != aw_b ? aw_a : a < b;
				});
			}
			const auto first_new = prepend ? 0 : old_rows;
			const auto originals_at = prepend ? static_cast<int>(add.size()) : 0;

			const auto result = allocator.allocate<game::StringTable>();
			*result = *original;
			result->rowCount = old_rows + static_cast<int>(add.size());
			result->values = allocator.allocate_array<game::StringTableCell>(
				static_cast<size_t>(cols) * result->rowCount);

			if (is_stats)
			{
				std::memcpy(result->values, original->values, sizeof(game::StringTableCell) * cols * old_rows);
			}
			else
			{
				std::memcpy(result->values + static_cast<size_t>(originals_at) * cols, original->values,
					sizeof(game::StringTableCell) * cols * old_rows);
			}

			for (size_t n = 0; n < add.size(); ++n)
			{
				const auto& src = rows[add[n]];
				for (auto c = 0; c < cols; ++c)
				{
					const char* text = "";
					if (is_stats)
					{
						text = src[c];
					}
					else if (c == 0)
					{
						text = src[4]; // the weapon ref
					}
					else if (c == 1)
					{
						text = src[2]; // its class (weapon_assault, ...)
					}
					else if (c == 2)
					{
						text = customweapon_type(src[2]); // Cac.Weapons group
					}
					auto& cell = result->values[static_cast<size_t>(first_new + static_cast<int>(n)) * cols + c];
					cell.string = allocator.duplicate_string(text);
					cell.hash = static_cast<int>(hash(text));
				}
			}

			// PT-FIX-3 follow-up 4: the 8 elemental camos are removed (no Elements tab). Their
			// statstable category is set to "Hidden" in assign_camo_guids; nothing to retarget here.

			// Q21B (7 Dec, option A): the stock MWR statstable rows list the cut MWR attachment
			// `heartbeatmwr` in their attachment columns; the class gives HMW's `heartbeat` and GSC's
			// isvalidattachment (getweaponattachmentarrayfromstats) must find it there too. The def's
			// attachment pointer is swapped in weapon.cpp (use_heartbeat_attachment).
			if (is_stats)
			{
				auto renamed = 0;
				for (auto r = 0; r < result->rowCount; ++r)
				{
					for (auto c = 11; c <= 24 && c < cols; ++c)
					{
						auto& cell = result->values[static_cast<size_t>(r) * cols + c];
						if (cell.string && std::strcmp(cell.string, "heartbeatmwr") == 0)
						{
							cell.string = allocator.duplicate_string("heartbeat");
							cell.hash = static_cast<int>(hash("heartbeat"));
							renamed++;
						}
					}
				}
				if (renamed)
				{
					console::info("stock weapons: %i heartbeatmwr statstable cell(s) -> heartbeat\n", renamed);
				}
			}

			// a weapon zone that loads later still needs its row: only stop rebuilding when every
			// row is in (rows skipped as duplicates stay missing, so that case rebuilds on demand)
			if (complete != nullptr)
			{
				*complete = missing.empty();
			}

			console::info("stock weapons: %s: added %i stock weapons (%i not loaded)\n",
				name.data(), static_cast<int>(add.size()), static_cast<int>(missing.size()));
			return result;
		}
	}

	bool in_cac_scope(const std::string& ref)
	{
		static const std::unordered_set<std::string> guns
		{
			// MWR DLC guns
			"h1_xmlar", "h1_aprast", "h1_augast", "h1_febsmg", "h1_aprsmg", "h1_augsmg",
			"h1_junlmg", "h1_kam12", "h1_junsnp", "h1_aprpst", "h1_augpst",
			// CoD4 guns
			"h1_g3", "h1_m14", "h1_mp44", "h1_skorpion", "h1_m60e4", "h1_saw", "h1_dragunov",
			"h1_remington700",
			// HMW DLC guns without a customweapons row (QUEUE-19; N36: no h2_bizon)
			"h2_mp7", "h2_fmg9", "h2_pm9", "h2_mp412",
			// the AW exo crossbow (QUEUE-19 part 9: in scope as a sniper; AW stays out otherwise)
			"iw5_exocrossbow",
		};
		return guns.contains(ref) || ref.rfind("h1_melee", 0) == 0;
	}

	hash_fn find_hash(const game::StringTable* table)
	{
		return find_hash_internal(table);
	}

	bool is_primary_weapon(const std::string& name)
	{
		static const std::unordered_set<std::string> primaries = []()
		{
			std::unordered_set<std::string> result;
			for (const auto& row : rows)
			{
				const std::string weapon_class = row[2];
				if (weapon_class == "weapon_assault" || weapon_class == "weapon_smg" ||
					weapon_class == "weapon_sniper" || weapon_class == "weapon_heavy" ||
					weapon_class == "weapon_shotgun")
				{
					result.insert(std::string(row[4]) + "_mp");
				}
			}
			return result;
		}();
		return primaries.contains(name);
	}

	bool patch_primary_attachments()
	{
		static const auto names = []()
		{
			std::vector<std::string> result;
			for (const auto& row : rows)
			{
				if (is_primary_weapon(std::string(row[4]) + "_mp"))
				{
					result.emplace_back(std::string(row[4]) + "_mp");
				}
			}
			return result;
		}();

		auto remaining = 0;
		auto patched = 0;
		for (const auto& name : names)
		{
			// the three MWR DLC guns HMW never shipped have no def: do not ask for them (the
			// missing-asset logger would record them)
			if (!game::DB_XAssetExists(game::ASSET_TYPE_WEAPON, name.c_str()) ||
				game::DB_IsXAssetDefault(game::ASSET_TYPE_WEAPON, name.c_str()))
			{
				continue;
			}

			if (!game::DB_FindXAssetHeader(game::ASSET_TYPE_WEAPON, name.c_str(), 0).weapon)
			{
				remaining++;
			}
			else
			{
				patched++;
			}
		}

		if (remaining == 0)
		{
			console::info("stock weapons: heartbeat kit on %i primary def(s)\n", patched);
		}
		return remaining == 0;
	}

	game::WeaponDef* add_attachment(game::WeaponDef* def, game::WeaponAttachment* attachment)
	{
		// SIDE-FIX-4: switchable for the under-barrel probe run (mwx_attach_hooks bit 8)
		if (!attach_probe::enabled(attach_probe::hook_def_attachments))
		{
			return def;
		}

		if (!def || !attachment || def->numWeaponAttachments == 0)
		{
			return def;
		}

		for (auto i = 0; i < def->numWeaponAttachments; i++)
		{
			if (def->attachments[i] == attachment)
			{
				return def;
			}
		}

		if (def->numWeaponAttachments >= 32)
		{
			return def;
		}

		auto* attachments = utils::memory::get_allocator()->allocate_array<game::WeaponAttachment*>(
			static_cast<size_t>(def->numWeaponAttachments) + 1);
		std::memcpy(attachments, def->attachments,
			sizeof(game::WeaponAttachment*) * def->numWeaponAttachments);
		attachments[def->numWeaponAttachments] = attachment;
		asset_journal::write(def->attachments, attachments);
		asset_journal::write(def->numWeaponAttachments, def->numWeaponAttachments + 1);
		return def;
	}

	game::WeaponDef* remove_attachment(game::WeaponDef* def, game::WeaponAttachment* attachment)
	{
		// SIDE-FIX-4: switchable for the under-barrel probe run (mwx_attach_hooks bit 8)
		if (!attach_probe::enabled(attach_probe::hook_def_attachments))
		{
			return def;
		}

		if (!def || !attachment || def->numWeaponAttachments <= 0)
		{
			return def;
		}

		auto found = -1;
		for (auto i = 0; i < def->numWeaponAttachments; i++)
		{
			if (def->attachments[i] == attachment)
			{
				found = i;
				break;
			}
		}
		if (found < 0)
		{
			return def;
		}

		// Shift the rest down in place: the array is ours (add_attachment allocates it) or the zone's
		// (written once per load, the entries after the removed one stay valid).
		for (auto i = found; i + 1 < def->numWeaponAttachments; i++)
		{
			asset_journal::write(def->attachments[i], def->attachments[i + 1]);
		}
		asset_journal::write(def->numWeaponAttachments, def->numWeaponAttachments - 1);
		return def;
	}

	game::WeaponDef* patch_weapon_attachments(game::WeaponDef* def, const char* name, attachment_lookup lookup)
	{
		if (!def || !name || !lookup)
		{
			return def;
		}

		const auto gun = std::string(name);
		const auto has = [&gun](const attachment_fix& fix)
		{
			const auto ref = gun.size() > 3 && gun.compare(gun.size() - 3, 3, "_mp") == 0
				? gun.substr(0, gun.size() - 3)
				: gun;
			return _stricmp(ref.c_str(), fix.gun) == 0;
		};

		auto count = 0;
		const auto apply_adds = [&](const attachment_fix* adds, int n)
		{
			for (auto i = 0; i < n; ++i)
			{
				const auto& fix = adds[i];
				if (!has(fix))
				{
					continue;
				}
				if (auto* attachment = lookup(fix.attach1))
				{
					def = add_attachment(def, attachment);
				}
				if (fix.attach2 && fix.attach2[0])
				{
					if (auto* attachment = lookup(fix.attach2))
					{
						def = add_attachment(def, attachment);
					}
				}
			}
		};
		apply_adds(attachment_adds(count), count);
		apply_adds(attachment_adds_mw2(count), count);

		const auto* removes = attachment_removes(count);
		for (auto i = 0; i < count; ++i)
		{
			const auto& fix = removes[i];
			if (!has(fix))
			{
				continue;
			}
			if (auto* attachment = lookup(fix.attach1))
			{
				def = remove_attachment(def, attachment);
			}
		}

		return def;
	}

	namespace
	{
		// SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the nine guns whose models carry no heartbeat mount
		// point (attach-check listed them: aprsmg, augsmg, junlmg, kam12, m60e4, rpd, skorpion, mp7,
		// pm9). The kit stays - the class keeps it and its function does not change - but it draws no
		// model: the def points at a copy of the `heartbeat` struct whose model slots are the
		// stat-only grip's. `gripmwr` lists empty model names (work\dump\hmw_mwr_weapons\
		// attachments\gripmwr.json) and the game draws it as nothing at all, so the sensor goes down
		// exactly that path instead of hanging at the gun's origin.
		game::WeaponAttachment* model_less_heartbeat = nullptr;

		const std::unordered_set<std::string>& heartbeat_hidden_guns()
		{
			static const std::unordered_set<std::string> guns
			{
				"h1_aprsmg_mp", "h1_augsmg_mp", "h1_junlmg_mp", "h1_kam12_mp", "h1_m60e4_mp",
				"h1_rpd_mp", "h1_skorpion_mp", "h2_mp7_mp", "h2_pm9_mp",
			};
			return guns;
		}
	}

	heartbeat_draw heartbeat_for(const char* def_name)
	{
		const std::string name = def_name ? def_name : "";

		// the user's decision of 22 Dec: the AW exo crossbow loses the sensor completely
		if (_stricmp(name.c_str(), "iw5_exocrossbow_mp") == 0)
		{
			return heartbeat_draw::none;
		}

		if (heartbeat_hidden_guns().contains(name))
		{
			return heartbeat_draw::hidden;
		}

		return heartbeat_draw::drawn;
	}

	game::WeaponAttachment* heartbeat_variant(const char* def_name, game::WeaponAttachment* heartbeat,
		attachment_lookup lookup)
	{
		if (!heartbeat)
		{
			return nullptr;
		}

		switch (heartbeat_for(def_name))
		{
		case heartbeat_draw::none:
			return nullptr;
		case heartbeat_draw::drawn:
			return heartbeat;
		case heartbeat_draw::hidden:
		default:
			break;
		}

		if (model_less_heartbeat)
		{
			return model_less_heartbeat;
		}

		const auto* grip = lookup ? lookup("gripmwr") : nullptr;
		if (!grip)
		{
			// without the grip there is no proven "no model" slot set to copy; leave the sensor on
			// the gun's normal mount rather than guess at a null model
			console::warn("stock weapons: no `gripmwr` for the hidden heartbeat sensor, %s keeps the model\n",
				def_name ? def_name : "(unnamed)");
			return heartbeat;
		}

		auto* copy = utils::memory::get_allocator()->allocate<game::WeaponAttachment>();
		*copy = *heartbeat;
		copy->viewModels = grip->viewModels;
		copy->worldModels = grip->worldModels;
		model_less_heartbeat = copy;

		console::info("stock weapons: hidden heartbeat sensor (no model) for %i gun(s)\n",
			static_cast<int>(heartbeat_hidden_guns().size()));
		return copy;
	}

	// PT-FIX-3 item 5: after the override replaces mp/camotable.csv, give the rows of the camos
	// that have a statstable loot category the same GUID as their statstable row (columns 12..21,
	// ARGuid..PGuid), so LUI.InventoryUtils.GetLootGuidForRef finds it and the tab filter works.
	game::StringTable* patch_camo_table(game::StringTable* table)
	{
		if (!table || !table->name || table->columnCount <= 17)
		{
			return table;
		}

		std::string name = table->name;
		std::transform(name.begin(), name.end(), name.begin(), [](unsigned char c)
		{
			return static_cast<char>(std::tolower(c));
		});
		// the override asset keeps its "override/" prefix in the name
		static const std::string camo_table = "mp/camotable.csv";
		if (name.size() < camo_table.size() ||
			name.compare(name.size() - camo_table.size(), camo_table.size(), camo_table) != 0)
		{
			return table;
		}

		// The camo screen can load this table before the statstable: patch the statstable first
		// (it fills camo_guids). Do it outside the lock - patch() locks the same mutex.
		if (camo_guids.empty())
		{
			game::DB_FindXAssetHeader(game::ASSET_TYPE_STRINGTABLE, "mp/statstable.csv", 0);
		}

		std::lock_guard<std::mutex> lock(tables_mutex);
		if (camo_guids.empty())
		{
			return table; // the statstable is not loaded yet
		}

		const auto hash = find_hash_internal(table);
		auto fixed = 0;
		for (auto row = 0; row < table->rowCount; ++row)
		{
			const auto& ref = table->values[static_cast<size_t>(row) * table->columnCount + 1];
			if (!ref.string || !ref.string[0])
			{
				continue;
			}

			if (is_elemental_camo(ref.string))
			{
				// follow-up 4: removed from the CAC. Point the row at the "none" camo (name, desc,
				// image and the suffix columns 9/10) so a class saved with one renders no camo, and
				// clear the loot GUID columns (12..21, one per weapon class) so no tab lists it.
				static const char* const none_values[] = {"MPUI_NONE", "PERKS_STANDARD_FINISH",
					"weapon_missing_image", "weapon_missing_image"};
				for (auto col = 2; col <= 5 && col < table->columnCount; ++col)
				{
					auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
					cell.string = const_cast<char*>(none_values[col - 2]);
					cell.hash = hash ? static_cast<int>(hash(none_values[col - 2])) : 0;
				}
				for (auto col = 9; col <= 21 && col < table->columnCount; ++col)
				{
					auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
					cell.string = const_cast<char*>("");
					cell.hash = 0;
				}
				continue;
			}

			const auto entry = camo_guids.find(ref.string);
			const char* guid = nullptr;
			if (entry != camo_guids.end())
			{
				guid = entry->second.c_str();
			}
			else
			{
				// a camo without its own statstable row: point at the row of its sentinel
				const auto& current = table->values[static_cast<size_t>(row) * table->columnCount + 12];
				if (!current.string)
				{
					continue;
				}
				const auto sentinel = sentinel_guids.find(current.string);
				if (sentinel == sentinel_guids.end())
				{
					// S14: no loot GUID at all (column 12 empty): the extra classes' columns must say
					// the same, not keep a sentinel no statstable row has (see below)
					for (auto col = 18; col <= 21 && col < static_cast<int>(table->columnCount); ++col)
					{
						auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
						if (cell.string && cell.string[0] == '-')
						{
							cell.string = current.string;
							cell.hash = current.hash;
						}
					}
					continue;
				}
				guid = sentinel->second.c_str();
			}

			// S14 (21 Dec): HMW's GetLootGuidForRef reads column 12 + the weapon class, and HMW has
			// ten classes (0..5 MWR's, 6 machine pistol, 7 secondary shotgun, 8 launcher, 9 melee).
			// Columns 18..21 kept the old sentinels (-1..-3), which no statstable row has any more,
			// so Cac.ItemsForProdLevel compared with nil and the camo screen of every secondary
			// shotgun, machine pistol and launcher threw the player out of the class editor.
			const auto last_col = std::min(21, static_cast<int>(table->columnCount) - 1);
			for (auto col = 12; col <= last_col; ++col)
			{
				auto& cell = table->values[static_cast<size_t>(row) * table->columnCount + col];
				cell.string = const_cast<char*>(guid);
				cell.hash = hash ? static_cast<int>(hash(guid)) : 0;
			}
			++fixed;
		}

		if (fixed)
		{
			static game::StringTable* logged = nullptr;
			if (logged != table)
			{
				logged = table;
				console::info("stock weapons: %i camotable row(s) got their loot GUID\n", fixed);
			}
		}
		return table;
	}

	void invalidate()
	{
		std::lock_guard<std::mutex> lock(tables_mutex);
		tables.clear();
		patched_stats = nullptr;
		// KNOWN-OPEN 2b: a vid_restart frees the attachment assets the model-less copy was taken from
		model_less_heartbeat = nullptr;
	}

	// P30 (22 Dec, PLAYTEST-21DEC-FINDINGS): HMW's killstreak menu locks a streak whose Challenge
	// cell in mp/killstreaktable.csv is set and whose challenge is not Completed
	// (ui_scripts/mp/killstreak/menu.lua 803-816), and a private match never completes challenges -
	// so nearly every streak showed a lock icon and could not be picked. Stock MWR unlocks them in a
	// private match, and HMW's own class editor already special-cases the mode
	// (utils.lua:225, xblive_privatematch). Clear the cell for that mode only.
	void patch_killstreak_locks(game::StringTable* table)
	{
		const auto* dvar = game::Dvar_FindVar("xblive_privatematch");
		if (!dvar || !dvar->current.enabled)
		{
			return;
		}
		if (table->rowCount < 2 || table->columnCount < 2)
		{
			return;
		}

		const auto cell_at = [&](const int row, const int col) -> game::StringTableCell&
		{
			return table->values[static_cast<size_t>(row) * table->columnCount + col];
		};

		auto challenge_col = -1;
		for (auto col = 0; col < table->columnCount; ++col)
		{
			const auto* text = cell_at(0, col).string;
			if (text && _stricmp(text, "Challenge") == 0)
			{
				challenge_col = col;
				break;
			}
		}
		if (challenge_col < 0)
		{
			console::warn("stock weapons: mp/killstreaktable.csv has no Challenge column, streak locks stay\n");
			return;
		}

		auto cleared = 0;
		for (auto row = 1; row < table->rowCount; ++row)
		{
			auto& cell = cell_at(row, challenge_col);
			if (cell.string && *cell.string)
			{
				cell.string = "";
				cell.hash = 0;
				++cleared;
			}
		}
		console::info("stock weapons: private match: %i killstreak lock(s) cleared\n", cleared);
	}

	game::StringTable* patch(game::StringTable* original)
	{
		if (!original || !original->name)
		{
			return original;
		}

		const std::string name = original->name;
		// PT-FIX-3 follow-up 4: patch the engine's camo table too (the elemental camo rows are
		// pointed at the "none" row so a saved class renders no camo). The asset is spelled
		// "mp/camoTable.csv" in the GSC, so match case-insensitively.
		{
			std::string lower = name;
			std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c)
			{
				return static_cast<char>(std::tolower(c));
			});
			if (lower.size() >= 16 && lower.compare(lower.size() - 16, 16, "mp/camotable.csv") == 0)
			{
				return patch_camo_table(original);
			}
		}
		if (name != "mp/statstable.csv" && name != "mp/customweapons.csv")
		{
			// P30: the killstreak menu's locks (private match only).
			if (_stricmp(name.c_str(), "mp/killstreaktable.csv") == 0)
			{
				patch_killstreak_locks(original);
			}
			return original;
		}

		std::lock_guard<std::mutex> lock(tables_mutex);
		auto& entry = tables[name];
		if (entry.original != original)
		{
			entry = {original, nullptr, 0, false};
		}

		// F6 (6 Dec): the M320 GLM (HMW's own row) offers an optic the launcher cannot mount. Patch
		// the loaded row once per table object; a rebuilt table copies the cleared cells.
		if (name == "mp/statstable.csv")
		{
			if (patched_stats != original)
			{
				patched_stats = original;
				clear_attachment_columns(original, "h2_m320", 11, 24);
				patch_stat_attachments(original);
				assign_camo_guids(original);
				use_mwx_icons(original);
			}
		}

		if (entry.done)
		{
			return entry.result ? entry.result : original;
		}

		// (Weapon zones may not be loaded yet: try again later, not every call.)
		const auto now = game::Sys_Milliseconds();
		if (entry.last_try != 0 && now - entry.last_try < 2000)
		{
			return entry.result ? entry.result : original;
		}
		entry.last_try = now;

		auto complete = false;
		const auto result = build(original, name, &complete);
		if (result)
		{
			entry.result = result;
			entry.done = complete;
			return result;
		}
		return entry.result ? entry.result : original;
	}
}


