#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"
#include "exception.hpp"
#include "load_timing.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/io.hpp>
#include <utils/string.hpp>
#include <utils/thread.hpp>

#include <exception/minidump.hpp>

// TOOLS-1: a load that makes no progress for 60 s is a hang (the zone/DB stalls of
// docs/investigations/zone-load-stall.md). A watchdog thread writes a full dump of this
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

		std::mutex lookup_mutex;
		std::queue<lookup_entry> lookups;

		// hang watchdog state
		constexpr auto hang_timeout_ms = 60000;
		std::atomic<long long> last_progress_ms{0};
		std::atomic<bool> load_in_progress{false};
		std::atomic<bool> watchdog_stop{false};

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
			last_zone.clear();

			// the zone load this watchdog watched is over
			last_progress_ms = static_cast<long long>(since_start_ms(now));
			load_in_progress = false;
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

		// TOOLS-1: keep the newest 20 hang dumps, and at most ~12 GB of them (one full dump
		// of this process is > 1 GB, so 20 would break the 20 GB free-space rule). Older ones
		// move to the archive, never deleted.
		void prune_hang_dumps()
		{
			constexpr auto keep_count = 20;
			constexpr auto keep_bytes = 12ull * 1024 * 1024 * 1024;
			constexpr const char* archive = "F:\\_migration\\archive\\hang-dumps";

			std::vector<std::string> names;
			WIN32_FIND_DATAA entry{};
			const auto find = FindFirstFileA("minidumps\\hang-*.dmp", &entry);
			if (find == INVALID_HANDLE_VALUE)
			{
				return;
			}

			do
			{
				names.emplace_back(entry.cFileName);
			}
			while (FindNextFileA(find, &entry));
			FindClose(find);

			// the names carry the timestamp, so newest first is a reverse sort
			std::sort(names.begin(), names.end(), std::greater<>());

			unsigned long long total = 0;
			for (auto i = 0u; i < names.size(); i++)
			{
				const auto size = utils::io::file_size("minidumps/" + names[i]);
				total += size;
				if (i < keep_count && total <= keep_bytes)
				{
					continue;
				}

				utils::io::create_directory(archive);
				const auto base = names[i].substr(0, names[i].size() - 4);
				for (const auto& suffix : {".dmp", ".txt"})
				{
					const auto from = "minidumps/" + base + suffix;
					if (utils::io::file_exists(from) &&
						!utils::io::move_file(from, std::string(archive) + "\\" + base + suffix))
					{
						console::error("[hang] could not archive %s\n", from.data());
					}
				}
			}
		}

		void write_hang_dump(const long long idle_ms)
		{
			// a full dump of this process is > 10 GB; never fill the disk for it
			unsigned long long free_bytes = 0;
			if (!GetDiskFreeSpaceExA("F:\\", nullptr, reinterpret_cast<PULARGE_INTEGER>(&free_bytes), nullptr) ||
				free_bytes < 30ull * 1024 * 1024 * 1024)
			{
				utils::io::write_file("mwx-logs/hang.log", utils::string::va(
					"%s  no load progress for %.0f s, dump skipped (%llu GB free)\n",
					timestamp().data(), static_cast<double>(idle_ms) / 1000.0,
					free_bytes / (1024ull * 1024 * 1024)), true);
				return;
			}

			utils::io::create_directory("minidumps");

			const auto stamp = timestamp();
			const auto base = "minidumps/hang-" + stamp;

			std::string text = "MWX hang dump\r\n";
			text += "Timestamp: " + stamp + "\r\n";
			text += utils::string::va("No load_times progress for %.0f s (limit %d s)\r\n",
				static_cast<double>(idle_ms) / 1000.0, hang_timeout_ms / 1000);
			{
				std::lock_guard _(mutex);
				text += utils::string::va("Open zone: %s\r\n", last_zone.empty() ? "(none)" : last_zone.data());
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
				std::lock_guard _(lookup_mutex);
				for (; !lookups.empty(); lookups.pop())
				{
					const auto& entry = lookups.front();
					const auto* type_name = (entry.type >= 0 && entry.type < game::ASSET_TYPE_COUNT)
						? game::g_assetNames[entry.type] : "?";
					text += utils::string::va("%10lld ms  %-20s %s\r\n", entry.at_ms,
						type_name, entry.name.data());
				}
			}

			text += "\r\n--- thread stacks (walked from this watchdog thread) ---\r\n";
			for (const auto& line : exception::get_thread_stacks(GetCurrentProcessId()))
			{
				text += line + "\r\n";
			}

			utils::io::write_file(base + ".txt", text);
			utils::io::write_file("mwx-logs/hang.log", utils::string::va(
				"%s  no load progress for %.0f s, writing %s.dmp\n",
				stamp.data(), static_cast<double>(idle_ms) / 1000.0, base.data()), true);

			console::error("[hang] no load progress for %.0f s, writing %s.dmp\n",
				static_cast<double>(idle_ms) / 1000.0, base.data());

			if (!exception::create_full_minidump_file((base + ".dmp").data()))
			{
				utils::io::write_file("mwx-logs/hang.log", utils::string::va(
					"%s  the dump could not be written (%lu)\n", stamp.data(), GetLastError()), true);
				console::error("[hang] the dump could not be written (%lu)\n", GetLastError());
			}

			prune_hang_dumps();
		}

		void hang_watchdog()
		{
			utils::thread::set_name("mwx-hang-watchdog");

			bool dumped_for_stall = false;
			while (!watchdog_stop)
			{
				std::this_thread::sleep_for(std::chrono::seconds(2));

				const auto* dvar = game::Dvar_FindVar("mwx_hang_dump");
				if (!dvar || !dvar->current.enabled || !load_in_progress)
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
				write_hang_dump(idle);
			}
		}
	}

	void zone_start(const char* name)
	{
		const auto now = clock::now();
		std::lock_guard _(mutex);

		finish_last_zone(now, "next zone started");

		last_zone = name ? name : "?";
		last_zone_start = now;
		write_line(utils::string::va("%10.0f ms  start  %s", since_start_ms(now), last_zone.data()));

		last_progress_ms = static_cast<long long>(since_start_ms(now));
		load_in_progress = true;
	}

	void begin(const bool dedicated)
	{
		utils::io::write_file("mwx-logs/load_times.log",
			utils::string::va("\n==== MWX start (%s) ====\n", dedicated ? "dedicated" : "client"), true);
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
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			console_ready = true;
			mark("client hooks installed");

			// TOOLS-1: on by default for automated runs, off for a normal game. A full dump is
			// > 1 GB. The flag has to be known before the first zone load (a hang there must
			// dump too), and mwx_test_mode is only registered on the first main tick, so read
			// the command line (same test as patches.cpp).
			const auto* command_line = GetCommandLineW();
			const auto test_mode = command_line &&
				std::wstring_view(command_line).find(L"mwx_test_mode") != std::wstring_view::npos;
			dvars::register_bool("mwx_hang_dump", test_mode, game::DVAR_FLAG_NONE,
				"Write a full dump when a zone/map load makes no progress for 60 s");
			std::thread(hang_watchdog).detach();
			mark(test_mode ? "hang watchdog armed (mwx_hang_dump 1)"
				: "hang watchdog idle (mwx_hang_dump 0)");

			// first frame of the game's main thread
			scheduler::once([]()
			{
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
			}, scheduler::pipeline::main, 50ms);
		}
	};
}

REGISTER_COMPONENT(load_timing::component)
