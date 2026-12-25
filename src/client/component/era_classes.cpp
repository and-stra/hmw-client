#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "era.hpp"
#include "era_classes.hpp"
#include "localized_strings.hpp"
#include "scheduler.hpp"
#include "ui_scripting.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/io.hpp>
#include <utils/string.hpp>

#include <zlib.h>

#include <atomic>

namespace era_classes
{
	namespace
	{
		// the engine's mpdata blob (patches.cpp names it); the classes live in it
		constexpr const char* mpdata = "h2mdta";

		// NIGHT 25 Dec (measured in lane 2): the engine's stats memory is
		//   controllerStatData + 0x1BC88 * controller + 0x943C * source,
		//   +0x9406 = "this source has its stats" (0 in the main menu until PLAY ONLINE reads them),
		//   +0x940C + 8 * type = {u8 scrambled, u32 key} per type.
		// GetDDLBuffer(ctx, controller, type, source) answers false while +0x9406 is 0 - that is why it
		// "failed with every argument": nothing was loaded. And the buffer it answers with is SCRAMBLED
		// with the key; the engine unscrambles it, edits / copies, and scrambles it again
		// (0x710DE .. 0x71133 is the pattern). A raw copy of it is not a profile.
		constexpr int ddl_type_mpdata = 0;
		constexpr size_t stats_source_size = 0x943C;
		constexpr size_t stats_loaded_offset = 0x9406;
		constexpr size_t stats_scramble_offset = 0x940C;

		std::string g_last_era = era::hmw;

		// the era of the last mpdata file the engine was given; the memory is that era's from the moment
		// the engine marks its stats as loaded
		std::mutex g_state_mutex;
		std::string g_loaded_era;   // "" = unknown: no successful read yet (3c point 2)
		std::string g_published_state = "?";
		std::atomic_bool g_presets_due = false;
		std::atomic_bool g_presets_running = false;

		// the last flush: a save the engine serialised before a switch can arrive after it. The file
		// starts with the crc of its content, so it is still recognised as the old era's.
		uint32_t g_flushed_crc = 0;
		std::string g_flushed_era;

		uint8_t* stats_memory(const int source)
		{
			return reinterpret_cast<uint8_t*>(game::controllerStatData.get()) + stats_source_size * source;
		}

		bool stats_loaded(const int source)
		{
			return stats_memory(source)[stats_loaded_offset] != 0;
		}

		// 0 = online / ranked, 1 = private; the third slot is not used by a client
		int loaded_source()
		{
			const auto active = static_cast<int>(game::LiveStorage_GetActiveStatsSource(0));
			if ((active == 0 || active == 1) && stats_loaded(active))
			{
				return active;
			}

			return stats_loaded(0) ? 0 : (stats_loaded(1) ? 1 : -1);
		}

		// v18 point 1: the state is exported to Lua (the era UI must not touch the classes when the
		// memory does not belong to the era the game runs as). C++ decides, Lua only reads.
		game::dvar_t* g_state_dvar = nullptr;

		void publish_state()
		{
			// v28 (MAIN, 23:25: MWXEraPresets still read 'memory holds hmw' while the C++ memory was
			// 'mwr'): set_loaded_era() runs on the STORAGE thread, and a string dvar touched from there
			// does not reach the Lua side. Both the registration and every set go through the main
			// pipeline now, and the value is read at execution time, not when the task is posted.
			scheduler::once([]()
			{
				// the dvar names an era only while its classes really ARE in memory
				const std::string value = loaded_source() >= 0 ? loaded_era() : std::string{};

				if (!g_state_dvar)
				{
					g_state_dvar = game::Dvar_RegisterString(
						game::generateHashValue("mwx_era_classes_loaded"), "mwx_era_classes_loaded",
						value.c_str(), game::DVAR_FLAG_NONE);
					console::info("[era] classes: state dvar registered (\"%s\")\n", value.c_str());
					return;
				}

				game::Dvar_SetFromStringByNameFromSource("mwx_era_classes_loaded", value.c_str(),
					game::DVAR_SOURCE_INTERNAL);
			}, scheduler::pipeline::main);
		}
		std::atomic<int> g_access{static_cast<int>(access::read)};

		bool file_size(const std::string& path, size_t* size)
		{
			std::string data;
			if (!utils::io::file_exists(path) || !utils::io::read_file(path, &data))
			{
				return false;
			}

			*size = data.size();
			return true;
		}

		void append_log(const std::string& line)
		{
			static std::mutex mutex;
			const std::lock_guard lock(mutex);

			std::string existing;
			utils::io::read_file("mwx-logs/era-classes.log", &existing);
			if (existing.size() > 64 * 1024)
			{
				existing = existing.substr(existing.size() - 32 * 1024);
			}

			utils::io::write_file("mwx-logs/era-classes.log", existing + line + "\n", false);
		}
	}

	namespace
	{
		thread_local uint32_t g_outgoing_crc = 0;
	}

	void set_access(const access mode, const std::string* data)
	{
		g_outgoing_crc = 0;
		if (data && data->size() > sizeof(uint32_t))
		{
			std::memcpy(&g_outgoing_crc, data->data(), sizeof(uint32_t));
		}
		g_access = static_cast<int>(mode);
	}

	access current_access()
	{
		return static_cast<access>(g_access.load());
	}

	std::string loaded_era()
	{
		std::lock_guard _(g_state_mutex);
		return g_loaded_era;
	}

	void set_loaded_era(const std::string& era)
	{
		{
			std::lock_guard _(g_state_mutex);
			g_loaded_era = era;
		}
		publish_state();
	}

	bool memory_loaded()
	{
		return loaded_source() >= 0;
	}

	// 3c point 3: once per session, before the first write of the live (era hmw) file, keep a copy -
	// three generations, so a bad save never leaves the user without his classes.
	void backup_live_file(const std::string& live)
	{
		static std::atomic_bool done{false};
		bool expected = false;
		if (!done.compare_exchange_strong(expected, true))
		{
			return;
		}

		if (!utils::io::file_exists(live))
		{
			return;
		}

		for (auto generation = 3; generation >= 1; --generation)
		{
			const auto from = generation == 1 ? live : live + utils::string::va(".bak%i", generation - 1);
			const auto to = live + utils::string::va(".bak%i", generation);
			if (utils::io::file_exists(from))
			{
				if (utils::io::file_exists(to))
				{
					utils::io::remove_file(to);
				}
				if (generation == 1)
				{
					// a copy: the live file never disappears, not even for a moment
					utils::io::write_file(to, utils::io::read_file(from), false);
				}
				else
				{
					utils::io::move_file(from, to);
				}
			}
		}

		console::info("[era] classes: kept a backup %s.bak1\n", live.c_str());
	}

	void log_access(const char* what, const std::string& path, const std::string& era, const size_t size)
	{
		const std::string line = utils::string::va("[era] classes: %s %s (era \"%s\", %zu B)", what,
			path.c_str(), era.c_str(), size);
		console::info("%s\n", line.c_str());
		append_log(line);
	}

	void backup_common_data(const std::string& path, const size_t new_size)
	{
		static bool backed_up = false;

		size_t old_size = 0;
		const auto had_file = file_size(path, &old_size);

		if (had_file && !backed_up)
		{
			std::string data;
			if (utils::io::read_file(path, &data) && !data.empty())
			{
				for (int i = 1; i <= 3; i++)
				{
					const auto backup = utils::string::va("%s.bak%d", path.c_str(), i);
					if (!utils::io::file_exists(backup))
					{
						utils::io::write_file(backup, data, false);
						append_log(utils::string::va("[era] classes: commondata backed up to %s (%zu B)",
							backup, data.size()));
						break;
					}
				}

				backed_up = true;
			}
		}

		if (had_file && old_size != new_size)
		{
			append_log(utils::string::va(
				"[era] classes: commondata write %zu B -> %zu B (the engine's own save, never split per era)",
				old_size, new_size));
		}
	}

	std::string profile_dir()
	{
		const std::string players2 = "players2";
		if (!utils::io::directory_exists(players2))
		{
			return {};
		}

		// v23 point 4 (player 2): the engine's own profile folder is `players2/user` (bdStorage's
		// regular path, storage_path empty). Use it when it exists - the scan below can otherwise pick
		// ANOTHER profile folder of the same install (a second process with its own players2 root,
		// `mwx-ss\p2\players2`, must never write into the host's classes).
		const std::string regular = players2 + "/user";
		if (utils::io::directory_exists(regular))
		{
			return regular;
		}

		for (const auto& entry : utils::io::list_files(players2))
		{
			const auto dir = players2 + "/" + entry;
			if (!utils::io::directory_exists(dir))
			{
				continue;
			}

			if (utils::io::file_exists(dir + "/" + mpdata))
			{
				return dir;
			}
		}

		// a fresh install has no blob yet: the engine's regular path is the fallback
		return players2 + "/user";
	}

	std::string era_profile(const std::string& era)
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			return {};
		}

		// era hmw = the live file, every other era its own
		if (era == era::hmw)
		{
			return dir + "/" + mpdata;
		}

		return dir + "/era_" + era + "/" + mpdata;
	}

	// v16 point 1: READS follow the era the game runs as (that is how its classes get in), WRITES
	// follow the era whose blob is in memory (that is whose classes must be saved).
	std::string mpdata_path()
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			return {};
		}

		if (current_access() == access::write)
		{
			// 3c point 2: a write may only go to the file whose blob was READ last. Before any read the
			// era is unknown - then nothing is written into an existing profile; the one exception is a
			// fresh install (era hmw, no live file yet) which must be able to create its first profile.
			auto owner = loaded_era();
			{
				std::lock_guard _(g_state_mutex);
				if (g_outgoing_crc != 0 && g_outgoing_crc == g_flushed_crc && !g_flushed_era.empty())
				{
					owner = g_flushed_era;
				}
			}

			if (owner.empty())
			{
				const auto live = dir + "/" + mpdata;
				if (era::current() == era::hmw && !utils::io::file_exists(live))
				{
					console::info("[era] classes: first profile of a fresh install -> %s\n", live.c_str());
					return live;
				}

				console::warn("[era] classes: write refused - no successful read of a profile yet "
					"(memory era unknown)\n");
				append_log("[era] classes: write refused, memory era unknown");
				return {};
			}

			// the save belongs to the era whose classes are in memory, whatever the menu shows
			const auto path = era_profile(owner);
			if (owner == era::hmw)
			{
				backup_live_file(path);
			}
			else
			{
				utils::io::create_directory(path.substr(0, path.find_last_of('/')));
			}
			return path;
		}

		const auto era = era::current();
		if (era != era::hmw)
		{
			std::string era_path = dir;
			era_path += "/era_";
			era_path += era;
			era_path += "/";
			if (!utils::io::directory_exists(era_path))
			{
				// an empty folder: the engine writes a fresh profile there (the era's presets), it is
				// never seeded from the live file - that would copy another era's classes in
				utils::io::create_directory(era_path);
				console::info("[era] classes: %s starts with its own profile (no copy of era hmw)\n",
					era_path.c_str());
			}

			return era_path + mpdata;
		}

		return dir + "/" + mpdata;
	}

	// --- the profile blob itself (v18 point 2) -----------------------------------------------
	//
	// The engine's mpdata file is: u32 crc32(inflated) little endian, then one zlib stream of the
	// player data (21076 bytes; proven against user-classes-KEEP: python zlib.decompress(data[4:])).
	// The live buffer is what CL_PlayerData_GetDDLBuffer hands out - the same bytes, so the switch can
	// be done by us instead of the engine's (Arxan hidden) read task.

	// The plain player data of the source that is loaded. false = nothing is loaded (main menu before
	// PLAY ONLINE): that is a normal state, not a fault. Main thread only.
	bool with_ddl(const int source, const std::function<bool(char*, size_t)>& callback)
	{
		if (source < 0 || !stats_loaded(source))
		{
			return false;
		}

		game::LiveStorage_UnscrambleStats(0, ddl_type_mpdata, source);
		const auto _0 = gsl::finally([source]()
		{
			game::LiveStorage_ScrambleStats(0, ddl_type_mpdata, source);
		});

		if (stats_memory(source)[stats_scramble_offset + 8 * ddl_type_mpdata] != 0)
		{
			append_log("[era] classes: the player data stays scrambled, nothing read or written");
			return false;
		}

		game::DDLContext context{};
		if (!game::CL_PlayerData_GetDDLBuffer(&context, 0, ddl_type_mpdata, source) || !context.buff ||
			context.len <= 0)
		{
			append_log("[era] classes: no player data buffer although the stats are loaded");
			return false;
		}

		return callback(static_cast<char*>(context.buff), static_cast<size_t>(context.len));
	}

	bool read_ddl(std::string& blob)
	{
		return with_ddl(loaded_source(), [&](const char* data, const size_t size)
		{
			blob.assign(data, size);
			return true;
		});
	}

	// every loaded source gets the new classes (a private match reads source 1)
	bool write_ddl(const std::string& blob)
	{
		auto written = false;
		for (const auto source : {0, 1})
		{
			written |= with_ddl(source, [&](char* data, const size_t size)
			{
				if (size != blob.size())
				{
					console::warn("[era] classes: blob size %zu != buffer size %zu, nothing copied\n",
						blob.size(), size);
					return false;
				}

				std::memcpy(data, blob.data(), blob.size());
				return true;
			});
		}

		return written;
	}

	std::string pack_blob(const std::string& blob)
	{
		const auto checksum = static_cast<uint32_t>(crc32(0, reinterpret_cast<const Bytef*>(blob.data()),
			static_cast<uInt>(blob.size())));

		uLongf packed_size = compressBound(static_cast<uLong>(blob.size()));
		std::string packed(packed_size, '\0');
		if (compress2(reinterpret_cast<Bytef*>(packed.data()), &packed_size,
				reinterpret_cast<const Bytef*>(blob.data()), static_cast<uLong>(blob.size()),
				Z_DEFAULT_COMPRESSION) != Z_OK)
		{
			return {};
		}

		packed.resize(packed_size);
		std::string out;
		out.append(reinterpret_cast<const char*>(&checksum), sizeof(checksum));
		out += packed;
		return out;
	}

	bool unpack_blob(const std::string& file, std::string& blob)
	{
		if (file.size() <= sizeof(uint32_t))
		{
			return false;
		}

		uint32_t checksum = 0;
		std::memcpy(&checksum, file.data(), sizeof(checksum));

		// the inflated size is not stored: try the buffer size first, then a generous bound
		for (const auto size : {static_cast<uLongf>(21076), static_cast<uLongf>(65536)})
		{
			std::string out(size, '\0');
			auto out_size = size;
			const auto status = uncompress(reinterpret_cast<Bytef*>(out.data()), &out_size,
				reinterpret_cast<const Bytef*>(file.data() + sizeof(uint32_t)),
				static_cast<uLong>(file.size() - sizeof(uint32_t)));
			if (status != Z_OK)
			{
				continue;
			}

			out.resize(out_size);
			const auto actual = static_cast<uint32_t>(crc32(0, reinterpret_cast<const Bytef*>(out.data()),
				static_cast<uInt>(out.size())));
			if (actual != checksum)
			{
				console::warn("[era] classes: checksum mismatch (%08x != %08x), file ignored\n", actual,
					checksum);
				return false;
			}

			blob = std::move(out);
			return true;
		}

		return false;
	}

	// write the blob into the era's file (atomic: tmp + rename, like everything else here)
	bool save_era_blob(const std::string& era, const std::string& blob)
	{
		const auto path = era_profile(era);
		if (path.empty() || blob.empty())
		{
			return false;
		}

		std::string current, current_blob;
		if (utils::io::file_exists(path) && utils::io::read_file(path, &current) &&
			unpack_blob(current, current_blob) && current_blob == blob)
		{
			return true; // the file already holds exactly this: it stays byte for byte
		}

		const auto packed = pack_blob(blob);
		if (packed.empty() || packed.size() > blob.size() * 3 / 4)
		{
			// a profile packs to a few KB; something that does not pack is not a profile (it was the
			// scrambled memory once, 25 Dec) and must never replace one
			console::error("[era] classes: the blob for \"%s\" is not a profile (packs to %zu B), "
				"nothing written\n", era.c_str(), packed.size());
			append_log(utils::string::va("[era] classes: flush of \"%s\" refused, packs to %zu B",
				era.c_str(), packed.size()));
			return false;
		}

		const auto dir = path.substr(0, path.find_last_of('/'));
		if (!dir.empty() && !utils::io::directory_exists(dir))
		{
			utils::io::create_directory(dir);
		}

		const auto tmp = path + ".tmp";
		if (!utils::io::write_file(tmp, packed, false))
		{
			console::warn("[era] classes: cannot write %s\n", tmp.c_str());
			return false;
		}

		// the previous file stays in three generations; the last step replaces the live file in one move,
		// so every moment has a readable profile
		for (auto generation = 3; generation >= 2; --generation)
		{
			const std::string from = path + ".bak" + std::to_string(generation - 1);
			const std::string to = path + ".bak" + std::to_string(generation);
			if (utils::io::file_exists(from))
			{
				MoveFileExA(from.c_str(), to.c_str(), MOVEFILE_REPLACE_EXISTING);
			}
		}

		if (!current.empty())
		{
			utils::io::write_file(path + ".bak1", current, false);
		}

		if (!MoveFileExA(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
		{
			console::warn("[era] classes: cannot replace %s (%lu)\n", path.c_str(), GetLastError());
			return false;
		}

		log_access("flush", path, era, packed.size());
		return true;
	}

	std::string presets_marker(const std::string& era)
	{
		return era_profile(era) + ".new";
	}

	// v20 (REPLY-SIDE-CLASSES6 point 1): the era's file must exist BEFORE anybody reads it. The engine
	// re-reads h2mdta when the CAC opens (proven: "read-miss players2/user/era_mwr/h2mdta" in MAIN's log),
	// and a miss leaves the memory as it was - so the era would never load. The file is therefore seeded
	// from era hmw's FILE (never from memory: the memory may still hold another era's classes), byte for
	// byte - the format is the same, and rank, unlocks and prestige stay. The classes in it are then
	// replaced by ui_scripts\era_class_fix / era_presets, which run only when the memory is the era's.
	bool seed_era_file(const std::string& era)
	{
		if (era == era::hmw)
		{
			return false;
		}

		const auto path = era_profile(era);
		const auto hmw_path = era_profile(era::hmw);
		if (path.empty() || hmw_path.empty())
		{
			return false;
		}

		if (utils::io::file_exists(path))
		{
			return true;
		}

		std::string file;
		if (!utils::io::file_exists(hmw_path) || !utils::io::read_file(hmw_path, &file) || file.empty())
		{
			console::warn("[era] classes: no hmw file to seed \"%s\" from (%s)\n", era.c_str(),
				hmw_path.c_str());
			append_log(utils::string::va("[era] classes: seed \"%s\" impossible, no hmw file", era.c_str()));
			return false;
		}

		const auto dir = path.substr(0, path.find_last_of('/'));
		if (!dir.empty() && !utils::io::directory_exists(dir))
		{
			utils::io::create_directory(dir);
		}

		if (!utils::io::write_file(path, file, false))
		{
			console::warn("[era] classes: cannot seed %s\n", path.c_str());
			append_log(utils::string::va("[era] classes: seed of \"%s\" failed", era.c_str()));
			return false;
		}

		// "a new era starts with its ten presets": Lua writes them once the classes are in memory
		// (ui_scripts\\era_presets), the marker says that this has not happened yet
		utils::io::write_file(presets_marker(era), "the era's presets are not written yet\n", false);

		console::info("[era] classes: seeded \"%s\" from era hmw's file (%s, %zu B)\n", era.c_str(),
			path.c_str(), file.size());
		log_access("seed", path, era, file.size());
		return true;
	}

	// The switch: keep what is in memory with the era it belongs to, then put the new era's profile
	// there. Main thread, frontend only. With nothing in memory (main menu before PLAY ONLINE) there is
	// nothing to do: the engine reads the current era's file itself when it needs the stats.
	void switch_blob(const std::string& next)
	{
		const auto previous = loaded_era();
		if (game::environment::is_dedi() || !memory_loaded() || previous.empty() || previous == next)
		{
			return;
		}

		console::info("[era] classes: switch \"%s\" -> \"%s\"\n", previous.c_str(), next.c_str());

		std::string memory;
		if (!read_ddl(memory))
		{
			return;
		}

		// the new era's profile is read and checked BEFORE anything is changed
		seed_era_file(next);
		const auto path = era_profile(next);
		std::string file, target;
		if (path.empty() || !utils::io::read_file(path, &file) || !unpack_blob(file, target) ||
			target.size() != memory.size())
		{
			log_access("switch refused, no usable profile", path, next, file.size());
			return;
		}

		if (!save_era_blob(previous, memory))
		{
			log_access("switch refused, the old era cannot be saved", era_profile(previous), previous,
				memory.size());
			return;
		}

		{
			std::lock_guard _(g_state_mutex);
			g_flushed_crc = static_cast<uint32_t>(crc32(0, reinterpret_cast<const Bytef*>(memory.data()),
				static_cast<uInt>(memory.size())));
			g_flushed_era = previous;
		}

		if (!write_ddl(target))
		{
			log_access("switch failed, memory unchanged", path, next, target.size());
			return;
		}

		set_loaded_era(next);
		log_access("load", path, next, target.size());
	}

	// Runs four times a second on the main thread: the one place that brings memory, era and the Lua
	// side together, whatever order the engine's own read, a match and a switch came in.
	void reconcile()
	{
		const auto current = era::current();
		if (game::environment::is_dedi() || (game::SV_Loaded() && !game::VirtualLobby_Loaded()))
		{
			return;
		}

		if (current != era::hmw && !utils::io::file_exists(era_profile(current)))
		{
			seed_era_file(current);
		}

		if (memory_loaded() && !loaded_era().empty() && loaded_era() != current)
		{
			switch_blob(current);
		}

		const auto state = memory_loaded() ? loaded_era() : std::string{};
		if (state != g_published_state)
		{
			g_published_state = state;
			publish_state();
			append_log("[era] classes: memory now holds \"" + state + "\" (era \"" + current + "\")");
			g_presets_due = !state.empty() && state != era::hmw;
		}

		// the era's presets / class checks: once per load of an era, as soon as the menu can take them
		// (GetPlayerData answers nil until PLAY ONLINE was open once - the script says "wait" then)
		if (g_presets_due && !g_presets_running && ui_scripting::lui_running() && !ui_scripting::is_loading() &&
			state == current)
		{
			g_presets_running = true;
			const auto marker = presets_marker(current);
			const auto fresh = utils::io::file_exists(marker);
			scheduler::once([current, marker, fresh]()
			{
				std::vector<std::string> results;
				std::string error;
				const auto code = utils::string::va("if LUI.MWXEraClassFix == nil then return 'no script' end "
					"return LUI.MWXEraClassFix.OnLoaded('%s', %s)", current.c_str(), fresh ? "true" : "false");
				const auto ok = ui_scripting::eval(code, &results, &error);
				const auto answer = results.empty() ? error : results[0];
				g_presets_running = false;
				if (ok && answer.starts_with("wait"))
				{
					return;
				}

				g_presets_due = false;
				append_log("[era] classes: presets for \"" + current + "\"" + (fresh ? " (new era)" : "") +
					": " + answer);

				if (ok && answer.starts_with("ok"))
				{
					// keep them right away, so a crash never leaves a half new era
					scheduler::once([current, marker]()
					{
						std::string blob;
						if (loaded_era() == current && read_ddl(blob) && save_era_blob(current, blob))
						{
							utils::io::remove_file(marker);
						}
					}, scheduler::pipeline::main);
				}
			}, scheduler::pipeline::lui);
		}
	}

	void apply(const std::string& previous, const std::string& next)
	{
		// NOTHING is copied here: the engine reads and writes the era's own file (mpdata_path), the
		// live files stay era hmw's. This only reports.
		const auto path = era_profile(next);
		if (path.empty())
		{
			console::warn("era: classes: no players2 profile folder, the engine keeps its own path\n");
			return;
		}

		size_t size = 0;
		if (file_size(path, &size))
		{
			console::info("era: classes: \"%s\" uses %s (%zu B), memory still holds \"%s\"\n",
				next.c_str(), path.c_str(), size, loaded_era().c_str());
		}
		else
		{
			console::info("era: classes: \"%s\" has no profile yet - it starts with the era's presets "
				"(%s), memory still holds \"%s\"\n",
				next.c_str(), path.c_str(), loaded_era().c_str());
		}

		g_last_era = next;
	}

	void status()
	{
		const auto dir = profile_dir();
		if (dir.empty())
		{
			console::print(console::con_type_info, "[era] classes: no players2 profile folder\n");
			return;
		}

		std::string line = utils::string::va(
			"[era] classes: era \"%s\", memory \"%s\", writes go to \"%s\"", era::current().c_str(),
			loaded_era().c_str(), era_profile(loaded_era()).c_str());

		for (const auto* name : era::all)
		{
			size_t size = 0;
			const auto path = era_profile(name);
			if (file_size(path, &size))
			{
				line += utils::string::va(", %s %zu B", name, size);
			}
			else
			{
				line += utils::string::va(", %s -", name);
			}
		}

		std::string blob;
		if (read_ddl(blob))
		{
			std::string file, saved;
			auto changed = -1;
			if (utils::io::read_file(era_profile(loaded_era()), &file) && unpack_blob(file, saved) &&
				saved.size() == blob.size())
			{
				changed = 0;
				for (size_t i = 0; i < blob.size(); ++i)
				{
					changed += blob[i] != saved[i];
				}
			}
			line += utils::string::va(", memory blob %zu B, %i byte(s) differ from its file", blob.size(),
				changed);
		}

		else
		{
			line += ", no stats in memory yet";
		}

		line += "\n";
		console::print(console::con_type_info, "%s", line.c_str());
		utils::io::write_file("mwx-logs/era-classes.txt", line);
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// the era UI's own strings: registered here, not only from Lua (game:addlocalizedstring is
			// invisible to tools\zone-check\zone_check.py refs, which then reports a raw key in the UI)
			localized_strings::override("MWX_ERA_HELP", "ERA");
			localized_strings::override("MWX_ERA_LAN", "LAN GAME");
			localized_strings::override("MWX_ERA_LAN_DESC", "Join a game on this network (system link)");
			localized_strings::override("MWX_ERA_NO_MAPS", "No map of this game is installed");
			// survival-proto (behind mwx_survival 0) hints this when a player downs the chopper; the
			// reference lint reports an unregistered key as a raw string in the UI, so it lives here
			localized_strings::override("MWX_SURV_CHOPPER_DOWN", "Chopper down! +250");

			// a game started with +set mwx_era mwr: the first profile read is that era's, so memory is
			// that era from the start
			g_last_era = era::current();
			g_loaded_era = era::current();
			publish_state();

			era::on_change([](const std::string& next)
			{
				apply(g_last_era, next);
				scheduler::once([]() { reconcile(); }, scheduler::pipeline::main);
			});

			// a game started with +set mwx_era mwr finds its file on the first read
			scheduler::once([]() { reconcile(); }, scheduler::pipeline::main);
			scheduler::loop([]() { reconcile(); }, scheduler::pipeline::main, 250ms);

			command::add("mwx_era_classes", []()
			{
				status();
			});
		}
	};
}

REGISTER_COMPONENT(era_classes::component)
