#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "era.hpp"
#include "era_classes.hpp"
#include "localized_strings.hpp"
#include "scheduler.hpp"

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

		// v27 (MAIN's log, 21:55:30: "GetDDLBuffer failed, buff 0, len 0, source 1"): the ACTIVE stats
		// source is the private one while a LAN match runs as a private match, and the buffer we want
		// is the ranked one. The source that answered is remembered and reused for the write, so the
		// read and the write always hit the same buffer.
		int g_ddl_source = -1;
		int g_ddl_group = 0;

		std::string g_last_era = era::hmw;

		// v28 (MAIN, 23:25): the DDL buffer is not there at switch time in the main menu, but the engine
		// reads the profile as soon as the CAC opens - so a switch that could not read the buffer is
		// retried a few times instead of being dropped.
		int g_switch_retries = 0;

		// v19: the era a switch was deferred to (a match was running), retried when it ends
		std::string pending_switch;
		std::string g_loaded_era;   // "" = unknown: no successful read yet (3c point 2)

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
				const auto value = g_loaded_era;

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

	void set_access(const access mode)
	{
		g_access = static_cast<int>(mode);
	}

	access current_access()
	{
		return static_cast<access>(g_access.load());
	}

	const std::string& loaded_era()
	{
		return g_loaded_era;
	}

	void set_loaded_era(const std::string& era)
	{
		g_loaded_era = era;
		publish_state();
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
				utils::io::move_file(from, to);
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
			if (g_loaded_era.empty())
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

			// v18 point 1: the memory must be the era the game runs as. "mwr -> hmw without a re-read"
			// keeps hmw's live file intact: the CAC's save is refused (log) instead of writing mwr's
			// classes (or the era's presets) into it.
			if (g_loaded_era != era::current())
			{
				console::warn("[era] classes: save refused - memory holds \"%s\", the game runs as "
					"\"%s\"\n", g_loaded_era.c_str(), era::current().c_str());
				append_log(utils::string::va("[era] classes: save refused (memory \"%s\", era \"%s\")",
					g_loaded_era.c_str(), era::current().c_str()));
				return {};
			}

			const auto path = era_profile(g_loaded_era);
			if (g_loaded_era == era::hmw)
			{
				backup_live_file(path);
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

	bool read_ddl(std::string& blob)
	{
		// v26 (MWR, 23:05): `[era] classes: no player data buffer (GetDDLBuffer failed)` showed up at two
		// starts in a row and then never again - intermittent, and silent enough that the era simply
		// kept the old classes. Retry a few times (75 ms at most, main pipeline) and say WHY it failed
		// in the log file, not only in the console.
		const auto active = game::LiveStorage_GetActiveStatsSource(0);

		// v29 (MAIN, 23:40: GetDDLBuffer returns 0 in EVERY state while the engine's own read of the
		// same file works -> the ARGUMENTS are wrong): the disassembly of 0x6FC50 shows
		// f(DDLContext* ctx, int controller, int group, int source) and the pair (group, source) picks
		// the buffer. Try the pairs that make sense for class data - Ranked (0) and Private (1), with
		// the active source and 0/1 - and remember the pair that answered, for the write.
		struct ddl_pair { int arg3; int arg4; };
		const ddl_pair candidates[] = {
			{g_ddl_source, 0},
			{active, 0},
			{0, 0},
			{1, 0},
			{2, 0},
			{3, 0},
			{4, 0},
			{5, 0},
		};

		// v28 (MAIN, 23:20: "class switch fault on the dedicated server too"): a dedicated server has no
		// local player data at all, so this is not a fault there - say nothing and answer false.
		const auto dedi = game::environment::is_dedi();

		std::string reason;
		for (int attempt = 0; attempt < (dedi ? 1 : 4); attempt++)
		{
			for (const auto& pair : candidates)
			{
				if (pair.arg3 < 0)
				{
					continue;
				}

				game::DDLContext context{};
				const auto ok = game::CL_PlayerData_GetDDLBuffer(&context, 0, pair.arg3, pair.arg4);
				if (ok && context.buff && context.len > 0)
				{
					blob.assign(static_cast<const char*>(context.buff), static_cast<size_t>(context.len));
					if (g_ddl_source != pair.arg3 || attempt > 0)
					{
						append_log(utils::string::va(
							"[era] classes: player data buffer from arg3 %d arg4 %d (active %d, attempt %d)",
							pair.arg3, pair.arg4, active, attempt + 1));
					}
					g_ddl_source = pair.arg3;
					g_ddl_group = pair.arg4;
					return true;
				}

				reason = utils::string::va("GetDDLBuffer %s, buff %p, len %d, arg3 %d, arg4 %d",
					ok ? "ok" : "failed", static_cast<void*>(context.buff), context.len, pair.arg3,
					pair.arg4);
			}

			if (attempt < 3)
			{
				Sleep(25);
			}
		}

		if (!dedi)
		{
			console::error("[era] classes: no player data buffer after 4 attempts (%s)\n", reason.c_str());
			append_log(utils::string::va("[era] classes: no player data buffer after 4 attempts (%s)",
				reason.c_str()));
		}
		return false;
	}

	bool write_ddl(const std::string& blob)
	{
		game::DDLContext context{};
		const auto source = g_ddl_source >= 0 ? g_ddl_source : game::LiveStorage_GetActiveStatsSource(0);
		const auto group = g_ddl_group;
		if (!game::CL_PlayerData_GetDDLBuffer(&context, 0, group, source) || !context.buff ||
			context.len <= 0)
		{
			console::warn("[era] classes: no player data buffer to write into\n");
			return false;
		}

		if (static_cast<size_t>(context.len) != blob.size())
		{
			console::warn("[era] classes: blob size %zu != buffer size %i, nothing copied\n", blob.size(),
				context.len);
			return false;
		}

		std::memcpy(context.buff, blob.data(), blob.size());
		return true;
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

		const auto packed = pack_blob(blob);
		if (packed.empty())
		{
			console::warn("[era] classes: cannot compress the blob for \"%s\"\n", era.c_str());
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

		// v19: the old code removed the live file and then renamed the tmp over it - a crash (or an
		// Alt+F4) between the two left that era with NO profile, and the next entry seeded it from
		// hmw's blob + the presets, i.e. the user's classes of that era were gone. Now the previous
		// file is rotated into three generations first and the rename only ever replaces a file that
		// is already backed up, so every moment has a readable copy.
		for (auto generation = 3; generation >= 1; --generation)
		{
			const auto from = generation == 1
				? path
				: utils::string::va("%s.bak%i", path.c_str(), generation - 1);
			const auto to = utils::string::va("%s.bak%i", path.c_str(), generation);
			if (!utils::io::file_exists(from))
			{
				continue;
			}

			if (generation == 3 && utils::io::file_exists(to))
			{
				utils::io::remove_file(to);
			}

			if (!utils::io::move_file(from, to))
			{
				console::warn("[era] classes: cannot rotate %s -> %s\n", from, to);
			}
		}

		if (!utils::io::move_file(tmp, path))
		{
			console::warn("[era] classes: cannot rename %s\n", tmp.c_str());
			return false;
		}

		log_access("flush", path, era, packed.size());
		return true;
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

		console::info("[era] classes: seeded \"%s\" from era hmw's file (%s, %zu B)\n", era.c_str(),
			path.c_str(), file.size());
		log_access("seed", path, era, file.size());
		return true;
	}

	// the switch itself: flush the memory into loaded_era's file, load the new era's blob into memory.
	// Runs on the main thread and only in the frontend (no server running).
	void switch_blob(const std::string& next)
	{
		// v28: classes are client-side; a dedicated server has no local profile to switch
		if (game::environment::is_dedi())
		{
			return;
		}

		// v20: the first line BEFORE every check - the last run left no trace at all, so the next one
		// must show where it stopped even when it stops here
		log_access("switch-start", era_profile(next), next, 0);
		console::info("[era] classes: switch to \"%s\" (memory \"%s\")\n", next.c_str(),
			g_loaded_era.c_str());

		if (next == g_loaded_era)
		{
			log_access("switch-same", era_profile(next), next, 0);
			return;
		}

		// the era's file first: the engine's own read (CAC / menu restart) then finds it
		seed_era_file(next);

		std::string blob;
		if (!read_ddl(blob))
		{
			// the engine's read will pick the seeded file up on its own. The size in the log is the
			// file's REAL size - "0 B" here once read like a lost profile (ZONES, 22:24).
			size_t size = 0;
			const auto path = era_profile(next);
			file_size(path, &size);
			log_access("switch-no-buffer", path, next, size);

			// v28: the buffer appears when the engine reads the profile (e.g. the CAC opening), so try
			// again a few times instead of leaving the memory and the era apart for the session.
			if (g_switch_retries < 8)
			{
				++g_switch_retries;
				scheduler::once([next]()
				{
					switch_blob(next);
				}, scheduler::pipeline::main, 750ms);

				console::info("[era] classes: switch to \"%s\" deferred, retry %d\n", next.c_str(),
					g_switch_retries);
				append_log(utils::string::va("[era] classes: switch deferred, retry %d", g_switch_retries));
			}
			return;
		}

		g_switch_retries = 0;

		// 1. keep what is in memory with the era it belongs to
		if (!g_loaded_era.empty() && !save_era_blob(g_loaded_era, blob))
		{
			console::warn("[era] classes: flush of \"%s\" failed, the switch is not done\n",
				g_loaded_era.c_str());
			return;
		}

		// 2. load the new era's blob
		std::string file;
		const auto path = era_profile(next);
		if (!path.empty() && utils::io::file_exists(path) && utils::io::read_file(path, &file))
		{
			std::string target;
			if (!unpack_blob(file, target) || target.size() != blob.size())
			{
				console::warn("[era] classes: \"%s\" is not usable (size/checksum), nothing copied\n",
					next.c_str());
				return;
			}

			if (!write_ddl(target))
			{
				return;
			}

			set_loaded_era(next);
			log_access("load", path, next, target.size());
			return;
		}

		// 3. no file for that era yet: start from hmw's blob (rank, unlocks, prestige stay) and let the
		//    era's presets replace the classes (ui_scripts\era_presets, gated on loaded_era == current)
		std::string hmw_file;
		const auto hmw_path = era_profile(era::hmw);
		if (!hmw_path.empty() && utils::io::file_exists(hmw_path) && utils::io::read_file(hmw_path, &hmw_file))
		{
			std::string target;
			if (unpack_blob(hmw_file, target) && target.size() == blob.size() && write_ddl(target))
			{
				set_loaded_era(next);
				log_access("load-fresh", hmw_path, next, target.size());
				return;
			}
		}

		// hmw has no file either (a fresh install): the memory already is the default profile
		set_loaded_era(next);
		log_access("load-default", "", next, blob.size());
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
				next.c_str(), path.c_str(), size, g_loaded_era.c_str());
		}
		else
		{
			console::info("era: classes: \"%s\" has no profile yet - it starts with the era's presets "
				"(%s), memory still holds \"%s\"\n",
				next.c_str(), path.c_str(), g_loaded_era.c_str());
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
			g_loaded_era.c_str(), era_profile(g_loaded_era).c_str());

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
			line += utils::string::va(", memory blob %zu B", blob.size());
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

			// v20: a game started with +set mwx_era mwr must find its file on the first read, not on a
			// switch (the read happens long before the menu)
			scheduler::once([]()
			{
				seed_era_file(era::current());
			}, scheduler::pipeline::main);

			// v20 safety net: whatever the era change callback did, the current era's file exists from
			// the frontend on - a read can then never miss, and a miss is what made MAIN's session
			// keep hmw's classes in era mwr.
			scheduler::loop([]()
			{
				if (!game::VirtualLobby_Loaded())
				{
					return;
				}

				const auto current = era::current();
				if (current == era::hmw)
				{
					return;
				}

				if (!utils::io::file_exists(era_profile(current)))
				{
					seed_era_file(current);
				}
			}, scheduler::pipeline::main, 1s);

			era::on_change([](const std::string& next)
			{
				g_switch_retries = 0;
				apply(g_last_era, next);

				// v20: the file exists from this moment on, whatever the main thread does later
				seed_era_file(next);

				// v18 point 2: the classes change at the switch. Flush + load run on the main thread
				// and only in the frontend (a running server keeps its classes until the match ends).
				// v19: a switch that has to wait is REMEMBERED and retried when the match ends - the
				// old code just returned, so the session kept the old era's classes in memory while
				// era::current() was the new one, and mpdata_path() refused every write for the rest
				// of the session (the class edits and the presets were never saved).
				scheduler::once([next]()
				{
					if (game::SV_Loaded() && !game::VirtualLobby_Loaded())
					{
						console::info("[era] classes: in a match, the classes switch after it\n");
						pending_switch = next;
						return;
					}

					switch_blob(next);
				}, scheduler::pipeline::main);
			});

			// v19: the retry for a switch that was deferred in a match
			scheduler::loop([]()
			{
				if (pending_switch.empty() || (game::SV_Loaded() && !game::VirtualLobby_Loaded()))
				{
					return;
				}

				const auto next = pending_switch;
				pending_switch.clear();
				console::info("[era] classes: the deferred switch to \"%s\" runs now\n", next.c_str());
				switch_blob(next);
			}, scheduler::pipeline::main, 2s);

			command::add("mwx_era_classes", []()
			{
				status();
			});
		}
	};
}

REGISTER_COMPONENT(era_classes::component)
