#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "splitscreen.hpp"
#include "splitscreen_input.hpp"
#include "splitscreen_link.hpp"
#include "command.hpp"
#include "era.hpp"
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
			std::vector<std::chrono::steady_clock::time_point> guest_restarts{};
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

			// single-window mode: player 1's window and player 2's are children of
			// one wrapper window, so the desktop shows one window (one taskbar entry)
			bool single_window = false;
			HWND parent = nullptr;     // single-window: player 2's focus reference
			HWND cover = nullptr;      // single-window: black cover over player 2's half
			HWND guest_hwnd = nullptr; // host, two-window mode: player 2's window
			bool window_child = false; // this instance's window is a child of parent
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

			// player 2's game window is hidden until the split guard has placed it,
			// and in single-window mode it is a tool window: the game's class still
			// identifies the main window in both cases
			char cls[16]{};
			GetClassNameA(hwnd, cls, sizeof(cls));
			const auto game_window = std::strcmp(cls, "H1") == 0;

			if (!IsWindowVisible(hwnd) && !game_window)
			{
				return TRUE;
			}

			if (GetWindow(hwnd, GW_OWNER) != nullptr)
			{
				return TRUE;
			}

			if ((GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) && !game_window)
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

		RECT monitor_rect(const HWND hwnd)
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

			// rcMonitor, not rcWork: the split covers the taskbar too
			return info.rcMonitor;
		}

		struct window_search
		{
			DWORD pid = 0;
			HWND result = nullptr;
		};

		BOOL CALLBACK find_process_window_proc(HWND hwnd, LPARAM param)
		{
			auto* search = reinterpret_cast<window_search*>(param);

			DWORD pid = 0;
			GetWindowThreadProcessId(hwnd, &pid);
			if (pid != search->pid)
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

			search->result = hwnd;
			return FALSE;
		}

		HWND find_window_of_process(const DWORD pid)
		{
			window_search search{};
			search.pid = pid;
			EnumWindows(find_process_window_proc, reinterpret_cast<LPARAM>(&search));
			return search.result;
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

			// the build replaces mwx.exe (rename + copy), which leaves the old hardlink
			// pointing at the previous file; a scanner or a leftover guest can hold the
			// link for a moment, so retry briefly before falling back to mwx.exe
			for (int attempt = 0; attempt < 3; ++attempt)
			{
				std::error_code error{};
				std::filesystem::remove(link, error);

				if (!std::filesystem::exists(link) &&
					CreateHardLinkW(link.wstring().data(), exe.wstring().data(), nullptr))
				{
					console::info("[ss] player 2 executable: %s\n", link.string().data());
					return link;
				}

				Sleep(100);
			}

			console::warn("[ss] can't re-create %s, player 2 runs as %s (no per-app audio)\n",
				link.string().data(), exe.string().data());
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
			auto changed = false;

			const auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
			const auto wanted = style & ~static_cast<LONG_PTR>(WS_CAPTION | WS_THICKFRAME |
				WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU | WS_BORDER | WS_DLGFRAME);
			if (wanted != style)
			{
				SetWindowLongPtrW(hwnd, GWL_STYLE, wanted);
				changed = true;
			}

			const auto ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
			const auto wanted_ex = ex & ~static_cast<LONG_PTR>(WS_EX_CLIENTEDGE | WS_EX_WINDOWEDGE |
				WS_EX_DLGMODALFRAME | WS_EX_STATICEDGE);
			if (wanted_ex != ex)
			{
				SetWindowLongPtrW(hwnd, GWL_EXSTYLE, wanted_ex);
				changed = true;
			}

			if (changed)
			{
				SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
					SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
			}
		}

		void resize_window(const HWND hwnd, const int width, const int height)
		{
			// windowed resize, the same path HMW's own display options use
			command::execute(utils::string::va("window %i %i", width, height), true);
		}

		void set_topmost(const HWND hwnd, const bool on)
		{
			if (!hwnd || !IsWindow(hwnd))
			{
				return;
			}

			const auto ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
			const auto wanted = on ? (ex | WS_EX_TOPMOST) : (ex & ~static_cast<LONG_PTR>(WS_EX_TOPMOST));
			if (wanted == ex)
			{
				return;
			}

			SetWindowLongPtrW(hwnd, GWL_EXSTYLE, wanted);
			SetWindowPos(hwnd, on ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
				SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
		}

		// Single-window mode: a plain black window over player 2's half hides the
		// desktop while her instance is starting. It is a tool window (no taskbar or
		// alt-tab entry) and stays behind her top-level window once it is up.
		HWND create_cover(const RECT& rect)
		{
			const auto instance = utils::nt::library{}.get_handle();

			WNDCLASSEXW wc{};
			wc.cbSize = sizeof(wc);
			wc.lpfnWndProc = DefWindowProcW;
			wc.hInstance = instance;
			wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
			wc.lpszClassName = L"MWX Splitscreen Cover";
			RegisterClassExW(&wc); // already registered on a later split

			const auto hwnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST,
				L"MWX Splitscreen Cover", L"", WS_POPUP | WS_VISIBLE, rect.left, rect.top,
				rect.right - rect.left, rect.bottom - rect.top, nullptr, nullptr, instance, nullptr);
			if (!hwnd)
			{
				console::error("[ss] can't create the cover window (error %lu)\n", GetLastError());
			}

			return hwnd;
		}

		// --- single-window mode -------------------------------------------------
		//
		// One borderless topmost wrapper window covers the monitor. Player 1's game
		// window is a WS_CHILD half of it; player 2's stays a top-level window but is
		// turned into a borderless tool window owned by the wrapper (no taskbar or
		// alt-tab entry), so the desktop shows one window. Player 2 is deliberately
		// not a child: cross-process parent/child windows link the two programs'
		// input queues and a guest that is loading a map freezes the host.

		constexpr auto wrapper_class = L"MWX Splitscreen Window";
		HWND wrapper_host_window = nullptr;

		LRESULT CALLBACK wrapper_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
		{
			switch (msg)
			{
			case WM_ACTIVATE:
			case WM_ACTIVATEAPP:
			case WM_SETFOCUS:
			case WM_KILLFOCUS:
				// the game window is a child and never gets these itself
				if (wrapper_host_window)
				{
					SendMessageW(wrapper_host_window, msg, wparam, lparam);
				}
				break;
			case WM_KEYDOWN:
			case WM_KEYUP:
			case WM_CHAR:
			case WM_SYSKEYDOWN:
			case WM_SYSKEYUP:
			case WM_SYSCHAR:
			case WM_MOUSEWHEEL:
			case WM_MOUSEHWHEEL:
				if (wrapper_host_window)
				{
					SendMessageW(wrapper_host_window, msg, wparam, lparam);
					return 0;
				}
				break;
			case WM_CLOSE:
			case WM_SYSCOMMAND:
				if (wrapper_host_window)
				{
					SendMessageW(wrapper_host_window, msg, wparam, lparam);
					return 0;
				}
				break;
			default:
				break;
			}

			return DefWindowProcW(hwnd, msg, wparam, lparam);
		}

		HWND create_wrapper(const RECT& rect)
		{
			const auto instance = utils::nt::library{}.get_handle();

			WNDCLASSEXW wc{};
			wc.cbSize = sizeof(wc);
			wc.style = CS_DBLCLKS;
			wc.lpfnWndProc = wrapper_proc;
			wc.hInstance = instance;
			wc.hCursor = LoadCursorA(nullptr, IDC_ARROW);
			wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
			wc.lpszClassName = wrapper_class;
			RegisterClassExW(&wc); // already registered on a later split

			const auto hwnd = CreateWindowExW(0, wrapper_class, L"MWX Splitscreen",
				WS_POPUP | WS_VISIBLE, rect.left, rect.top, rect.right - rect.left,
				rect.bottom - rect.top, nullptr, nullptr, instance, nullptr);
			if (!hwnd)
			{
				console::error("[ss] can't create the splitscreen window (error %lu)\n", GetLastError());
				return nullptr;
			}

			console::info("[ss] splitscreen window 0x%p (%i,%i %ix%i)\n", hwnd, rect.left, rect.top,
				rect.right - rect.left, rect.bottom - rect.top);
			return hwnd;
		}

		bool attach_child(const HWND hwnd, const HWND parent, const RECT& target)
		{
			if (GetParent(hwnd) == parent)
			{
				return true;
			}

			ShowWindow(hwnd, SW_HIDE);
			SetLastError(0);
			const auto previous = SetParent(hwnd, parent);
			if (!previous && GetLastError() != 0)
			{
				console::warn("[ss] can't put window 0x%p into 0x%p (error %lu), using two windows\n",
					hwnd, parent, GetLastError());
				ShowWindow(hwnd, SW_SHOWNOACTIVATE);
				return false;
			}

			auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
			style &= ~static_cast<LONG_PTR>(WS_POPUP | WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
				WS_MAXIMIZEBOX | WS_SYSMENU);
			style |= WS_CHILD | WS_VISIBLE;
			SetWindowLongPtrW(hwnd, GWL_STYLE, style);

			POINT origin{0, 0};
			ClientToScreen(parent, &origin);
			SetWindowPos(hwnd, nullptr, target.left - origin.x, target.top - origin.y,
				target.right - target.left, target.bottom - target.top,
				SWP_NOACTIVATE | SWP_NOZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);

			console::info("[ss] window 0x%p is inside 0x%p\n", hwnd, parent);
			return true;
		}

		void detach_child(const HWND hwnd)
		{
			if (!hwnd || !IsWindow(hwnd) || GetParent(hwnd) == nullptr)
			{
				return;
			}

			ShowWindow(hwnd, SW_HIDE);
			SetParent(hwnd, nullptr);
			auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
			style &= ~static_cast<LONG_PTR>(WS_CHILD);
			SetWindowLongPtrW(hwnd, GWL_STYLE, style);
			ShowWindow(hwnd, SW_SHOWNOACTIVATE);
		}

		// Single-window mode, player 2: a cross-process child window links the two
		// programs' input queues, and a guest that is loading a map then freezes the
		// host's window. Player 2 therefore stays a top-level window, but becomes a
		// borderless tool window (no taskbar button, no alt-tab entry) that is raised
		// above the wrapper. No owner either: an owner would link the message queues.
		void make_guest_window(const HWND hwnd)
		{
			if (!hwnd || !IsWindow(hwnd))
			{
				return;
			}

			const auto ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
			const auto wanted = (ex | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE) &
				~static_cast<LONG_PTR>(WS_EX_APPWINDOW);
			if (wanted != ex)
			{
				SetWindowLongPtrW(hwnd, GWL_EXSTYLE, wanted);
			}
		}

		HWND guest_window()
		{
			auto& s = state();
			if (s.guest_hwnd && IsWindow(s.guest_hwnd))
			{
				return s.guest_hwnd;
			}

			s.guest_hwnd = s.child_pid ? find_window_of_process(s.child_pid) : nullptr;
			return s.guest_hwnd;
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

				// the engine creates the window with its frame: keep it hidden until it
				// is stripped and placed, so the frame never flashes on screen. Only
				// while a split target exists: after a restore the window must stay up.
				if (s.target_valid)
				{
					ShowWindow(s.hwnd, SW_HIDE);
				}
			}

			if (!s.target_valid)
			{
				return;
			}

			const auto hwnd = s.hwnd;
			const auto width = s.target.right - s.target.left;
			const auto height = s.target.bottom - s.target.top;

			// single-window mode: player 1's window stays a normal top-level window,
			// player 2's is a borderless tool window; both are positioned directly
			if (s.single_window && s.current == role::guest && s.parent && IsWindow(s.parent))
			{
				make_guest_window(hwnd);
			}

			s.window_child = false;

			strip_frame(hwnd);

			RECT client{};
			GetClientRect(hwnd, &client);
			if (client.right != width || client.bottom != height)
			{
				resize_window(hwnd, width, height);
			}

			POINT origin{0, 0};
			if (s.window_child)
			{
				ClientToScreen(s.parent, &origin);
			}

			const auto left = s.window_child ? s.target.left - origin.x : s.target.left;
			const auto top = s.window_child ? s.target.top - origin.y : s.target.top;

			// the engine sizes the client area (and may re-add a frame while doing
			// it), so the outer size is enforced again afterwards: with the frame
			// stripped, window == client and the render target matches
			RECT window{};
			GetWindowRect(hwnd, &window);
			if (window.left != s.target.left || window.top != s.target.top ||
				window.right - window.left != width || window.bottom - window.top != height)
			{
				SetWindowPos(hwnd, s.window_child ? nullptr : HWND_TOP, left, top, width, height,
					SWP_NOACTIVATE | (s.window_child ? SWP_NOZORDER : 0));
			}

			// topmost while the split has the focus (covers the taskbar), dropped on
			// alt-tab so dialogs and other windows can come up again
			if (s.current == role::host)
			{
				const auto foreground = splitscreen_input::real_foreground();
				const auto active = foreground == hwnd;

				set_topmost(hwnd, active);

				if (s.single_window)
				{
					set_topmost(s.cover, active);
				}
				else if (const auto guest = guest_window())
				{
					set_topmost(guest, active);
				}
			}
			else if (s.current == role::guest && s.single_window && s.parent && IsWindow(s.parent))
			{
				// player 2's tool window follows player 1's window: raised above it
				// while player 1 is the foreground, normal z-order when alt-tabbed away
				if (splitscreen_input::real_foreground() == s.parent)
				{
					SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
						SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
				}
				else
				{
					set_topmost(hwnd, false);
				}
			}

			if (!s.window_ready)
			{
				// the engine (re-)adds a frame while resizing: strip it once more before
				// the window is shown, so no border is visible
				strip_frame(hwnd);
				s.window_ready = true;
				ShowWindow(hwnd, SW_SHOWNOACTIVATE);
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

			// player 1 owns the era. Its files are loaded and the menu is rebuilt BEFORE any join: a
			// guest with the other era's guns ends in a checksum error or in the wrong weapons
			if (const auto host_era = link::host_era();
				!s.connecting && era::valid(host_era) && host_era != era::current())
			{
				console::info("[ss] player 1 plays era %s, following\n", host_era.data());
				push_state("menu", "", "");
				era::set(host_era, true);
				return;
			}

			if (era::switching())
			{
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
			// alone refused splitscreen on a 32 GB PC that runs two clients fine, 7 Dec);
			// mwx_ss_min_commit 0 disables the check, a smaller value allows a tighter machine
			const auto available_gb = memory::commit_headroom_gb();
			const auto* minimum_dvar = game::Dvar_FindVar("mwx_ss_min_commit");
			const auto minimum_gb = minimum_dvar ? get_dvar_int("mwx_ss_min_commit") : 12;
			if (minimum_gb <= 0)
			{
				return true;
			}

			if (available_gb < minimum_gb)
			{
				const auto message = utils::string::va(
					"Not enough memory for a second player.\n\n"
					"%.1f GB of memory (RAM + page file) is available, about %i GB are needed for the second\n"
					"instance. Close other programs (or restart the PC) and try again.",
					available_gb, minimum_gb);

				console::error("[ss] %s\n", message);
				// the game window is topmost and fullscreen: without MB_TOPMOST the
				// dialog sits behind it and the screen just looks frozen/black
				MessageBoxA(nullptr, message, "MWX Splitscreen",
					MB_ICONWARNING | MB_OK | MB_TOPMOST | MB_SETFOREGROUND);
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
				set_topmost(hwnd, false);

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

			if (s.cover && IsWindow(s.cover))
			{
				set_topmost(s.cover, false);
				ShowWindow(s.cover, SW_HIDE);
			}

			s.cover = nullptr;
			s.parent = nullptr;
			s.window_child = false;
			s.single_window = false;
			s.guest_hwnd = nullptr;
			wrapper_host_window = nullptr;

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
			link::host_close();

			notify_role();
			console::info("[ss] splitscreen off\n");
		}

		void watch_guest(const HANDLE process)
		{
			WaitForSingleObject(process, INFINITE);
			DWORD exit_code = 0;
			GetExitCodeProcess(process, &exit_code);
			CloseHandle(process);

			scheduler::once([exit_code]
			{
				auto& s = state();
				if (s.current != role::host)
				{
					return;
				}

				// Player 2 left by herself (exit code 0): back to full screen. Anything else is a crash
				// or a hang: her game starts again and joins the running match, player 1 plays on.
				// More than three times in ten minutes is no accident any more.
				const auto now = std::chrono::steady_clock::now();
				const auto lived = now - s.guest_started;
				std::erase_if(s.guest_restarts, [now](const auto time) { return now - time > 10min; });
				if (exit_code != 0 && s.guest_restarts.size() < 3)
				{
					s.guest_restarts.push_back(now);
					console::warn("[ss] player 2's game ended with 0x%08lX after %i s, starting it again (%zu of 3)\n",
						exit_code, static_cast<int>(std::chrono::duration_cast<std::chrono::seconds>(lived).count()),
						s.guest_restarts.size());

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

		// host: tells player 2 the era and looks after her game
		void host_tick()
		{
			auto& s = state();
			if (s.current != role::host)
			{
				return;
			}

			link::host_publish(era::current());

			// a map load blocks her main thread for half a minute and more; a start takes up to two
			constexpr auto hang_limit_ms = 120000;
			const auto age = link::guest_age_ms();
			const auto started = std::chrono::steady_clock::now() - s.guest_started;
			if (s.child && s.child_pid && started > 180s && (age < 0 || age > hang_limit_ms))
			{
				console::error("[ss] no sign of life from player 2 for %lld s, ending her game\n", age / 1000);
				TerminateProcess(s.child, 0xDEAD); // watch_guest starts it again
				s.child_pid = 0;
			}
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

			if (!link::host_open(host_port))
			{
				console::error("[ss] no shared memory for player 2 (error %lu)\n", GetLastError());
			}
			link::host_publish(era::current());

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
			command += L" -ss_maxfps " + std::to_wstring(s.maxfps); // the guest sets its cap from this
			command += L" -ss_window " + std::wstring(s.single_window ? L"single" : L"two");
			if (s.single_window && s.parent)
			{
				command += L" -ss_parent " +
					std::to_wstring(reinterpret_cast<ULONG_PTR>(s.parent));
			}

			// ERA-SPLIT: player 2 runs its own process and takes the host's era (the dvar is read
			// before the first zone, so the guest never loads the wrong layer)
			{
				const auto host_era = era::current();
				command += L" +set mwx_era " + std::wstring(host_era.begin(), host_era.end());
			}

			// player 2's own config keeps the unlock state of its first start (locked classes and
			// streaks, 20 Dec): on this PC player 1's choice counts
			for (const auto* name : {"cg_unlockall_items", "cg_unlockall_classes", "cg_unlockall_loot"})
			{
				command += L" +set " + std::wstring(name, name + std::strlen(name)) +
					(get_dvar_int(name) != 0 ? L" 1" : L" 0");
			}

			if (get_dvar_int("mwx_ss_test_pad2") != 0)
			{
				command += L" -ss_fake_pad";
			}

			const auto debug_port = own_debug_port();
			if (debug_port > 0)
			{
				command += L" -mwx-test -debugport " + std::to_wstring(debug_port + 1);
			}

			STARTUPINFOW startup{};
			startup.cb = sizeof(startup);
			// player 2 gets its own console, created hidden: no console window pops
			// up over the game and the host's console is not touched
			startup.dwFlags = STARTF_USESHOWWINDOW;
			startup.wShowWindow = SW_HIDE;
			PROCESS_INFORMATION info{};

			std::wstring mutable_command = command;
			const auto ok = CreateProcessW(exe.wstring().data(), mutable_command.data(), nullptr, nullptr,
				FALSE, CREATE_NEW_CONSOLE, nullptr, farm.wstring().data(), &startup, &info) != FALSE;

			if (!ok)
			{
				console::error("[ss] can't start player 2 (error %lu)\n", GetLastError());
				return false;
			}

			s.guest_hwnd = nullptr;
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

			// the waiting screen tells player 2 which controller is hers (or that
			// none is connected)
			set_dvar("mwx_ss_pad", s.pad >= 0 && splitscreen_input::pad_connected()
				? std::to_string(s.pad + 1) : "none");

			scheduler::loop(guard_tick, scheduler::pipeline::main, 1s);

			// the guest window appears with the engine's frame; poll quickly until it is
			// found, hidden, stripped and placed (then the 1 s loop maintains it)
			scheduler::schedule([]
			{
				guard_tick();
				return state().window_ready ? scheduler::cond_end : scheduler::cond_continue;
			}, scheduler::pipeline::main, 50ms);
			if (!link::guest_open(s.peer))
			{
				console::error("[ss] no line to player 1 (error %lu)\n", GetLastError());
			}
			scheduler::loop([]
			{
				const auto& guest = state();
				const auto step = in_game() ? link::guest_step::ingame
					: guest.connecting ? link::guest_step::joining
					: era::switching() ? link::guest_step::switching
					: link::host_era() == era::current() ? link::guest_step::ready : link::guest_step::menu;
				link::guest_publish(step, era::current());
			}, scheduler::pipeline::main, 500ms);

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
			dvars::register_int("mwx_ss_min_commit", 12, 0, 64, game::DVAR_FLAG_NONE,
				"Free commit (GB) required for player 2 (0 = no check)");
			dvars::register_int("mwx_ss_test_pad", -1, -1, 3, game::DVAR_FLAG_NONE,
				"Test: fake controller in player 1's instance (physical index, -1 off)");
			dvars::register_int("mwx_ss_test_pad2", 0, 0, 1, game::DVAR_FLAG_NONE,
				"Test: fake controller in player 2's instance");
			dvars::register_string("mwx_ss_input2", "auto", game::DVAR_FLAG_SAVED,
				"Player 2 input device (auto, pad0..pad3, kbm)");
			dvars::register_string("mwx_ss_window", "single", game::DVAR_FLAG_SAVED,
				"Splitscreen window mode (single = one window, two = two windows)");
			dvars::register_string("mwx_ss_pad", "", game::DVAR_FLAG_NONE,
				"Player 2 controller (1..4, none)");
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

		const auto monitor = monitor_rect(hwnd);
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
		s.single_window = get_dvar("mwx_ss_window") == "single";
		s.maxfps = std::max(20, get_dvar_int("mwx_ss_maxfps"));

		// player 1 keeps pad 0; player 2 gets pad 1 when it is connected, else the
		// only pad (player 1 then plays with keyboard and mouse)
		s.input = get_dvar("mwx_ss_input2");
		if (s.input.empty() || s.input == "auto")
		{
			const auto pads = splitscreen_input::connected_pads();
			const auto pad = (pads & 0x2) ? 1 : 0;
			s.input = "pad" + std::to_string(pad);
		}

		s.pad = parse_pad(s.input);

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
		s.guest_restarts.clear();
		s.target = host_rect;
		s.target_valid = true;
		s.current = role::host;
		set_dvar("mwx_ss_role", "1");

		// single-window mode: player 1 keeps a normal top-level window (top half),
		// player 2 becomes a borderless tool window (bottom half) and a black cover
		// hides the desktop until her window is up. No parent/child link between the
		// processes: that link froze the host during the guest's map load.
		if (s.single_window)
		{
			s.parent = hwnd; // player 2's focus reference
			s.cover = create_cover(guest_rect);
			if (!s.cover)
			{
				s.single_window = false; // two windows; the desktop shows until the guest
			}
		}

		// player 2's pad is hidden from player 1 (connected but idle: the engine
		// neither shows "reconnect controller" nor reacts to her buttons)
		if (s.pad >= 0)
		{
			splitscreen_input::install_block(s.pad);
		}

		// test only: a synthetic pad at a chosen physical index (the blocked pad wins)
		splitscreen_input::set_fake_pad(get_dvar_int("mwx_ss_test_pad"));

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
			auto& s = state();
			const auto target = s.parent && IsWindow(s.parent) ? s.parent : find_main_window();
			if (target)
			{
				SetForegroundWindow(target);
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
		void post_start() override
		{
			// player 2: create the game window borderless from the start, before
			// the engine shows it (no frame flash)
			const auto role = utils::flags::get_flag("ss_role");
			if (role.has_value() && *role == "guest")
			{
				splitscreen_input::install_window_guard();
			}
		}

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

			if (const auto value = utils::flags::get_flag("ss_window"); value.has_value())
			{
				s.single_window = *value == "single";
			}

			if (const auto value = utils::flags::get_flag("ss_parent"); value.has_value())
			{
				s.parent = reinterpret_cast<HWND>(static_cast<ULONG_PTR>(
					std::strtoull(value->c_str(), nullptr, 10)));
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

				scheduler::loop(host_tick, scheduler::pipeline::main, 1s);
				// both games: one line with the state of the line between them (bin\ss-gate reads it)
				command::add("mwx_ss_link", []
				{
					console::info("[ss] link role=%i era=%s host_era=%s guest_era=%s guest_step=%i guest_age=%lld restarts=%zu\n",
						static_cast<int>(state().current), era::current().data(), link::host_era().data(),
						link::guest_era().data(), static_cast<int>(link::guest_state()), link::guest_age_ms(),
						state().guest_restarts.size());
				});

				notify_role();
			}, scheduler::pipeline::main);
		}
	};
}

REGISTER_COMPONENT(splitscreen::component)
