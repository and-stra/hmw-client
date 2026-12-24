#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "configstrings.hpp"
#include "console.hpp"
#include "exception.hpp"
#include "fastfiles.hpp"
#include "load_timing.hpp"
#include "memory.hpp"
#include "scheduler.hpp"
#include "test_mode.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/io.hpp>
#include <utils/string.hpp>
#include <utils/thread.hpp>

#include <exception/minidump.hpp>

#include <tlhelp32.h>

// TOOLS-1: a load that makes no progress for 60 s is a hang (the zone/DB stalls of
// docs/history/zone-load-stall.md). A watchdog thread writes a full dump of this
// process to minidumps\hang-<time>.dmp plus the load_times tail and every thread stack,
// so the stall can be read with cdb instead of guessed. Never a debugger: the process
// dumps itself. `mwx_hang_dump` (default 1 with mwx_test_mode, else 0) switches it on.

// MWX: measures where startup and map load time goes.
// Every fastfile the game starts reading is logged with the time since the process started
// and how long the previous one took (zones are read one after another, so a zone's time
// runs until the next one starts). Milestones (database ready, main menu, server up) are
// logged too. Output: console + mwx-logs\load_times.log (appended, one block per start).

namespace load_timing
{
	namespace
	{
		using clock = std::chrono::steady_clock;
		const auto process_start = clock::now();

		// QUEUE-19 premerge: the boosted main thread's real handle, so the menu callback (which may
		// run on another thread) can put it back to NORMAL - GetCurrentThread() is a pseudo handle
		// there.
		HANDLE startup_boost_thread = nullptr;

		std::mutex mutex;
		std::atomic_bool console_ready{false};
		std::string last_zone;
		clock::time_point last_zone_start{};

		std::mutex startup_lock_mutex;
		HANDLE startup_lock_handle = nullptr;
		bool startup_lock_owned = false;

		// ZONE-4: the last DB lookups that were not resident yet
		struct lookup_entry
		{
			int type;
			std::string name;
			long long at_ms;
		};

		// DUMP-1: the watchdog must never block on a mutex the hung thread holds. The main
		// thread can hang *inside* the log write (it holds `mutex` then), so the dump reads a
		// snapshot with a short timeout instead of locking `mutex`.
		std::timed_mutex snapshot_mutex;
		std::string open_zone_snapshot;

		void set_open_zone(const std::string& name)
		{
			std::lock_guard _guard(snapshot_mutex);
			open_zone_snapshot = name;
		}

		std::timed_mutex lookup_mutex;
		std::queue<lookup_entry> lookups;

		// hang watchdog state
		constexpr auto hang_timeout_ms = 60000;
		std::atomic<long long> last_progress_ms{0};
		std::atomic<bool> load_in_progress{false};
		// how many zone loads are open (nested loads: a model zone pulled inside a map load);
		// zone_end closes one, the watchdog is armed while this is not empty
		std::vector<std::string> open_loads;
		// QUEUE-19 shots2 A: a zone load can start *inside* a match (a weapon give pulls its
		// model zones); it never gets a "map loaded" mark, so the watchdog kept counting and
		// wrote a 319 MB dump every 60 s of match idle. Only count while the client is not in
		// a match.
		// QUEUE-19 12f: N20 self-restart gate - a crash before this flag is inside the Arxan
		// startup window (the guard's UI-dvar table is not filled yet); after it, behave as before.
		std::atomic<bool> in_game{false};
		std::atomic<bool> watchdog_stop{false};

		// QUEUE-19 12f (N20 self-restart): set by the first-frame mark; nothing before it is "up".
		std::atomic<bool> first_frame_reached{false};

		double since_start_ms(const clock::time_point t)
		{
			return std::chrono::duration<double, std::milli>(t - process_start).count();
		}

		void write_line(const std::string& line)
		{
			if (console_ready)
			{
				console::info("[load_timing] %s\n", line.data());
			}
			utils::io::write_file("mwx-logs/load_times.log", line + "\n", true);
		}

		// PT-FIX-3 item 4: one line per zone with the pool usage and configstring ranges, so a map
		// that hangs at a zone (mp_seoul2: hmw_patch_ui_mp) can be compared with one that loads
		// (mp_lab2) and checked against the engine limits. Test mode only; the walk is O(assets).
		std::atomic_bool pools_ready{false};

		void write_pool_line(const std::string& zone)
		{
			// the DB walk is only safe once the game is up (post_unpack); the startup zones load
			// before that and are not the ones we compare (a map load is)
			if (!test_mode::is_test_run() || !pools_ready)
			{
				return;
			}

			const auto count = [](const game::XAssetType type)
			{
				auto n = 0;
				fastfiles::enum_assets(type, [&n](game::XAssetHeader) { n++; }, true);
				return n;
			};

			std::string line = utils::string::va("%10.0f ms  pool   %-40s model=%d/%d fx=%d/%d material=%d/%d sound=%d/%d",
				since_start_ms(clock::now()), zone.data(),
				count(game::ASSET_TYPE_XMODEL), game::g_poolSize[game::ASSET_TYPE_XMODEL],
				count(game::ASSET_TYPE_FX), game::g_poolSize[game::ASSET_TYPE_FX],
				count(game::ASSET_TYPE_MATERIAL), game::g_poolSize[game::ASSET_TYPE_MATERIAL],
				count(game::ASSET_TYPE_SOUND), game::g_poolSize[game::ASSET_TYPE_SOUND]);
			const auto cs = configstrings::snapshot();
			if (!cs.empty())
			{
				line += " cs=" + cs;
			}
			utils::io::write_file("mwx-logs/zone-pools.log", line + "\n", true);
		}

		// closes the running zone (if any); mutex must be held
		void finish_last_zone(const clock::time_point now, const char* reason)
		{
			if (last_zone.empty())
			{
				return;
			}

			const auto took = std::chrono::duration<double, std::milli>(now - last_zone_start).count();
			write_line(utils::string::va("%10.0f ms  done   %-40s %8.0f ms (%s)",
				since_start_ms(now), last_zone.data(), took, reason));
			trace("zone   done %s (%.0f ms, %s)", last_zone.data(), took, reason);
			last_zone.clear();
			set_open_zone("");

			// DUMP-1: the batch is not over just because one zone finished - the next zone
			// starts right after this and a stall in between (seen on 2 Dec: "done imagefile94"
			// then nothing) must still dump. `mark` ends the load instead.
			last_progress_ms = static_cast<long long>(since_start_ms(now));
		}

		std::string timestamp()
		{
			tm ltime{};
			const auto time = _time64(nullptr);
			_localtime64_s(&ltime, &time);

			char buffer[64]{};
			strftime(buffer, sizeof(buffer) - 1, "%Y-%m-%d-%H-%M-%S", &ltime);
			return buffer;
		}

		// DUMP-1: the dump folder comes from the launcher environment (paths.json `hang_dumps`
		// -> HMW_HANG_DUMP_DIR, exported by bin\env.ps1 to every runner), the game's own
		// minidumps folder otherwise. It is never hard-coded: QUEUE-10 wrote 90 GB of full
		// dumps onto F: and filled it.
		std::string hang_dump_directory()
		{
			char buffer[MAX_PATH]{};
			const auto length = GetEnvironmentVariableA("HMW_HANG_DUMP_DIR", buffer,
				static_cast<DWORD>(sizeof(buffer)));
			if (length > 0 && length < sizeof(buffer))
			{
				return std::string(buffer, length);
			}

			return "minidumps";
		}

		std::string absolute_path(const std::string& path)
		{
			char buffer[MAX_PATH * 2]{};
			const auto length = GetFullPathNameA(path.data(), static_cast<DWORD>(sizeof(buffer)),
				buffer, nullptr);
			if (length == 0 || length >= sizeof(buffer))
			{
				return path;
			}

			return std::string(buffer, length);
		}

		// DUMP-1: a dump may never fill a disk. At 20 dumps in the folder or under 30 GB free
		// on its drive nothing is written; the small text part (stacks + load_times tail) is.
		bool hang_dump_budget(const std::string& directory, std::string& reason)
		{
			constexpr auto max_dumps = 20u;
			constexpr auto min_free_bytes = 30ull * 1024 * 1024 * 1024;

			auto dumps = 0u;
			try
			{
				for (const auto& file : utils::io::list_files(directory))
				{
					const auto name = std::filesystem::path(file).filename().generic_string();
					if (name.rfind("hang-", 0) == 0 && name.size() > 4 &&
						name.substr(name.size() - 4) == ".dmp")
					{
						dumps++;
					}
				}
			}
			catch (...)
			{
			}

			if (dumps >= max_dumps)
			{
				reason = utils::string::va("%u dumps in the folder", dumps);
				return false;
			}

			const auto full = absolute_path(directory);
			const auto colon = full.find(':');
			const auto root = colon == std::string::npos ? full : full.substr(0, colon + 2) + "\\";

			unsigned long long free_bytes = 0;
			if (!GetDiskFreeSpaceExA(root.data(), nullptr,
				reinterpret_cast<PULARGE_INTEGER>(&free_bytes), nullptr))
			{
				reason = utils::string::va("free space of %s unknown (%lu)", root.data(), GetLastError());
				return false;
			}

			if (free_bytes < min_free_bytes)
			{
				reason = utils::string::va("%llu GB free on %s",
					free_bytes / (1024ull * 1024 * 1024), root.data());
				return false;
			}

			return true;
		}

		void write_hang_dump(const std::string& reason, const bool full_memory)
		{
			const auto directory = hang_dump_directory();
			utils::io::create_directory(directory);

			const auto stamp = timestamp();
			const auto base = directory + "/hang-" + stamp;

			std::string text = "MWX hang dump\r\n";
			text += "Timestamp: " + stamp + "\r\n";
			text += "Reason: " + reason + "\r\n";
			{
				// never take `mutex` here: the hung main thread may hold it inside the log write
				std::string open_zone;
				{
					std::unique_lock lock(snapshot_mutex, std::defer_lock);
					if (lock.try_lock_for(std::chrono::milliseconds(500)))
					{
						open_zone = open_zone_snapshot;
					}
					else
					{
						open_zone = "(logger busy)";
					}
				}
				text += utils::string::va("Open zone: %s\r\n", open_zone.empty() ? "(none)" : open_zone.data());
			}

			text += "\r\n--- last 50 load_times lines ---\r\n";
			std::string log;
			if (utils::io::read_file("mwx-logs/load_times.log", &log))
			{
				std::vector<std::string> lines;
				std::size_t start = 0;
				while (start < log.size())
				{
					const auto end = log.find('\n', start);
					lines.emplace_back(log.substr(start, end == std::string::npos ? std::string::npos : end - start));
					if (end == std::string::npos)
					{
						break;
					}
					start = end + 1;
				}

				const auto first = lines.size() > 50 ? lines.size() - 50 : 0;
				for (auto i = first; i < lines.size(); i++)
				{
					text += lines[i] + "\r\n";
				}
			}

			text += "\r\n--- last 30 asset lookups that missed the database ---\r\n";
			{
				// same rule as the zone snapshot: a hung thread must not block the watchdog
				std::unique_lock lock(lookup_mutex, std::defer_lock);
				if (!lock.try_lock_for(std::chrono::milliseconds(500)))
				{
					text += "(lookup ring busy)\r\n";
				}
				else
				{
					std::queue<lookup_entry> copy = lookups;
					for (; !copy.empty(); copy.pop())
					{
						const auto& entry = copy.front();
						const auto* type_name = (entry.type >= 0 && entry.type < game::ASSET_TYPE_COUNT)
							? game::g_assetNames[entry.type] : "?";
						text += utils::string::va("%10lld ms  %-20s %s\r\n", entry.at_ms,
							type_name, entry.name.data());
					}
				}
			}

			text += "\r\n--- thread stacks (walked from this watchdog thread) ---\r\n";
			for (const auto& line : exception::get_thread_stacks(GetCurrentProcessId()))
			{
				text += line + "\r\n";
			}

			utils::io::write_file(base + ".txt", text);

			// DUMP-1: the text part is always kept; the dump only within the budget.
			std::string budget_reason;
			if (!hang_dump_budget(directory, budget_reason))
			{
				utils::io::write_file("mwx-logs/hang.log", utils::string::va(
					"%s  pid %lu: %s, dump skipped (%s), text %s.txt\n",
					stamp.data(), GetCurrentProcessId(), reason.data(), budget_reason.data(), base.data()), true);
				console::error("[hang] dump skipped (%s)\n", budget_reason.data());
				return;
			}

			utils::io::write_file("mwx-logs/hang.log", utils::string::va(
				"%s  pid %lu: %s, writing %s.dmp%s\n",
				stamp.data(), GetCurrentProcessId(), reason.data(), base.data(),
				full_memory ? " (full memory)" : ""), true);

			const auto written = exception::create_hang_dump_file((base + ".dmp").data(), full_memory);
			if (!written)
			{
				utils::io::write_file("mwx-logs/hang.log", utils::string::va(
					"%s  the dump could not be written (%lu)\n", stamp.data(), GetLastError()), true);
			}

			// console last: its own lock can be the one the hung thread holds
			if (written)
			{
				console::error("[hang] %s, writing %s.dmp%s\n",
					reason.data(), base.data(), full_memory ? " (full memory)" : "");
			}
			else
			{
				console::error("[hang] the dump could not be written (%lu)\n", GetLastError());
			}
		}

		void hang_watchdog()
		{
			utils::thread::set_name("mwx-hang-watchdog");

			bool dumped_for_stall = false;
			while (!watchdog_stop)
			{
				std::this_thread::sleep_for(std::chrono::seconds(2));

				const auto* dvar = game::Dvar_FindVar("mwx_hang_dump");
				const auto mode = dvar ? dvar->current.integer : 0;
				if (mode <= 0 || !load_in_progress || in_game)
				{
					dumped_for_stall = false;
					continue;
				}

				const auto idle = static_cast<long long>(since_start_ms(clock::now())) - last_progress_ms.load();
				if (idle < hang_timeout_ms || dumped_for_stall)
				{
					continue;
				}

				// one dump per stall: a stuck load would otherwise fill the disk
				dumped_for_stall = true;
				write_hang_dump(utils::string::va("no load progress for %.0f s (limit %d s)",
					static_cast<double>(idle) / 1000.0, hang_timeout_ms / 1000), mode >= 2);
			}
		}
	}

	void zone_start(const char* name)
	{
		// v25 (NIGHT, MWR's attachment finding): the engine still says "Exceeded limit of 256
		// 'attachment' assets" although reallocate_attachment_pool set g_poolSize to 512. This line,
		// once per zone (the first 24), says what the pool size really is when the zone loads - if it
		// reads 256 again, the engine reset it and the reallocation is too early.
		{
			static int logged = 0;
			if (logged < 24)
			{
				++logged;
				console::info("[pool] %s: attachment size %d, pool %p\n", name ? name : "?",
					game::g_poolSize[game::ASSET_TYPE_ATTACHMENT],
					static_cast<void*>(game::g_assetPool[game::ASSET_TYPE_ATTACHMENT]));
			}
		}

		const auto now = clock::now();
		std::lock_guard _(mutex);

		finish_last_zone(now, "next zone started");

		last_zone = name ? name : "?";
		last_zone_start = now;
		set_open_zone(last_zone);
		write_line(utils::string::va("%10.0f ms  start  %s", since_start_ms(now), last_zone.data()));
		{
			static bool first_zone = true;
			if (first_zone)
			{
				first_zone = false;
				trace("==== start ====");
			}
		}
		trace("zone   start %s", last_zone.data());
		write_pool_line(last_zone);

		last_progress_ms = static_cast<long long>(since_start_ms(now));
		// PT-FIX-3 item 1: every zone arms the watchdog, transient model zones (mp_vm_*) too - the
		// M9 stall happens inside one. The false dump the Z4 note feared came from those zones
		// never getting a finish mark; zone_end() now closes them when the load returns, so the
		// arm lasts exactly as long as the load.
		if (open_loads.empty())
		{
			load_in_progress = true;
			// one line per load batch, so a normal load visibly arms the watchdog again
			write_line(utils::string::va("%10.0f ms  ---- hang watchdog armed (zone load) ----",
				since_start_ms(now)));
		}
		open_loads.emplace_back(last_zone);
	}

	void zone_end(const char* name)
	{
		const auto now = clock::now();
		std::lock_guard _(mutex);

		if (open_loads.empty() || !name)
		{
			return;
		}

		const std::string zone = name;
		if (open_loads.back() == zone)
		{
			open_loads.pop_back();
			if (!last_zone.empty() && last_zone == zone)
			{
				finish_last_zone(now, "zone load returned");
			}
		}
		else
		{
			// a load that returned out of order (the engine can load a dependency inline)
			const auto it = std::find(open_loads.rbegin(), open_loads.rend(), zone);
			if (it == open_loads.rend())
			{
				return; // never started here (an already loaded zone)
			}
			open_loads.erase(std::next(it).base());
		}

		last_progress_ms = static_cast<long long>(since_start_ms(now));
		if (open_loads.empty())
		{
			load_in_progress = false;
			// v25: the script pools after the level (the 3 byte far-call limit, REPLY-CRASH-10)
			memory::log_script_memory("level start");
		}
	}

	bool is_loading()
	{
		return load_in_progress.load();
	}

	namespace
	{
		bool only_mwx_process()
		{
			const auto snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
			if (snapshot == INVALID_HANDLE_VALUE)
			{
				return false;
			}

			PROCESSENTRY32W entry{};
			entry.dwSize = sizeof(entry);
			auto others = 0;
			for (auto ok = Process32FirstW(snapshot, &entry); ok; ok = Process32NextW(snapshot, &entry))
			{
				if (entry.th32ProcessID != GetCurrentProcessId() && _wcsicmp(entry.szExeFile, L"mwx.exe") == 0)
				{
					others++;
				}
			}

			CloseHandle(snapshot);
			return others == 0;
		}

		// 15 Dec (CLEAN-STATE): the appended logs grew without bound (weapon-precache 165 MB,
		// ui_script_load 145 MB, load_times 139 MB) and load_times.log is read whole for the
		// latest start (hang report, RPC load_times). At a start with no other mwx.exe running
		// (parallel test clients share the files) a log over 32 MB moves to <name>.1, replacing
		// the previous .1; a file still open elsewhere just stays.
		void rotate_logs()
		{
			if (!only_mwx_process())
			{
				return;
			}

			WIN32_FIND_DATAA data{};
			const auto find = FindFirstFileA("mwx-logs\\*.log", &data);
			if (find == INVALID_HANDLE_VALUE)
			{
				return;
			}

			do
			{
				const auto size = (static_cast<unsigned long long>(data.nFileSizeHigh) << 32) | data.nFileSizeLow;
				if (!(data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) && size > 32ull * 1024 * 1024)
				{
					const std::string from = std::string("mwx-logs\\") + data.cFileName;
					MoveFileExA(from.data(), (from + ".1").data(), MOVEFILE_REPLACE_EXISTING);
				}
			} while (FindNextFileA(find, &data));

			FindClose(find);
		}
	}

	void begin(const bool dedicated)
	{
		rotate_logs();

		// QUEUE-19 12: the pid + main thread id let start-rate.ps1 attribute a STAB-16/STAB-0
		// line to this start when 4 clients start at once (the log is shared).
		utils::io::write_file("mwx-logs/load_times.log",
			utils::string::va("\n==== MWX start (%s pid %u thread %u) ====\n",
				dedicated ? "dedicated" : "client", GetCurrentProcessId(), GetCurrentThreadId()), true);
		// PT-FIX-3 item 4: the per-zone pool log starts fresh with every process
		utils::io::write_file("mwx-logs/zone-pools.log", "", false);

		// QUEUE-19 12 (N20): -boost-startup raises the process to ABOVE_NORMAL for the startup
		// window (first hook -> main menu) and -boost-startup-thread also the main thread to
		// HIGHEST; both go back to NORMAL when the main menu is up. A/B/C measurement switch, not a
		// default (the CPU-contention hypothesis for the Arxan STAB-16 rate).
		const auto* command_line = GetCommandLineW();
		const std::wstring_view line = command_line != nullptr ? std::wstring_view(command_line)
		                                                       : std::wstring_view();
		if (line.find(L"-boost-startup") != std::wstring_view::npos)
		{
			SetPriorityClass(GetCurrentProcess(), ABOVE_NORMAL_PRIORITY_CLASS);
			const bool thread_boost = line.find(L"-boost-startup-thread") != std::wstring_view::npos;
			if (thread_boost)
			{
				HANDLE thread = nullptr;
				if (DuplicateHandle(GetCurrentProcess(), GetCurrentThread(), GetCurrentProcess(), &thread,
				                    THREAD_SET_INFORMATION | THREAD_QUERY_INFORMATION, FALSE, 0))
				{
					SetThreadPriority(thread, THREAD_PRIORITY_HIGHEST);
					startup_boost_thread = thread;
				}
			}
			mark(thread_boost ? "startup boost: process ABOVE_NORMAL, thread HIGHEST"
			                  : "startup boost: process ABOVE_NORMAL");
		}
	}

	void acquire_startup_lock()
	{
		// HMW's engine init cannot overlap with another instance's early init: a second
		// process started while the first is still loading its zones exits silently (no
		// console output, no crash dump). The window is short (~15 s), so serialize only
		// the init phase; map load and the running server/game stay concurrent. The mutex
		// is released on the first main-thread frame. A crashing process abandons it and
		// Windows hands it to the next waiter (WAIT_ABANDONED).
		startup_lock_handle = CreateMutexA(nullptr, FALSE, "Local\\mwx-startup-lock");
		if (!startup_lock_handle)
		{
			mark("startup lock: CreateMutex failed");
			return;
		}

		const auto start = clock::now();
		const auto wait = WaitForSingleObject(startup_lock_handle, 180000);
		if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED)
		{
			{
				std::lock_guard _guard(startup_lock_mutex);
				startup_lock_owned = true;
			}

			const auto waited = std::chrono::duration<double, std::milli>(clock::now() - start).count();
			if (waited >= 200.0)
			{
				mark(utils::string::va("startup lock acquired after %.0f ms", waited));
			}

			// Fallback: if the game never reaches its first frame (failed load, a mod that
			// skips the scheduler), do not block the next instance forever.
			std::thread([]()
				{
					std::this_thread::sleep_for(std::chrono::seconds(45));
					release_startup_lock();
				}).detach();
			return;
		}

		// Timeout or wait failure: let this instance start anyway; the runner also retries.
		CloseHandle(startup_lock_handle);
		startup_lock_handle = nullptr;
		mark(utils::string::va("startup lock wait failed (%lu)", wait));
	}

	void release_startup_lock()
	{
		std::lock_guard _guard(startup_lock_mutex);
		if (startup_lock_owned)
		{
			ReleaseMutex(startup_lock_handle);
			startup_lock_owned = false;
		}
		if (startup_lock_handle)
		{
			CloseHandle(startup_lock_handle);
			startup_lock_handle = nullptr;
		}
	}

	void note_lookup(const int type, const char* name)
	{
		if (!name)
		{
			return;
		}

		std::lock_guard _(lookup_mutex);
		lookups.push({type, name, static_cast<long long>(since_start_ms(clock::now()))});
		while (lookups.size() > 30)
		{
			lookups.pop();
		}
	}

	void mark(const std::string& event)
	{
		const auto now = clock::now();
		std::lock_guard _(mutex);

		finish_last_zone(now, event.data());
		write_line(utils::string::va("%10.0f ms  ---- %s ----", since_start_ms(now), event.data()));
		last_progress_ms = static_cast<long long>(since_start_ms(now));

		// DUMP-1: a mark is a milestone outside a load (menu up, in game, server up), so the
		// watchdog stops counting; the next zone_start arms it again.
		load_in_progress = false;
		open_loads.clear();
	}

	void log_line(const std::string& line)
	{
		std::lock_guard _(mutex);
		write_line(line);
	}

	// QUEUE-19 12f (N20 self-restart): the first-frame mark is the end of the startup window.
	bool first_frame_done()
	{
		return first_frame_reached;
	}

	double elapsed_ms()
	{
		return since_start_ms(clock::now());
	}

	bool trace_enabled()
	{
		const auto* dvar = game::Dvar_FindVar("mwx_image_trace");
		return dvar && dvar->current.enabled;
	}

	void trace(const char* fmt, ...)
	{
		if (!trace_enabled())
		{
			return;
		}

		char buffer[1024]{};
		va_list ap;
		va_start(ap, fmt);
		vsnprintf_s(buffer, sizeof(buffer), _TRUNCATE, fmt, ap);
		va_end(ap);

		utils::io::write_file("mwx-logs/image_trace.log",
			utils::string::va("%10.2f ms tid=%5lu %s\n", elapsed_ms(),
				static_cast<unsigned long>(GetCurrentThreadId()), buffer), true);
	}

	void write_diagnostic_dump(const std::string& reason)
	{
		// STALL-1B: a fatal error that used to open a MessageBox (which nobody clicks) leaves
		// the same evidence as a stall instead: text + one dump in the hang dump folder.
		write_hang_dump(reason, false);
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			console_ready = true;
			pools_ready = true;
			mark("client hooks installed");

			// TOOLS-1/DUMP-1: on by default for automated runs, off for a normal game. The value
			// is a mode: 0 off, 1 the small diagnostic dump (well under 1 GB), 2 full memory
			// (11.6 GB, only when a stall needs the whole address space). The flag has to be
			// known before the first zone load (a hang there must dump too), and mwx_test_mode is
			// only registered on the first main tick, so read the command line (same test as
			// patches.cpp). QUEUE-19 N21: the watchdog is a test tool - only -mwx-test arms it.
			const auto* command_line = GetCommandLineW();
			const auto is_test = test_mode::is_test_run();

			// DUMP-1: the command line wins over the test-mode default (`+set mwx_hang_dump 0`
			// runs before post_unpack, so the registration used to overwrite it)
			auto hang_mode = is_test ? 1 : 0;
			if (command_line)
			{
				const std::wstring_view cl(command_line);
				for (auto mode = 0; mode <= 2; mode++)
				{
					if (cl.find(std::wstring(L"mwx_hang_dump ") + std::to_wstring(mode)) != std::wstring_view::npos)
					{
						hang_mode = mode;
					}
				}
			}

			dvars::register_int("mwx_hang_dump", hang_mode, 0, 2, game::DVAR_FLAG_NONE,
				"Hang dump mode when a zone/map load makes no progress for 60 s: 0 off, 1 stacks/handles, 2 full memory");
			std::thread(hang_watchdog).detach();
			mark(is_test ? "hang watchdog armed (mwx_hang_dump 1)"
				: "hang watchdog idle (mwx_hang_dump 0)");

			// first frame of the game's main thread
			scheduler::once([]()
			{
				first_frame_reached = true;
				mark("first main-thread frame");
				release_startup_lock();
			}, scheduler::pipeline::main);

			if (game::environment::is_dedi())
			{
				scheduler::schedule([]()
				{
					const auto* sv_running = game::Dvar_FindVar("sv_running");
					if (sv_running && sv_running->current.enabled)
					{
						mark("server running");
						return scheduler::cond_end;
					}
					return scheduler::cond_continue;
				}, scheduler::pipeline::main, 50ms);
				return;
			}

			// main menu: the virtual lobby (the 3D room behind the menu) is up
			scheduler::schedule([]()
			{
				if (game::VirtualLobby_Loaded())
				{
					mark("main menu (virtual lobby loaded)");
					// QUEUE-19 12: the startup boost window ends here.
					const auto* command_line = GetCommandLineW();
					if (command_line != nullptr &&
					    std::wstring_view(command_line).find(L"-boost-startup") != std::wstring_view::npos)
					{
						SetPriorityClass(GetCurrentProcess(), NORMAL_PRIORITY_CLASS);
						if (startup_boost_thread != nullptr)
						{
							SetThreadPriority(startup_boost_thread, THREAD_PRIORITY_NORMAL);
							CloseHandle(startup_boost_thread);
							startup_boost_thread = nullptr;
						}
						mark("startup boost: back to NORMAL");
					}
					return scheduler::cond_end;
				}
				return scheduler::cond_continue;
			}, scheduler::pipeline::main, 50ms);

			// every map load: log when the client's game (cgame) is up
			scheduler::loop([]()
			{
				static bool was_ingame = false;
				const auto ingame = game::CL_IsCgameInitialized() && !game::VirtualLobby_Loaded();
				if (ingame && !was_ingame)
				{
					const auto* mapname = game::Dvar_FindVar("mapname");
					mark(utils::string::va("in game on %s", mapname ? mapname->current.string : "?"));
				}
				was_ingame = ingame;
				in_game = ingame;
			}, scheduler::pipeline::main, 50ms);
		}
	};
}

REGISTER_COMPONENT(load_timing::component)
