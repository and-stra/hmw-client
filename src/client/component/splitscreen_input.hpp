#pragma once

// MWX: the input half of splitscreen, for the player whose window is not in the
// foreground (player 2, pad only):
//
//   - XInput: the game only ever sees one controller, at index 0, and that index
//     is the physical device assigned to this instance (or none at all). Rumble
//     follows the remap.
//   - focus: the engine is told it is the active window (window subclass +
//     GetForegroundWindow/GetActiveWindow/GetFocus), so it keeps polling and
//     rendering while player 1 owns the real focus.
//   - cursor: ClipCursor/SetCursorPos/GetAsyncKeyState are neutralised so a
//     pad-only instance never traps or moves player 1's mouse.
namespace splitscreen_input
{
	// pad: -1 hides every controller from the game, >= 0 makes that physical
	// device appear as controller 0. Safe to call once per instance.
	void install(int pad, bool no_xinput = false, bool no_focus = false);

	// attach the focus spoof to the game window (called once the window exists)
	void attach_window(HWND hwnd);

	void uninstall();

	// XInput poll accounting (diagnostics: proves the engine is still polling
	// while the window is unfocused)
	std::uint64_t get_state_calls();

	// true when the game window really owns the OS focus (diagnostics: proves the
	// spoof is needed and that the engine keeps polling while it does not)
	bool really_focused();
}
