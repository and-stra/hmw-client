#pragma once

// MWX: the input half of splitscreen.
//
// Guest (player 2, pad only):
//   - XInput: the game only ever sees one controller, at index 0, and that index
//     is the physical device assigned to this instance (or none at all). Rumble,
//     keystrokes (menu navigation) and battery follow the remap.
//   - focus: the engine is told it is the active window (window subclass +
//     GetForegroundWindow/GetActiveWindow/GetFocus), so it keeps polling and
//     rendering while player 1 owns the real focus.
//   - cursor: ClipCursor/SetCursorPos/GetAsyncKeyState are neutralised so a
//     pad-only instance never traps or moves player 1's mouse.
//
// Host (player 1):
//   - block: one physical pad (player 2's) is hidden without reporting it as
//     disconnected. State is "connected but idle", keystrokes empty, caps
//     generic: the engine neither shows "reconnect controller" nor reacts to
//     player 2's buttons.
//   - single-window mode: the host's game window is a child of our wrapper, so
//     GetForegroundWindow/GetActiveWindow/GetFocus return the wrapper; the
//     spoof maps that back to the game window while the wrapper is foreground
//     and leaves every other foreground window alone (alt-tab still pauses).
namespace splitscreen_input
{
	// guest: pad >= 0 makes that physical device appear as controller 0; -1 = none.
	void install(int pad, bool no_xinput = false, bool no_focus = false);

	// host: hide one physical pad from this instance (connected but idle).
	void install_block(int pad);

	// attach the focus spoof to the game window (called once the window exists)
	void attach_window(HWND hwnd);

	// host, single-window mode: the game window is a child of `owner`
	void install_focus_spoof(HWND hwnd, HWND owner);

	// player 2: create the game window borderless from the start (call from
	// post_start, before the engine creates it), so no frame is ever shown
	void install_window_guard();

	// test only: make the host's instance see a synthetic pad (A toggling) at this
	// physical index; -1 disables it. The blocked pad always wins.
	void set_fake_pad(int index);

	void uninstall();

	// XInput poll accounting (diagnostics: proves the engine is still polling
	// while the window is unfocused)
	std::uint64_t get_state_calls();

	// true when the game window really owns the OS focus (diagnostics: proves the
	// spoof is needed and that the engine keeps polling while it does not)
	bool really_focused();

	// the real foreground window, bypassing the spoof (the wrapper in
	// single-window mode, the desktop otherwise)
	HWND real_foreground();

	// bitmask of pads 0..3 connected right now. Only valid before the detours are
	// installed (used by the host to pick player 2's pad).
	int connected_pads();

	// true when the assigned physical pad was connected when the detours were
	// installed (used by player 2's waiting screen)
	bool pad_connected();
}
