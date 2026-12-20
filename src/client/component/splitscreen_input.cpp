#include <std_include.hpp>

#include "splitscreen_input.hpp"
#include "console.hpp"

#include <utils/hook.hpp>
#include <utils/flags.hpp>

#include <xinput.h>

// MWX: see splitscreen_input.hpp. Everything here is process-local: the game
// binary is our own module, so an inline detour on user32/xinput1_3 only affects
// this instance. Nothing is injected and no system setting is touched.

namespace splitscreen_input
{
	namespace
	{
		using get_state_fn = DWORD(WINAPI*)(DWORD, XINPUT_STATE*);
		using set_state_fn = DWORD(WINAPI*)(DWORD, XINPUT_VIBRATION*);
		using get_caps_fn = DWORD(WINAPI*)(DWORD, DWORD, XINPUT_CAPABILITIES*);
		using get_keystroke_fn = DWORD(WINAPI*)(DWORD, DWORD, XINPUT_KEYSTROKE*);
		using get_battery_fn = DWORD(WINAPI*)(DWORD, BYTE, XINPUT_BATTERY_INFORMATION*);

		struct input_state
		{
			bool installed = false;
			bool block = false;
			bool neutralize = true;
			int pad = -1;
			bool skip_xinput = false;
			bool skip_focus = false;
			bool physical_connected = false;

			HWND hwnd = nullptr;
			HWND owner = nullptr;
			WNDPROC original_proc = nullptr;
			bool unicode_window = true;
			bool focus_hooked = false;
			HWND real_foreground = nullptr;

			std::atomic<std::uint64_t> polls{0};

			get_state_fn real_get_state = nullptr;
			set_state_fn real_set_state = nullptr;
			get_caps_fn real_get_caps = nullptr;
			get_keystroke_fn real_get_keystroke = nullptr;
			get_battery_fn real_get_battery = nullptr;

			utils::hook::detour get_state_hook;
			utils::hook::detour set_state_hook;
			utils::hook::detour get_caps_hook;
			utils::hook::detour get_keystroke_hook;
			utils::hook::detour get_battery_hook;

			utils::hook::detour foreground_hook;
			utils::hook::detour active_hook;
			utils::hook::detour focus_hook;
			utils::hook::detour set_foreground_hook;
			utils::hook::detour clip_cursor_hook;
			utils::hook::detour set_cursor_pos_hook;
			utils::hook::detour async_key_state_hook;

			// -ss_fake_pad: report a connected pad whose A button toggles every two
			// seconds, so an automated run can prove the engine still reads and acts
			// on controller input while the window is unfocused.
			bool fake_pad = false;

			// player 2: the game window is created without a frame (no border flash)
			utils::hook::detour create_window_ex_w_hook;
			utils::hook::detour create_window_ex_a_hook;

			// test only: synthetic pad on the host's instance (A toggling)
			int fake_index = -1;

			// S11 (21 Dec): player 1 owns pad 0, player 2 a higher pad. When pad 0 drops
			// and player 2's pad is the only one left, that pad goes to player 1 (player 1's
			// instance reads it as its pad 0, player 2's sees an idle pad) until pad 0 is back.
			std::atomic<bool> handover{false};
			bool seen_pad0 = false;
			std::uint64_t handover_checked = 0;
		};

		input_state& state()
		{
			static input_state instance{};
			return instance;
		}

		// --- XInput -------------------------------------------------------------

		void neutral_state(XINPUT_STATE* out)
		{
			XINPUT_STATE neutral{};
			neutral.dwPacketNumber = 1; // connected, no new input
			*out = neutral;
		}

		void generic_caps(XINPUT_CAPABILITIES* caps)
		{
			XINPUT_CAPABILITIES value{};
			value.Type = XINPUT_DEVTYPE_GAMEPAD;
			value.SubType = XINPUT_DEVSUBTYPE_GAMEPAD;
			value.Gamepad.wButtons = 0xF3FF;
			value.Gamepad.bLeftTrigger = 0xFF;
			value.Gamepad.bRightTrigger = 0xFF;
			value.Gamepad.sThumbLX = 0x7FFF;
			value.Gamepad.sThumbLY = 0x7FFF;
			value.Gamepad.sThumbRX = 0x7FFF;
			value.Gamepad.sThumbRY = 0x7FFF;
			*caps = value;
		}

		void generic_battery(XINPUT_BATTERY_INFORMATION* info)
		{
			info->BatteryType = BATTERY_TYPE_WIRED;
			info->BatteryLevel = BATTERY_LEVEL_FULL;
		}

		// called from get_state_stub (~300 calls/s): probes pad 0 and the shared pad twice a
		// second through the trampoline, never the patched entry point
		void update_handover()
		{
			auto& s = state();
			if (s.pad < 1 || s.fake_pad || s.fake_index >= 0 || !s.real_get_state)
			{
				return;
			}

			const auto now = GetTickCount64();
			if (now - s.handover_checked < 500)
			{
				return;
			}
			s.handover_checked = now;

			XINPUT_STATE probe{};
			const auto pad0 = s.get_state_hook.invoke<DWORD>(0, &probe) == ERROR_SUCCESS;
			const auto shared = s.get_state_hook.invoke<DWORD>(static_cast<DWORD>(s.pad), &probe) == ERROR_SUCCESS;
			s.seen_pad0 = s.seen_pad0 || pad0;

			const auto handover = s.seen_pad0 && !pad0 && shared;
			if (handover != s.handover.load())
			{
				s.handover = handover;
				console::info("[ss] pad %i %s\n", s.pad + 1, handover
					? "goes to player 1 (player 1's pad is disconnected)"
					: "is back with player 2");
			}
		}

		// player 1's instance during a handover: its pad 0 is the shared pad
		DWORD host_index(const DWORD index)
		{
			const auto& s = state();
			return (s.handover && index == 0 && s.pad >= 1) ? static_cast<DWORD>(s.pad) : index;
		}

		bool is_blocked(const DWORD index)
		{
			const auto& s = state();
			return s.block && s.pad >= 0 && index == static_cast<DWORD>(s.pad);
		}

		DWORD WINAPI get_state_stub(const DWORD index, XINPUT_STATE* out)
		{
			auto& s = state();
			s.polls.fetch_add(1);
			update_handover();

			if (s.block)
			{
				if (is_blocked(index))
				{
					if (!out)
					{
						return ERROR_BAD_ARGUMENTS;
					}

					neutral_state(out);
					return ERROR_SUCCESS;
				}

				if (s.fake_index >= 0 && index == static_cast<DWORD>(s.fake_index))
				{
					if (!out)
					{
						return ERROR_BAD_ARGUMENTS;
					}

					const auto tick = GetTickCount64() / 2000;
					XINPUT_STATE fake{};
					fake.dwPacketNumber = static_cast<DWORD>(tick);
					fake.Gamepad.wButtons = (tick % 2) ? XINPUT_GAMEPAD_A : 0;
					*out = fake;
					return ERROR_SUCCESS;
				}

				if (!s.real_get_state) { return ERROR_DEVICE_NOT_CONNECTED; }
				return s.get_state_hook.invoke<DWORD>(host_index(index), out);
			}

			if (s.pad < 0 || index != 0)
			{
				return ERROR_DEVICE_NOT_CONNECTED;
			}

			if (s.fake_pad)
			{
				if (!out)
				{
					return ERROR_BAD_ARGUMENTS;
				}

				const auto tick = GetTickCount64() / 2000;
				XINPUT_STATE fake{};
				fake.dwPacketNumber = static_cast<DWORD>(tick);
				fake.Gamepad.wButtons = (tick % 2) ? XINPUT_GAMEPAD_A : 0;
				*out = fake;
				return ERROR_SUCCESS;
			}

			if (s.handover)
			{
				if (!out)
				{
					return ERROR_BAD_ARGUMENTS;
				}

				neutral_state(out); // connected but idle: player 1 has the pad now
				return ERROR_SUCCESS;
			}

			// the trampoline, never the patched entry point (that would recurse)
			if (!s.real_get_state) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.get_state_hook.invoke<DWORD>(s.pad, out);
		}

		DWORD WINAPI set_state_stub(const DWORD index, XINPUT_VIBRATION* vibration)
		{
			auto& s = state();

			if (s.block)
			{
				if (is_blocked(index))
				{
					return ERROR_SUCCESS; // swallow player 2's rumble on player 1
				}

				if (!s.real_set_state) { return ERROR_DEVICE_NOT_CONNECTED; }
				return s.set_state_hook.invoke<DWORD>(host_index(index), vibration);
			}

			if (s.pad < 0 || index != 0)
			{
				return ERROR_DEVICE_NOT_CONNECTED;
			}

			if (s.fake_pad)
			{
				return ERROR_SUCCESS;
			}

			if (s.handover)
			{
				return ERROR_SUCCESS;
			}

			if (!s.real_set_state) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.set_state_hook.invoke<DWORD>(s.pad, vibration);
		}

		DWORD WINAPI get_caps_stub(const DWORD index, const DWORD flags, XINPUT_CAPABILITIES* caps)
		{
			auto& s = state();

			if (s.block)
			{
				if (is_blocked(index))
				{
					if (!caps)
					{
						return ERROR_BAD_ARGUMENTS;
					}

					generic_caps(caps);
					return ERROR_SUCCESS;
				}

				if (!s.real_get_caps) { return ERROR_DEVICE_NOT_CONNECTED; }
				return s.get_caps_hook.invoke<DWORD>(host_index(index), flags, caps);
			}

			if (s.pad < 0 || index != 0)
			{
				return ERROR_DEVICE_NOT_CONNECTED;
			}

			if (s.fake_pad)
			{
				if (!caps)
				{
					return ERROR_BAD_ARGUMENTS;
				}

				generic_caps(caps);
				return ERROR_SUCCESS;
			}

			if (!s.real_get_caps) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.get_caps_hook.invoke<DWORD>(s.pad, flags, caps);
		}

		DWORD WINAPI get_keystroke_stub(const DWORD index, const DWORD reserved, XINPUT_KEYSTROKE* stroke)
		{
			auto& s = state();

			if (s.block)
			{
				if (is_blocked(index))
				{
					return ERROR_EMPTY;
				}

				if (!s.real_get_keystroke) { return ERROR_EMPTY; }
				const auto result = s.get_keystroke_hook.invoke<DWORD>(host_index(index), reserved, stroke);
				if (result == ERROR_SUCCESS && stroke && host_index(index) != index)
				{
					stroke->UserIndex = static_cast<BYTE>(index);
				}
				return result;
			}

			if (s.pad < 0 || index != 0 || s.fake_pad || s.handover)
			{
				return ERROR_EMPTY;
			}

			if (!s.real_get_keystroke) { return ERROR_EMPTY; }
			return s.get_keystroke_hook.invoke<DWORD>(s.pad, reserved, stroke);
		}

		DWORD WINAPI get_battery_stub(const DWORD index, const BYTE device, XINPUT_BATTERY_INFORMATION* info)
		{
			auto& s = state();

			if (s.block)
			{
				if (is_blocked(index))
				{
					if (!info)
					{
						return ERROR_BAD_ARGUMENTS;
					}

					generic_battery(info);
					return ERROR_SUCCESS;
				}

				if (!s.real_get_battery) { return ERROR_DEVICE_NOT_CONNECTED; }
				return s.get_battery_hook.invoke<DWORD>(host_index(index), device, info);
			}

			if (s.pad < 0 || index != 0)
			{
				return ERROR_DEVICE_NOT_CONNECTED;
			}

			if (!s.real_get_battery) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.get_battery_hook.invoke<DWORD>(s.pad, device, info);
		}

		// --- focus --------------------------------------------------------------

		LRESULT CALLBACK subclass_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
		{
			auto& s = state();

			// only the guest rewrites activation: the host must still see the real
			// focus (alt-tab, dialogs), its wrapper is the one that is foreground
			if (s.neutralize)
			{
				switch (msg)
				{
				case WM_ACTIVATE:
					if (LOWORD(wparam) == WA_INACTIVE)
					{
						wparam = MAKEWPARAM(WA_ACTIVE, HIWORD(wparam));
					}
					break;
				case WM_ACTIVATEAPP:
					wparam = TRUE;
					break;
				case WM_NCACTIVATE:
					wparam = TRUE;
					break;
				case WM_KILLFOCUS:
					return 0; // never tell the engine it lost the keyboard
				default:
					break;
				}
			}

			if (!s.original_proc)
			{
				return s.unicode_window
					? DefWindowProcW(hwnd, msg, wparam, lparam)
					: DefWindowProcA(hwnd, msg, wparam, lparam);
			}

			return s.unicode_window
				? CallWindowProcW(s.original_proc, hwnd, msg, wparam, lparam)
				: CallWindowProcA(s.original_proc, hwnd, msg, wparam, lparam);
		}

		HWND WINAPI foreground_stub()
		{
			auto& s = state();
			const auto real = s.foreground_hook.invoke<HWND>();
			s.real_foreground = real;

			if (!s.owner || real == s.owner)
			{
				return s.hwnd;
			}

			return real;
		}

		HWND WINAPI active_stub()
		{
			auto& s = state();
			const auto real = s.active_hook.invoke<HWND>();

			if (!s.owner || real == s.owner)
			{
				return s.hwnd;
			}

			return real;
		}

		HWND WINAPI focus_stub()
		{
			auto& s = state();
			const auto real = s.focus_hook.invoke<HWND>();

			if (!s.owner || real == s.owner)
			{
				return s.hwnd;
			}

			return real;
		}

		BOOL WINAPI set_foreground_stub(HWND)
		{
			// the guest must never steal the focus; in single-window mode the
			// wrapper owns it and the game window is only a child
			return TRUE;
		}

		bool is_game_class_w(const LPCWSTR name, wchar_t* buffer, const int size)
		{
			if (!name)
			{
				return false;
			}

			const auto value = reinterpret_cast<ULONG_PTR>(name);
			if ((value & 0xFFFF0000) == 0xFFFF0000)
			{
				return false; // MAKEINTATOM resource id, not a class name
			}

			// RegisterClass + CreateWindowEx can pass an atom instead of the string
			if (value <= 0xFFFF)
			{
				return GetAtomNameW(static_cast<ATOM>(reinterpret_cast<ULONG_PTR>(name)), buffer, size) != 0 &&
					_wcsicmp(buffer, L"H1") == 0;
			}

			return _wcsicmp(name, L"H1") == 0;
		}

		bool is_game_class_a(const LPCSTR name, char* buffer, const int size)
		{
			if (!name)
			{
				return false;
			}

			const auto value = reinterpret_cast<ULONG_PTR>(name);
			if ((value & 0xFFFF0000) == 0xFFFF0000)
			{
				return false; // MAKEINTATOM resource id, not a class name
			}

			if (value <= 0xFFFF)
			{
				return GetAtomNameA(static_cast<ATOM>(reinterpret_cast<ULONG_PTR>(name)), buffer, size) != 0 &&
					_stricmp(buffer, "H1") == 0;
			}

			return _stricmp(name, "H1") == 0;
		}

		HWND WINAPI create_window_ex_w_stub(DWORD ex_style, LPCWSTR class_name, LPCWSTR window_name,
			DWORD style, const int x, const int y, const int width, const int height,
			const HWND parent, const HMENU menu, const HINSTANCE instance, const LPVOID param)
		{
			auto& s = state();
			wchar_t cls[64]{};
			if (is_game_class_w(class_name, cls, 64))
			{
				style &= ~static_cast<DWORD>(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
					WS_MAXIMIZEBOX | WS_SYSMENU | WS_BORDER | WS_DLGFRAME);
				style |= WS_POPUP;
				ex_style &= ~static_cast<DWORD>(WS_EX_CLIENTEDGE | WS_EX_WINDOWEDGE |
					WS_EX_DLGMODALFRAME | WS_EX_STATICEDGE | WS_EX_APPWINDOW);
			}

			return s.create_window_ex_w_hook.invoke<HWND>(ex_style, class_name, window_name, style,
				x, y, width, height, parent, menu, instance, param);
		}

		HWND WINAPI create_window_ex_a_stub(DWORD ex_style, LPCSTR class_name, LPCSTR window_name,
			DWORD style, const int x, const int y, const int width, const int height,
			const HWND parent, const HMENU menu, const HINSTANCE instance, const LPVOID param)
		{
			auto& s = state();
			char cls[64]{};
			if (is_game_class_a(class_name, cls, 64))
			{
				style &= ~static_cast<DWORD>(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
					WS_MAXIMIZEBOX | WS_SYSMENU | WS_BORDER | WS_DLGFRAME);
				style |= WS_POPUP;
				ex_style &= ~static_cast<DWORD>(WS_EX_CLIENTEDGE | WS_EX_WINDOWEDGE |
					WS_EX_DLGMODALFRAME | WS_EX_STATICEDGE | WS_EX_APPWINDOW);
			}

			return s.create_window_ex_a_hook.invoke<HWND>(ex_style, class_name, window_name, style,
				x, y, width, height, parent, menu, instance, param);
		}

		BOOL WINAPI clip_cursor_stub(const RECT*)
		{
			// free any clip the engine asks for: the real cursor belongs to player 1
			auto& s = state();
			return s.clip_cursor_hook.invoke<BOOL>(static_cast<const RECT*>(nullptr));
		}

		BOOL WINAPI set_cursor_pos_stub(int, int)
		{
			return TRUE; // the engine recentres the mouse every frame in a match
		}

		SHORT WINAPI async_key_state_stub(int)
		{
			return 0; // pad-only instance: player 1's keyboard must not leak in
		}

		// --- install ------------------------------------------------------------

		void hook_export(HMODULE module, const char* name, void* target, utils::hook::detour& detour)
		{
			if (!module)
			{
				return;
			}

			const auto proc = GetProcAddress(module, name);
			if (proc)
			{
				detour.create(reinterpret_cast<void*>(proc), target);
			}
		}

		HMODULE xinput_module()
		{
			HMODULE module = GetModuleHandleW(L"xinput1_3.dll");
			if (!module)
			{
				module = GetModuleHandleW(L"xinput1_4.dll");
			}
			if (!module)
			{
				module = LoadLibraryW(L"xinput1_4.dll");
			}
			if (!module)
			{
				module = LoadLibraryW(L"xinput1_3.dll");
			}

			return module;
		}

		void install_xinput()
		{
			auto& s = state();

			const auto module = xinput_module();
			if (!module)
			{
				console::warn("[ss] xinput not loaded, controller remap unavailable\n");
				return;
			}

			s.real_get_state = reinterpret_cast<get_state_fn>(GetProcAddress(module, MAKEINTRESOURCEA(2)));
			s.real_set_state = reinterpret_cast<set_state_fn>(GetProcAddress(module, MAKEINTRESOURCEA(3)));
			s.real_get_caps = reinterpret_cast<get_caps_fn>(GetProcAddress(module, MAKEINTRESOURCEA(4)));
			s.real_get_battery = reinterpret_cast<get_battery_fn>(GetProcAddress(module, MAKEINTRESOURCEA(7)));
			s.real_get_keystroke = reinterpret_cast<get_keystroke_fn>(GetProcAddress(module, MAKEINTRESOURCEA(8)));

			if (!s.real_get_state)
			{
				console::warn("[ss] XInputGetState not found\n");
				return;
			}

			// query before the entry point is patched (a query through the detour
			// would recurse); this is what the waiting screen and the auto pad
			// assignment use
			if (s.pad >= 0 && !s.fake_pad)
			{
				XINPUT_STATE probe{};
				s.physical_connected = s.real_get_state(static_cast<DWORD>(s.pad), &probe) == ERROR_SUCCESS;
			}

			s.get_state_hook.create(reinterpret_cast<void*>(s.real_get_state), get_state_stub);
			if (s.real_set_state)
			{
				s.set_state_hook.create(reinterpret_cast<void*>(s.real_set_state), set_state_stub);
			}
			if (s.real_get_caps)
			{
				s.get_caps_hook.create(reinterpret_cast<void*>(s.real_get_caps), get_caps_stub);
			}
			if (s.real_get_keystroke)
			{
				s.get_keystroke_hook.create(reinterpret_cast<void*>(s.real_get_keystroke), get_keystroke_stub);
			}
			if (s.real_get_battery)
			{
				s.get_battery_hook.create(reinterpret_cast<void*>(s.real_get_battery), get_battery_stub);
			}

			console::info("[ss] xinput %s: pad %i (connected %i)\n",
				s.block ? "block" : "remap", s.pad, static_cast<int>(s.physical_connected));
		}

		void install_focus(HWND hwnd, HWND owner)
		{
			auto& s = state();
			if (!hwnd || s.focus_hooked)
			{
				return;
			}

			s.hwnd = hwnd;
			s.owner = owner;
			s.unicode_window = IsWindowUnicode(hwnd) != FALSE;

			const auto user32 = GetModuleHandleW(L"user32.dll");
			hook_export(user32, "GetForegroundWindow", reinterpret_cast<void*>(&foreground_stub),
				s.foreground_hook);
			hook_export(user32, "GetActiveWindow", reinterpret_cast<void*>(&active_stub), s.active_hook);
			hook_export(user32, "GetFocus", reinterpret_cast<void*>(&focus_stub), s.focus_hook);
			hook_export(user32, "SetForegroundWindow", reinterpret_cast<void*>(&set_foreground_stub),
				s.set_foreground_hook);

			if (s.neutralize)
			{
				hook_export(user32, "ClipCursor", reinterpret_cast<void*>(&clip_cursor_stub),
					s.clip_cursor_hook);
				hook_export(user32, "SetCursorPos", reinterpret_cast<void*>(&set_cursor_pos_stub),
					s.set_cursor_pos_hook);
				hook_export(user32, "GetAsyncKeyState", reinterpret_cast<void*>(&async_key_state_stub),
					s.async_key_state_hook);
			}

			s.original_proc = s.unicode_window
				? reinterpret_cast<WNDPROC>(SetWindowLongPtrW(hwnd, GWLP_WNDPROC,
					reinterpret_cast<LONG_PTR>(&subclass_proc)))
				: reinterpret_cast<WNDPROC>(SetWindowLongPtrA(hwnd, GWLP_WNDPROC,
					reinterpret_cast<LONG_PTR>(&subclass_proc)));

			if (s.neutralize)
			{
				// never let the window activate itself: the pad instance must not take
				// the focus (and the mouse) away from player 1
				const auto ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
				SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex_style | WS_EX_NOACTIVATE);
			}

			// a window that is never activated never receives WM_ACTIVATE(APP); the
			// engine keeps an internal active flag from those messages, so seed it
			SendMessageW(hwnd, WM_ACTIVATEAPP, TRUE, 0);
			SendMessageW(hwnd, WM_ACTIVATE, MAKEWPARAM(WA_ACTIVE, 0), 0);
			SendMessageW(hwnd, WM_SETFOCUS, 0, 0);

			s.focus_hooked = true;
			console::info("[ss] focus spoof installed on window 0x%p (unicode %i, owner 0x%p)\n", hwnd,
				static_cast<int>(s.unicode_window), owner);
		}
	}

	void install(const int pad, const bool no_xinput, const bool no_focus)
	{
		auto& s = state();
		s.skip_xinput = no_xinput;
		s.skip_focus = no_focus;
		if (s.installed)
		{
			return;
		}

		s.installed = true;
		s.block = false;
		s.neutralize = true;
		s.pad = pad;
		s.fake_pad = utils::flags::has_flag("ss_fake_pad");

		if (!no_xinput)
		{
			install_xinput();
		}
	}

	void install_block(const int pad)
	{
		auto& s = state();
		if (s.installed)
		{
			return;
		}

		s.installed = true;
		s.block = true;
		s.neutralize = false;
		s.pad = pad;
		install_xinput();
	}

	void attach_window(const HWND hwnd)
	{
		if (state().installed && !state().skip_focus)
		{
			install_focus(hwnd, nullptr);
		}
	}

	void install_focus_spoof(const HWND hwnd, const HWND owner)
	{
		install_focus(hwnd, owner);
	}

	void install_window_guard()
	{
		auto& s = state();
		if (s.create_window_ex_w_hook.get_original())
		{
			return;
		}

		const auto user32 = GetModuleHandleW(L"user32.dll");
		hook_export(user32, "CreateWindowExW", reinterpret_cast<void*>(&create_window_ex_w_stub),
			s.create_window_ex_w_hook);
		hook_export(user32, "CreateWindowExA", reinterpret_cast<void*>(&create_window_ex_a_stub),
			s.create_window_ex_a_hook);
	}

	void set_fake_pad(const int index)
	{
		state().fake_index = index;
	}

	void uninstall()
	{
		auto& s = state();
		if (!s.installed)
		{
			return;
		}

		if (s.hwnd && s.original_proc)
		{
			SetWindowLongPtrW(s.hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(s.original_proc));
			if (s.neutralize)
			{
				const auto ex_style = GetWindowLongPtrW(s.hwnd, GWL_EXSTYLE);
				SetWindowLongPtrW(s.hwnd, GWL_EXSTYLE,
					ex_style & ~static_cast<LONG_PTR>(WS_EX_NOACTIVATE));
			}
			s.hwnd = nullptr;
			s.owner = nullptr;
			s.original_proc = nullptr;
			s.focus_hooked = false;
		}

		s.get_state_hook.clear();
		s.set_state_hook.clear();
		s.get_caps_hook.clear();
		s.get_keystroke_hook.clear();
		s.get_battery_hook.clear();
		s.foreground_hook.clear();
		s.active_hook.clear();
		s.focus_hook.clear();
		s.set_foreground_hook.clear();
		s.create_window_ex_w_hook.clear();
		s.create_window_ex_a_hook.clear();
		s.clip_cursor_hook.clear();
		s.set_cursor_pos_hook.clear();
		s.async_key_state_hook.clear();
		s.installed = false;
	}

	std::uint64_t get_state_calls()
	{
		return state().polls.load();
	}

	bool really_focused()
	{
		auto& s = state();
		if (!s.hwnd)
		{
			return false;
		}

		const auto foreground = real_foreground();
		return s.owner ? foreground == s.owner : foreground == s.hwnd;
	}

	HWND real_foreground()
	{
		auto& s = state();
		if (s.focus_hooked && s.foreground_hook.get_original())
		{
			return s.foreground_hook.invoke<HWND>();
		}

		return GetForegroundWindow();
	}

	int connected_pads()
	{
		// before the detours are installed: the entry point is still the real one
		const auto module = xinput_module();
		if (!module)
		{
			return 0;
		}

		const auto get_state = reinterpret_cast<get_state_fn>(GetProcAddress(module, MAKEINTRESOURCEA(2)));
		if (!get_state)
		{
			return 0;
		}

		int mask = 0;
		for (DWORD i = 0; i < XUSER_MAX_COUNT; ++i)
		{
			XINPUT_STATE probe{};
			if (get_state(i, &probe) == ERROR_SUCCESS)
			{
				mask |= 1 << i;
			}
		}

		return mask;
	}

	bool pad_connected()
	{
		return state().physical_connected;
	}
}
