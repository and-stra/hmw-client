#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
#include "filesystem.hpp"
#include "imagefiles.hpp"
#include "missing_assets.hpp"
#include "weapon.hpp"
#include "stock_weapons.hpp"
#include "gamemodes.hpp"
#include "mods.hpp"
#include "factions.hpp"
#include "armies.hpp"
#include "arena.hpp"
#include "attach_kits.hpp"
#include "attach_probe.hpp"
#include "era.hpp"
#include "era_zones.hpp"
#include "era_tables.hpp"
#include "ph_props.hpp"
#include "load_timing.hpp"
#include "scheduler.hpp"

#include "game/dvars.hpp"

#include <utils/hook.hpp>
#include <utils/concurrency.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

#include <algorithm>

namespace fastfiles
{
	static utils::concurrency::container<std::string> current_fastfile;
	static utils::concurrency::container<std::optional<std::string>> current_usermap;

	namespace
	{
		utils::hook::detour db_init_load_x_file_hook;
		utils::hook::detour db_try_load_x_file_internal_hook;
		game::WeaponAttachment* heartbeat_attachment = nullptr; // from mwx_attachments, reset when the zones reload
		utils::hook::detour db_find_xasset_header_hook;

		game::dvar_t* g_dump_scripts;
		game::dvar_t* db_print_default_assets;

		// ATTACH-FIT-1: the attachment asset lookup stock_weapons::patch_weapon_attachments uses
		// (the original DB call, not the detour - we are inside it).
		game::WeaponAttachment* find_attachment_asset(const char* name)
		{
			return db_find_xasset_header_hook.invoke<game::XAssetHeader>(
				game::XAssetType::ASSET_TYPE_ATTACHMENT, name, 0).attachment;
		}

		utils::concurrency::container<std::vector<HANDLE>> fastfile_handles;
		bool is_mod_pre_gfx = false;

		// ERA-SPLIT: the copies the current era answers with. HMW's zones load on top of stock, so the
		// copy HMW overrode is still in the DB entry list: an XAssetEntry carries nextOverride (the
		// older entry) and its own zoneIndex, and the deepest entry of the chain is the one loaded
		// first (stock MWR, or our own fix zone). Only a name without such a copy is shipped as
		// "<era>/<name>" in our zone. Collected once after every zone load, never per lookup.
		using era_copy_map = std::map<int, std::map<std::string, game::XAssetHeader>>;
		utils::concurrency::container<era_copy_map> era_copies;

		std::string to_lower_copy(std::string value)
		{
			std::transform(value.begin(), value.end(), value.begin(),
				[](const unsigned char c) { return static_cast<char>(std::tolower(c)); });
			return value;
		}

		// v14 (integration 2): a name the era skips but has no copy for - logged once per name, the
		// lookup falls back to HMW's own file (see the hook). Without the zone (ZONES ships the
		// "mwr/..." copies) this is the normal state and tells us the zone is not there yet.
		void note_era_copy_miss(const std::string& name, const std::string& era_name)
		{
			static std::mutex mutex;
			static std::unordered_set<std::string> seen;

			const auto key = to_lower_copy(name);
			{
				const std::lock_guard lock(mutex);
				if (seen.size() >= 256 || !seen.insert(key).second)
				{
					return;
				}
			}

			console::debug("era: \"%s\" has no copy in era \"%s\", HMW's own file answers\n", name,
				era_name.c_str());
		}

		const char* era_kind_of(const game::XAssetType type)
		{
			switch (type)
			{
			case game::ASSET_TYPE_LUA_FILE: return "lua";
			case game::ASSET_TYPE_SCRIPTFILE: return "gsc";
			case game::ASSET_TYPE_RAWFILE: return "rawfile";
			case game::ASSET_TYPE_STRINGTABLE: return "table";
			default: return "";
			}
		}

		void rebuild_era_copies()
		{
			// era hmw answers everything plainly; nothing to collect
			std::map<int, std::unordered_set<std::string>> wanted;
			if (era::current() != era::hmw)
			{
				const game::XAssetType types[] = {
					game::ASSET_TYPE_RAWFILE, game::ASSET_TYPE_SCRIPTFILE,
					game::ASSET_TYPE_LUA_FILE, game::ASSET_TYPE_STRINGTABLE
				};

				for (const auto type : types)
				{
					const auto names = era::skip_names(era_kind_of(type));
					if (names.empty())
					{
						continue;
					}

					auto& set = wanted[static_cast<int>(type)];
					set.insert(names.begin(), names.end());
				}
			}

			era_copy_map copies;
			if (!wanted.empty())
			{
				constexpr auto max_asset_count = 0x25D78;
				auto* hash = &game::db_hashTable[0];
				for (auto c = 0; c < max_asset_count; c++)
				{
					for (auto i = *hash; i; )
					{
						const auto* entry = &game::g_assetEntryPool[i];
						const auto it = wanted.find(static_cast<int>(entry->asset.type));
						if (it != wanted.end() && entry->asset.header.data)
						{
							const auto* entry_name = game::DB_GetXAssetName(&entry->asset);
							if (entry_name && it->second.contains(to_lower_copy(entry_name)))
							{
								const game::XAssetEntry* deepest = nullptr;
								for (auto next = entry->nextOverride; next; )
								{
									deepest = &game::g_assetEntryPool[next];
									next = deepest->nextOverride;
								}

								if (deepest && deepest->asset.header.data)
								{
									copies[static_cast<int>(entry->asset.type)][to_lower_copy(entry_name)] =
										deepest->asset.header;
								}
							}
						}

						i = entry->nextHash;
					}

					++hash;
				}
			}

			era_copies.access([&](era_copy_map& target)
			{
				target = std::move(copies);
			});
		}

		game::XAssetHeader find_era_copy(const game::XAssetType type, const std::string& lower_name)
		{
			return era_copies.access<game::XAssetHeader>([&](era_copy_map& copies) -> game::XAssetHeader
			{
				const auto it = copies.find(static_cast<int>(type));
				if (it == copies.end())
				{
					return {};
				}

				const auto found = it->second.find(lower_name);
				return found == it->second.end() ? game::XAssetHeader{} : found->second;
			});
		}

		void db_init_load_x_file_stub(game::DBFile* file, std::uint64_t offset)
		{
			console::info("Loading fastfile %s\n", file->name);
			load_timing::zone_start(file->name);
			return db_init_load_x_file_hook.invoke<void>(file, offset);
		}

		void db_try_load_x_file_internal(const char* zone_name, const int flags)
		{
			static std::unordered_map<std::string, std::string> zone_overrides = {
				{"patch_common_mp", "hmw_patch_common_mp"},
				{"patch_ui_mp", "hmw_patch_ui_mp"},
				{"patch_code_post_gfx_mp", "hmw_patch_code_post_gfx_mp"},
				{"patch_trainer", "patch_mp_vlobby_room"} // Override patch_trainer because we are unable to rebuild patch_mp_vlobby_room
			};

			static std::vector<std::string> zone_ignore = {
				{ "common_depot_mp", "cache_ui_mp", "cache_code_post_gfx_mp", "eng_cache_ui_mp", "cache_common_mp",
				  "eng_cache_code_post_gfx_mp", "eng_cache_mp_vlobby_room", "cache_mp_vlobby_room_path", "eng_cache_mp_vlobby_room_path" }
			};

			if (std::find(zone_ignore.begin(), zone_ignore.end(), zone_name) != zone_ignore.end())
			{
#ifdef DEBUG
				console::debug("Ignoring fastfile \"%s\"\n", zone_name);
#endif
				return;
			}

			const auto override_zone_name = zone_overrides.find(zone_name);
			if (override_zone_name != zone_overrides.end())
			{
#ifdef DEBUG
				console::debug("Overriding fastfile \"%s\" with \"%s\"\n", zone_name, override_zone_name->second.c_str());
#endif
				zone_name = override_zone_name->second.c_str();
			}

			is_mod_pre_gfx = zone_name == "mod_pre_gfx"s;
			current_fastfile.access([&](std::string& fastfile)
				{
					fastfile = zone_name;
				});

			auto result = db_try_load_x_file_internal_hook.invoke<int>(zone_name, flags);
			// PT-FIX-3 item 1: the load returned - close the zone and disarm the hang watchdog
			// (a transient mp_vm_* zone has no other finish mark)
			load_timing::zone_end(zone_name);
			if (!result)
			{
#ifdef DEBUG
				//console::error("Couldn't load fastfile '%s'\n", zone_name);
#endif
			}
		}

		// this function will only work if client is built in Debug
		void dump_gsc_script(const std::string& name, game::XAssetHeader header)
		{
#ifdef DEBUG
			if (!g_dump_scripts->current.enabled)
			{
				return;
			}

			std::string buffer;
			buffer.append(header.scriptfile->name, strlen(header.scriptfile->name) + 1);
			buffer.append(reinterpret_cast<char*>(&header.scriptfile->compressedLen), 4);
			buffer.append(reinterpret_cast<char*>(&header.scriptfile->len), 4);
			buffer.append(reinterpret_cast<char*>(&header.scriptfile->bytecodeLen), 4);
			buffer.append(header.scriptfile->buffer, header.scriptfile->compressedLen);
			buffer.append(header.scriptfile->bytecode, header.scriptfile->bytecodeLen);

			const auto out_name = utils::string::va("gsc_dump/%s.gscbin", name.data());
			utils::io::write_file(out_name, buffer);

			console::info("Dumped %s\n", out_name);
#endif
		}

		game::XAssetHeader db_find_xasset_header_stub(game::XAssetType type, const char* name, int allow_create_default)
		{
			// MWX: the zones still draw the MW2 loading icon; use HMW's own animated logo
			// (material "hmw_loading_animation" in hmw_patch_code_post_gfx_mp) like the official client.
			if (type == game::ASSET_TYPE_MATERIAL && name &&
				(std::strcmp(name, "loading_animation") == 0 || std::strcmp(name, "h2_loading_animation") == 0) &&
				game::DB_XAssetExists(game::ASSET_TYPE_MATERIAL, "hmw_loading_animation") &&
				!game::DB_IsXAssetDefault(game::ASSET_TYPE_MATERIAL, "hmw_loading_animation"))
			{
				name = "hmw_loading_animation";
			}

			// ZONE-4: a lookup can block on the DB lock while the zone that holds the asset is
			// still loading; remember it for the hang dump (the last entry is the one the main
			// thread waited for).
			load_timing::note_lookup(type, name);

			const auto start = game::Sys_Milliseconds();
			auto result = db_find_xasset_header_hook.invoke<game::XAssetHeader>(type, name, allow_create_default);
			const auto diff = game::Sys_Milliseconds() - start;

			// ERA-SPLIT: nothing is unloaded at a switch - a name both layers have is answered by the
			// copy of the current era (data\mwx\eras.json: lua_skip / gsc_skip / tables). The copy HMW
			// overrode comes from the DB entry list (find_era_copy); without one, the era's own copy
			// "<era>/<name>" in our zone. Neither: the plain lookup stays, which is today's behaviour
			// and the only thing era hmw ever does.
			auto era_answered = false;
			if (name && *name && std::strncmp(name, "override/", 9) != 0)
			{
				const auto* kind = era_kind_of(type);
				if (*kind && era::overrides(kind, name))
				{
					const auto key = to_lower_copy(name);
					auto era_result = game::XAssetHeader{};
					if (type == game::ASSET_TYPE_STRINGTABLE)
					{
						era_result.stringTable = era_tables::find(era::current(), key, result.stringTable);
					}

					if (!era_result.data)
					{
						era_result = find_era_copy(type, key);
					}

					if (!era_result.data)
					{
						const auto era_name = era::lookup_name(kind, name);
						if (!era_name.empty() && game::DB_XAssetExists(type, era_name.c_str()))
						{
							era_result = db_find_xasset_header_hook.invoke<game::XAssetHeader>(
								type, era_name.c_str(), 0);
						}
					}

					if (era_result.data)
					{
						result = era_result;
						era_answered = true;
						era::note_filter_hit();
						console::debug("era: \"%s\" answers with the copy of era \"%s\"\n", name,
							era::current().c_str());
					}
					else
					{
						// v14: a name the era skips but has no copy for (no "<era>/<name>" in the zone
						// yet, or no overridden copy in the DB entry list). The plain lookup below stays,
						// i.e. HMW's own file answers - the menu still loads. Counted for
						// mwx_era_status and logged once per name, so a missing era zone shows up
						// instead of looking fine.
						era::note_copy_miss();
						note_era_copy_miss(name, era::current().c_str());
					}
				}
			}

			// PT-FIX-3 item 7 (hard rule): in test mode every lookup that falls back to a default
			// asset is a missing asset; the log (mwx-logs\missing-assets.log) is the proof for an
			// asset removal, and a test fails when it is not empty.
			if (name && std::strncmp(name, "override/", 9) != 0 && missing_assets::enabled())
			{
				switch (type)
				{
				case game::ASSET_TYPE_MATERIAL:
				case game::ASSET_TYPE_IMAGE:
				case game::ASSET_TYPE_XMODEL:
				case game::ASSET_TYPE_XMODEL_SURFS:
				case game::ASSET_TYPE_SOUND:
				case game::ASSET_TYPE_LOADED_SOUND:
				case game::ASSET_TYPE_FX:
				case game::ASSET_TYPE_WEAPON:
					if (result.data == nullptr || game::DB_IsXAssetDefault(type, name) != 0)
					{
						missing_assets::note(type, name);
					}
					break;
				default:
					break;
				}
			}

#ifdef DEBUG
			if (type == game::XAssetType::ASSET_TYPE_SCRIPTFILE)
			{
				dump_gsc_script(name, result);
			}
#endif

			{
				const std::string override_asset_name = "override/"s + name;

				if (type == game::XAssetType::ASSET_TYPE_RAWFILE)
				{
					if (result.rawfile)
					{
						result.rawfile = gamemodes::patch_rawfile(result.rawfile);

						const auto override_rawfile = db_find_xasset_header_hook.invoke<game::XAssetHeader>(type, override_asset_name.data(), 0);
						if (override_rawfile.rawfile)
						{
							result.rawfile = override_rawfile.rawfile;
							console::debug("using override asset for rawfile: \"%s\"\n", name);
						}
					}
				}

				// X20: the MW3 heartbeat kit on every primary. The statstable row lists the kit and
				// the def must carry the attachment, or the CAC hides it (SMGs, shotguns, pistols).
				// ATTACH-FIT-1: the approved kit adds/removes per gun, the same way.
				// SIDE-ATTACH-FIX-2 (22 Dec, decision 9): per gun - the crossbow does not get it, the
				// nine guns without a mount point get the model-less copy (stock_weapons.hpp).
				if (type == game::XAssetType::ASSET_TYPE_WEAPON && result.weapon && name)
				{
					if (stock_weapons::is_primary_weapon(name) && attach_probe::enabled(attach_probe::hook_heartbeat))
					{
						if (!heartbeat_attachment)
						{
							heartbeat_attachment = db_find_xasset_header_hook.invoke<game::XAssetHeader>(
								game::XAssetType::ASSET_TYPE_ATTACHMENT, "heartbeat", 0).attachment;
						}
						if (auto* heartbeat = stock_weapons::heartbeat_variant(
								name, heartbeat_attachment, find_attachment_asset))
						{
							result.weapon = stock_weapons::add_attachment(result.weapon, heartbeat);
						}
					}

					result.weapon = stock_weapons::patch_weapon_attachments(
						result.weapon, name, find_attachment_asset);
				}

				if (type == game::XAssetType::ASSET_TYPE_STRINGTABLE)
				{
					if (result.stringTable)
					{
						// ERA-SPLIT: a table the era answered with its own copy is the era's table - the
						// patches that add HMW's layer to it (ported guns, attach kits, camo GUIDs) must
						// not run, or era mwr would get HMW's weapons inside its stock statstable. Our
						// own fixes below (modes, factions, armies, prop lists) apply in every era.
						if (!era_answered)
						{
							result.stringTable = stock_weapons::patch(result.stringTable);
							result.stringTable = attach_kits::patch_stringtable(result.stringTable);
						}

						result.stringTable = gamemodes::patch_stringtable(result.stringTable);
						result.stringTable = factions::patch_stringtable(result.stringTable);
						result.stringTable = armies::patch_stringtable(result.stringTable);

						// our override tables replace HMW's, never the era's own
						const auto override_stringtable = era_answered ? game::XAssetHeader{} :
							db_find_xasset_header_hook.invoke<game::XAssetHeader>(type, override_asset_name.data(), 0);
						if (override_stringtable.stringTable)
						{
							result.stringTable = override_stringtable.stringTable;
							console::debug("using override asset for stringtable: \"%s\"\n", name);
						}

						// PT-FIX-3: the camo tabs filter by the statstable GUID, which the override
						// table does not carry - patch it after the override replaced the table.
						if (!era_answered)
						{
							result.stringTable = stock_weapons::patch_camo_table(result.stringTable);
						}
					}

					// Prop Hunt prop lists generated by tools/ph-props (maps without their own
					// mp/ph_props_<map>.csv); this also feeds the cell hash cache for new tables.
					result.stringTable = ph_props::patch_stringtable(name, result.stringTable);
				}
			}

			if (db_print_default_assets->current.enabled && game::DB_IsXAssetDefault(type, name))
			{
				console::warn("Waited %i msec for default asset \"%s\" of type \"%s\"\n",
					diff, name, game::g_assetNames[type]);
			}

			if (diff > 100)
			{
				console::print(
					result.data == nullptr
					? console::con_type_error
					: console::con_type_warning,
					"Waited %i msec for %sasset \"%s\", of type \"%s\"\n",
					diff,
					result.data == nullptr
					? "missing "
					: "",
					name,
					game::g_assetNames[type]
				);
			}

			return result;
		}

		utils::hook::detour db_read_stream_file_hook;
		void db_read_stream_file_stub(int a1, int a2)
		{
			// always use lz4 compressor type when reading stream files
			*game::g_compressor = 4;
			return db_read_stream_file_hook.invoke<void>(a1, a2);
		}

		void skip_extra_zones_stub(utils::hook::assembler& a)
		{
			const auto skip = a.newLabel();
			const auto original = a.newLabel();

			a.pushad64();
			a.test(esi, game::DB_ZONE_CUSTOM | game::DB_ZONE_ERA); // allocFlags
			a.jnz(skip);

			a.bind(original);
			a.popad64();
			a.mov(rdx, 0x8E2F80_b);
			a.mov(rcx, rbp);
			a.call(0x840A20_b);
			a.jmp(0x398070_b);

			a.bind(skip);
			a.popad64();
			a.mov(r14d, game::DB_ZONE_CUSTOM);
			a.not_(r14d);
			a.and_(esi, r14d);
			a.jmp(0x39814F_b);
		}

		bool try_load_zone(std::string name, bool localized, bool game = false)
		{
			if (localized)
			{
				const auto language = game::SEH_GetCurrentLanguageCode();
				try_load_zone(language + "_"s + name, false);
				if (game::environment::is_mp())
				{
					try_load_zone(language + "_"s + name + "_mp"s, false);
				}
			}

			if (!fastfiles::exists(name))
			{
				return false;
			}

			game::XZoneInfo info{};
			info.name = name.data();
			info.allocFlags = (game ? game::DB_ZONE_GAME : game::DB_ZONE_COMMON) | game::DB_ZONE_CUSTOM;
			info.freeFlags = 0;
			game::DB_LoadXAssets(&info, 1u, game::DBSyncMode::DB_LOAD_ASYNC);
			return true;
		}

		HANDLE find_fastfile(const std::string& filename, bool check_loc_folder)
		{
			std::string path{};
			std::string loc_folder{};

			if (check_loc_folder && game::DB_IsLocalized(filename.data()))
			{
				const auto handle = find_fastfile(filename, false);
				if (handle != INVALID_HANDLE_VALUE)
				{
					return handle;
				}

				loc_folder = game::SEH_GetCurrentLanguageName() + "/"s;
			}

			if (!filesystem::find_file(loc_folder + filename, &path))
			{
				if (!filesystem::find_file("zone/"s + loc_folder + filename, &path))
				{
					return INVALID_HANDLE_VALUE;
				}
			}

			const auto handle = CreateFileA(path.data(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
				FILE_FLAG_OVERLAPPED | FILE_FLAG_NO_BUFFERING, nullptr);
			if (handle != INVALID_HANDLE_VALUE)
			{
				fastfile_handles.access([&](std::vector<HANDLE>& handles)
					{
						handles.push_back(handle);
					});
			}

			return handle;
		}

		HANDLE find_usermap(const std::string& mapname)
		{
			const auto open = [&](const std::string& base, const std::string& file) -> HANDLE
			{
				const auto path = utils::string::va("hmw-usermaps\\%s\\%s", base.data(), file.data());
				if (utils::io::file_exists(path))
				{
					fastfiles::set_usermap(base);
					return CreateFileA(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
						FILE_FLAG_OVERLAPPED | FILE_FLAG_NO_BUFFERING, nullptr);
				}

				return INVALID_HANDLE_VALUE;
			};

			const auto usermap = fastfiles::get_current_usermap();
			if (usermap.has_value())
			{
				const auto& usermap_value = usermap.value();
				const std::string usermap_file = utils::string::va("%s.ff", usermap_value.data());
				const std::string usermap_load_file = utils::string::va("%s_load.ff", usermap_value.data());
				const std::string usermap_pak_file = utils::string::va("%s.pak", usermap_value.data());

				if (mapname == usermap_file || mapname == usermap_load_file || mapname == usermap_pak_file)
				{
					const auto handle = open(usermap_value, mapname);
					if (handle != INVALID_HANDLE_VALUE)
					{
						return handle;
					}
				}
			}

			// R3: the `map <usermap>` command checks the zone name with db_file_exists before it
			// opens it, but the command path does not tell us which usermap it means (only the
			// party/startup flow called set_usermap). Without this fallback Sys_CreateFile looked in
			// zone\ and the async zone load waited forever (DS hang after `map mp_terminal`).
			// "<map>.ff", "<map>_load.ff" and "<map>.pak" resolve to hmw-usermaps\<map>\<file>.
			std::string base{};
			if (mapname.ends_with("_load.ff"))
			{
				base = mapname.substr(0, mapname.size() - 8);
			}
			else if (mapname.ends_with(".ff"))
			{
				base = mapname.substr(0, mapname.size() - 3);
			}
			else if (mapname.ends_with(".pak"))
			{
				base = mapname.substr(0, mapname.size() - 4);
			}

			if (!base.empty() && !fastfiles::is_stock_map(base))
			{
				const auto handle = open(base, mapname);
				if (handle != INVALID_HANDLE_VALUE)
				{
					console::info("fastfiles: %s -> usermap %s\n", mapname.data(), base.data());
					return handle;
				}
			}

			return INVALID_HANDLE_VALUE;
		}

		utils::hook::detour sys_createfile_hook;
		HANDLE sys_create_file(game::Sys_Folder folder, const char* base_filename, bool ignore_usermap)
		{
			const auto* fs_basepath = game::Dvar_FindVar("fs_basepath");
			const auto* fs_game = game::Dvar_FindVar("fs_game");

			const std::string dir = fs_basepath ? fs_basepath->current.string : "";
			// MWX: the loaded mod first. fs_game is read-only in release builds (filesystem.cpp), so the write in
			// mods::set_mod can be refused at startup and mod.ff was then never found.
			const auto loaded_mod = mods::get_mod();
			const std::string mod_dir = loaded_mod.has_value() ? loaded_mod.value() : (fs_game ? fs_game->current.string : "");
			const std::string name = base_filename;

			if (name == "mod.ff")
			{
				if (!mod_dir.empty())
				{
					const auto path = utils::string::va("%s\\%s\\%s",
						dir.data(), mod_dir.data(), base_filename);

					if (utils::io::file_exists(path))
					{
						return CreateFileA(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
							FILE_FLAG_OVERLAPPED | FILE_FLAG_NO_BUFFERING, nullptr);
					}
				}

				return INVALID_HANDLE_VALUE;
			}

			auto handle = sys_createfile_hook.invoke<HANDLE>(folder, base_filename);
			if (handle != INVALID_HANDLE_VALUE)
			{
				return handle;
			}

			if (!ignore_usermap)
			{
				const auto usermap = find_usermap(name);
				if (usermap != INVALID_HANDLE_VALUE)
				{
					return usermap;
				}
			}

			if (name.ends_with(".ff") || name.ends_with(".pak"))
			{
				handle = find_fastfile(name, true);
			}

			return handle;
		}

		HANDLE sys_create_file_stub(game::Sys_Folder folder, const char* base_filename)
		{
			return sys_create_file(folder, base_filename, false);
		}

		// Item 9: on a dedicated server the renderer (and its DB_LoadXAssets detour) is not loaded,
		// so install this one there. On a client renderer.cpp owns the hook (never both: a second
		// detour on the same address throws at startup).
		utils::hook::detour db_load_xassets_hook;

		bool db_trace_enabled()
		{
			const auto* dvar = game::Dvar_FindVar("mwx_debug_fastfiles");
			return dvar && dvar->current.enabled;
		}

		void db_load_xassets_stub(game::XZoneInfo* zones, const unsigned int zone_count,
			const game::DBSyncMode sync_mode)
		{
			const auto trace = db_trace_enabled();
			if (trace && zones)
			{
				console::info("[db] DB_LoadXAssets %u zone(s), mode %d, caller %p\n", zone_count,
					static_cast<int>(sync_mode), _ReturnAddress());
				for (unsigned int i = 0; i < zone_count; ++i)
				{
					console::info("[db]   %s alloc=%x free=%x\n",
						zones[i].name ? zones[i].name : "(null)", zones[i].allocFlags, zones[i].freeFlags);
				}
			}

			era_zones::before_zone_load(zones, zone_count);
			db_load_xassets_hook.invoke<void>(zones, zone_count, sync_mode);

			// ERA-SPLIT: the entry list changed - collect the copies the current era answers with
			// (era hmw returns at once, so a normal start does no extra work)
			rebuild_era_copies();

			if (trace)
			{
				console::info("[db] DB_LoadXAssets returned (mode %d)\n", static_cast<int>(sync_mode));
			}
		}

		utils::hook::detour db_file_exists_hook;
		bool db_file_exists_stub(const char* file, int a2)
		{
			const auto file_exists = db_file_exists_hook.invoke<bool>(file, a2);
			if (file_exists)
			{
				return file_exists;
			}

			return fastfiles::usermap_exists(file);
		}

		template <typename T>
		inline void merge(std::vector<T>* target, T* source, size_t length)
		{
			if (source)
			{
				for (size_t i = 0; i < length; ++i)
				{
					target->push_back(source[i]);
				}
			}
		}

		template <typename T>
		inline void merge(std::vector<T>* target, std::vector<T> source)
		{
			for (auto& entry : source)
			{
				target->push_back(entry);
			}
		}

		// KNOWN-OPEN 2b (18 Dec): a vid_restart frees every zone and reloads only the engine's list. Our startup zones
		// stayed out (no mwx_* weapons, models or icons), and the heartbeat attachment cached from the first load went
		// into the reloaded weapon defs: PLAY ONLINE after any vid_restart crashed at 0x1403911ED (4 of 4).
		std::function<void()> startup_zone_loader;
		std::atomic_bool primaries_patched = false;
		std::atomic_int primaries_attempts = 0;

		void forget_loaded_assets()
		{
			heartbeat_attachment = nullptr;
			primaries_patched = false;
			primaries_attempts = 0;
			stock_weapons::invalidate();
			gamemodes::invalidate();
			factions::invalidate();
			attach_kits::invalidate();
			era_copies.access([](era_copy_map& copies) { copies.clear(); });
		}

		void load_pre_gfx_zones(game::XZoneInfo* zoneInfo, unsigned int zoneCount, game::DBSyncMode syncMode)
		{
			imagefiles::close_custom_handles();

			if (startup_zone_loader)
			{
				forget_loaded_assets();
			}

			std::vector<game::XZoneInfo> data;
			merge(&data, zoneInfo, zoneCount);

			// code_pre_gfx

			weapon::clear_modifed_enums();
			try_load_zone("hmw_pre_gfx", true);
			try_load_zone("hmw_files", false);


			game::DB_LoadXAssets(data.data(), static_cast<std::uint32_t>(data.size()), syncMode);
		}

		void load_post_gfx_and_ui_and_common_zones(game::XZoneInfo* zoneInfo, unsigned int zoneCount, game::DBSyncMode syncMode)
		{
			std::vector<game::XZoneInfo> data;
			merge(&data, zoneInfo, zoneCount);

			// code_post_gfx
			// ui
			// common

			try_load_zone("hmw_post_gfx", true);
			try_load_zone("hmw_common", true);

			// Item 12 finding: the MWR DLC weapon assets live in zone\patch_common_mp.ff, which
			// hmw_patch_common_mp.ff shadows (only 27 of the 66 h1_* weapons are loaded; the 11
			// DLC guns and the 28 melee are not). Loading a copy of that 248 MB patch under another
			// name exits at startup, so those assets need a repack into a small zone (see
			// docs/subsystems/weapons/mwr.md). No zone load here until then.

			game::DB_LoadXAssets(data.data(), static_cast<std::uint32_t>(data.size()), syncMode);

			if (startup_zone_loader)
			{
				console::info("[zones] vid_restart: loading the startup zones again\n");
				startup_zone_loader();
			}
		}

		void load_ui_zones(game::XZoneInfo* zoneInfo, unsigned int zoneCount, game::DBSyncMode syncMode)
		{
			std::vector<game::XZoneInfo> data;
			merge(&data, zoneInfo, zoneCount);

			// ui

			game::DB_LoadXAssets(data.data(), static_cast<std::uint32_t>(data.size()), syncMode);
		}

		void load_lua_file_asset_stub(void* a1)
		{
			const auto fastfile = fastfiles::get_current_fastfile();
			if (fastfile == "mod")
			{
				console::error("Mod tried to load a lua file!\n");
				return;
			}

			const auto usermap = fastfiles::get_current_usermap();
			if (usermap.has_value())
			{
				const auto& usermap_value = usermap.value();
				const auto usermap_load = usermap_value + "_load";

				if (fastfile == usermap_value || fastfile == usermap_load)
				{
					console::error("Usermap tried to load a lua file!\n");
					return;
				}
			}

			utils::hook::invoke<void>(0x39CA90_b, a1);
		}

		void db_level_load_add_zone_stub(void* load, const char* name, const unsigned int alloc_flags,
			const size_t size_est)
		{
			auto is_builtin_map = false;
			for (auto map = &game::maps[0]; map->unk; ++map)
			{
				if (!std::strcmp(map->name, name))
				{
					is_builtin_map = true;
					break;
				}
			}

			if (is_builtin_map)
			{
				game::DB_LevelLoadAddZone(load, name, alloc_flags, size_est);
			}
			else
			{
				game::DB_LevelLoadAddZone(load, name, alloc_flags | game::DB_ZONE_CUSTOM, size_est);
			}
		}

		void db_find_aipaths_stub(game::XAssetType type, const char* name, int allow_create_default)
		{
			if (game::DB_XAssetExists(type, name))
			{
				game::DB_FindXAssetHeader(type, name, allow_create_default);
			}
			else
			{
				console::warn("No aipaths found for this map\n");
			}
		}

		int format_bsp_name(char* filename, int size, const char* mapname)
		{
			std::string name = mapname;
			auto fmt = "maps/%s.d3dbsp";
			if (name.starts_with("mp_"))
			{
				fmt = "maps/mp/%s.d3dbsp";
			}

			return game::Com_sprintf(filename, size, fmt, mapname);
		}

		void get_bsp_filename_stub(char* filename, int size, const char* mapname)
		{
			auto base_mapname = mapname;
			game::Com_IsAddonMap(mapname, &base_mapname);
			format_bsp_name(filename, size, base_mapname);
		}

		utils::hook::detour image_file_decrypt_value_hook;
		bool image_file_decrypt_value_stub(char* value, int size, char* buffer)
		{
			auto is_all_zero = true;
			for (auto i = 0; i < size; i++)
			{
				if (value[i] != 0)
				{
					is_all_zero = false;
				}
			}

			if (is_all_zero)
			{
				return true;
			}

			return image_file_decrypt_value_hook.invoke<bool>(value, size, buffer);
		}

		int com_sprintf_stub(char* dest, int size, const char* /*fmt*/, const char* mapname)
		{
			return format_bsp_name(dest, size, mapname);
		}

		utils::hook::detour db_unload_x_zones_hook;
		void db_unload_x_zones_stub(const unsigned short* unload_zones,
			const unsigned int unload_count, const bool create_default)
		{
			for (auto i = 0u; i < unload_count; i++)
			{
				const auto zone_name = get_zone_name(unload_zones[i]);
				if (zone_name[0] != '\0')
				{
					imagefiles::close_handle(zone_name);
				}
			}

			db_unload_x_zones_hook.invoke<void>(unload_zones, unload_count, create_default);
		}

		constexpr unsigned int get_asset_type_size(const game::XAssetType type)
		{
			constexpr int asset_type_sizes[] =
			{
				96, 88, 128, 56, 40, 216,
				56, 680, 592, 32, 32, 32,
				32, 32, 2112, 1936, 104,
				32, 24, 152, 152, 152, 16,
				64, 640, 40, 16, 136, 24,
				296, 176, 2864, 48, 0, 24,
				200, 88, 16, 144, 3616, 56,
				64, 16, 16, 0, 0, 0, 0, 24,
				40, 24, 48, 40, 24, 16, 80,
				128, 2256, 136, 32, 72,
				24, 64, 88, 48, 32, 96, 152,
				64, 32, 32,
			};

			return asset_type_sizes[type];
		}

		constexpr unsigned int get_pool_type_size(const game::XAssetType type)
		{
			constexpr int asset_pool_sizes[] =
			{
				128, 256, 16, 1, 128, 5000,
				5248, 4352, 17536, 256, 49152,
				12288, 12288, 72864, 512,
				2750, 23264, 16000, 256, 64,
				64, 64, 64, 8000, 1, 1, 1, 1,
				1, 2, 1, 1, 32, 0, 128, 910,
				16, 14100, 128, 200, 1, 2048,
				4, 6, 0, 0, 0, 0, 1024, 768,
				400, 128, 128, 24, 24, 24,
				32, 32, 2, 128, 64, 384, 128,
				1, 128, 64, 32, 32, 16, 32, 16
			};

			return asset_pool_sizes[type];
		}

		template <game::XAssetType Type, size_t Size>
		char* reallocate_asset_pool()
		{
			constexpr auto element_size = get_asset_type_size(Type);
			// A pool is the free-list head (8 bytes) and THEN the elements (the engine's own code uses
			// pool + 8, see reallocate_sound_pool). Without the extra room the last element ends in the
			// head of whatever pool lies behind: our 256 attachments are all in use, the sound pool
			// came next, and its list ended in the middle ("Exceeded limit of 32000 'sound' assets"
			// with 14,700 used) - or not, depending on the layout of the build (25 Dec 2026).
			alignas(16) static char new_pool[sizeof(void*) + element_size * Size] = { 0 };
			static_assert(element_size != 0);
			assert(element_size == game::DB_GetXAssetTypeSize(Type));

			std::memmove(new_pool, game::g_assetPool[Type], sizeof(void*) + game::g_poolSize[Type] * element_size);

			game::g_assetPool[Type] = new_pool;
			game::g_poolSize[Type] = Size;

			return new_pool;
		}

		template <game::XAssetType Type, size_t Multiplier>
		char* reallocate_asset_pool_multiplier()
		{
			constexpr auto pool_size = get_pool_type_size(Type);
			return reallocate_asset_pool<Type, pool_size* Multiplier>();
		}

#define RVA(ptr) static_cast<uint32_t>(reinterpret_cast<size_t>(ptr) - 0_b)

		struct buffer_info
		{
			void* ptr;
			size_t size;
		};

		std::vector<buffer_info> string_buffers;
		void memset_stub(void* place, int value, size_t size)
		{
			for (const auto& buffer : string_buffers)
			{
				std::memset(buffer.ptr, 0, buffer.size);
			}

			std::memset(place, value, size);
		}

		void reallocate_weapon_pool()
		{
			constexpr auto multiplier = 2;
			constexpr auto pool_size = get_pool_type_size(game::ASSET_TYPE_WEAPON) * multiplier;
			static void* weapon_complete_defs[pool_size]{};
			static void* weapon_strings[pool_size]{};

			string_buffers.emplace_back(weapon_strings, pool_size * sizeof(void*));

			utils::hook::set<uint32_t>(0x1186A4_b + 4, RVA(weapon_strings));
			utils::hook::set<uint32_t>(0x1186B5_b + 4, RVA(weapon_strings));
			utils::hook::set<uint32_t>(0x104BD2_b + 4, RVA(weapon_strings) - 0x38F1750);

			reallocate_asset_pool<game::ASSET_TYPE_WEAPON, pool_size>();

			utils::hook::inject(0x2E3005_b + 3,
				reinterpret_cast<void*>(reinterpret_cast<size_t>(weapon_complete_defs) + 8));

			utils::hook::inject(0xED734_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1D59F4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DCEDB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7BB5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7D35_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2ECCD0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x429B84_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E1DFD_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E21AB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1E8BC9_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DDBA6_b + 3, weapon_complete_defs);
			utils::hook::inject(0x549FF0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x563D20_b + 3, weapon_complete_defs);
			utils::hook::inject(0x563E04_b + 3, weapon_complete_defs);
			utils::hook::inject(0x618464_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DB218_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41ECDC_b + 3, weapon_complete_defs);
			utils::hook::inject(0x42C882_b + 3, weapon_complete_defs);
			utils::hook::inject(0xEFE22_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1199DD_b + 3, weapon_complete_defs);
			utils::hook::inject(0x11D857_b + 3, weapon_complete_defs);
			utils::hook::inject(0x128E28_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DB83B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DC5BC_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E2549_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E29DF_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6337_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7963_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2F0BA3_b + 3, weapon_complete_defs);
			utils::hook::inject(0x3044C3_b + 3, weapon_complete_defs);
			utils::hook::inject(0x305118_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41B385_b + 3, weapon_complete_defs);
			utils::hook::inject(0x42544A_b + 3, weapon_complete_defs);
			utils::hook::inject(0x425EAB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x426971_b + 3, weapon_complete_defs);
			utils::hook::inject(0x42ACA7_b + 3, weapon_complete_defs);
			utils::hook::inject(0x10A173_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D922C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DD2D0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DE6C4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2F041F_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41E2BC_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41F054_b + 3, weapon_complete_defs);
			utils::hook::inject(0x427487_b + 3, weapon_complete_defs);
			utils::hook::inject(0x461657_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A351_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A524_b + 3, weapon_complete_defs);
			utils::hook::inject(0x567328_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DE83F_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DF050_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EBFE0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DF290_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A6A0_b + 3, weapon_complete_defs);
			utils::hook::inject(0xE97A0_b + 3, weapon_complete_defs);
			utils::hook::inject(0xE97F0_b + 3, weapon_complete_defs);
			utils::hook::inject(0xE9900_b + 3, weapon_complete_defs);
			utils::hook::inject(0xE9954_b + 3, weapon_complete_defs);
			utils::hook::inject(0xEDAEC_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1BA6FC_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1E99B2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1E9AD2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2818CA_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2845FD_b + 3, weapon_complete_defs);
			utils::hook::inject(0x284C2D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x285694_b + 3, weapon_complete_defs);
			utils::hook::inject(0x285C2C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2C606A_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2CD275_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2CD2B4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D50A4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D8B20_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DC824_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DCDE1_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DEA7C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E1463_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E14EF_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E15EB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E17FB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E18EB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E19EB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E339E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E360A_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E3CE0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E56C8_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E5840_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E58BB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E5FE2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6890_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E68F0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6960_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6AB0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6CA0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7640_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E76A0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7700_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7760_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E77C0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7A80_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E8753_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EA650_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EB870_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EC488_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EFD84_b + 3, weapon_complete_defs);
			utils::hook::inject(0x427D5C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4288F8_b + 3, weapon_complete_defs);
			utils::hook::inject(0x428C89_b + 3, weapon_complete_defs);
			utils::hook::inject(0x43748E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4376AE_b + 3, weapon_complete_defs);
			utils::hook::inject(0x43796E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54953B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A21F_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A5F0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A7E7_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A8D9_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54ADA0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54BAC0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x472198_b + 3, weapon_complete_defs);
			utils::hook::inject(0x285FF2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2C3154_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2C3AC0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DD193_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DECC4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DEE68_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E16EB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E1ACB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E1CFB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E1EDB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E2015_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E20AB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7530_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E8950_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EBA5C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x30307B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x30308E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x30917E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41AE27_b + 3, weapon_complete_defs);
			utils::hook::inject(0x549354_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54A867_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D4FDB_b + 3, weapon_complete_defs);
			utils::hook::inject(0xEB3BA_b + 3, weapon_complete_defs);
			utils::hook::inject(0xFDC77_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1072EB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x11C14E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1270D5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x12868F_b + 3, weapon_complete_defs);
			utils::hook::inject(0x128848_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2C4160_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7B12_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EA7C6_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EAE75_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EB077_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41BB9D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41E64B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41E868_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41EBCB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x426172_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4262A0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x439669_b + 3, weapon_complete_defs);
			utils::hook::inject(0x45E912_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46284E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46D658_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46DF93_b + 3, weapon_complete_defs);
			utils::hook::inject(0xD597B_b + 3, weapon_complete_defs);
			utils::hook::inject(0xF3375_b + 3, weapon_complete_defs);
			utils::hook::inject(0x121F3A_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1BA9C8_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1D3F28_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2C4220_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D70DB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DB108_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E2FC1_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EB8D9_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EBB85_b + 3, weapon_complete_defs);
			utils::hook::inject(0x40C304_b + 3, weapon_complete_defs);
			utils::hook::inject(0x42A795_b + 3, weapon_complete_defs);
			utils::hook::inject(0x472530_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E9939_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E7F79_b + 3, weapon_complete_defs);
			utils::hook::inject(0x117129_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DE589_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E4D2E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E4E73_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E578E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6686_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6DCD_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41E05A_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41E1D3_b + 3, weapon_complete_defs);
			utils::hook::inject(0x428ECE_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54BB26_b + 3, weapon_complete_defs);
			utils::hook::inject(0x6183A6_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D6FF6_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EBCED_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E041A_b + 3, weapon_complete_defs);
			utils::hook::inject(0xF38FE_b + 3, weapon_complete_defs);
			utils::hook::inject(0xF7880_b + 3, weapon_complete_defs);
			utils::hook::inject(0x102153_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1021FB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x10415B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1168F5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x126C09_b + 3, weapon_complete_defs);
			utils::hook::inject(0x180552_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1CCFD0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1D929F_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1D9575_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1E8E0E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1E98CC_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D4EF3_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D638B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DC023_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E31D7_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E3EC8_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E9364_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2FCEDF_b + 3, weapon_complete_defs);
			utils::hook::inject(0x324376_b + 3, weapon_complete_defs);
			utils::hook::inject(0x440497_b + 3, weapon_complete_defs);
			utils::hook::inject(0x460237_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46025A_b + 3, weapon_complete_defs);
			utils::hook::inject(0x461200_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46EBE4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46EE70_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46F4E1_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46FD48_b + 3, weapon_complete_defs);
			utils::hook::inject(0x5F2479_b + 3, weapon_complete_defs);
			utils::hook::inject(0x6641D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1074F2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1C7B8D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DE40E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DE8B5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DF63C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DF7DF_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E0CD9_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E2ADD_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E2B7C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E2DB1_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E4C10_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E9F50_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EA0B0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EA535_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2ED0A5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x305581_b + 3, weapon_complete_defs);
			utils::hook::inject(0x3236BD_b + 3, weapon_complete_defs);
			utils::hook::inject(0x3F2CDA_b + 3, weapon_complete_defs);
			utils::hook::inject(0x407BE5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4155E0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41C61D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41D96E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41DA71_b + 3, weapon_complete_defs);
			utils::hook::inject(0x42A442_b + 3, weapon_complete_defs);
			utils::hook::inject(0x42F56F_b + 3, weapon_complete_defs);
			utils::hook::inject(0x5482BB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54AA1D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1075A9_b + 3, weapon_complete_defs);
			utils::hook::inject(0xC5394_b + 3, weapon_complete_defs);
			utils::hook::inject(0xEEC4D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x11C2E2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x11E6F2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1994C0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x1E9DE0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x285E44_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E1BE1_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E3F34_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E474C_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E6B2E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E9530_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E95B0_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EC08D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2ECC4D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EFD59_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2FCEFE_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2FCF15_b + 3, weapon_complete_defs);
			utils::hook::inject(0x328444_b + 3, weapon_complete_defs);
			utils::hook::inject(0x40F47E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4169AB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41C481_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41E742_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41EE62_b + 3, weapon_complete_defs);
			utils::hook::inject(0x41EF3E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x45FD83_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46181E_b + 3, weapon_complete_defs);
			utils::hook::inject(0x46EDD8_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54924D_b + 3, weapon_complete_defs);
			utils::hook::inject(0x54AFA5_b + 3, weapon_complete_defs);
			utils::hook::inject(0x617F77_b + 3, weapon_complete_defs);
			utils::hook::inject(0xF30DF_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2BC095_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D605B_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2D8CD1_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DA7DB_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2DC379_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E3121_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2E5953_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EA8C2_b + 3, weapon_complete_defs);
			utils::hook::inject(0x2EE9F7_b + 3, weapon_complete_defs);
			utils::hook::inject(0x303318_b + 3, weapon_complete_defs);
			utils::hook::inject(0x424D33_b + 3, weapon_complete_defs);
			utils::hook::inject(0x429149_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4299F4_b + 3, weapon_complete_defs);
			utils::hook::inject(0x4417C9_b + 3, weapon_complete_defs);
			utils::hook::inject(0x471083_b + 3, weapon_complete_defs);

			utils::hook::inject(0x2E0440_b + 3, weapon_complete_defs);

			utils::hook::set<uint32_t>(0x427EB1_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x4240A8_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x54B8B1_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x2D274B_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x311DA8_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x311EB8_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x323BD1_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x2E0864_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x2F170C_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42CB3B_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x136327_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x4671FF_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x46722F_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x46754C_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x565FA2_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x56600E_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x2EA352_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x2EA369_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x56483F_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x2EA337_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x402261_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x4022A9_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x41CED5_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42B540_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42B560_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x5660CB_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42B523_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x117C82_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x411438_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x12AB34_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x129F9B_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x12AC16_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x12AC9D_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x424087_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x54B897_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x129F5C_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42406A_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x54B87B_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x565D1B_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x123FF5_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42CB1B_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x42CAFE_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x136310_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x46752E_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x1362F3_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0xF454D_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x41CC61_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x41D7FB_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x427E8F_b + 4, RVA(&weapon_complete_defs));
			utils::hook::set<uint32_t>(0x427E72_b + 4, RVA(&weapon_complete_defs));

			utils::hook::set<uint32_t>(0x11865F_b + 4, RVA(&weapon_complete_defs));
		}

		void reallocate_attachment_pool()
		{
			// Every copy takes a place: the same kit in two zones, and the default the engine makes for a
			// name whose zone is not loaded. Era hmw alone fills 256, and after two era switches it was
			// over (25 Dec). A weapon stores its kits as one byte, so the DIFFERENT names must stay
			// below 256 - era_zones.cpp logs both numbers.
			constexpr auto multiplier = 4;
			constexpr auto pool_size = get_pool_type_size(game::ASSET_TYPE_ATTACHMENT) * multiplier;
			reallocate_asset_pool<game::ASSET_TYPE_ATTACHMENT, pool_size>();

			static void* attachment_array[pool_size]{};
			static void* attachment_strings[pool_size]{};

			string_buffers.emplace_back(attachment_strings, pool_size * sizeof(void*));

			utils::hook::inject(0x118599_b + 3, attachment_strings);
			utils::hook::inject(0x441187_b + 3, attachment_strings);
			utils::hook::set<uint32_t>(0x104C8A_b + 4, RVA(attachment_strings) - 0x38F1750);

			const auto sub_118540_stub = [](utils::hook::assembler& a)
				{
					a.mov(rax, reinterpret_cast<size_t>(&attachment_array[0]));
					a.mov(r8d, pool_size);
					a.mov(rdx, rax);
					a.mov(ecx, game::ASSET_TYPE_ATTACHMENT);
					a.call(0x59D460_b);
					a.jmp(0x118573_b);
				};

			const auto loc_1185A0_stub = [](utils::hook::assembler& a)
				{
					a.mov(rax, reinterpret_cast<size_t>(&attachment_array[0]));
					a.push(rbx);
					a.imul(rbx, 8);
					a.mov(rcx, qword_ptr(rax, rbx));
					a.pop(rbx);
					a.cmp(qword_ptr(rcx, 8), 0);
					a.lea(rsi, qword_ptr(rcx, 8));
					a.jmp(0x1185AE_b);
				};

			utils::hook::jump(0x11855F_b, utils::hook::assemble(sub_118540_stub), true);
			utils::hook::jump(0x1185A0_b, utils::hook::assemble(loc_1185A0_stub), true);
		}

		void reallocate_attachment_and_weapon()
		{
			// weapon & attachment strings are reset here (we need to also reset the reallocated ones)
			utils::hook::call(0x13ABBA_b, memset_stub);
			utils::hook::call(0x13AC5C_b, memset_stub);
			utils::hook::call(0x13ACF0_b, memset_stub);
			utils::hook::call(0x17D1C5_b, memset_stub);

			reallocate_weapon_pool();
			reallocate_attachment_pool();
		}

		void reallocate_sound_pool()
		{
			constexpr auto original_pool_size = get_pool_type_size(game::ASSET_TYPE_SOUND);
			constexpr auto multiplier = 2;
			constexpr auto pool_size = original_pool_size * multiplier;

			const auto pool = reallocate_asset_pool<game::ASSET_TYPE_SOUND, pool_size>();
			utils::hook::inject(0x39621D_b + 3, reinterpret_cast<void*>(reinterpret_cast<size_t>(pool) + 8));

			static unsigned short net_const_string_sound_map[pool_size]{};
			utils::hook::inject(0x2B0CEA_b + 3, net_const_string_sound_map);
			utils::hook::inject(0x2B0F52_b + 3, net_const_string_sound_map);
			utils::hook::inject(0x2B1866_b + 3, net_const_string_sound_map);
			utils::hook::inject(0x2B1CC7_b + 3, net_const_string_sound_map);
		}

		// WNUM-1: the engine's weapon loops use the low byte of the weapon index as the loop
		// counter (movzx reg, bl), so a weapon count above 255 can never terminate a loop and
		// G_GetWeaponForName spins forever (WCAP-1, RP-B). Ported from h1-mod (GPL-3.0):
		// https://github.com/auroramod/h1-mod/commit/d429b2e7001ef751fe5e5d33e505210234f79e10
		// "fix infinite loop with > 255 weapons" and
		// https://github.com/auroramod/h1-mod/commit/49be494461b283410fb36ade94f603f8a8ca1d3a
		// (the 0x2E0AE9/0x2E0AF5 part). Every site was checked against the original bytes of
		// our h1_mp64_ship image (F:\refs\runtime-dumps) before patching; each comment names
		// the instruction that was there.
		void patch_num_weapons_reg()
		{
			// movzx edx, bl -> mov edx, ebx
			utils::hook::set<std::uint16_t>(0x118650_b, 0xD38B);
			utils::hook::nop(0x118652_b, 1);

			// lea eax, [rbx + 1] / xor / movzx / xor -> inc ebx
			utils::hook::set<std::uint16_t>(0x1186BD_b, 0xC3FF);
			utils::hook::nop(0x1186BF_b, 8);
			// movzx r8d, bl -> mov r8d, ebx
			utils::hook::set<std::uint32_t>(0x1186C7_b, 0x90C38B44);

			// lea eax, [rbx + 1] / xor / movzx / xor -> inc ebx
			utils::hook::set<std::uint16_t>(0x41DC32_b, 0xC3FF);
			utils::hook::nop(0x41DC34_b, 8);
			// movzx edi, bl -> mov edi, ebx
			utils::hook::set<std::uint16_t>(0x41DC3C_b, 0xDF89);
			utils::hook::nop(0x41DC3E_b, 1);

			// lea eax, [rbx + 1] / xor / inc ecx / movzx / xor -> inc ebx
			utils::hook::set<std::uint16_t>(0x2E0AE9_b, 0xC3FF);
			utils::hook::nop(0x2E0AEB_b, 10);
			// movzx eax, bl -> mov eax, ebx
			utils::hook::set<std::uint16_t>(0x2E0AF5_b, 0xD889);
			utils::hook::nop(0x2E0AF7_b, 1);
		}

		void reallocate_asset_pools()
		{
			// CLEAN-DAY (24 Dec 2026): the Ghosts port (mp_strikezone) stops the game with
			// "Exceeded limit of 64 'reverbpreset' assets" - a ported map carries its own reverb
			// presets on top of H1's. The pool is tiny (64) and grows without the material pool's
			// startup crash (that one is engine data; this is a leaf type).
			reallocate_asset_pool<game::ASSET_TYPE_REVERB_PRESET, 512>();

			// ERA-SPLIT (24 Dec 2026): the era mwr copies bring MWR's own menu Lua into mwx_ui and
			// the stock luafile pool (384) is the next full one - Sys_Error "Exceeded limit of 384
			// 'luafile' assets" on the first start with mwx_ui of ZONES READY-ERA-ZONES-9. A leaf
			// type like reverbpreset; no engine data behind it.
			reallocate_asset_pool<game::ASSET_TYPE_LUA_FILE, 1024>();

			// raw files: every era ships its own csv/lua raw files and each weapon zone that streams in at a
			// spawn adds one, so a class chosen in era mw2 hit the stock 1024 (25 Dec, lobby match on Rust)
			reallocate_asset_pool<game::ASSET_TYPE_RAWFILE, 4096>();
			reallocate_attachment_and_weapon();
			reallocate_sound_pool();
			reallocate_asset_pool_multiplier<game::ASSET_TYPE_XANIM, 2>();
			// 25 Dec: 14,271 of 16,000 were used in the menu of era hmw, before any map
			reallocate_asset_pool_multiplier<game::ASSET_TYPE_LOADED_SOUND, 3>();
			// 25 Dec: era hmw has 60 of the stock 64 in the menu; mp_dome's own curves stopped the game with
			// "Exceeded limit of 64 'sndcurve' assets". No code uses the stock array's address (checked).
			reallocate_asset_pool<game::ASSET_TYPE_SOUND_CURVE, 256>();
			reallocate_asset_pool_multiplier<game::ASSET_TYPE_LOCALIZE_ENTRY, 2>();
			// PT-FIX-3 follow-up item 3: the material pool (17,536) is the last full pool. Test
			// switch only: `+set mwx_material_pool 1` grows it to 20,000 (the crash investigation).
			{
				const auto* command_line = GetCommandLineW();
				const std::wstring_view line = command_line != nullptr ? std::wstring_view(command_line)
				                                                       : std::wstring_view();
				if (line.find(L"mwx_material_pool 1") != std::wstring_view::npos)
				{
					reallocate_asset_pool<game::ASSET_TYPE_MATERIAL, 20000>();
					console::info("material pool grown to %d\n", game::g_poolSize[game::ASSET_TYPE_MATERIAL]);
				}
			}
			// PT-FIX-2: the full HMW content set (PT-FIX item 0) leaves the stock material pool
			// (17,536) almost full; mp_backlot (the largest techset zone) then fails with
			// "Exceeded limit of 17536 'material' assets". Growing the pool was tried (2x and
			// 1.25x via reallocate_asset_pool) and crashes the client at startup (0xC0000005 in
			// the game's loader, minidumps\hmw-mod-crash-1-2026-12-09-01-42-44.zip), so the stock
			// pool stays; see reports\PTFIX2.md (next step: unload a map's techsets on a change).
		}

		utils::hook::detour db_link_x_asset_entry_hook;

		game::XAssetEntry* find_image_entry(const char* name)
		{
			// the hash loop of DB_LinkXAssetEntry: seed = type, '\\' counts as '/'
			std::uint32_t hash = game::ASSET_TYPE_IMAGE;
			for (auto c = name; *c; ++c)
			{
				hash = hash * 31 + (*c == '\\' ? '/' : utils::hook::invoke<int>(0x82FFB0_b, static_cast<int>(*c)));
			}

			return utils::hook::invoke<game::XAssetEntry*>(0x394E60_b, game::ASSET_TYPE_IMAGE, name, hash % 0x25D78);
		}

		// CF4-9: hmw_post_gfx loads before the stock zones and carries a red 1x1 stand-in for the
		// environment BRDF table (~envbrdflut_ggx_16-rg, 64x64 in code_post_gfx_mp). The first copy
		// wins among the startup zones, so every material sampled the stand-in (wrong reflections at grazing angles).
		// Give the linked entry the real pixels; the duplicate that the engine frees is then the
		// stand-in. Only for zones of the same kind, which are also unloaded together.
		void replace_image_stand_in(game::GfxImage* image)
		{
			if (image == nullptr || image->name == nullptr || image->name[0] == ',' || image->streamed
				|| image->dataLen1 <= 4 || (image->width <= 1 && image->height <= 1))
			{
				return;
			}

			const auto* entry = find_image_entry(image->name);
			if (entry == nullptr || entry->zoneIndex == 0)
			{
				return;
			}

			auto* linked = reinterpret_cast<game::GfxImage*>(entry->asset.header.data);
			if (linked == image || linked->streamed || linked->dataLen1 != 4 || linked->width != 1 || linked->height != 1)
			{
				return;
			}

			const auto alloc_flags = [](const int zone)
			{
				return *reinterpret_cast<std::uint32_t*>(0x5F29328_b + zone * sizeof(game::XZone));
			};

			const auto loading_zone = *reinterpret_cast<std::uint16_t*>(0x3D1008C_b);
			if (alloc_flags(loading_zone) != alloc_flags(entry->zoneIndex))
			{
				return;
			}

			std::swap(*linked, *image);
			std::swap(linked->name, image->name);
			console::info("[zones] image \"%s\": 1x1 stand-in of %s replaced by the %dx%d one of %s\n", linked->name,
				get_zone_name(entry->zoneIndex), linked->width, linked->height, get_zone_name(loading_zone));
		}

		game::XAssetEntry* db_link_x_asset_entry_stub(game::XAssetType type, game::XAssetHeader* header)
		{
			if (!is_mod_pre_gfx)
			{
				if (type == game::ASSET_TYPE_IMAGE)
				{
					replace_image_stand_in(reinterpret_cast<game::GfxImage*>(header->data));
				}

				return db_link_x_asset_entry_hook.invoke<game::XAssetEntry*>(type, header);
			}

			static game::XAssetEntry entry{};

			if (type != game::ASSET_TYPE_STRINGTABLE)
			{
				return &entry;
			}

			return db_link_x_asset_entry_hook.invoke<game::XAssetEntry*>(type, header);
		}
	}

	bool exists(const std::string& zone, bool ignore_usermap)
	{
		const auto is_localized = game::DB_IsLocalized(zone.data());
		const auto handle = sys_create_file((is_localized ? game::SF_ZONE_LOC : game::SF_ZONE),
			utils::string::va("%s.ff", zone.data()), ignore_usermap);

		if (handle != INVALID_HANDLE_VALUE)
		{
			CloseHandle(handle);
			return true;
		}

		return false;
	}

	std::string get_current_fastfile()
	{
		return current_fastfile.access<std::string>([&](std::string& fastfile)
			{
				return fastfile;
			});
	}

	void enum_assets(const game::XAssetType type,
		const std::function<void(game::XAssetHeader)>& callback, const bool includeOverride)
	{
		game::DB_EnumXAssets_Internal(type, static_cast<void(*)(game::XAssetHeader, void*)>([](game::XAssetHeader header, void* data)
			{
				const auto& cb = *static_cast<const std::function<void(game::XAssetHeader)>*>(data);
				cb(header);
			}), &callback, includeOverride);
	}

	void close_fastfile_handles()
	{
		fastfile_handles.access([&](std::vector<HANDLE>& handles)
			{
				for (const auto& handle : handles)
				{
					CloseHandle(handle);
				}
			});

	}

	const char* get_zone_name(const unsigned int index)
	{
		return game::g_zones[index].name;
	}

	bool load_zone(const std::string& name, bool game)
	{
		return try_load_zone(name, false, game);
	}

	bool unload_zone(const char* name, bool create_default)
	{		if (!name)
		{
			return false;
		}

		const auto count = *game::g_zoneCount;
		for (auto i = count; i >= 1; --i)
		{
			const auto* zone = get_zone_name(i);
			if (!zone || std::strcmp(zone, name) != 0)
			{
				continue;
			}

			console::info("[fastfiles] unloading zone '%s' (#%u)\n", name, i);

			const auto index = static_cast<unsigned short>(i);
			db_unload_x_zones_stub(&index, 1u, create_default);
			return true;
		}

		return false;
	}

	void drop_asset_caches()
	{
		forget_loaded_assets();
	}

	void set_startup_zone_loader(std::function<void()> loader)
	{
		startup_zone_loader = std::move(loader);
	}

	void set_usermap(const std::string& usermap)
	{
		current_usermap.access([&](std::optional<std::string>& current_usermap_)
			{
				current_usermap_ = usermap;
			});
		// AWFIX: the frontend loads the arena list before a map is picked (ui_mapname empty), so a
		// usermap's arena (factions, gametype list, description, image) never reached the engine.
		// The map load opens the usermap's .ff after ui_mapname is set: add the arena here.
		console::info("fastfiles: usermap set %s\n", usermap.data());
		arena::load_usermap_arena(usermap);
	}

	void clear_usermap()
	{
		current_usermap.access([&](std::optional<std::string>& current_usermap_)
			{
				current_usermap_.reset();
			});
	}

	std::optional<std::string> get_current_usermap()
	{
		return current_usermap.access<std::optional<std::string>>([&](
			std::optional<std::string>& current_usermap_)
			{
				return current_usermap_;
			});
	}

	bool usermap_exists(const std::string& name)
	{
		if (is_stock_map(name))
		{
			return false;
		}

		return utils::io::file_exists(utils::string::va("hmw-usermaps\\%s\\%s.ff", name.data(), name.data()));
	}

	bool is_stock_map(const std::string& name)
	{
		return fastfiles::exists(name, true);
	}

	void enum_asset_entries(const game::XAssetType type, const std::function<void(game::XAssetEntry*)>& callback, bool include_override)
	{
		constexpr auto max_asset_count = 0x25D78;
		auto hash = &game::db_hashTable[0];
		for (auto c = 0; c < max_asset_count; c++)
		{
			for (auto i = *hash; i; )
			{
				const auto entry = &game::g_assetEntryPool[i];

				if (entry->asset.type == type)
				{
					callback(entry);

					if (include_override && entry->nextOverride)
					{
						auto next_ovveride = entry->nextOverride;
						while (next_ovveride)
						{
							const auto override = &game::g_assetEntryPool[next_ovveride];
							callback(override);
							next_ovveride = override->nextOverride;
						}
					}
				}

				i = entry->nextHash;
			}

			++hash;
		}
	}

	// UPSTREAM 91901ba: the db_load_xassets vlobby path waits for the "<zone>_path" fastfile. When
	// that zone does not exist (a party ref or a custom vlobby without a path ff), the wait never
	// ends - a startup hang (the X4 class). Fall back to the virtual_lobby_map dvar's zone.
	// The dvar is read per call (the stub runs rarely) and guarded: an unregistered/empty dvar
	// falls back to the original zone, never worse than stock.
	char wait_for_vlobby_stub(const char* zone, int a2)
	{
		auto* lobby_map = *reinterpret_cast<game::dvar_t**>(0x3426CA0_b);
		if (zone != nullptr && *zone != 0 && !exists(zone) && lobby_map != nullptr &&
			lobby_map->current.string != nullptr && lobby_map->current.string[0] != 0)
		{
			return utils::hook::invoke<char>(0x396610_b, lobby_map->current.string, a2);
		}
		return utils::hook::invoke<char>(0x396610_b, zone, a2);
	}

	game::XAssetType asset_type_from_name(const std::string& name)
	{
		for (auto i = 0; i < static_cast<int>(game::ASSET_TYPE_COUNT); ++i)
		{
			if (name == game::g_assetNames[i])
			{
				return static_cast<game::XAssetType>(i);
			}
		}

		return game::ASSET_TYPE_COUNT;
	}

	const char* zone_name(const int index)
	{
		const auto count = *game::g_zoneCount;
		if (index < 0 || static_cast<unsigned int>(index) >= count)
		{
			return "?";
		}

		return game::g_zones[index].name;
	}

	// ERA-SPLIT proof, offline: where the copy HMW overrode sits after loading. Prints every entry
	// whose name contains the needle, with its zone (index + name) and its override chain, then what
	// the current era answers with.
	//   mwx_era_chain zones
	//   mwx_era_chain rawfile perktable
	//   mwx_era_chain scriptfile hodgepodge
	void era_chain_command(const command::params& params)
	{
		if (params.size() < 2)
		{
			console::info("usage: mwx_era_chain zones | <asset type> <name part>\n");
			return;
		}

		if (std::string(params[1]) == "zones")
		{
			const auto count = *game::g_zoneCount;
			console::info("[era-chain] %u zone(s) loaded\n", count);
			for (unsigned int i = 0; i < count && i < 512; ++i)
			{
				console::info("[era-chain]   %u %s\n", i, game::g_zones[i].name);
			}
			return;
		}

		if (params.size() < 3)
		{
			console::info("usage: mwx_era_chain zones | <asset type> <name part>\n");
			return;
		}

		const auto type = asset_type_from_name(params[1]);
		if (type == game::ASSET_TYPE_COUNT)
		{
			console::info("[era-chain] unknown asset type \"%s\"\n", params[1]);
			return;
		}

		const std::string needle = to_lower_copy(params[2]);
		console::info("[era-chain] %s matching \"%s\", era \"%s\"\n", params[1], params[2],
			era::current().c_str());

		auto entries = 0;
		enum_asset_entries(type, [&](game::XAssetEntry* entry)
		{
			const auto* entry_name = game::DB_GetXAssetName(&entry->asset);
			if (!entry_name || to_lower_copy(entry_name).find(needle) == std::string::npos)
			{
				return;
			}

			console::info("[era-chain]   %s zone %i (%s) header %p nextOverride %u skip %i\n",
				entry_name, entry->zoneIndex, zone_name(entry->zoneIndex), entry->asset.header.data,
				entry->nextOverride, era::overrides(era_kind_of(type), entry_name) ? 1 : 0);
			++entries;
		}, true);

		console::info("[era-chain] %i entr%s\n", entries, entries == 1 ? "y" : "ies");
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			db_try_load_x_file_internal_hook.create(0x39A620_b, db_try_load_x_file_internal);
			db_init_load_x_file_hook.create(0x3681E0_b, db_init_load_x_file_stub);
			db_find_xasset_header_hook.create(game::DB_FindXAssetHeader, db_find_xasset_header_stub);

			// ERA-SPLIT: after a switch the copies of the new era have to be collected before the
			// first lookup of a name it answers (the switch happens in the menu; the zones stay)
			era::on_change([](const std::string&)
			{
				rebuild_era_copies();
			});

			// X20: weapon defs load with their zone, not through a lookup, so ask for each primary
			// def until the weapon zone is loaded; the lookup detour appends the heartbeat kit.
			scheduler::loop([]()
			{
				if (primaries_patched || ++primaries_attempts > 120)
				{
					return;
				}
				primaries_patched = stock_weapons::patch_primary_attachments();
			}, scheduler::pipeline::main, 1s);

			db_unload_x_zones_hook.create(0x39B3C0_b, db_unload_x_zones_stub);

			dvars::register_bool("mwx_debug_fastfiles", false, game::DVAR_FLAG_NONE,
				"Log every DB_LoadXAssets call (zones, flags, sync mode) to the game log");
			if (game::environment::is_dedi())
			{
				db_load_xassets_hook.create(game::DB_LoadXAssets, db_load_xassets_stub);
			}

#ifdef DEBUG
			const auto print_assets_flag = game::DVAR_FLAG_SAVED;
#else
			const auto print_assets_flag = game::DVAR_FLAG_READ;
#endif
			db_print_default_assets = dvars::register_bool("db_printDefaultAssets",
				false, print_assets_flag, "Print default asset usage");

			db_link_x_asset_entry_hook.create(0x396E80_b, db_link_x_asset_entry_stub);

			// N35: the AW map tab lists only installed usermaps. A string dvar cannot be registered in
			// post_unpack (MT_AllocIndex ... script string), so the list is built on the first main
			// tick; the ui_script reads mwx_usermaps (comma separated) instead of probing the
			// database per map (ControllerHasMap never filtered and killed the client at one point).
			scheduler::once([]()
			{
				std::string installed;
				try
				{
					for (const auto& entry : std::filesystem::directory_iterator("hmw-usermaps"))
					{
						if (!entry.is_directory())
						{
							continue;
						}
						const auto name = entry.path().filename().string();
						if (!usermap_exists(name))
						{
							continue;
						}
						// CLEAN-NIGHT step 2.1: WaW is parked (mwx_waw_maps, default off); the ports
						// stay installed and come back with the switch.
						if (!armies::waw_maps_enabled() && name.rfind("mp_waw_", 0) == 0)
						{
							continue;
						}
						if (!installed.empty())
						{
							installed += ",";
						}
						installed += name;
					}
				}
				catch (...)
				{
				}
				dvars::register_string("mwx_usermaps", installed.data(), game::DVAR_FLAG_NONE,
					"Installed usermaps (comma separated)");
			}, scheduler::pipeline::main);

#ifdef DEBUG
			g_dump_scripts = dvars::register_bool("g_dumpScripts", false, game::DVAR_FLAG_NONE, "Dump GSC scripts");
#endif

			reallocate_asset_pools();

			if (game::environment::is_mp())
			{
				// WNUM-1: the weapon pool is already 2x (reallocate_weapon_pool), the loops
				// that index it still count in a byte
				// patch_num_weapons_reg();  // ZONE-4 test: patch disabled
			}

			utils::hook::nop(0x368153_b, 2); // DB_InflateInit

			image_file_decrypt_value_hook.create(0x367520_b, image_file_decrypt_value_stub);
			utils::hook::set(0x366F00_b, 0xC301B0);

			utils::hook::jump(0x15AFC0_b, get_bsp_filename_stub);
			utils::hook::call(0x112ED8_b, com_sprintf_stub);

			// Allow loading of mixed compressor types
			utils::hook::nop(0x3687A7_b, 2);

			// Fix compressor type on streamed file load
			db_read_stream_file_hook.create(0x3A1BF0_b, db_read_stream_file_stub);

			// Add custom zone paths
			sys_createfile_hook.create(game::Sys_CreateFile, sys_create_file_stub);
			db_file_exists_hook.create(0x394DC0_b, db_file_exists_stub);

			// load our custom pre_gfx zones
			utils::hook::call(0x15C3FD_b, load_pre_gfx_zones);
			utils::hook::call(0x15C75D_b, load_pre_gfx_zones);

			// load our custom ui and common zones
			utils::hook::call(0x686421_b, load_post_gfx_and_ui_and_common_zones);

			// load our custom ui zones
			utils::hook::call(0x17C6D2_b, load_ui_zones);

			// UPSTREAM 91901ba: don't wait for a "<zone>_path" ff that does not exist (vlobby)
			utils::hook::call(0x17F1B0_b, wait_for_vlobby_stub);

			// Don't load extra zones with loadzone
			utils::hook::nop(0x398061_b, 15);
			utils::hook::jump(0x398061_b, utils::hook::assemble(skip_extra_zones_stub), true);

			// dont load localized zone for custom maps
			utils::hook::call(0x394A99_b, db_level_load_add_zone_stub);


			// prevent mod.ff from loading lua files
			if (game::environment::is_mp())
			{
				utils::hook::call(0x3757B4_b, load_lua_file_asset_stub);
				utils::hook::nop(0x3981B5_b, 5); // com_sprintf cache_
				utils::hook::nop(0x3981A3_b, 8);
				utils::hook::nop(0x3981C1_b, 2);
				utils::hook::nop(0x3981C3_b, 4);
				utils::hook::nop(0x3981C7_b, 8);


				utils::hook::nop(0x3982C1_b, 5); // com_sprintf %s_cache_
				utils::hook::nop(0x3982CD_b, 2);
				utils::hook::nop(0x3982CF_b, 4);
				utils::hook::nop(0x3982D3_b, 8);
				utils::hook::nop(0x39847F_b, 5); // com_sprintf %s_cache_
				utils::hook::nop(0x398484_b, 2);
				utils::hook::nop(0x398486_b, 5);
				utils::hook::nop(0x39848B_b, 5);
			}

			command::add("mwx_era_chain", era_chain_command);

			command::add("loadzone", [](const command::params& params)
				{
					if (params.size() < 2)
					{
						console::info("usage: loadzone <zone>\n");
						return;
					}

					const auto name = params.get(1);
					if (!try_load_zone(name, false))
					{
						console::warn("loadzone: zone \"%s\" could not be found!\n", name);
					}
				});

#ifdef DEBUG
			command::add("poolUsages", []()
				{
					for (auto i = 0; i < game::ASSET_TYPE_COUNT; i++)
					{
						auto count = 0;
						enum_assets(static_cast<game::XAssetType>(i), [&](game::XAssetHeader header)
							{
								count++;
							}, true);

						console::info("%i %s: %i / %i\n", i, game::g_assetNames[i], count, game::g_poolSize[i]);
					}
				});

			command::add("poolUsage", [](const command::params& params)
				{
					if (params.size() < 2)
					{
						console::info("Usage: poolUsage <type>\n");
						return;
					}

					const auto type = static_cast<game::XAssetType>(std::atoi(params.get(1)));

					auto count = 0;
					enum_assets(type, [&](game::XAssetHeader header)
						{
							count++;
						}, true);

					console::info("%i %s: %i / %i\n", type, game::g_assetNames[type], count, game::g_poolSize[type]);
				});

			command::add("assetCount", [](const command::params& params)
				{
					auto count = 0;
					for (auto i = 0; i < game::ASSET_TYPE_COUNT; i++)
					{
						enum_assets(static_cast<game::XAssetType>(i), [&](game::XAssetHeader header)
							{
								count++;
							}, true);
					}

					console::info("assets: %i / %i\n", count, 155000);
				});

			command::add("loadedzones", [](const command::params& params)
				{
					console::info("---- Loaded Zones ----");
					auto count = 0;
					for (auto i = 1u; i <= *game::g_zoneCount; i++)
					{
						console::info("%s\n", fastfiles::get_zone_name(i));
						count++;
					}
					console::info("---- %i Loaded Zones ----", count);
				});
#endif

			// MWX: dump the DDL assets (match rules / player data definitions) - enums and the
			// gametype-like members, to see what MatchRules.SetData validates against.
			command::add("mwx_ddl", [](const command::params& params)
				{
					const auto filter = params.size() > 1
						? utils::string::to_lower(params.get(1)) : std::string{};

					enum_assets(game::ASSET_TYPE_DDL, [&filter](const game::XAssetHeader header)
						{
							const auto* root = header.ddlRoot;
							if (root == nullptr || root->ddlDef == nullptr)
							{
								return;
							}

							const auto* def = root->ddlDef;
							if (filter.empty())
							{
								console::info("[ddl] %s bit=%i byte=%i structs=%i enums=%i version=%u\n",
									def->name ? def->name : (root->name ? root->name : "?"),
									def->bitSize, def->byteSize, def->structCount, def->enumCount, def->version);
							}

							for (auto e = 0; e < def->enumCount; ++e)
							{
								const auto& enumeration = def->enumList[e];
								const auto name = enumeration.name ? utils::string::to_lower(enumeration.name) : std::string{};
								if (!filter.empty() && name != filter)
								{
									continue;
								}

								console::info("[ddl] enum %s members=%i\n",
									enumeration.name ? enumeration.name : "?", enumeration.memberCount);

								for (auto m = 0; m < enumeration.memberCount; ++m)
								{
									console::info("[ddl]   [%i] %s\n", m,
										enumeration.members[m] ? enumeration.members[m] : "");
								}

								console::info("[ddl] enum %s hash count=%i max=%i\n",
									enumeration.name ? enumeration.name : "?",
									enumeration.hashTable.count, enumeration.hashTable.max);
								for (auto h = 0; h < enumeration.hashTable.count && h < 256; ++h)
								{
									console::info("[ddl]   hash %08x -> %i\n",
										enumeration.hashTable.list[h].hash,
										enumeration.hashTable.list[h].index);
								}

								// slots: where each name hash actually sits (probe rule)
								const auto slots = std::clamp(enumeration.hashTable.max, 0, 4096);
								for (auto s = 0; s < slots; ++s)
								{
									const auto& entry = enumeration.hashTable.list[s];
									if (entry.hash != 0)
									{
										console::info("[ddl]   slot %i: %08x -> %i\n",
											s, entry.hash, entry.index);
									}
								}
							}

							if (!filter.empty())
							{
								return;
							}

							for (auto s = 0; s < def->structCount; ++s)
							{
								const auto& structure = def->structList[s];
								for (auto m = 0; m < structure.memberCount; ++m)
								{
									const auto& member = structure.members[m];
									const auto is_gametype = member.name && std::strcmp(member.name, "gametype") == 0;
									if (!is_gametype && member.type != game::DDL_ENUM_TYPE)
									{
										continue;
									}
									console::info("[ddl]   %s.%s type=%i enumIndex=%i bitSize=%i rangeLimit=%u\n",
										structure.name ? structure.name : "?", member.name ? member.name : "?",
										member.type, member.enumIndex, member.bitSize, member.rangeLimit);
								}
							}
						}, true);
				});
		}
	};
}

REGISTER_COMPONENT(fastfiles::component)