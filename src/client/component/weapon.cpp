#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/memory.hpp>

namespace weapon
{
	namespace
	{
		utils::hook::detour g_setup_level_weapon_def_hook;

		void weapon_log(const char* fmt, ...);

		// N27 (10 Dec): a class saved with a removed elemental camo, a retired kit (`heartbeatmwr`)
		// or an unknown attachment builds a weapon name whose def does not exist, and the player
		// spawns with no weapon at all. G_GetWeaponForName (0x461180) is the name -> weapon index
		// lookup; when it misses, retry the base name (<ref>_mp) so the class still gets its gun.
		utils::hook::detour g_get_weapon_for_name_hook;

		unsigned int g_get_weapon_for_name_stub(const char* name)
		{
			const auto weapon = g_get_weapon_for_name_hook.invoke<unsigned int>(name);
			if (weapon != 0 || !name || !*name)
			{
				return weapon;
			}

			std::string candidate = name;
			for (auto attempt = 0; attempt < 3; attempt++)
			{
				const auto pos = candidate.rfind('_');
				if (pos == std::string::npos)
				{
					break;
				}
				candidate.resize(pos);
				if (candidate.size() < 4 || candidate.compare(candidate.size() - 3, 3, "_mp") != 0)
				{
					continue; // a camo and a kit can both be there
				}
				const auto fallback = g_get_weapon_for_name_hook.invoke<unsigned int>(candidate.c_str());
				if (fallback != 0)
				{
					weapon_log("[weapon] %s has no def, using %s\n", name, candidate.c_str());
					return fallback;
				}
				break;
			}
			return weapon;
		}

		bool weapon_debug_enabled()
		{
			const auto* dvar = game::Dvar_FindVar("mwx_debug_weapons");
			return dvar && dvar->current.enabled;
		}

		// WCAP-2: the stub used to register every weapon asset of every loaded zone; nightshade +
		// MWR (or hmw_weapons + hmw_gameplay) push the 256-entry name table to 255 during the
		// vlobby load and the next miss spins forever (WCAP-1: 128 level names + 127 new).
		// WNUM-1: 0 = no budget (precache every weapon). The ported patch only stops the loops
		// from spinning at 255; the engine still indexes its weapon tables with a byte
		// (G_GetWeaponForName truncates the index at 0x4611FB, the def table write at 0x118673
		// uses r8d+4), so a level with more than 255 weapon assets must stay on a budget.
		unsigned int weapon_precache_limit()
		{
			const auto* dvar = game::Dvar_FindVar("mwx_weapon_precache_limit");
			const auto limit = dvar ? dvar->current.integer : 230;
			if (limit <= 0)
			{
				return 0;
			}
			return static_cast<unsigned int>(std::min(limit, 4096));
		}

		// The names the Create-a-Class rows and the class tables can select: column 0 of HMW's
		// two weapon tables (h2_cm901 -> h2_cm901_mp). Everything else (killstreaks, projectiles,
		// level-only weapons) is precached last, so the budget drops those first.
		std::unordered_set<std::string> selectable_weapon_names()
		{
			std::unordered_set<std::string> names;
			for (const auto* table_name : {"mp/customweapons.csv", "mp/statstable.csv"})
			{
				const auto* table = game::DB_FindXAssetHeader(game::ASSET_TYPE_STRINGTABLE, table_name, false).stringTable;
				if (!table || table->columnCount < 1)
				{
					continue;
				}

				for (auto row = 0; row < table->rowCount; row++)
				{
					const auto* ref = table->values[static_cast<std::size_t>(row) * table->columnCount].string;
					if (ref && ref[0])
					{
						names.emplace(std::string(ref) + "_mp");
					}
				}
			}

			// QUEUE-19 part 9: the CAC rows that exist only in the playerdata Weapon enum (no
			// statstable/customweapons row) - the AW exo crossbow. Without it the frontend pass
			// never reaches it (the budget runs out on the table names first) and the CAC preview
			// shows no model.
			names.emplace("iw5_exocrossbow_mp");

			// F1 (6 Dec): its attachment variants (tools\zone\gen-crossbow-variants.py) - the class
			// builds `iw5_exocrossbow_mp_<kit>`, so the names must be in the frontend pass too.
			names.emplace("iw5_exocrossbow_mp_acog");
			names.emplace("iw5_exocrossbow_mp_reflex");
			names.emplace("iw5_exocrossbow_mp_holo");
			names.emplace("iw5_exocrossbow_mp_thermal");

			return names;
		}

		// WCAP-2: the virtual lobby is a level like any other, and the name table is frozen once
		// the level is up (a lookup of an unknown name returns 0 and does not register it). The
		// CAC preview gives weapons there, so the frontend precaches the selectable names only.
		bool is_frontend_level()
		{
			const auto* mapname = game::Dvar_FindVar("mapname");
			return mapname && mapname->current.string &&
				std::string_view(mapname->current.string) == "mp_vlobby_room";
		}

		// WCAP-1: the table G_GetWeaponForName fills has 256 entries and is indexed by a byte, so
		// at count 255 a miss can never exit (docs/history/zone-load-stall.md, RP-B).
		// Written to a file, not the console: a quit loses the tail of the redirected stdout.
		void weapon_log(const char* fmt, ...)
		{
			char buffer[0x400];
			va_list ap;
			va_start(ap, fmt);
			vsnprintf_s(buffer, _TRUNCATE, fmt, ap);
			va_end(ap);

			utils::io::write_file("mwx-logs/weapon-precache.log", std::string(buffer) + "\n", true);
		}

		void log_weapon_names_per_zone()
		{
			std::unordered_map<int, unsigned int> counts;
			fastfiles::enum_asset_entries(game::ASSET_TYPE_WEAPON,
				[&counts](game::XAssetEntry* entry)
				{
					counts[entry->zoneIndex]++;
				}, false);

			const auto zone_count = *game::g_zoneCount;
			for (const auto& [zone, count] : counts)
			{
				const auto* name = (zone >= 0 && static_cast<unsigned int>(zone) < zone_count)
					? fastfiles::get_zone_name(static_cast<unsigned int>(zone))
					: "(invalid)";
				weapon_log("[weapon]   zone %d %s: %u weapon asset(s)", zone,
					name ? name : "(null)", count);
			}
		}

		// W4 (7 Dec): MWR's thermal scope model is untextured as shipped (colour map `grey`). The user
		// wants one thermal look on every gun, MW2's textured one. mwx_attachments overrides the four
		// thermalmwr* attachments, but the stock MWR guns (common_mp / hmw_patch_common_mp, loaded
		// before our zones) keep pointers to the stock attachment structs. So swap the model pointers
		// in every attachment asset, overridden ones included; the zone override covers the rest.
		void use_mw2_thermal_model()
		{
			const auto* mw2 = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL, "attach_h2_thermal_vm", 0).model;
			if (!mw2)
			{
				return;
			}

			auto swapped = 0u;
			fastfiles::enum_assets(game::ASSET_TYPE_ATTACHMENT, [&](game::XAssetHeader header)
			{
				auto* attachment = header.attachment;
				if (!attachment)
				{
					return;
				}

				for (auto* models : {attachment->worldModels, attachment->viewModels})
				{
					for (auto i = 0; models && i < 2; i++)
					{
						const auto* model = models[i];
						if (model && model->name && (!std::strcmp(model->name, "attach_h1_scope_thermal_vm_mp")
							|| !std::strcmp(model->name, "attach_h1_scope_thermal_npc_mp")))
						{
							models[i] = const_cast<game::XModel*>(mw2);
							swapped++;
						}
					}
				}
			}, true);

			if (swapped)
			{
				weapon_log("[weapon] thermal: %u MWR thermal model pointer(s) -> attach_h2_thermal_vm", swapped);
			}
		}

		// Q20 2b (7 Dec): W1-W3 attachment tags. The tags (heartbeat, thermal scope, silencer, the
		// M40A3's tag_scope) are added to copies of the stock models under an `mwx_` name, because a
		// model with the stock name is always replaced by the streamed transient zone - a same-name
		// asset never wins (docs/subsystems/zones.md), and our resident copy lost to the stock transient
		// (load_times.log: `start mp_wm_aprast_base_tr`, never our file). The defs still name the
		// stock models, so swap the def's model pointers to the `mwx_` copies: the def is what the
		// viewmodel/NPC code draws, so the streamed stock model is no longer used. `mwx_weapons`
		// ships the copies resident (repack part `mwr_w1w3_models`), so they are always loaded.
		void use_mwx_models()
		{
			std::unordered_map<std::string, game::XModel*> cache;
			auto swapped = 0u;

			const auto replacement_for = [&](game::XModel* model) -> game::XModel*
			{
				if (!model || !model->name)
				{
					return model;
				}

				const std::string name = model->name;
				if (name.rfind("mwx_", 0) == 0)
				{
					return model;
				}

				const auto cached = cache.find(name);
				if (cached != cache.end())
				{
					return cached->second ? cached->second : model;
				}

				const auto mwx_name = "mwx_" + name;
				game::XModel* replacement = nullptr;
				// DB_XAssetExists first: DB_FindXAssetHeader would create the default model
				// for a name no zone has.
				if (game::DB_XAssetExists(game::ASSET_TYPE_XMODEL, mwx_name.data()) != 0)
				{
					replacement = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL, mwx_name.data(), 0).model;
				}
				cache.emplace(name, replacement);
				return replacement ? replacement : model;
			};

			// Q20 2e (7 Dec): the sheets show the sensor floating on the M14 although the fitted copy
			// carries tag_heartbeat, so log the model the game really points at for every weapon: the
			// view model (gunModel[0]) always, other slots when they were swapped. A def that names a
			// `_patch`/`_p_tr` renamed model, or a variant asset the swap skips, shows up here.
			fastfiles::enum_assets(game::ASSET_TYPE_WEAPON, [&](game::XAssetHeader header)
			{
				auto* weapon = header.weapon;
				if (!weapon)
				{
					return;
				}

				const auto* weapon_name = weapon->name ? weapon->name : "(unnamed)";

				for (auto* models : {weapon->gunModel, weapon->worldModel})
				{
					const auto is_view_model = models == weapon->gunModel;
					for (auto i = 0; models && i < 2; i++)
					{
						auto* model = models[i];
						auto* replacement = replacement_for(model);
						if (replacement != model)
						{
							models[i] = replacement;
							swapped++;
							weapon_log("[weapon] %s %s %s -> %s", weapon_name,
								is_view_model ? "vm" : "wm",
								model && model->name ? model->name : "(null)",
								replacement->name ? replacement->name : "(null)");
						}
						else if (is_view_model && i == 0)
						{
							weapon_log("[weapon] %s vm %s (no mwx_ copy)", weapon_name,
								model && model->name ? model->name : "(null)");
						}
					}
				}
			}, true);

			// G10 (15 Dec): attachments too. A swapped gun model keeps drawing its attachments' stock models,
			// and a stock attachment model that only streams with the gun's transient zone (the S-Tac
			// scope, attach_h1_scope_tac330_*) drew a grey full-screen slab next to the resident mwx_ gun.
			// Every attachment model with an mwx_ copy (work\dump\q20_mwx) is pointed at the copy.
			fastfiles::enum_assets(game::ASSET_TYPE_ATTACHMENT, [&](game::XAssetHeader header)
			{
				auto* attachment = header.attachment;
				if (!attachment)
				{
					return;
				}

				for (auto* models : {attachment->viewModels, attachment->worldModels})
				{
					for (auto i = 0; models && i < 2; i++)
					{
						auto* replacement = replacement_for(models[i]);
						if (replacement != models[i])
						{
							weapon_log("[weapon] attachment %s: %s -> %s", attachment->name ? attachment->name : "(unnamed)",
								models[i]->name, replacement->name);
							models[i] = replacement;
							swapped++;
						}
					}
				}
			}, true);

			if (swapped)
			{
				weapon_log("[weapon] mwx models: %u weapon model pointer(s) -> the tagged mwx_ copies", swapped);
			}
		}

		// Q21B (7 Dec, Claude's option A): one heartbeat sensor on every gun - HMW's MW2 `heartbeat`
		// (its h2 model shows the radar art), MWR's `heartbeatmwr` retires (cut from MWR: blank screen).
		// 10 Dec (user): the MW3 `iw5heartbeat` models are slimmer than the h2 one; keep the kit name
		// `heartbeat` (the class validates the kit by name, so the def must keep pointing at the
		// `heartbeat` struct) and put the MW3 models into that struct instead.
		// The stock MWR defs (loaded from patch_common_mp) list `heartbeatmwr` and cannot be replaced
		// by a zone, so swap the attachment pointer in every def's list instead. The CAC asks
		// Engine.DoesWeaponSupportAttachment for the `heartbeat` kit (HMW's, id 28), so this must also
		// run at the frontend (on_game_initialized) before the class menu opens.
		void use_heartbeat_attachment()
		{
			const auto* heartbeat = game::DB_FindXAssetHeader(game::ASSET_TYPE_ATTACHMENT, "heartbeat", 0).attachment;
			if (!heartbeat)
			{
				weapon_log("[weapon] heartbeat: no `heartbeat` attachment loaded\n");
				return;
			}

			const auto* mw3_world = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL, "npc_sensor_heartbeat", 0).model;
			const auto* mw3_view = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL, "vm_heartbeat_iw5", 0).model;
			if (mw3_world && mw3_view)
			{
				auto* models_attachment = const_cast<game::WeaponAttachment*>(heartbeat);
				if (models_attachment->worldModels)
				{
					models_attachment->worldModels[0] = const_cast<game::XModel*>(mw3_world);
				}
				if (models_attachment->viewModels)
				{
					models_attachment->viewModels[0] = const_cast<game::XModel*>(mw3_view);
				}
				weapon_log("[weapon] heartbeat: models -> npc_sensor_heartbeat / vm_heartbeat_iw5\n");
			}

			auto swapped = 0u;
			fastfiles::enum_assets(game::ASSET_TYPE_WEAPON, [&](game::XAssetHeader header)
			{
				// the attachments array is NOT null-terminated: the count lives at WeaponDef_liam+0x534
				// (weap_check uses the same struct; a null-terminated walk crashed at 15:56).
				auto* weapon = reinterpret_cast<game::WeaponDef_liam*>(header.weapon);
				if (!weapon || !weapon->attachments)
				{
					return;
				}

				for (auto i = 0; i < weapon->numOfAttachments; i++)
				{
					auto* attachment = weapon->attachments[i];
					if (attachment && attachment->name && !std::strcmp(attachment->name, "heartbeatmwr"))
					{
						weapon->attachments[i] = const_cast<game::WeaponAttachment*>(heartbeat);
						swapped++;
					}
				}
			}, true);

			if (swapped)
			{
				weapon_log("[weapon] heartbeat: %u def(s) heartbeatmwr -> heartbeat\n", swapped);
			}
		}

		void g_setup_level_weapon_def_stub()
		{
			// precache level weapons first
			g_setup_level_weapon_def_hook.invoke<void>();

			use_mw2_thermal_model();
			use_mwx_models();
			use_heartbeat_attachment();

			const auto level_count = *game::g_weaponNameCount;

			std::vector<game::WeaponDef*> weapons;

			// find all weapons in asset pools
			fastfiles::enum_assets(game::ASSET_TYPE_WEAPON, [&weapons](game::XAssetHeader header)
			{
				weapons.push_back(header.weapon);
			}, false);

			weapon_log("[weapon] load: table %u after the level weapons, %u weapon asset(s) in %u zone(s)",
				level_count, static_cast<unsigned int>(weapons.size()), *game::g_zoneCount);

			if (weapon_debug_enabled())
			{
				const auto* mapname = game::Dvar_FindVar("mapname");
				weapon_log("[weapon]   mapname %s, fastfile %s",
					mapname && mapname->current.string ? mapname->current.string : "(none)",
					fastfiles::get_current_fastfile().data());
				for (auto i = 0u; i < level_count && i < 256; i++)
				{
					const auto* def = game::bg_weaponDefs[i];
					if (def)
					{
						weapon_log("[weapon]   level %u %s", i, def->name);
					}
				}
				log_weapon_names_per_zone();
			}

			// sort weapons
			std::sort(weapons.begin(), weapons.end(), [](game::WeaponDef* weapon1, game::WeaponDef* weapon2)
			{
				return std::string_view(weapon1->name) <
					std::string_view(weapon2->name);
			});

			const auto frontend = is_frontend_level();

			// WEAPONS-1 (3 Dec): the frontend DOES need names. The Create-a-Class preview is the
			// vlobby GSC (_vl_cac::setcacweapon -> loadweapons/setpickupweapon), and a name the
			// table does not have looks up as 0: every HMW h2_* gun and every ported DLC gun showed
			// no model, the red default or the previous gun (only the level's own 128 h1_* names
			// worked). The frontend registers the selectable names only (the CAC rows); the
			// killstreak/projectile rest is for matches.
			//
			// QUEUE-19 part 9: in the vlobby the selectable pass needs every CAC-previewable name
			// (128 level names + 105 selectable assets = 233). The dvar default (230) dropped the
			// last three - the AW crossbow among them - so setpickupweapon got index 0 and the
			// CAC preview showed no model (mwxWeaponLookup iw5_exocrossbow_mp -> 0). 240 keeps 16
			// entries of headroom below the count-255 spin (WCAP-1).
			auto limit = weapon_precache_limit();
			if (frontend && limit != 0 && limit < 240)
			{
				limit = 240;
			}

			// SS-DROP (20 Dec): a remote client learns weapon indices from 200 configstrings only
			// (CG_ConfigStringModified 0xF214B: index - 0xF69 <= 0xC7). A server table past 199 makes
			// those weapons unknown to every other player, and the first shot with one drops them
			// ("CG_FireWeapon: base weapon >= BG_GetNumWeapons()"); the 230 budget gave 215 on Dome.
			// In a match keep 14 slots free for the killstreak weapons that register while it runs.
			constexpr auto network_weapon_limit = 185u;
			if (!frontend && (limit == 0 || limit > network_weapon_limit))
			{
				limit = network_weapon_limit;
			}

			const auto selectable = selectable_weapon_names();
			if (weapon_debug_enabled())
			{
				weapon_log("[weapon]   budget %u, %u selectable name(s)", limit,
					static_cast<unsigned int>(selectable.size()));
			}

			// WCAP-2: never let this push the table past the limit. The Create-a-Class / class
			// table weapons go first; killstreaks and the rest are last and are the ones skipped.
			// The table is frozen after the level init (a lookup of an unregistered name returns 0
			// and does not register it - measured with mwxWeaponLookup), so a skipped name is
			// simply absent for that level.
			auto added = 0u;
			auto skipped = 0u;
			const auto precache_one = [&](game::WeaponDef* weapon)
			{
				if (limit != 0 && *game::g_weaponNameCount >= limit)
				{
					// QUEUE-19 N1: a CAC row that cannot be registered is a broken preview and
					// icon, so name it instead of only counting it (the dvar clamp is silent).
					if (frontend && selectable.contains(weapon->name))
					{
						console::warn("[weapon] frontend budget: selectable \"%s\" skipped (limit %u)\n",
							weapon->name, limit);
					}
					skipped++;
					return;
				}

				const auto before = *game::g_weaponNameCount;
				const auto index = game::G_GetWeaponForName(weapon->name);
				const auto is_new = *game::g_weaponNameCount != before;
				if (is_new)
				{
					added++;
				}

				if (weapon_debug_enabled())
				{
					weapon_log("[weapon]   %s -> %u%s", weapon->name, index, is_new ? " (new)" : "");
				}
			};

			for (const auto selectable_pass : {true, false})
			{
				if (frontend && !selectable_pass)
				{
					continue;
				}

				for (auto* weapon : weapons)
				{
					if (selectable.contains(weapon->name) != selectable_pass)
					{
						continue;
					}

					precache_one(weapon);
				}
			}

			weapon_log("[weapon] load: table %u after the precache (%u of %u asset(s) added a name)",
				*game::g_weaponNameCount, added, static_cast<unsigned int>(weapons.size()));
			console::info("[weapon] precache: table %u -> %u (%u of %u weapon assets added a name)\n",
				level_count, *game::g_weaponNameCount, added, static_cast<unsigned int>(weapons.size()));

			if (skipped > 0)
			{
				console::info("[weapon] precache budget: skipped %u (limit %u, table %u)\n",
					skipped, limit, *game::g_weaponNameCount);
			}
		}

		utils::hook::detour xmodel_get_bone_index_hook;
		int xmodel_get_bone_index_stub(game::XModel* model, game::scr_string_t name, unsigned int offset, char* index)
		{
			auto result = xmodel_get_bone_index_hook.invoke<int>(model, name, offset, index);
			if (result)
			{
				return result;
			}

			const auto original_index = *index;
			const auto original_result = result;

			if (name == game::SL_FindString("tag_weapon_right") ||
				name == game::SL_FindString("tag_knife_attach"))
			{
				const auto tag_weapon = game::SL_FindString("tag_weapon");
				result = xmodel_get_bone_index_hook.invoke<int>(model, tag_weapon, offset, index);
				if (result)
				{
					console::debug("using tag_weapon instead of %s (%s, %d, %d)\n", game::SL_ConvertToString(name), model->name, offset, *index);
					return result;
				}
			}

			*index = original_index;
			result = original_result;

			return result;
		}

		// SS-DROP (20 Dec): a client registers a weapon from the server's configstring only when
		// the weapon's asset is loaded on its side (0x2E2290 skips a default asset). Killstreak
		// weapons (predator, pavelow, ...) sit in transient zones that only the host loads when
		// the streak starts, so player 2 skipped them: its table fell behind the server's, every
		// later weapon got a different index and the first shot with an index past its count
		// dropped it ("CG_FireWeapon: base weapon >= BG_GetNumWeapons()"), again after each
		// rejoin. Register the default asset in that slot instead, so the indices stay the same.
		utils::hook::detour cg_setup_weapon_hook;

		void cg_setup_weapon_stub(const int local_client_num, const unsigned int index)
		{
			cg_setup_weapon_hook.invoke<void>(local_client_num, index);

			const auto* name = game::CL_GetConfigString(static_cast<int>(index) + 0xF69);
			if (!name || !*name || index != *game::g_weaponNameCount + 1)
			{
				return; // already registered (or not the next slot: nothing safe to do)
			}

			if (utils::hook::invoke<std::uint8_t>(0x2E2290_b, name, nullptr) != 0) // BG_GetWeaponIndexForName
			{
				return;
			}

			// 0x27 = weapon; createDefault 1 returns the default weapon for a name that is not loaded
			auto* def = game::DB_FindXAssetHeader(static_cast<game::XAssetType>(0x27), name, 1).data;
			if (!def)
			{
				return;
			}

			const auto no_alt = *(reinterpret_cast<const std::uint8_t*>(def) + 0xDDC) == 0;
			utils::hook::invoke<void>(0x2E31B0_b, def, nullptr, no_alt); // BG register (same as 0x2E231F)
			console::warn("[weapon] %s is not loaded here: default weapon kept in slot %u\n", name, index);
		}

		void cw_mismatch_error_stub(int, const char* msg, ...)
		{
			char buffer[0x100];

			va_list ap;
			va_start(ap, msg);

			vsnprintf_s(buffer, sizeof(buffer), _TRUNCATE, msg, ap);

			va_end(ap);

			console::error(buffer);
		}

		int g_find_config_string_index_stub(const char* string, int start, int max, int create, const char* errormsg)
		{
			create = 1;
			return utils::hook::invoke<int>(0x8B530_b, string, start, max, create, errormsg); // G_FindConfigstringIndex
		}

		template <typename T>
		void set_weapon_field(const std::string& weapon_name, unsigned int field, T value)
		{
			auto weapon = game::DB_FindXAssetHeader(game::ASSET_TYPE_WEAPON, weapon_name.data(), false).data;
			if (weapon)
			{
				if (field && field < (0xE20 + sizeof(T)))
				{
					*reinterpret_cast<T*>(reinterpret_cast<std::uintptr_t>(weapon) + field) = value;
				}
				else
				{
					console::warn("weapon field: %d is higher than the size of weapon struct!\n", field);
				}
			}
			else
			{
				console::warn("weapon %s not found!\n", weapon_name.data());
			}
		}

		void set_weapon_field_float(const std::string& weapon_name, unsigned int field, float value)
		{
			set_weapon_field<float>(weapon_name, field, value);
		}

		void set_weapon_field_int(const std::string& weapon_name, unsigned int field, int value)
		{
			set_weapon_field<int>(weapon_name, field, value);
		}

		void set_weapon_field_bool(const std::string& weapon_name, unsigned int field, bool value)
		{
			set_weapon_field<bool>(weapon_name, field, value);
		}

		int compare_hash(const void* a, const void* b)
		{
			const auto hash_a = reinterpret_cast<game::DDLHash*>(
				reinterpret_cast<size_t>(a))->hash;
			const auto hash_b = reinterpret_cast<game::DDLHash*>(
				reinterpret_cast<size_t>(b))->hash;

			if (hash_a < hash_b)
			{
				return -1;
			}
			else if (hash_a > hash_b)
			{
				return 1;
			}

			return 0;
		}

		utils::memory::allocator ddl_allocator;
		std::unordered_set<void*> modified_enums;

		std::vector<const char*> get_stringtable_entries(const std::string& name)
		{
			std::vector<const char*> entries;

			const auto string_table = game::DB_FindXAssetHeader(
				game::ASSET_TYPE_STRINGTABLE, name.data(), false).stringTable;

			if (string_table == nullptr)
			{
				return entries;
			}

			for (auto row = 0; row < string_table->rowCount; row++)
			{
				if (string_table->columnCount <= 0)
				{
					continue;
				}

				const auto index = (row * string_table->columnCount);
				const auto weapon = string_table->values[index].string;
				entries.push_back(ddl_allocator.duplicate_string(weapon));
			}

			return entries;
		}

		void add_entries_to_enum(game::DDLEnum* enum_, const std::vector<const char*> entries)
		{
			if (entries.size() <= 0)
			{
				return;
			}

			const auto new_size = enum_->memberCount + entries.size();
			const auto members = ddl_allocator.allocate_array<const char*>(new_size);
			const auto hash_list = ddl_allocator.allocate_array<game::DDLHash>(new_size);

			std::memcpy(members, enum_->members, 8 * enum_->memberCount);
			std::memcpy(hash_list, enum_->hashTable.list, 8 * enum_->hashTable.count);

			for (auto i = 0; i < entries.size(); i++)
			{
				const auto hash = utils::hook::invoke<unsigned int>(0x794FB0_b, entries[i], 0);
				const auto index = enum_->memberCount + i;
				hash_list[index].index = index;
				hash_list[index].hash = hash;
				members[index] = entries[i];
			}

			std::qsort(hash_list, new_size, sizeof(game::DDLHash), compare_hash);

			enum_->members = members;
			enum_->hashTable.list = hash_list;
			enum_->memberCount = static_cast<int>(new_size);
			enum_->hashTable.count = static_cast<int>(new_size);
		}

		void load_ddl_asset_stub(game::DDLRoot** asset)
		{
			const auto root = *asset;
			if (!root->ddlDef)
			{
				return utils::hook::invoke<void>(0x39BE20_b, root);
			}

			auto ddl_def = root->ddlDef;
			while (ddl_def)
			{
				for (auto i = 0; i < ddl_def->enumCount; i++)
				{
					const auto enum_ = &ddl_def->enumList[i];
					if (modified_enums.contains(enum_))
					{
						continue;
					}

					if ((enum_->name == "WeaponStats"s || enum_->name == "Weapon"s))
					{
						const auto weapons = get_stringtable_entries("mp/customweapons.csv");
						add_entries_to_enum(enum_, weapons);
						modified_enums.insert(enum_);
					}

					if (enum_->name == "AttachmentBase"s)
					{
						const auto attachments = get_stringtable_entries("mp/customattachments.csv");
						add_entries_to_enum(enum_, attachments);
						modified_enums.insert(enum_);
					}
				}

				ddl_def = ddl_def->next;
			}

			utils::hook::invoke<void>(0x39BE20_b, asset);
		}

		void draw_clip_ammo_type_one(__int64 cgameGlob, game::rectDef_s* rect, unsigned int weapIdx, float* color, int alignment, game::PlayerHandIndex hand, game::DrawClipAmmoParams* drawParams)
		{
			auto ammoInClip = game::BG_GetAmmoInClip(cgameGlob, weapIdx, 0, hand);
			game::AmmoColor((void*)cgameGlob, color, weapIdx, 0, hand);
			auto clipSize = game::BG_GetClipSize(cgameGlob, weapIdx, 0);

			auto activePlacement = game::ScrPlace_GetActivePlacement();
			auto width = game::ScrPlace_ApplyXWithoutSplitScreenScaling(activePlacement, 6.6666665f, rect->horzAlign);
			auto height = game::ScrPlace_ApplyYWithoutSplitScreenScaling(activePlacement, 13.333333f, rect->vertAlign);

			auto adjustedValue = game::ScrPlace_ApplyXWithoutSplitScreenScaling(activePlacement, 1.7777778f, rect->horzAlign);
			game::ScrPlace_ApplyYWithoutSplitScreenScaling(activePlacement, 5.3333335f, rect->vertAlign);

			auto bulletX = rect->x - width;
			auto bulletY = rect->y;

			for (auto clipIdx = 0; clipIdx < clipSize; ++clipIdx)
			{
				if (clipIdx == ammoInClip)
				{
					*color = 0.30000001f;
					color[1] = 0.30000001f;
					color[2] = 0.30000001f;
				}

				game::R_AddCmdDrawStretchPic(bulletX, bulletY, width, height, 0.0f, 0.0f, 1.0f, 1.0f, color, drawParams->image);
				bulletX = bulletX - adjustedValue;
			}
		}

		utils::hook::detour draw_clip_ammo_hook;
		void draw_clip_ammo_stub(__int64 cgame_glob, game::rectDef_s* rect, unsigned int weapon_id, __int64 weapon_def, float* color, int alignment, game::PlayerHandIndex hand)
		{
			if (hand != game::PlayerHandIndex::WEAPON_HAND_LEFT)
			{
				draw_clip_ammo_hook.invoke<void>(cgame_glob, rect, weapon_id, weapon_def, color, alignment, hand);
				return;
			}
			
			const auto ammo_type = *(DWORD*)(weapon_def + 0x628);
			if (ammo_type == 1)
			{
				game::DrawClipAmmoParams params{};
				params.image = game::Material_RegisterHandle("h1_hud_weapwidget_ammopip_medium");
				draw_clip_ammo_type_one(cgame_glob, rect, weapon_id, color, alignment, hand, &params);
				return;
			}

			draw_clip_ammo_hook.invoke<void>(cgame_glob, rect, weapon_id, weapon_def, color, alignment, hand);
		}
	}

	void clear_modifed_enums()
	{
		modified_enums.clear();
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// precache all weapons that are loaded in zones
			g_setup_level_weapon_def_hook.create(0x462630_b, g_setup_level_weapon_def_stub);

			// N27: a class whose variant name has no def falls back to the base weapon
			g_get_weapon_for_name_hook.create(0x461180_b, g_get_weapon_for_name_stub);

			// use tag_weapon if tag_weapon_right or tag_knife_attach are not found on model
			xmodel_get_bone_index_hook.create(0x5C82B0_b, xmodel_get_bone_index_stub);
			// keep the weapon table in step with the server (SS-DROP, see the stub)
			cg_setup_weapon_hook.create(0x11B9E0_b, cg_setup_weapon_stub);
			// make custom weapon index mismatch not drop in CG_SetupCustomWeapon
			utils::hook::call(0x11B9AF_b, cw_mismatch_error_stub);
			// make weapon index mismatch not drop in CG_SetupWeapon
			utils::hook::call(0xF2195_b, cw_mismatch_error_stub);
			utils::hook::call(0x11BA1F_b, cw_mismatch_error_stub);

			// patch attachment configstring so it will create if not found
			utils::hook::call(0x41C595_b, g_find_config_string_index_stub);

			utils::hook::call(0x36B4D4_b, load_ddl_asset_stub);

			// fix akimbo pistol ownerdraw not working on left hand
			draw_clip_ammo_hook.create(0x2F15A0_b, draw_clip_ammo_stub);

			dvars::register_bool("sv_disableCustomClasses", false, game::DVAR_FLAG_REPLICATED, "Disable custom classes on server");
			dvars::register_bool("mwx_debug_weapons", false, game::DVAR_FLAG_NONE,
				"Log every weapon name the precache registers and the weapon assets per zone");
			dvars::register_int("mwx_weapon_precache_limit", 230, 0, 4096, game::DVAR_FLAG_NONE,
				"Weapon name table budget: the precache stops registering new names at this count (0 = no budget, precache every weapon)");

			// Q21B: swap heartbeatmwr -> heartbeat in the defs at the frontend as well, so the CAC
			// offers HMW's `heartbeat` kit (id 28) for the MWR guns before a level is loaded.
			// on_game_initialized never fires in -mwx-test (Live_SyncOnlineDataFlags stays != 0), so
			// poll the main pipeline until both the attachment and a stock MWR def are loaded.
			auto frontend_attempts = std::make_shared<int>(0);
			scheduler::schedule([frontend_attempts]
			{
				if (++*frontend_attempts > 180)
				{
					return scheduler::cond_end;
				}
				if (game::DB_XAssetExists(game::ASSET_TYPE_ATTACHMENT, "heartbeat") == 0
					|| game::DB_XAssetExists(game::ASSET_TYPE_WEAPON, "h1_m14_mp") == 0)
				{
					return scheduler::cond_continue;
				}
				use_heartbeat_attachment();
				return scheduler::cond_end;
			}, scheduler::pipeline::main, 1s);

			// WCAP-2: prove what a name that the budget skipped does - a miss registers it in the
			// 256-entry table (RP-B, 0x2E31B0), it does not fail.
			command::add("mwxWeaponLookup", [](const command::params& params)
			{
				if (params.size() < 2)
				{
					console::info("usage: mwxWeaponLookup <weapon>\n");
					return;
				}

				const auto before = *game::g_weaponNameCount;
				const auto index = game::G_GetWeaponForName(params.get(1));
				console::info("[weapon] lookup %s -> %u, table %u -> %u\n", params.get(1), index,
					before, *game::g_weaponNameCount);
			});

#ifdef DEBUG
			command::add("setWeaponFieldFloat", [](const command::params& params)
			{
				if (params.size() <= 3)
				{
					console::info("usage: setWeaponFieldInt <weapon> <field> <value>\n");
					return;
				}
				set_weapon_field_float(params.get(1), atoi(params.get(2)), static_cast<float>(atof(params.get(3))));
			});

			command::add("setWeaponFieldInt", [](const command::params& params)
			{
				if (params.size() <= 3)
				{
					console::info("usage: setWeaponFieldInt <weapon> <field> <value>\n");
					return;
				}
				set_weapon_field_int(params.get(1), atoi(params.get(2)), static_cast<int>(atoi(params.get(3))));
			});

			command::add("setWeaponFieldBool", [](const command::params& params)
			{
				if (params.size() <= 3)
				{
					console::info("usage: setWeaponFieldBool <weapon> <field> <value>\n");
					return;
				}
				set_weapon_field_bool(params.get(1), atoi(params.get(2)), static_cast<bool>(atoi(params.get(3))));
			});
#endif
		}
	};
}

REGISTER_COMPONENT(weapon::component)
