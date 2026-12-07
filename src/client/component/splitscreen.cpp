#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "splitscreen.hpp"
#include "splitscreen_input.hpp"
#include "command.hpp"
#include "console.hpp"
#include "lan.hpp"
#include "memory.hpp"
#include "party.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"
#include "game/ui_scripting/execution.hpp"

#include <utils/flags.hpp>
#include <utils/io.hpp>
#include <utils/nt.hpp>
#include <utils/string.hpp>

#include <winioctl.h>

// MWX: local splitscreen, see splitscreen.hpp.
//
// Player 1 is this process (started from the main menu). Player 2 is a second
// mwx.exe started by us with its own working directory. Nothing here runs
// without either -ss_role or the menu command, so a normal start is unaffected.

namespace splitscreen
{
	namespace
	{
		constexpr auto guest_folder = "mwx-ss\\p2";
		constexpr auto guest_guid = "p2";

		struct split_state
		{
			role current = role::none;
			int player = 1;
			int peer = 0;
			int pad = -1;
			std::string input = "kbm";
			int maxfps = 60;

			RECT target{};
			bool target_valid = false;

			HWND hwnd = nullptr;
			RECT saved_client{};
			LONG_PTR saved_style = 0;
			bool saved = false;

			HANDLE job = nullptr;
			HANDLE child = nullptr;
			DWORD child_pid = 0;
			int guest_retries = 0;
			RECT guest_rect{};
			int host_port = 0;
			std::chrono::steady_clock::time_point guest_started{};

			bool connecting = false;
			std::chrono::steady_clock::time_point connect_start{};

			std::string last_state;
			std::string last_map;
			std::string last_gametype;

			bool online_flag_set = false;
			bool restore_pending = false;
			bool window_ready = false;
		};

		split_state& state()
		{
			static split_state instance{};
			return instance;
		}

		bool spawn_guest(const RECT& rect, int host_port);

		// --- helpers ------------------------------------------------------------

		void set_dvar(const std::string& name, const std::string& value)
		{
			if (game::Dvar_FindVar(name.data()))
			{
				game::Dvar_SetFromStringByNameFromSource(name.data(), value.data(), game::DVAR_SOURCE_INTERNAL);
			}
		}

		std::string get_dvar(const std::string& name)
		{
			const auto* dvar = game::Dvar_FindVar(name.data());
			if (!dvar || dvar->type != game::string)
			{
				return {};
			}

			return dvar->current.string ? dvar->current.string : "";
		}

		int get_dvar_int(const std::string& name)
		{
			auto* dvar = game::Dvar_FindVar(name.data());
			if (!dvar)
			{
				return 0;
			}

			if (dvar->type == game::integer)
			{
				return dvar->current.integer;
			}

			// com_maxfps & co. are not plain integers in H1 (reading .integer gave garbage, so the
			// frame cap was never restored after splitscreen): go through the engine's string form
			const auto is_hashed = dvar->type == game::boolean_hashed || dvar->type == game::value_hashed ||
				dvar->type == game::integer_hashed;
			const auto* text = game::Dvar_ValueToString(dvar, is_hashed, dvar->current);
			return text ? std::atoi(text) : 0;
		}

		bool in_game()
		{
			return game::CL_IsCgameInitialized() && !game::VirtualLobby_Loaded();
		}

		BOOL CALLBACK find_window_proc(HWND hwnd, LPARAM param)
		{
			DWORD pid = 0;
			GetWindowThreadProcessId(hwnd, &pid);
			if (pid != GetCurrentProcessId())
			{
				return TRUE;
			}

			if (!IsWindowVisible(hwnd) || GetWindow(hwnd, GW_OWNER) != nullptr)
			{
				return TRUE;
			}

			if (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW)
			{
				return TRUE;
			}

			*reinterpret_cast<HWND*>(param) = hwnd;
			return FALSE;
		}

		HWND find_main_window()
		{
			HWND result = nullptr;
			EnumWindows(find_window_proc, reinterpret_cast<LPARAM>(&result));
			return result;
		}

		RECT monitor_work_area(const HWND hwnd)
		{
			MONITORINFO info{};
			info.cbSize = sizeof(info);

			const auto monitor = hwnd
				? MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY)
				: MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);

			if (!GetMonitorInfoW(monitor, &info))
			{
				RECT fallback{};
				SystemParametersInfoW(SPI_GETWORKAREA, 0, &fallback, 0);
				return fallback;
			}

			return info.rcWork;
		}

		// --- player 2's working directory ---------------------------------------

		bool same_file(const std::filesystem::path& a, const std::filesystem::path& b)
		{
			const auto open = [](const std::filesystem::path& path)
			{
				return CreateFileW(path.wstring().data(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE |
					FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
			};

			const auto handle_a = open(a);
			const auto handle_b = open(b);
			if (handle_a == INVALID_HANDLE_VALUE || handle_b == INVALID_HANDLE_VALUE)
			{
				if (handle_a != INVALID_HANDLE_VALUE) CloseHandle(handle_a);
				if (handle_b != INVALID_HANDLE_VALUE) CloseHandle(handle_b);
				return false;
			}

			BY_HANDLE_FILE_INFORMATION info_a{};
			BY_HANDLE_FILE_INFORMATION info_b{};
			const auto ok = GetFileInformationByHandle(handle_a, &info_a) &&
				GetFileInformationByHandle(handle_b, &info_b);
			CloseHandle(handle_a);
			CloseHandle(handle_b);

			return ok && info_a.dwVolumeSerialNumber == info_b.dwVolumeSerialNumber &&
				info_a.nFileIndexHigh == info_b.nFileIndexHigh &&
				info_a.nFileIndexLow == info_b.nFileIndexLow;
		}

		// Windows routes per-app audio by executable path, so player 2 gets its own
		// name for the same file: a hardlink next to the client. The build replaces
		// mwx.exe (rename + copy), which breaks the link, so it is re-created when
		// the two no longer point at the same file.
		std::filesystem::path guest_executable()
		{
			const auto exe = utils::nt::library{}.get_path();
			const auto link = utils::nt::library{}.get_folder() / "mwx-p2.exe";

			if (same_file(exe, link))
			{
				return link;
			}

			std::error_code error{};
			std::filesystem::remove(link, error);

			if (CreateHardLinkW(link.wstring().data(), exe.wstring().data(), nullptr))
			{
				console::info("[ss] player 2 executable: %s\n", link.string().data());
				return link;
			}

			return exe;
		}

		bool create_junction(const std::filesystem::path& link, const std::filesystem::path& target)
		{
			CreateDirectoryW(link.wstring().data(), nullptr);

			const auto handle = CreateFileW(link.wstring().data(), GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
				FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, nullptr);
			if (handle == INVALID_HANDLE_VALUE)
			{
				return false;
			}

			auto substitute = L"\\??\\" + target.wstring();
			const auto substitute_bytes = static_cast<WORD>(substitute.size() * sizeof(wchar_t));
			const auto print_bytes = substitute_bytes;
			const auto data_size = static_cast<DWORD>(8 + substitute_bytes + print_bytes);

			std::vector<std::byte> buffer(8 + data_size);
			auto* header = reinterpret_cast<DWORD*>(buffer.data());
			header[0] = IO_REPARSE_TAG_MOUNT_POINT;
			header[1] = data_size; // ReparseDataLength (+ Reserved packed in the high word)

			auto* data = reinterpret_cast<WORD*>(buffer.data() + 8);
			data[0] = 0;                                  // SubstituteNameOffset
			data[1] = substitute_bytes;                   // SubstituteNameLength
			data[2] = substitute_bytes;                   // PrintNameOffset
			data[3] = print_bytes;                        // PrintNameLength
			std::memcpy(buffer.data() + 16, substitute.data(), substitute_bytes);
			std::memcpy(buffer.data() + 16 + substitute_bytes, substitute.data(), print_bytes);

			DWORD returned = 0;
			const auto ok = DeviceIoControl(handle, FSCTL_SET_REPARSE_POINT, buffer.data(),
				static_cast<DWORD>(buffer.size()), nullptr, 0, &returned, nullptr) != FALSE;

			CloseHandle(handle);
			return ok;
		}

		void create_farm()
		{
			const auto folder = utils::nt::library{}.get_folder();
			const auto farm = folder / guest_folder;

			std::error_code error{};
			std::filesystem::create_directories(farm, error);

			for (const auto* name : {"main", "zone", "mwx", "hmw-mod", "hmw-usermaps", "mods", "raw",
				         "user_scripts"})
			{
				const auto source = folder / name;
				const auto link = farm / name;

				if (!std::filesystem::exists(source, error))
				{
					continue;
				}

				if (std::filesystem::exists(link, error))
				{
					continue;
				}

				if (!create_junction(link, source))
				{
					console::warn("[ss] can't link %s into the player 2 folder\n", name);
				}
			}

			for (const auto* name : {"players2", "mwx-logs", "mwx-screenshots", "minidumps", "logs"})
			{
				std::filesystem::create_directories(farm / name, error);
			}

			const auto binary = folder / "h1_mp64_ship.exe";
			const auto linked_binary = farm / "h1_mp64_ship.exe";
			if (std::filesystem::exists(binary, error) && !std::filesystem::exists(linked_binary, error))
			{
				CreateHardLinkW(linked_binary.wstring().data(), binary.wstring().data(), nullptr);
			}

			console::info("[ss] player 2 folder: %s\n", farm.string().data());
		}

		// --- window -------------------------------------------------------------

		void strip_frame(const HWND hwnd)
		{
			const auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
			if (style & WS_CAPTION)
			{
				SetWindowLongPtrW(hwnd, GWL_STYLE,
					style & ~static_cast<LONG_PTR>(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
						WS_MAXIMIZEBOX | WS_SYSMENU));
				SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
					SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
			}
		}

		void resize_window(const HWND hwnd, const int width, const int height)
		{
			// windowed resize, the same path HMW's own display options use
			command::execute(utils::string::va("window %i %i", width, height), true);
		}

		// Keeps the window at the rect we want: the engine re-applies its own frame
		// and placement on some transitions, so this is checked, not applied once.
		void guard_tick()
		{
			auto& s = state();

			if (!s.hwnd || !IsWindow(s.hwnd))
			{
				s.hwnd = find_main_window();
				if (!s.hwnd)
				{
					return;
				}

				if (s.current == role::guest)
				{
					splitscreen_input::attach_window(s.hwnd);
				}

				s.window_ready = false;
			}

			if (!s.target_valid)
			{
				return;
			}

			const auto hwnd = s.hwnd;
			const auto width = s.target.right - s.target.left;
			const auto height = s.target.bottom - s.target.top;

			strip_frame(hwnd);

			RECT client{};
			GetClientRect(hwnd, &client);
			if (client.right != width || client.bottom != height)
			{
				resize_window(hwnd, width, height);
			}

			// the engine sizes the client area (and may re-add a frame while doing
			// it), so the outer size is enforced again afterwards: with the frame
			// stripped, window == client and the render target matches
			RECT window{};
			GetWindowRect(hwnd, &window);
			if (window.left != s.target.left || window.top != s.target.top ||
				window.right - window.left != width || window.bottom - window.top != height)
			{
				SetWindowPos(hwnd, HWND_TOP, s.target.left, s.target.top, width, height,
					SWP_NOACTIVATE | SWP_SHOWWINDOW);
			}

			if (!s.window_ready)
			{
				s.window_ready = true;
				console::info("[ss] window placed: %i,%i %ix%i\n", s.target.left, s.target.top, width, height);
			}

			if (s.current == role::guest)
			{
				static auto last_report = std::chrono::steady_clock::now();
				const auto now = std::chrono::steady_clock::now();
				if (now - last_report > std::chrono::seconds(5))
				{
					last_report = now;
					console::info("[ss] guest: focused=%i xinput_polls=%llu client=%ix%i\n",
						static_cast<int>(splitscreen_input::really_focused()),
						static_cast<unsigned long long>(splitscreen_input::get_state_calls()), client.right,
						client.bottom);
				}
			}
		}

		// --- waiting-screen state (guest) ---------------------------------------

		void push_state(const std::string& value, const std::string& map, const std::string& gametype);

		void notify_role()
		{
			auto& s = state();
			if (!*game::hks::lua_state)
			{
				return;
			}

			const auto current = static_cast<int>(s.current);
			scheduler::once([current]
			{
				ui_scripting::notify("mwx_ss_role", {{"role", current}});
			}, scheduler::pipeline::lui);
		}

		void push_state(const std::string& value, const std::string& map, const std::string& gametype)
		{
			auto& s = state();

			set_dvar("mwx_ss_state", value);
			set_dvar("mwx_ss_map", map);
			set_dvar("mwx_ss_gametype", gametype);

			if (value == s.last_state && map == s.last_map && gametype == s.last_gametype)
			{
				return;
			}

			s.last_state = value;
			s.last_map = map;
			s.last_gametype = gametype;

			console::info("[ss] state: %s (%s, %s)\n", value.data(), map.data(), gametype.data());

			if (*game::hks::lua_state)
			{
				scheduler::once([value, map, gametype]
				{
					ui_scripting::notify("mwx_ss_state",
						{{"state", value}, {"map", map}, {"gametype", gametype}});
				}, scheduler::pipeline::lui);
			}
		}

		// --- link (guest follows player 1) --------------------------------------

		game::netadr_s loopback(const int port)
		{
			game::netadr_s address{};
			const auto text = utils::string::va("127.0.0.1:%i", port);
			game::NET_StringToAdr(text, &address);
			return address;
		}

		void link_decide(const game::netadr_s target, const bool answered, const bool running,
			const std::string& map, const std::string& gametype)
		{
			auto& s = state();
			if (s.current != role::guest)
			{
				return;
			}

			if (in_game())
			{
				s.connecting = false;
				push_state("ingame", map, gametype);
				return;
			}

			if (!answered)
			{
				s.connecting = false;
				push_state("menu", "", "");
				return;
			}

			if (!running)
			{
				s.connecting = false;
				push_state("lobby", map, gametype);
				return;
			}

			const auto now = std::chrono::steady_clock::now();
			if (s.connecting && now - s.connect_start > std::chrono::seconds(25))
			{
				s.connecting = false;
			}

			push_state("joining", map, gametype);

			if (!s.connecting)
			{
				s.connecting = true;
				s.connect_start = now;
				console::info("[ss] player 1 is hosting %s (%s), joining\n", map.data(), gametype.data());
				party::connect(target);
			}
		}

		void link_tick()
		{
			auto& s = state();
			if (s.current != role::guest || s.peer == 0)
			{
				return;
			}

			const auto target = loopback(s.peer);
			const auto response = lan::query(target, 900ms);

			const auto answered = response.has_value();
			const auto running = answered && response->info.get("sv_running") == "1";
			const auto map = answered ? response->info.get("mapname") : std::string{};
			const auto gametype = answered ? response->info.get("gametype") : std::string{};

			scheduler::once([=] { link_decide(target, answered, running, map, gametype); },
				scheduler::pipeline::main);
		}

		// Two clients need ~11 GB of commit each. Starting the second one without
		// that headroom fails deep inside the engine (it shows up as "player 2
		// exited"), so refuse with a message the player can act on.
		bool has_memory_for_second_instance()
		{
			// free commit plus what a system-managed page file can still grow by (the free commit
			// alone refused splitscreen on a 32 GB PC that runs two clients fine, 7 Dec)
			const auto available_gb = memory::commit_headroom_gb();
			if (available_gb < 12.0)
			{
				const auto message = utils::string::va(
					"Not enough memory for a second player.\n\n"
					"%.1f GB of memory (RAM + page file) is available, about 12 GB are needed for the second\n"
					"instance. Close other programs (or restart the PC) and try again.",
					available_gb);

				console::error("[ss] %s\n", message);
				MessageBoxA(nullptr, message, "MWX Splitscreen", MB_ICONWARNING | MB_OK);
				return false;
			}

			return true;
		}

		// 7 Dec: the pre-split window size and com_maxfps, kept in a file. The mwx_ss_saved_*
		// dvars are not written to config_mp.cfg, so after a crash or a kill during splitscreen
		// the next start kept the half-screen window (and com_maxfps 60) for good.
		const char* restore_file = "players2/mwx_ss_restore.txt";

		struct restore_state
		{
			int width = 0;
			int height = 0;
			int maxfps = -1; // -1: not saved (0 is a real value: unlimited)
			int fullscreen = 0;
			int fullscreen_window = 0;
		};

		void write_restore(const restore_state& r)
		{
			utils::io::write_file(restore_file, utils::string::va("%i %i %i %i %i", r.width, r.height,
				r.maxfps, r.fullscreen, r.fullscreen_window), false);
		}

		bool read_restore(restore_state& r)
		{
			std::string data;
			if (!utils::io::read_file(restore_file, &data))
			{
				return false;
			}
			r = {};
			return std::sscanf(data.data(), "%i %i %i %i %i", &r.width, &r.height, &r.maxfps,
				&r.fullscreen, &r.fullscreen_window) >= 2;
		}

		// the display settings splitscreen changed: frame rate cap and fullscreen mode
		void apply_restore_settings(const restore_state& r, const bool restart_video)
		{
			if (r.maxfps >= 0)
			{
				set_dvar("com_maxfps", std::to_string(r.maxfps));
			}
			if (r.fullscreen || r.fullscreen_window)
			{
				set_dvar("r_fullscreen", std::to_string(r.fullscreen));
				set_dvar("r_fullscreenWindow", std::to_string(r.fullscreen_window));
				if (restart_video)
				{
					command::execute("vid_restart", false);
				}
			}
		}

		void clear_restore()
		{
			utils::io::remove_file(restore_file);
		}

		// --- host ---------------------------------------------------------------

		void restore_host()
		{
			auto& s = state();
			if (s.current != role::host)
			{
				return;
			}

			s.target_valid = false;
			s.current = role::none;
			set_dvar("mwx_ss_role", "0");

			const auto hwnd = s.hwnd ? s.hwnd : find_main_window();
			if (hwnd)
			{
				const auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
				SetWindowLongPtrW(hwnd, GWL_STYLE, s.saved_style ? s.saved_style : (style | WS_CAPTION |
					WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU));
				SetWindowPos(hwnd, HWND_TOP, 0, 0, 0, 0,
					SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);

				const auto width = s.saved_client.right - s.saved_client.left;
				const auto height = s.saved_client.bottom - s.saved_client.top;
				if (width > 0 && height > 0)
				{
					resize_window(hwnd, width, height);
				}
			}

			set_dvar("mwx_ss_saved_w", "0");
			set_dvar("mwx_ss_saved_h", "0");

			const auto saved_maxfps = get_dvar_int("mwx_ss_saved_maxfps");
			if (saved_maxfps > 0)
			{
				set_dvar("com_maxfps", std::to_string(saved_maxfps));
				set_dvar("mwx_ss_saved_maxfps", "0");
			}

			restore_state saved_display{};
			if (read_restore(saved_display))
			{
				saved_display.width = saved_display.height = 0;
				apply_restore_settings(saved_display, true);
			}
			clear_restore();

			s.saved = false;
			s.hwnd = nullptr;
			s.window_ready = false;

			splitscreen_input::uninstall();

			if (s.job)
			{
				CloseHandle(s.job);
				s.job = nullptr;
			}

			s.child = nullptr;
			s.child_pid = 0;

			notify_role();
			console::info("[ss] splitscreen off\n");
		}

		void watch_guest(const HANDLE process)
		{
			WaitForSingleObject(process, INFINITE);
			CloseHandle(process);

			scheduler::once([]
			{
				auto& s = state();
				if (s.current != role::host)
				{
					return;
				}

				// the first start of a second instance is known to fail now and then
				// (the same cold-start flakiness the test runners retry once, STAB-16):
				// a guest that dies within 20 s is started once more
				const auto lived = std::chrono::steady_clock::now() - s.guest_started;
				if (s.guest_retries < 1 && lived < std::chrono::seconds(20))
				{
					s.guest_retries++;
					console::warn("[ss] player 2 exited after %i ms, retrying once\n",
						static_cast<int>(std::chrono::duration_cast<std::chrono::milliseconds>(lived).count()));

					if (s.job)
					{
						CloseHandle(s.job);
						s.job = nullptr;
					}

					if (spawn_guest(s.guest_rect, s.host_port))
					{
						return;
					}
				}

				console::info("[ss] player 2 exited, going back to full screen\n");
				restore_host();
			}, scheduler::pipeline::main);
		}

		int own_debug_port()
		{
			const auto* line = GetCommandLineW();
			if (!line)
			{
				return 0;
			}

			const std::wstring_view view{line};
			const auto pos = view.find(L"-debugport");
			if (pos == std::wstring_view::npos)
			{
				return 0;
			}

			return _wtoi(view.data() + pos + 10);
		}

		bool spawn_guest(const RECT& rect, const int host_port)
		{
			auto& s = state();

			const auto exe = guest_executable();
			const auto farm = utils::nt::library{}.get_folder() / guest_folder;

			std::wstring command = L"\"" + exe.wstring() + L"\"";
			command += L" -ss_role guest -ss_player 2";
			command += L" -ss_peer " + std::to_wstring(host_port);
			command += L" -ss_rect " + std::to_wstring(rect.left) + L"," + std::to_wstring(rect.top) + L"," +
				std::to_wstring(rect.right - rect.left) + L"," + std::to_wstring(rect.bottom - rect.top);
			command += L" -ss_input " + std::wstring(s.input.begin(), s.input.end());
			command += L" -guid " + std::wstring(guest_guid, guest_guid + std::strlen(guest_guid));
			command += L" +set net_port " + std::to_wstring(host_port + 1);
			command += L" +set com_maxfps " + std::to_wstring(s.maxfps);

			const auto debug_port = own_debug_port();
			if (debug_port > 0)
			{
				command += L" -mwx-test -debugport " + std::to_wstring(debug_port + 1);
			}

			STARTUPINFOW startup{};
			startup.cb = sizeof(startup);
			PROCESS_INFORMATION info{};

			std::wstring mutable_command = command;
			const auto ok = CreateProcessW(exe.wstring().data(), mutable_command.data(), nullptr, nullptr,
				FALSE, 0, nullptr, farm.wstring().data(), &startup, &info) != FALSE;

			if (!ok)
			{
				console::error("[ss] can't start player 2 (error %lu)\n", GetLastError());
				return false;
			}

			s.child = info.hProcess;
			s.child_pid = info.dwProcessId;
			s.guest_started = std::chrono::steady_clock::now();
			CloseHandle(info.hThread);

			s.job = CreateJobObjectW(nullptr, nullptr);
			if (s.job)
			{
				JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
				limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
				SetInformationJobObject(s.job, JobObjectExtendedLimitInformation, &limits, sizeof(limits));
				AssignProcessToJobObject(s.job, info.hProcess);
			}

			std::thread([process = info.hProcess]
			{
				watch_guest(process);
			}).detach();

			console::info("[ss] player 2 started (pid %lu)\n", info.dwProcessId);
			return true;
		}

		// --- guest --------------------------------------------------------------

		void guest_first_run()
		{
			const auto farm = utils::nt::library{}.get_folder() / guest_folder;
			const auto marker = farm / "players2" / ".mwx-ss-init";

			if (utils::io::file_exists(marker.string()))
			{
				return;
			}

			set_dvar("name", "Player 2");
			utils::io::write_file(marker.string(), "1");
			console::info("[ss] player 2 profile initialised\n");
		}

		int parse_pad(const std::string& input)
		{
			if (input.size() == 4 && input.starts_with("pad"))
			{
				return std::clamp(input[3] - '0', 0, 3);
			}

			return -1;
		}

		void guest_init()
		{
			auto& s = state();

			set_dvar("mwx_ss_role", "2");
			set_dvar("mwx_ss_state", "menu");

			// player 2 is the "second" player of a real splitscreen: no music, no
			// announcer, all effects (see the plan's sound section)
			set_dvar("snd_musicDisabled", "1");
			set_dvar("snd_announcerDisabled", "1");
			set_dvar("com_maxfps", std::to_string(s.maxfps));

			guest_first_run();

			// -ss_no_input / -ss_no_xinput / -ss_no_focus / -ss_no_link: bisect the
			// guest startup (dev only)
			if (!utils::flags::has_flag("ss_no_input"))
			{
				splitscreen_input::install(s.pad, utils::flags::has_flag("ss_no_xinput"),
					utils::flags::has_flag("ss_no_focus"));
			}
			scheduler::loop(guard_tick, scheduler::pipeline::main, 1s);
			if (!utils::flags::has_flag("ss_no_link"))
			{
				scheduler::loop(link_tick, scheduler::pipeline::network, 2s);
			}

			notify_role();
			console::info("[ss] player 2 ready (host port %i, input %s)\n", s.peer, s.input.data());
		}

		// --- dvars + commands ---------------------------------------------------

		void register_dvars()
		{
			dvars::register_int("mwx_ss_role", 0, 0, 2, game::DVAR_FLAG_NONE,
				"Splitscreen role (0 none, 1 player 1, 2 player 2)");
			dvars::register_string("mwx_ss_state", "", game::DVAR_FLAG_NONE, "Splitscreen state");
			dvars::register_string("mwx_ss_map", "", game::DVAR_FLAG_NONE, "Splitscreen host map");
			dvars::register_string("mwx_ss_gametype", "", game::DVAR_FLAG_NONE, "Splitscreen host gametype");
			dvars::register_string("mwx_ss_layout", "top", game::DVAR_FLAG_SAVED,
				"Splitscreen layout (top = player 1 above, side = player 1 left)");
			dvars::register_int("mwx_ss_maxfps", 60, 20, 500, game::DVAR_FLAG_SAVED,
				"Splitscreen frame cap per instance");
			dvars::register_string("mwx_ss_input2", "pad0", game::DVAR_FLAG_SAVED,
				"Player 2 input device (pad0..pad3)");
			dvars::register_int("mwx_ss_saved_w", 0, 0, 16384, game::DVAR_FLAG_SAVED,
				"Window width before splitscreen");
			dvars::register_int("mwx_ss_saved_h", 0, 0, 16384, game::DVAR_FLAG_SAVED,
				"Window height before splitscreen");
			dvars::register_int("mwx_ss_saved_maxfps", 0, 0, 1000, game::DVAR_FLAG_SAVED,
				"Frame cap before splitscreen");
		}

		// If the game was closed while split, the windowed size saved by the engine
		// is a half screen. Restore the pre-split size on the next normal start.
		void restore_saved_window()
		{
			auto width = get_dvar_int("mwx_ss_saved_w");
			auto height = get_dvar_int("mwx_ss_saved_h");

			// the dvars do not survive a restart: the file does (crash/kill while split)
			restore_state saved{};
			if (read_restore(saved))
			{
				clear_restore();
				if (width <= 0 || height <= 0)
				{
					width = saved.width;
					height = saved.height;
				}
				console::info("[ss] the last splitscreen session did not end normally: restoring the display settings\n");
				apply_restore_settings(saved, false);
			}

			if (width <= 0 || height <= 0)
			{
				return;
			}

			scheduler::schedule([width, height]
			{
				const auto hwnd = find_main_window();
				if (!hwnd)
				{
					return scheduler::cond_continue;
				}

				resize_window(hwnd, width, height);
				set_dvar("mwx_ss_saved_w", "0");
				set_dvar("mwx_ss_saved_h", "0");
				console::info("[ss] restored the pre-splitscreen window size %ix%i\n", width, height);
				return scheduler::cond_end;
			}, scheduler::pipeline::main, 1s);
		}
	}

	role get_role()
	{
		return state().current;
	}

	bool is_active()
	{
		return state().current != role::none;
	}

	int player()
	{
		return state().player;
	}

	int peer_port()
	{
		return state().peer;
	}

	bool has_rect()
	{
		return state().target_valid;
	}

	RECT get_rect()
	{
		return state().target;
	}

	bool start(const std::string& layout)
	{
		auto& s = state();

		if (s.current != role::none)
		{
			console::info("[ss] splitscreen is already on\n");
			return false;
		}

		if (game::environment::is_dedi())
		{
			return false;
		}

		if (!has_memory_for_second_instance())
		{
			return false;
		}

		const auto hwnd = find_main_window();
		if (!hwnd)
		{
			console::error("[ss] no game window yet\n");
			return false;
		}

		const auto monitor = monitor_work_area(hwnd);
		const auto width = monitor.right - monitor.left;
		const auto height = monitor.bottom - monitor.top;

		RECT host_rect{};
		RECT guest_rect{};

		if (layout == "side")
		{
			host_rect = RECT{monitor.left, monitor.top, monitor.left + width / 2, monitor.bottom};
			guest_rect = RECT{monitor.left + width / 2, monitor.top, monitor.right, monitor.bottom};
		}
		else
		{
			host_rect = RECT{monitor.left, monitor.top, monitor.right, monitor.top + height / 2};
			guest_rect = RECT{monitor.left, monitor.top + height / 2, monitor.right, monitor.bottom};
		}

		RECT client{};
		GetClientRect(hwnd, &client);
		s.saved_client = RECT{0, 0, client.right, client.bottom};
		s.saved_style = GetWindowLongPtrW(hwnd, GWL_STYLE);
		s.saved = true;

		set_dvar("mwx_ss_saved_w", std::to_string(client.right));
		set_dvar("mwx_ss_saved_h", std::to_string(client.bottom));

		s.hwnd = hwnd;
		s.maxfps = std::max(20, get_dvar_int("mwx_ss_maxfps"));
		s.input = get_dvar("mwx_ss_input2");
		if (s.input.empty())
		{
			s.input = "pad0";
		}

		const auto* net_port_dvar = game::Dvar_FindVar("net_port");
		const auto host_port = net_port_dvar ? net_port_dvar->current.integer : 27017;

		// remember player 1's display settings (a file: survives a crash while split)
		restore_state saved_display{};
		saved_display.width = client.right;
		saved_display.height = client.bottom;
		saved_display.fullscreen = get_dvar_int("r_fullscreen");
		saved_display.fullscreen_window = get_dvar_int("r_fullscreenWindow");

		// windowed, half screen, no frame
		set_dvar("r_fullscreen", "0");
		set_dvar("r_fullscreenWindow", "0");

		// the cap is ours only while split: remember what player 1 had
		const auto saved_maxfps = get_dvar_int("com_maxfps");
		if (saved_maxfps > 0)
		{
			set_dvar("mwx_ss_saved_maxfps", std::to_string(saved_maxfps));
		}
		saved_display.maxfps = saved_maxfps;
		write_restore(saved_display);

		set_dvar("com_maxfps", std::to_string(s.maxfps));

		s.guest_rect = guest_rect;
		s.host_port = host_port;
		s.guest_retries = 0;
		s.target = host_rect;
		s.target_valid = true;
		s.current = role::host;
		set_dvar("mwx_ss_role", "1");

		// player 1 is the keyboard/mouse half: ignore every controller, so a button
		// press on player 2's pad never reaches player 1's menus
		splitscreen_input::install(-1);

		create_farm();
		if (!spawn_guest(guest_rect, host_port))
		{
			s.target_valid = false;
			s.current = role::none;
			set_dvar("mwx_ss_role", "0");
			return false;
		}

		scheduler::loop(guard_tick, scheduler::pipeline::main, 1s);
		scheduler::once(guard_tick, scheduler::pipeline::main, 100ms);

		// the guest window must not steal the focus from player 1
		scheduler::once([]
		{
			const auto hwnd = find_main_window();
			if (hwnd)
			{
				SetForegroundWindow(hwnd);
			}
		}, scheduler::pipeline::main, 1500ms);

		notify_role();
		console::info("[ss] splitscreen on (player 1, layout %s, port %i)\n", layout.data(), host_port);
		return true;
	}

	void stop()
	{
		auto& s = state();

		if (s.current == role::guest)
		{
			// `quit` is not reliable from inside a frame (the MCP also falls back to
			// terminating after 10 s), so leave the process directly: the host sees
			// its child exit and restores the full window.
			console::info("[ss] leaving splitscreen\n");
			ExitProcess(0);
		}

		if (s.current == role::host)
		{
			restore_host();
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (game::environment::is_dedi())
			{
				return;
			}

			auto& s = state();

			const auto role_flag = utils::flags::get_flag("ss_role");
			if (role_flag.has_value())
			{
				s.current = *role_flag == "guest" ? role::guest
					: (*role_flag == "host" ? role::host : role::none);
			}

			if (const auto value = utils::flags::get_flag("ss_player"); value.has_value())
			{
				s.player = std::atoi(value->data());
			}
			else
			{
				s.player = s.current == role::guest ? 2 : 1;
			}

			if (const auto value = utils::flags::get_flag("ss_peer"); value.has_value())
			{
				s.peer = std::atoi(value->data());
			}

			if (const auto value = utils::flags::get_flag("ss_input"); value.has_value())
			{
				s.input = *value;
			}

			if (const auto value = utils::flags::get_flag("ss_rect"); value.has_value())
			{
				int left = 0, top = 0, width = 0, height = 0;
				if (sscanf_s(value->data(), "%d,%d,%d,%d", &left, &top, &width, &height) == 4 &&
					width > 0 && height > 0)
				{
					s.target = RECT{left, top, left + width, top + height};
					s.target_valid = true;
				}
			}

			if (const auto value = utils::flags::get_flag("ss_maxfps"); value.has_value())
			{
				s.maxfps = std::max(20, std::atoi(value->data()));
			}

			s.pad = parse_pad(s.input);

			command::add("mwx_splitscreen", [](const command::params& params)
			{
				const auto action = params.size() > 1 ? std::string(params.get(1)) : "toggle";

				if (action == "stop")
				{
					stop();
					return;
				}

				if (action == "start" || action == "toggle")
				{
					if (is_active())
					{
						stop();
						return;
					}

					auto layout = params.size() > 2 ? std::string(params.get(2)) : get_dvar("mwx_ss_layout");
					if (layout != "side")
					{
						layout = "top";
					}

					start(layout);
				}
			});

			scheduler::once([]
			{
				register_dvars();

				auto& s = state();
				if (s.current == role::guest)
				{
					guest_init();
				}
				else if (s.current == role::none)
				{
					restore_saved_window();
				}

				notify_role();
			}, scheduler::pipeline::main);
		}
	};
}

REGISTER_COMPONENT(splitscreen::component)
