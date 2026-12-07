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

		struct input_state
		{
			bool installed = false;
			int pad = -1;
			bool skip_xinput = false;
			bool skip_focus = false;

			HWND hwnd = nullptr;
			WNDPROC original_proc = nullptr;
			bool unicode_window = true;
			bool focus_hooked = false;
			HWND real_foreground = nullptr;

			std::atomic<std::uint64_t> polls{0};

			get_state_fn real_get_state = nullptr;
			set_state_fn real_set_state = nullptr;
			get_caps_fn real_get_caps = nullptr;

			utils::hook::detour get_state_hook;
			utils::hook::detour set_state_hook;
			utils::hook::detour get_caps_hook;

			utils::hook::detour foreground_hook;
			utils::hook::detour active_hook;
			utils::hook::detour focus_hook;
			utils::hook::detour clip_cursor_hook;
			utils::hook::detour set_cursor_pos_hook;
			utils::hook::detour async_key_state_hook;

			// -ss_fake_pad: report a connected pad whose A button toggles every two
			// seconds, so an automated run can prove the engine still reads and acts
			// on controller input while the window is unfocused.
			bool fake_pad = false;
		};

		input_state& state()
		{
			static input_state instance{};
			return instance;
		}

		// --- XInput -------------------------------------------------------------

		DWORD WINAPI get_state_stub(const DWORD index, XINPUT_STATE* out)
		{
			auto& s = state();
			s.polls.fetch_add(1);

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

			// the trampoline, never the patched entry point (that would recurse)
			if (!s.real_get_state) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.get_state_hook.invoke<DWORD>(s.pad, out);
		}

		DWORD WINAPI set_state_stub(const DWORD index, XINPUT_VIBRATION* vibration)
		{
			auto& s = state();
			if (s.pad < 0 || index != 0)
			{
				return ERROR_DEVICE_NOT_CONNECTED;
			}

			if (s.fake_pad)
			{
				return ERROR_SUCCESS;
			}

			if (!s.real_set_state) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.set_state_hook.invoke<DWORD>(s.pad, vibration);
		}

		DWORD WINAPI get_caps_stub(const DWORD index, const DWORD flags, XINPUT_CAPABILITIES* caps)
		{
			auto& s = state();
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

				XINPUT_CAPABILITIES fake{};
				fake.Type = XINPUT_DEVTYPE_GAMEPAD;
				fake.SubType = XINPUT_DEVSUBTYPE_GAMEPAD;
				fake.Gamepad.wButtons = 0xF3FF;
				fake.Gamepad.bLeftTrigger = 0xFF;
				fake.Gamepad.bRightTrigger = 0xFF;
				fake.Gamepad.sThumbLX = 0x7FFF;
				fake.Gamepad.sThumbLY = 0x7FFF;
				fake.Gamepad.sThumbRX = 0x7FFF;
				fake.Gamepad.sThumbRY = 0x7FFF;
				*caps = fake;
				return ERROR_SUCCESS;
			}

			if (!s.real_get_caps) { return ERROR_DEVICE_NOT_CONNECTED; }
			return s.get_caps_hook.invoke<DWORD>(s.pad, flags, caps);
		}

		// --- focus --------------------------------------------------------------

		LRESULT CALLBACK subclass_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
		{
			auto& s = state();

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
			s.real_foreground = s.foreground_hook.invoke<HWND>();
			return s.hwnd;
		}

		HWND WINAPI active_stub()
		{
			return state().hwnd;
		}

		HWND WINAPI focus_stub()
		{
			return state().hwnd;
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

		void install_xinput()
		{
			auto& s = state();

			HMODULE module = GetModuleHandleW(L"xinput1_3.dll");
			if (!module)
			{
				module = GetModuleHandleW(L"xinput1_4.dll");
			}
			if (!module)
			{
				console::warn("[ss] xinput not loaded, controller remap unavailable\n");
				return;
			}

			s.real_get_state = reinterpret_cast<get_state_fn>(GetProcAddress(module, MAKEINTRESOURCEA(2)));
			s.real_set_state = reinterpret_cast<set_state_fn>(GetProcAddress(module, MAKEINTRESOURCEA(3)));
			s.real_get_caps = reinterpret_cast<get_caps_fn>(GetProcAddress(module, MAKEINTRESOURCEA(4)));

			if (!s.real_get_state)
			{
				console::warn("[ss] XInputGetState not found\n");
				return;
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

			console::info("[ss] xinput remap: engine sees pad %i at index 0\n", s.pad);
		}

		void install_focus(HWND hwnd)
		{
			auto& s = state();
			if (!hwnd || s.focus_hooked)
			{
				return;
			}

			s.hwnd = hwnd;
			s.unicode_window = IsWindowUnicode(hwnd) != FALSE;

			const auto user32 = GetModuleHandleW(L"user32.dll");
			hook_export(user32, "GetForegroundWindow", reinterpret_cast<void*>(&foreground_stub),
				s.foreground_hook);
			hook_export(user32, "GetActiveWindow", reinterpret_cast<void*>(&active_stub), s.active_hook);
			hook_export(user32, "GetFocus", reinterpret_cast<void*>(&focus_stub), s.focus_hook);
			hook_export(user32, "ClipCursor", reinterpret_cast<void*>(&clip_cursor_stub), s.clip_cursor_hook);
			hook_export(user32, "SetCursorPos", reinterpret_cast<void*>(&set_cursor_pos_stub),
				s.set_cursor_pos_hook);
			hook_export(user32, "GetAsyncKeyState", reinterpret_cast<void*>(&async_key_state_stub),
				s.async_key_state_hook);

			s.original_proc = s.unicode_window
				? reinterpret_cast<WNDPROC>(SetWindowLongPtrW(hwnd, GWLP_WNDPROC,
					reinterpret_cast<LONG_PTR>(&subclass_proc)))
				: reinterpret_cast<WNDPROC>(SetWindowLongPtrA(hwnd, GWLP_WNDPROC,
					reinterpret_cast<LONG_PTR>(&subclass_proc)));

			// never let the window activate itself: the pad instance must not take
			// the focus (and the mouse) away from player 1
			const auto ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
			SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex_style | WS_EX_NOACTIVATE);

			s.focus_hooked = true;
			console::info("[ss] focus spoof installed on window 0x%p (unicode %i)\n", hwnd,
				static_cast<int>(s.unicode_window));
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
		s.pad = pad;
		s.fake_pad = utils::flags::has_flag("ss_fake_pad");

		if (!no_xinput)
		{
			install_xinput();
		}
	}

	void attach_window(const HWND hwnd)
	{
		if (state().installed && !state().skip_focus)
		{
			install_focus(hwnd);
		}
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
			const auto ex_style = GetWindowLongPtrW(s.hwnd, GWL_EXSTYLE);
			SetWindowLongPtrW(s.hwnd, GWL_EXSTYLE, ex_style & ~static_cast<LONG_PTR>(WS_EX_NOACTIVATE));
			s.hwnd = nullptr;
			s.original_proc = nullptr;
			s.focus_hooked = false;
		}

		s.get_state_hook.clear();
		s.set_state_hook.clear();
		s.get_caps_hook.clear();
		s.foreground_hook.clear();
		s.active_hook.clear();
		s.focus_hook.clear();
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
		return s.hwnd != nullptr && s.real_foreground == s.hwnd;
	}
}
