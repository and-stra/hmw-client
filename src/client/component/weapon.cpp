#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "attach_probe.hpp"
#include "fastfiles.hpp"
#include "scheduler.hpp"
#include "stock_weapons.hpp"
#include "version.hpp"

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

		// SS-KS (21 Dec): a base name the precache did not register can never be added later (the
		// lookup returns 0 once the level is up), so a killstreak/mode weapon left out is simply not
		// there: giveweapon fails and the d-pad stays empty. Log each such miss once per level, with
		// the caller, so a missing name shows up instead of a silently broken streak.
		bool precache_running = false;
		unsigned int level_names_refused = 0;
		std::mutex logged_misses_mutex;
		std::unordered_set<std::string> logged_misses;

		void log_weapon_miss(const char* name, const void* caller)
		{
			// "none" and the bare refs (h2_m4) are ordinary lookups that miss by design
			if (!std::strcmp(name, "none") || !std::strstr(name, "_mp"))
			{
				return;
			}

			{
				std::lock_guard _(logged_misses_mutex);
				if (precache_running || !logged_misses.emplace(name).second)
				{
					return;
				}
			}

			const auto count = *game::g_weaponNameCount;
			weapon_log("[weapon] miss: \"%s\" is not in the weapon table (table %u, caller mwx+0x%llX)",
				name, count, static_cast<unsigned long long>(reinterpret_cast<std::uintptr_t>(caller)
					- reinterpret_cast<std::uintptr_t>(GetModuleHandleA(nullptr))));
			console::warn("[weapon] \"%s\" is not in the weapon table (table %u)\n", name, count);
		}

		bool is_unused_level_weapon(const char* name);
		bool is_frontend_level();
		bool weapon_debug_enabled();

		unsigned int g_get_weapon_for_name_stub(const char* name)
		{
			// SS-KS: the level load registers some unused h2_ names (common_mp's list, before the
			// precache stub runs); keep their slots free in every match. The frontend keeps them.
			if (name && is_unused_level_weapon(name) && !is_frontend_level())
			{
				level_names_refused++;
				return 0;
			}

			const auto count_before = *game::g_weaponNameCount;
			const auto weapon = g_get_weapon_for_name_hook.invoke<unsigned int>(name);
			// the level load registers its ~40 own names first (logged with mwx_debug_weapons only); anything
			// after that is a name the precache missed
			if (!precache_running && *game::g_weaponNameCount != count_before && name
				&& (count_before >= 64 || weapon_debug_enabled()))
			{
				weapon_log("[weapon] registered outside the precache: \"%s\" -> %u (table %u -> %u, caller mwx+0x%llX)", name, weapon & 0xFF,
					count_before, *game::g_weaponNameCount, static_cast<unsigned long long>(
						reinterpret_cast<std::uintptr_t>(_ReturnAddress()) - reinterpret_cast<std::uintptr_t>(GetModuleHandleA(nullptr))));
			}
			if (weapon != 0 || !name || !*name)
			{
				return weapon;
			}

			const auto* caller = _ReturnAddress();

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

			log_weapon_miss(name, caller);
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
			const auto limit = dvar ? dvar->current.integer : 245;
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
						// WEQUIP (21 Dec): the equipment rows of mp/customweapons.csv already carry
						// the suffix (h2_semtex_mp, iw9_throwknife_mp, h2_empgrenade_mp,
						// h2_trophy_mp) while the gun rows do not (h2_cm901 -> h2_cm901_mp). Adding
						// it blindly asked the vlobby for "h2_semtex_mp_mp", so the equipment names
						// got no slot in the frontend weapon table (frozen after the level init) and
						// _vl_cac::streamcacweaponwait waited forever in loadweapons(): the CAC kept
						// the previous item's model (P9/P23: semtex, throwing knife, EMP, trophy).
						// The stock H1 equipment worked because mp_vlobby_room's own list has it.
						std::string name(ref);
						if (name.size() < 3 || name.compare(name.size() - 3, 3, "_mp") != 0)
						{
							name += "_mp";
						}
						names.emplace(std::move(name));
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

			// WEQUIP (21 Dec): the CAC's tactical insertion row stores the perk name
			// (specialty_tacticalinsertion), and _vl_cac::handleweaponhighlighted previews it as
			// flare_mp - the weapon the game gives for it (custom_weapons::giveoffhand). Without a
			// slot the preview kept the previous model like the equipment names above.
			names.emplace("flare_mp");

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
			// SIDE-FIX-4: switchable for the under-barrel probe run (mwx_attach_hooks bit 4)
			if (!attach_probe::enabled(attach_probe::hook_thermal_model))
			{
				weapon_log("[weapon] thermal model swap off (mwx_attach_hooks)");
				return;
			}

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

				// v8/v9 (fix-gun-props): a def's model pointer can be stale after a map change - the model lived
		// in the map's transient zone (mp_vm_*_tr / mp_wm_*_tr), the zone unloaded and the pool slot was
		// reused by the next map's asset. The def then draws whatever now sits in that slot (a prop, an
		// fx model, a camo material) - the user's "guns turn into props" (PLAYTEST-24DEC item 1). The
		// same class as the garbage DObj on mp_terminal (dobj_guard.cpp: "what overwrites the pointer is
		// still open").
		//
		// v9: "is a model of the pool" is NOT the test. A freed slot refilled by ANOTHER model is still in
		// the pool, and then the wrong name would even be recorded as the right one. The reference is the
		// name the def had the first time it was seen in a level setup (after our own swaps, which change
		// models on purpose), kept per def and only re-recorded when the def itself was loaded anew
		// (the def pointer changed). Every map compares the current model/material names against it.
		namespace
		{
			struct model_ref
			{
				std::uintptr_t def = 0;           // the def pointer the reference was taken from
				std::string vm[2];                // gunModel names (after our swaps)
				std::string wm[2];                // worldModel names
				std::string material;             // first material of the view model
			};

			std::unordered_map<std::string, model_ref> refs; // by def name

			bool in_pool(game::XAssetType type, const void* asset)
			{
				if (!asset)
				{
					return false;
				}

				const auto pool = reinterpret_cast<std::uintptr_t>(game::g_assetPool[type]) + sizeof(void*);
				const auto size = static_cast<std::uintptr_t>(game::DB_GetXAssetTypeSize(type));
				const auto count = static_cast<std::uintptr_t>(game::g_poolSize[type]);
				const auto address = reinterpret_cast<std::uintptr_t>(asset);
				return size != 0 && address >= pool && address < pool + size * count
					&& (address - pool) % size == 0;
			}

			bool model_in_pool(const game::XModel* model)
			{
				return in_pool(game::ASSET_TYPE_XMODEL, model);
			}

			const char* model_name(const game::XModel* model)
			{
				return model && model_in_pool(model) && model->name ? model->name : "";
			}

			// the first material of a view model: the part the "cat camo" symptom shows
			const char* model_material(const game::XModel* model)
			{
				if (!model || !model_in_pool(model) || !model->materialHandles
					|| model->numsurfs == 0 || !model->materialHandles[0])
				{
					return "";
				}

				const auto* material = model->materialHandles[0];
				return in_pool(game::ASSET_TYPE_MATERIAL, material) && material->info.name
					? material->info.name : "";
			}

			// the reference for a def (probe): taken the first time, re-taken only when the def pointer
			// changed (a map zone that ships its own def replaces it). Returns true when the reference is
			// new, i.e. this map is the first sight of that def object.
			bool reference_for(const std::string& def_name, const void* def, model_ref** out)
			{
				auto& ref = refs[def_name];
				const auto current = reinterpret_cast<std::uintptr_t>(def);
				auto fresh = false;
				if (ref.def != current)
				{
					ref = model_ref{};
					ref.def = current;
					fresh = true;
				}
				*out = &ref;
				return fresh;
			}

			// the fix: the reference of the SAME def object (null when the def was loaded anew)
			const std::string* peek_reference(const std::string& def_name, const void* def, bool view, int slot)
			{
				const auto it = refs.find(def_name);
				if (it == refs.end() || it->second.def != reinterpret_cast<std::uintptr_t>(def))
				{
					return nullptr;
				}
				const auto& name = view ? it->second.vm[slot] : it->second.wm[slot];
				return name.empty() ? nullptr : &name;
			}

			// v12: only a name of this family is a weapon model - a prop, a vehicle, a flag or an fx
			// model that a stale pointer happens to hit is never taken as the reference (the v11 run
			// recorded "h1_vehicle_mig29", "vehicle_cobra_helicopter_fly" and wrote them for good).
			bool looks_like_weapon_model(const char* name)
			{
				if (!name || !*name)
				{
					return false;
				}

				static constexpr const char* prefixes[] = {
					"wpn_", "weapon_", "mwx_wpn_", "mwx_weapon_", "viewmodel", "vm_", "npc_",
					"attach_", "h1_wpn_", "h1_vm_", "h1_npc_",
				};
				for (const auto* prefix : prefixes)
				{
					if (std::strncmp(name, prefix, std::strlen(prefix)) == 0)
					{
						return true;
					}
				}
				return false;
			}

			// v12: the reference is recorded at the moment the def is linked, i.e. in use_mwx_models,
			// where the pointer is still the model the asset names (the "[weapon] <gun> wm <name>" line
			// of the v11 log proves it); a later observation can already be stale.
			void record_reference(const std::string& def_name, const void* def, bool view, int slot,
				const char* name)
			{
				if (!looks_like_weapon_model(name))
				{
					return;
				}

				auto& ref = refs[def_name];
				if (ref.def != reinterpret_cast<std::uintptr_t>(def))
				{
					ref = model_ref{};
					ref.def = reinterpret_cast<std::uintptr_t>(def);
				}

				auto& target = view ? ref.vm[slot] : ref.wm[slot];
				if (target.empty() || !looks_like_weapon_model(target.c_str()))
				{
					target = name;
				}
			}

			// v12: the material side - the engine's stub (mc/gfx_missing_fx, 73 defs on every map in the
			// v11 log) is normal and never becomes a reference
			bool looks_like_material(const char* name)
			{
				return name && *name && std::strcmp(name, "mc/gfx_missing_fx") != 0;
			}

			const char* material_reference(std::string& slot, const char* current)
			{
				if (!looks_like_material(current))
				{
					return slot.c_str();
				}
				if (slot.empty() || !looks_like_material(slot.c_str()))
				{
					slot = current;
				}
				return slot.c_str();
			}

			// one slot: the current name, and the reference name to compare it with (only a weapon model
			// name may become the reference - a poisoned one is dropped here)
			const char* reference_slot(std::string& slot, const char* current)
			{
				if ((slot.empty() || !looks_like_weapon_model(slot.c_str()))
					&& looks_like_weapon_model(current))
				{
					slot = current;
				}
				return slot.c_str();
			}

		}

		// MWX v9 probe (dvar mwx_weapon_probe 1): per map, per weapon def, the view/world model names and
		// the view model's first material, compared against the reference taken on the first map. One
		// MISMATCH line per name that changed, plus a per-map summary. MAIN runs it over 6 lobby map
		// changes: a mismatch on the first map is the engine's, one that appears later is ours.
		void probe_weapon_models()
		{
			const auto* probe = game::Dvar_FindVar("mwx_weapon_probe");
			if (!probe || !probe->current.enabled)
			{
				return;
			}

			auto weapons = 0u;
			auto bad = 0u;

			fastfiles::enum_assets(game::ASSET_TYPE_WEAPON, [&](game::XAssetHeader header)
			{
				auto* weapon = header.weapon;
				if (!weapon || !weapon->name)
				{
					return;
				}

				weapons++;

				model_ref* ref_ptr = nullptr;
				const auto fresh_def = reference_for(weapon->name, weapon, &ref_ptr);
				auto& ref = *ref_ptr;

				for (auto i = 0; i < 2; i++)
				{
					const auto* vm = weapon->gunModel ? weapon->gunModel[i] : nullptr;
					const auto* wm = weapon->worldModel ? weapon->worldModel[i] : nullptr;

					const auto* vm_name = model_name(vm);
					const auto* wm_name = model_name(wm);

					if (vm && !*vm_name)
					{
						bad++;
						weapon_log("[probe] MISMATCH %s vm%i pointer %p is not a model of the pool",
							weapon->name, i, static_cast<const void*>(vm));
						continue;
					}

					if (vm)
					{
						const auto* expected = reference_slot(ref.vm[i], vm_name);
						if (!fresh_def && std::strcmp(expected, vm_name) != 0)
						{
							bad++;
							weapon_log("[probe] MISMATCH %s vm%i is %s, reference %s", weapon->name, i,
								vm_name, expected);
						}
						else if (i == 0)
						{
							weapon_log("[probe] %s vm0 %s material %s", weapon->name, vm_name,
								model_material(vm));
						}
					}

					if (wm && !*wm_name)
					{
						bad++;
						weapon_log("[probe] MISMATCH %s wm%i pointer %p is not a model of the pool",
							weapon->name, i, static_cast<const void*>(wm));
					}
					else if (wm)
					{
						const auto* expected = reference_slot(ref.wm[i], wm_name);
						if (!fresh_def && std::strcmp(expected, wm_name) != 0)
						{
							bad++;
							weapon_log("[probe] MISMATCH %s wm%i is %s, reference %s", weapon->name, i,
								wm_name, expected);
						}
					}
				}

				// the material side: the "cat camo on guns" symptom is the view model's material
				const auto* material = model_material(weapon->gunModel ? weapon->gunModel[0] : nullptr);
				if (*material)
				{
					const auto* expected = material_reference(ref.material, material);
					if (!fresh_def && std::strcmp(expected, material) != 0)
					{
						bad++;
						weapon_log("[probe] MISMATCH %s vm0 material is %s, reference %s", weapon->name,
							material, expected);
					}
				}
			}, true);

			fastfiles::enum_assets(game::ASSET_TYPE_ATTACHMENT, [&](game::XAssetHeader header)
			{
				auto* attachment = header.attachment;
				if (!attachment || !attachment->name)
				{
					return;
				}

				model_ref* ref_ptr = nullptr;
				const auto fresh_def = reference_for(std::string("att|") + attachment->name, attachment, &ref_ptr);
				auto& ref = *ref_ptr;

				for (auto* models : {attachment->viewModels, attachment->worldModels})
				{
					const auto is_view_model = models == attachment->viewModels;
					for (auto i = 0; models && i < 2; i++)
					{
						const auto* name = model_name(models[i]);
						if (models[i] && !*name)
						{
							bad++;
							weapon_log("[probe] MISMATCH att %s %s%i pointer %p is not a model of the pool",
								attachment->name, is_view_model ? "vm" : "wm", i,
								static_cast<const void*>(models[i]));
							continue;
						}
						if (!models[i])
						{
							continue;
						}

						auto& slot = is_view_model ? ref.vm[i] : ref.wm[i];
						const auto* expected = reference_slot(slot, name);
						if (!fresh_def && std::strcmp(expected, name) != 0)
						{
							bad++;
							weapon_log("[probe] MISMATCH att %s %s%i is %s, reference %s", attachment->name,
								is_view_model ? "vm" : "wm", i, name, expected);
						}
					}
				}
			}, true);

			weapon_log("[probe] map %s: %u weapon def(s), %u mismatch(es), %u def(s) known",
				game::Dvar_FindVar("mapname") ? game::Dvar_FindVar("mapname")->current.string : "?",
				weapons, bad, static_cast<unsigned int>(refs.size()));
		}

		void use_mwx_models()
		{
			// SIDE-FIX-4: switchable for the under-barrel probe run (mwx_attach_hooks bit 1)
			if (!attach_probe::enabled(attach_probe::hook_mwx_models))
			{
				weapon_log("[weapon] mwx_ model swap off (mwx_attach_hooks)");
				return;
			}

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
						// v12: the reference is recorded HERE, where the pointer is the model the asset
						// names (v11 recorded it later and got a prop), and only a weapon-model name counts
						if (const auto* current_name = model_name(models[i]))
						{
							if (*current_name)
							{
								record_reference(weapon_name, weapon, is_view_model, i, current_name);
							}
						}

						// then the def's model must be the one the reference names; anything else - a freed
						// slot, or the slot refilled with another model - is re-resolved from the reference
						auto* model = models[i];
						if (const auto* wanted = peek_reference(weapon_name, weapon, is_view_model, i))
						{
							const auto* current = model_name(model);
							if (!*current || *wanted != current)
							{
								const auto* fresh = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL,
									wanted->c_str(), 0).model;
								// v12: no asset for the name -> the engine hands the DEFAULT model; keep
								// the pointer we have (our resident mwx_ copy) instead of the default
								if (fresh && looks_like_weapon_model(fresh->name))
								{
									model = const_cast<game::XModel*>(fresh);
									models[i] = model;
									weapon_log("[weapon] %s %s%i was %s, reference %s -> re-resolved", weapon_name,
										is_view_model ? "vm" : "wm", i, *current ? current : "(not a model)",
										wanted->c_str());
								}
								else
								{
									weapon_log("[weapon] %s %s%i stays %s, reference %s has no asset", weapon_name,
										is_view_model ? "vm" : "wm", i, *current ? current : "(not a model)",
										wanted->c_str());
								}
							}
						}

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
					const auto is_view_model = models == attachment->viewModels;
					for (auto i = 0; models && i < 2; i++)
					{
						// v9: same reference rule as the weapon defs (the attachment is the "def")
						auto* model = models[i];
						if (const auto* wanted = peek_reference(
								std::string("att|") + (attachment->name ? attachment->name : "(unnamed)"),
								attachment, is_view_model, i))
						{
							const auto* current = model_name(model);
							if (!*current || *wanted != current)
							{
								const auto* fresh = game::DB_FindXAssetHeader(game::ASSET_TYPE_XMODEL,
									wanted->c_str(), 0).model;
								if (fresh)
								{
									model = const_cast<game::XModel*>(fresh);
									models[i] = model;
									weapon_log("[weapon] attachment %s %s%i was %s, reference %s -> re-resolved",
										attachment->name ? attachment->name : "(unnamed)",
										is_view_model ? "vm" : "wm", i, *current ? current : "(not a model)",
										wanted->c_str());
								}
							}
						}

						auto* replacement = replacement_for(model);
						if (replacement != model)
						{
							weapon_log("[weapon] attachment %s: %s -> %s", attachment->name ? attachment->name : "(unnamed)",
								model && model->name ? model->name : "(null)",
								replacement->name ? replacement->name : "(null)");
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
			// SIDE-FIX-4: switchable for the under-barrel probe run (mwx_attach_hooks bit 16)
			if (!attach_probe::enabled(attach_probe::hook_heartbeat))
			{
				weapon_log("[weapon] heartbeat swap off (mwx_attach_hooks)");
				return;
			}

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

				// SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the gun's own variant - the model-less
				// copy for the nine guns without a mount point, the normal sensor otherwise.
				auto* variant = stock_weapons::heartbeat_variant(weapon->name,
					const_cast<game::WeaponAttachment*>(heartbeat), [](const char* asset)
					{
						return game::DB_FindXAssetHeader(game::ASSET_TYPE_ATTACHMENT, asset, 0).attachment;
					});

				for (auto i = 0; i < weapon->numOfAttachments; i++)
				{
					auto* attachment = weapon->attachments[i];
					// QUEUE-25 part 1: the level's own defs (hmw_mwr_weapons loads with the level) list
					// the `heartbeat` asset itself, not MWR's `heartbeatmwr`, so the model-less copy
					// never reached them and the sensor was drawn at the camera (a giant blur in 1P).
					// Matching both names covers the level defs; for a gun whose sensor draws normally
					// the variant IS the `heartbeat` pointer, so the swap changes nothing.
					if (attachment && attachment->name &&
						(!std::strcmp(attachment->name, "heartbeatmwr") || !std::strcmp(attachment->name, "heartbeat")))
					{
						if (variant)
						{
							weapon->attachments[i] = variant;
							swapped++;
						}
					}
				}
			}, true);

			if (swapped)
			{
				weapon_log("[weapon] heartbeat: %u def(s) heartbeatmwr/heartbeat -> heartbeat variant\n", swapped);
			}
		}

		// SS-KS (21 Dec): names a match never needs, so they do not take a weapon slot. A melee weapon
		// can only come from a class, so a melee def that no class table lists is a retired one (the
		// removed MWR melee: bottle, feb5, jun4, jun5). The h2_ names below are loaded but in no class
		// table or script (h2_bizon was removed in N36).
		// W0 (21 Dec): the 26 stock MWR guns HMW replaced (h1_ak47_mp, ...) are no longer refused:
		// with 254 networked slots the table has room for them, and H1's own mode scripts give
		// some of them (gun.gsc, _hodgepodge slasher/ph; MERGE-10).
		const std::unordered_set<std::string_view> unused_weapon_names =
		{
			"h2_axe_mp", "h2_bizon_mp", "h2_boomhilda_mp", "h2_mors_mp", "h2_infect_mp",
		};

		bool is_unused_level_weapon(const char* name)
		{
			return unused_weapon_names.contains(std::string_view(name));
		}

		bool is_unused_weapon(const char* name, const std::unordered_set<std::string>& selectable)
		{
			if (selectable.contains(name))
			{
				return false;
			}
			const std::string_view view(name);
			return view.starts_with("h1_melee") || is_unused_level_weapon(name);
		}

		// SIDE-ATTACH-FIX-2 (22 Dec): the approved kit adds/removes must be on the def the *match*
		// draws. The DB detour (fastfiles.cpp) patches a def when the game looks it up - which is how
		// the CAC sees the kit - but a weapon zone that loads with the level brings its own def
		// instances and those never go through a lookup ("weapon defs load with their zone"). The
		// underbarrel masterkey on h1_aprast was offered in the CAC and never drawn in the match for
		// exactly that reason: the level's def still listed the 5 kits HMW shipped. Patch every
		// loaded def here, after the level weapons are precached and before anyone spawns.
		void patch_loaded_weapon_attachments()
		{
			// SIDE-FIX-4: switchable for the under-barrel probe run (mwx_attach_hooks bit 8)
			if (!attach_probe::enabled(attach_probe::hook_def_attachments))
			{
				weapon_log("[weapon] level def attachment fixes off (mwx_attach_hooks)");
				return;
			}

			auto added = 0;
			auto removed = 0;
			auto defs = 0;
			fastfiles::enum_assets(game::ASSET_TYPE_WEAPON, [&](game::XAssetHeader header)
			{
				auto* weapon = header.weapon;
				if (!weapon || !weapon->name)
				{
					return;
				}

				const auto before = weapon->numWeaponAttachments;
				weapon = stock_weapons::patch_weapon_attachments(weapon, weapon->name, [](const char* asset)
				{
					return game::DB_FindXAssetHeader(game::ASSET_TYPE_ATTACHMENT, asset, 0).attachment;
				});
				if (!weapon)
				{
					return;
				}

				const auto delta = weapon->numWeaponAttachments - before;
				if (delta > 0)
				{
					added += delta;
					defs++;
				}
				else if (delta < 0)
				{
					removed -= delta;
					defs++;
				}
			}, true);

			if (defs)
			{
				weapon_log("[weapon] attach fixes on the level defs: %i def(s), %i kit(s) added, %i removed\n",
					defs, added, removed);
			}
		}

		void g_setup_level_weapon_def_stub()
		{
			// precache level weapons first
			g_setup_level_weapon_def_hook.invoke<void>();

			use_mw2_thermal_model();
			use_mwx_models();
			use_heartbeat_attachment();
			patch_loaded_weapon_attachments();

			// v8: one line per weapon whose model pointer is not a model of the pool (dvar gated)
			probe_weapon_models();

			const auto level_count = *game::g_weaponNameCount;

			std::vector<game::WeaponDef*> weapons;

			// find all weapons in asset pools
			fastfiles::enum_assets(game::ASSET_TYPE_WEAPON, [&weapons](game::XAssetHeader header)
			{
				weapons.push_back(header.weapon);
			}, false);

			weapon_log("[weapon] load: table %u after the level weapons (%u unused name(s) refused), %u weapon asset(s) in %u zone(s)",
				level_count, level_names_refused, static_cast<unsigned int>(weapons.size()), *game::g_zoneCount);
			level_names_refused = 0;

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
			// SS-KS (21 Dec): the table cannot grow once the level is up (G_GetWeaponForName only
			// finds names; attachments and camo are packed into the returned value and take no slot),
			// so the 185 of the first fix left 31 killstreak/mode weapons out for good (sentry_mp,
			// predator_mp, pavelow_mp, nuke_mp, ...: earned, but never on the d-pad). Use the whole
			// network range instead and drop only names nothing can give (see is_unused_weapon).
			// W0 (21 Dec): the network range is the whole table now (1..254, weapon_configstring);
			// 245 keeps ten slots for names the level scripts precache on top of this and stays
			// clear of the count-255 spin (WCAP-1).
			constexpr auto network_weapon_limit = 245u;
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
			auto unused = 0u;
			std::string skipped_names;
			{
				std::lock_guard _(logged_misses_mutex);
				logged_misses.clear();
			}
			precache_running = true;
			const auto precache_one = [&](game::WeaponDef* weapon)
			{
				if (!frontend && is_unused_weapon(weapon->name, selectable))
				{
					unused++;
					return;
				}

				if (limit != 0 && *game::g_weaponNameCount >= limit)
				{
					if (!frontend)
					{
						skipped_names += skipped_names.empty() ? "" : " ";
						skipped_names += weapon->name;
					}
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
			precache_running = false;

			weapon_log("[weapon] load: table %u after the precache (%u of %u asset(s) added a name)",
				*game::g_weaponNameCount, added, static_cast<unsigned int>(weapons.size()));
			console::info("[weapon] precache: table %u -> %u (%u of %u weapon assets added a name)\n",
				level_count, *game::g_weaponNameCount, added, static_cast<unsigned int>(weapons.size()));

			if (unused > 0)
			{
				weapon_log("[weapon] load: %u unused weapon asset(s) not registered (retired melee, unused h2_ names)", unused);
			}

			if (skipped > 0)
			{
				console::info("[weapon] precache budget: skipped %u (limit %u, table %u)\n",
					skipped, limit, *game::g_weaponNameCount);
				if (!skipped_names.empty())
				{
					// a name here cannot be given in this match; it must become unused or fit the budget
					console::warn("[weapon] precache budget full, left out: %s\n", skipped_names.data());
					weapon_log("[weapon] load: budget full, left out: %s", skipped_names.data());
				}
			}
		}

		utils::hook::detour xmodel_get_bone_index_hook;
		// A map change frees the old map's models while an effect bolted to one of its entities can still
		// ask for a tag: the model's struct is readable (it lives in the asset pool), its bone name list is
		// not (23 Dec, 0x1405C82C0, asylum -> docks). The answer for a model that is gone is "no such bone".
		int get_bone_index_guarded(game::XModel* model, const game::scr_string_t name, const unsigned int offset,
			char* index)
		{
			__try
			{
				return xmodel_get_bone_index_hook.invoke<int>(model, name, offset, index);
			}
			__except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION
				? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH)
			{
				return 0;
			}
		}

		int xmodel_get_bone_index_stub(game::XModel* model, game::scr_string_t name, unsigned int offset, char* index)
		{
			if (!attach_probe::enabled(attach_probe::hook_bone_index))
			{
				return get_bone_index_guarded(model, name, offset, index);
			}

			auto result = get_bone_index_guarded(model, name, offset, index);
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
				result = get_bone_index_guarded(model, tag_weapon, offset, index);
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

		// W0 (21 Dec): weapon configstrings for the whole byte-indexed table (1..254), not 1..199.
		// Stock layout (MAX_CONFIGSTRINGS 0x15F1, every range taken): weapons 0xF69..0x1030 (200),
		// attachments 0x1031..0x10B0 (128, G_FindConfigstringIndex at 0x41C587), 0x10B1.. (15),
		// "mp anim" 0x10CE..0x11CC (255, allocated only by 0x90D50), custom weapons 0x11CD.. (1024).
		// The stock server loop (0x41DBC0) writes 0xF69 + i for every weapon with no cap, so a
		// table past 199 wrote weapon names over the attachment configstrings; the client handles
		// only 0xF69 + 0..199 (CG_ConfigStringModified 0xF214B). Weapons 200..254 now live in the
		// top 55 slots of the mp anim range (0x1196..0x11CC), whose allocator is capped at 200
		// (nothing reads past it: the client reads an mp anim by entity index, 0x2F2AEB).
		// Both sides must run mwx: a stock client still learns only 1..199.
		constexpr int weapon_cs_base = 0xF69;
		constexpr unsigned int weapon_cs_count = 200;
		constexpr int weapon_cs_ext_base = 0x1196;
		constexpr unsigned int weapon_cs_ext_count = 55;
		constexpr unsigned int weapon_cs_last_index = weapon_cs_count + weapon_cs_ext_count - 1; // 254
		constexpr int mp_anim_cs_max = 0xC8; // 0x10CE + 1..199

		int weapon_configstring(const unsigned int index)
		{
			if (index < weapon_cs_count)
			{
				return weapon_cs_base + static_cast<int>(index);
			}
			return weapon_cs_ext_base + static_cast<int>(index - weapon_cs_count);
		}

		// server, 0x41DBC0 (called at level init, 0x420F19): same loop as the stock one, mapped slots
		void g_set_weapon_configstrings_stub()
		{
			const auto count = utils::hook::invoke<unsigned int>(0x2E10C0_b); // BG_GetNumWeapons
			char buffer[0x400];
			auto written = 0u;
			for (auto index = 1u; index < count && index <= weapon_cs_last_index; index++)
			{
				const auto* name = utils::hook::invoke<const char*>(0x2E24E0_b, index, buffer, sizeof(buffer)); // BG_GetWeaponNameComplete
				const auto slot = weapon_configstring(index);
				if (utils::hook::invoke<int>(0x2B19B0_b, slot) == 0) // 1 = slot is locked, the stock loop skips it too
				{
					game::SV_SetConfigstring(slot, name);
					written++;
				}
			}

			weapon_log("[weapon] net: %u weapon configstring(s) written, table %u (%u in the extended range)",
				written, count > 0 ? count - 1 : 0, count > weapon_cs_count ? std::min(count, weapon_cs_last_index + 1) - weapon_cs_count : 0);
			if (count > weapon_cs_last_index + 1)
			{
				console::warn("[weapon] table %u is past the network range (%u): weapons past it are unknown to remote clients\n",
					count - 1, weapon_cs_last_index);
			}
		}

		// server, 0x41B530: the weapon-name packer (0x41B4D0) looks the name up in the weapon
		// configstrings (start 0xF69, max 200, no create); the client unpacks it at 0x1806FB.
		int g_find_weapon_configstring_stub(const char* name, const int start, const int max, const int create, const char* errormsg)
		{
			const auto index = utils::hook::invoke<int>(0x8B530_b, name, start, max, 0, nullptr); // G_FindConfigstringIndex
			if (index)
			{
				return index;
			}

			const auto ext = utils::hook::invoke<int>(0x8B530_b, name, weapon_cs_ext_base - 1,
				static_cast<int>(weapon_cs_ext_count) + 1, 0, nullptr);
			if (ext)
			{
				return static_cast<int>(weapon_cs_count) - 1 + ext;
			}

			return utils::hook::invoke<int>(0x8B530_b, name, start, max, create, errormsg);
		}

		// client, 0x11B9F2 (CG_SetupWeapon) and 0x180701 (weapon-name unpacker): CL_GetConfigString
		// with 0xF69 + weapon index already in ecx
		const char* cl_get_weapon_configstring_stub(const int configstring)
		{
			const auto index = configstring - weapon_cs_base;
			if (index >= static_cast<int>(weapon_cs_count) && index <= static_cast<int>(weapon_cs_last_index))
			{
				return game::CL_GetConfigString(weapon_configstring(static_cast<unsigned int>(index)));
			}
			return game::CL_GetConfigString(configstring);
		}

		// client: a weapon configstring in the extended range that changes after the gamestate
		utils::hook::detour cg_config_string_modified_hook;

		void cg_config_string_modified_stub(const int local_client_num, const int configstring)
		{
			if (configstring >= weapon_cs_ext_base && configstring < weapon_cs_ext_base + static_cast<int>(weapon_cs_ext_count))
			{
				utils::hook::invoke<void>(0x11B9E0_b, local_client_num,
					weapon_cs_count + static_cast<unsigned int>(configstring - weapon_cs_ext_base)); // CG_SetupWeapon
				return;
			}

			cg_config_string_modified_hook.invoke<void>(local_client_num, configstring);
		}

		// SS-DROP (20 Dec): a client registers a weapon from the server's configstring only when
		// the weapon's asset is loaded on its side (0x2E2290 skips a default asset). Killstreak
		// weapons (predator, pavelow, ...) sit in transient zones that only the host loads when
		// the streak starts, so player 2 skipped them: its table fell behind the server's, every
		// later weapon got a different index and the first shot with an index past its count
		// dropped it ("CG_FireWeapon: base weapon >= BG_GetNumWeapons()"), again after each
		// rejoin. Register the default asset in that slot instead, so the indices stay the same.
		utils::hook::detour cg_setup_weapon_hook;

		void setup_default_weapon(unsigned int index);

		// S16 (22 Dec, PLAYTEST-21DEC-FINDINGS): two instances with different weapon tables name the
		// same index differently, so a remote player draws the wrong model (the Honey Badger fell back
		// to the model of the weapon whose index its own table has). The fill below only appends in
		// order, so a client that misses one slot stays behind the server for the rest of the match;
		// BG's register call has no way to insert at an index, so the mismatch cannot be repaired
		// here - it is logged on every connect instead, with both table sizes, the first slots that
		// disagree and the build, so it is never silent again.
		void log_weapon_table(const int local_client_num)
		{
			const auto client = *game::g_weaponNameCount;

			unsigned int server = 0;
			for (unsigned int i = 1; i <= weapon_cs_last_index; ++i)
			{
				const auto* name = game::CL_GetConfigString(weapon_configstring(i));
				if (name && *name)
				{
					server = i;
				}
			}

			if (server == client)
			{
				weapon_log("[weapon] net: client %d weapon table %u = server %u (%s)", local_client_num,
					client, server, VERSION);
				return;
			}

			console::warn("[weapon] S16: client %d weapon table %u but the server sent %u (%s): the client's "
				"weapon indices differ from the server's\n", local_client_num, client, server, VERSION);

			auto shown = 0;
			for (unsigned int i = 1; i <= server && shown < 3; ++i)
			{
				const auto* name = game::CL_GetConfigString(weapon_configstring(i));
				if (!name || !*name)
				{
					continue;
				}
				const auto index = utils::hook::invoke<unsigned int>(0x2E2290_b, name, nullptr); // BG_GetWeaponIndexForName
				if (index != i)
				{
					console::warn("[weapon] S16: slot %u is \"%s\" but the client resolves it to %u\n", i, name, index);
					++shown;
				}
			}
		}

		void cg_setup_weapon_stub(const int local_client_num, const unsigned int index)
		{
			cg_setup_weapon_hook.invoke<void>(local_client_num, index);
			setup_default_weapon(index);

			// W0: the gamestate pass walks the stock 200 slots only (caller logged below); the
			// extended slots follow the last stock one, in index order like the stock ones
			if (index == weapon_cs_count - 1)
			{
				for (auto ext = weapon_cs_count; ext <= weapon_cs_last_index; ext++)
				{
					const auto* ext_name = game::CL_GetConfigString(weapon_configstring(ext));
					if (!ext_name || !*ext_name)
					{
						break;
					}
					cg_setup_weapon_hook.invoke<void>(local_client_num, ext);
					setup_default_weapon(ext);
				}
				weapon_log("[weapon] net: client %d set up its weapons, table %u (caller mwx+0x%llX)",
					local_client_num, *game::g_weaponNameCount,
					static_cast<unsigned long long>(reinterpret_cast<std::uintptr_t>(_ReturnAddress())
						- reinterpret_cast<std::uintptr_t>(GetModuleHandleA(nullptr))));
				log_weapon_table(local_client_num);
			}
		}

		void setup_default_weapon(const unsigned int index)
		{
			const auto* name = game::CL_GetConfigString(weapon_configstring(index));
			if (!name || !*name)
			{
				return;
			}

			if (index != *game::g_weaponNameCount + 1)
			{
				// S16: a slot was skipped earlier in this connect, and BG's register call only
				// appends, so this name cannot be placed at its server index. log_weapon_table
				// reports the mismatch once per connect; there is nothing safe to do here.
				return;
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

			// v8: the gun-prop probe (one line per weapon whose model pointer is not a model of the pool)
			dvars::register_bool("mwx_weapon_probe", false, game::DVAR_FLAG_SAVED,
				"Log every weapon's model pointers after each level setup, and every pointer that is not a model of the pool (the gun-prop regression).");

			// W0: weapons 200..254 get configstrings too (0x1196..0x11CC, see weapon_configstring)
			utils::hook::jump(0x41DBC0_b, g_set_weapon_configstrings_stub, true);
			utils::hook::call(0x41B530_b, g_find_weapon_configstring_stub);
			utils::hook::call(0x11B9F2_b, cl_get_weapon_configstring_stub);
			utils::hook::call(0x180701_b, cl_get_weapon_configstring_stub);
			cg_config_string_modified_hook.create(0xF2110_b, cg_config_string_modified_stub);
			utils::hook::set<std::uint32_t>(0x90D6C_b + 2, mp_anim_cs_max); // mov r8d, 0xFF -> 0xC8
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
			dvars::register_int("mwx_weapon_precache_limit", 245, 0, 4096, game::DVAR_FLAG_NONE,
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
