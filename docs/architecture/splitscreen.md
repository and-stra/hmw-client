# Splitscreen (two players, one PC)

MWX can run two local players on one machine with no extra software: player 1
hosts a normal private match, player 2 joins over loopback, and the two game
views sit in the top and bottom half of the screen (or left/right), covering the
whole desktop including the taskbar. By default the desktop shows one window
(one taskbar entry): player 1's window is the top half, player 2's is a borderless
tool window in the bottom half, and a black cover hides the desktop while her
instance is starting. `mwx_ss_window two` gives two ordinary topmost windows.

It is started from the game itself — no command line, no launcher:

1. Start MWX normally and open the main menu.
2. Choose **SPLITSCREEN** (right above QUIT).
3. The window becomes the top half; player 2's window opens in the bottom half
   with the **PLAYER 2** lobby. The halves cover the taskbar too, and
   both windows drop to the normal desktop again when you alt-tab. Until player 2
   is up, her half is a black cover (no desktop, no window frame).
4. Player 1 plays as usual (PLAY ONLINE -> PRIVATE MATCH -> start). Player 2
   joins by itself; the lobby shows what player 1 is doing.
5. **LEAVE SPLITSCREEN** on player 2 (or closing its window) gives player 1 the
   full window back. Closing player 1 closes both.

## What player 2 gets

| | |
|---|---|
| profile | its own: `players2`, `mwx-logs`, `minidumps` live in `GAME\mwx-ss\p2`, so classes, binds and settings are separate |
| identity | its own GUID/xuid (`-guid p2`), so the server sees two different players |
| input | its own controller (pad 1 by default, see `mwx_ss_input2`): the engine sees it as pad 0, and player 1's instance treats player 2's pad as connected but idle |
| sound | no music; announcer lines the host sends (`playlocalannouncersound`) are skipped for player 2 while both are on the same team, so player 1's game is the only voice (a GSC method filter in `splitscreen_sound.cpp`); on opposite teams each hears its own; all effects stay on |
| audio device | runs as `mwx-p2.exe` (a hardlink to the same file), so Windows' per-app output can send player 2 to a second headset (see below) |
| screen | lobby with CREATE A CLASS, KILLSTREAKS, PERSONALIZATION, CONTROLS and OPTIONS while player 1 sets up; the normal frontend is hidden, and it shows which controller player 2 has |
| focus | the window is borderless and never takes the focus away from player 1; it has no splash screen and no console window |

The lobby follows player 1: *in the main menu* (no answer), *setting up
a match* (server up, no map), *joining…*, then the match. After a match it comes
back on its own, so a map rotation keeps both players in the game.

## How it works

Two `mwx.exe` processes, nothing injected:

- Player 1 is the client you started. `SPLITSCREEN` sets `r_fullscreen 0`, calls
  `window <w> <h>` (the same windowed resize HMW's display options use), strips
  the window frame and moves itself into its half. Then it starts player 2 with
  the same executable and the current directory set to `GAME\mwx-ss\p2`.
  The halves are measured from the monitor, not the work area, so they cover the
  taskbar; both windows are topmost while the split has the focus and drop back
  to the normal desktop on alt-tab, so dialogs and other windows can come up.
- By default (`mwx_ss_window single`) player 1's window stays a normal top-level
  window in the top half and player 2's is a borderless tool window in the bottom
  half: no taskbar button and no alt-tab entry for her, so the desktop shows one
  window. A plain black cover window over her half hides the desktop until her
  instance is up. Player 2 is deliberately **not** a child of player 1's window:
  Windows links a parent's and a child's input queues, and a guest that is
  loading a map would then freeze the host's window (measured; the top-level
  design stays responsive). `mwx_ss_window two` gives two ordinary topmost
  windows instead.
- That directory is a farm of junctions to the game content (`main`, `zone`,
  `mwx`, `hmw-mod`, `mods`, `raw`, ...) plus a hardlink to `h1_mp64_ship.exe`.
  The engine resolves `players2`, `mwx-logs`, `minidumps` and the crash marker
  relative to the current directory, so player 2 gets a profile of its own with
  no file hook at all.
- Player 2 polls player 1's `getInfo` on `127.0.0.1:<net_port>` every two
  seconds. No answer: player 1 is in the menus. `sv_running 0`: a lobby.
  `sv_running 1`: it connects with the normal server-browser path.
- Player 2's input layer (guest only, in-process detours):
  - `XInputGetState/SetState/GetCapabilities/GetKeystroke/GetBatteryInformation`:
    the assigned pad appears as index 0, everything else is
    `ERROR_DEVICE_NOT_CONNECTED`; rumble follows. The keystroke path is what the
    menus navigate with, so it is remapped too.
  - the game window is subclassed so `WM_ACTIVATE`/`WM_ACTIVATEAPP` never report
    "inactive" and `WM_KILLFOCUS` is swallowed, and `GetForegroundWindow`,
    `GetActiveWindow`, `GetFocus` return the window itself (the engine's own
    active flag is seeded with one `WM_ACTIVATEAPP`/`WM_ACTIVATE`/`WM_SETFOCUS`).
    Without this the engine stops polling the controller entirely (measured: 0
    polls/s unfocused, ~300/s with the spoof).
  - `ClipCursor`/`SetCursorPos`/`GetAsyncKeyState` are neutralised so the pad
    instance never traps, moves or reacts to player 1's mouse and keyboard.
  - player 2 runs with its own console created hidden and without the splash
    screen, so neither window pops up over player 1 or takes the foreground.
- Player 1's instance hides player 2's pad from its own input (connected but
  idle: no "reconnect controller" message, no button presses leaking into player
  1's menus). Player 1 keeps pad 0; with two pads connected player 2 gets pad 1.
- Controller handover: if pad 0 disconnects while player 2's pad stays, player 1's instance
  reads player 2's pad as its pad 0 and player 2's instance sees it idle, until pad 0 is back
  (both check twice a second inside the GetState hook).

## Audio to a second device

Both instances play through the default device. To give player 2 her own headset,
use Windows' own per-app routing: **Settings -> System -> Sound -> Volume mixer**
(or *App volume and device preferences* on older builds) and set the output for
**MWX P2** to the second device. That list is keyed by executable path, which is
why player 2 runs as `mwx-p2.exe` — a hardlink the client creates next to
`mwx.exe` and re-creates after a build replaces the client. The choice is
remembered by Windows.

## Dvars

| dvar | default | meaning |
|---|---|---|
| `mwx_ss_layout` | `top` | `top` = player 1 above, `side` = player 1 left |
| `mwx_ss_maxfps` | `60` | frame cap per instance (an unfocused window is not vsync-throttled) |
| `mwx_ss_min_commit` | `12` | free commit (GB) required before player 2 starts; `0` disables the check (a system-managed page file grows on demand) |
| `mwx_ss_input2` | `auto` | player 2's controller: `auto` = pad 1 if connected, else pad 0; or `pad0`..`pad3`, `kbm` |
| `mwx_ss_window` | `single` | `single` = one window (player 2 is a borderless tool window + black cover), `two` = two ordinary topmost windows |
| `mwx_ss_pad` | | which controller player 2 has (`1`..`4`, `none`); written by player 2, shown on the lobby |
| `mwx_ss_role` | `0` | 0 normal, 1 player 1, 2 player 2 (read-only in practice) |
| `mwx_ss_state` | | lobby state (`menu`, `lobby`, `joining`, `ingame`) |
| `mwx_ss_saved_w` / `_h` | `0` | the window size before splitscreen, restored on the next normal start if the game was closed while split |

They live in the normal config, so the layout and the cap survive a restart.

## Hardware and limits

- Two full clients: ~11 GB of private bytes each. 32 GB of RAM is enough, but not
  roomy — close other games. The component refuses to start player 2 when less
  than `mwx_ss_min_commit` (12 GB by default) of commit is available and says so,
  instead of failing silently. The warning is topmost, so it is visible over the
  fullscreen game. On a PC with a system-managed page file the file grows on
  demand; lower the dvar (or set it to 0) if you know the machine can take it.
- Player 1 keeps pad 0; player 2 gets the pad in `mwx_ss_input2` (pad 1 by
  default when it is connected). Player 1's instance treats that pad as
  connected but idle, so player 2's buttons never move player 1's menu and the
  game does not show "reconnect controller". If only one pad is connected it
  goes to player 2 and player 1 plays with keyboard and mouse.
- Both instances render, so the GPU does the work twice. The frame cap keeps the
  unfocused window from taking everything.
- Player 2 sits in a real online lobby (`menu_xboxlive`, own button list) since 20 Dec; the
  old lobby and its `onlinegame` trick are gone. `data/mwx/ui_scripts/splitscreen`
  signs in with the same steps as PLAY ONLINE (`forcenosplitscreencontrol`, `xrequirelivesignin`,
  then *wait for online data*: without the last one `UserCanAccessMPLiveMenu` stays at 13 and the
  lobby has no 3D room, player card or stats) and opens the lobby. A 200 ms timer on the LUI
  root brings player 2 back there whenever the main menu shows, and closes the "no controller" popup
  and, after ~1 s, the "Disconnected from server" box when player 1 leaves a match.
- The host passes its `cg_unlockall_*` values to player 2; the guest's own config kept them at 0.
- Player 2's OPTIONS have no ADVANCED VIDEO tab; VIDEO has only FOV and FOV scale (the rest
  would resize or restart the half window).
- PlayStation controllers are out of scope: the engine reads them over raw HID and
  each instance would open every DS4. Xbox/XInput pads are what this supports.

## Troubleshooting

- `mwx-logs\load_times.log` and `mwx-logs\console-errors.log` in
  `GAME\mwx-ss\p2` are player 2's; the `[ss]` lines show the state machine, the
  window placement and the controller poll rate.
- `single` needs no special fallback: player 1 is always a normal top-level
  window. If the black cover cannot be created the split still works; the desktop
  shows in player 2's half until her window is up (`mwx_ss_window two` does the
  same). A guest map load or crash does not freeze or close player 1 (tested).
- If player 2 does not appear, check that `GAME\mwx-ss\p2\zone` and `main` are
  junctions (`dir /AL`) — deleting that folder is safe, it is rebuilt on the next
  start.
