# Splitscreen (two players, one PC)

MWX can run two local players on one machine with no extra software: player 1
hosts a normal private match, player 2 joins over loopback, and the two windows
sit in the top and bottom half of the screen.

It is started from the game itself — no command line, no launcher:

1. Start MWX normally and open the main menu.
2. Choose **SPLITSCREEN** (right above QUIT).
3. The window becomes the top half; player 2's window opens in the bottom half
   with the **PLAYER 2** waiting screen.
4. Player 1 plays as usual (PLAY ONLINE -> PRIVATE MATCH -> start). Player 2
   joins by itself; the waiting screen shows what player 1 is doing.
5. **LEAVE SPLITSCREEN** on player 2 (or closing its window) gives player 1 the
   full window back. Closing player 1 closes both.

## What player 2 gets

| | |
|---|---|
| profile | its own: `players2`, `mwx-logs`, `minidumps` live in `GAME\mwx-ss\p2`, so classes, binds and settings are separate |
| identity | its own GUID/xuid (`-guid p2`), so the server sees two different players |
| input | one controller, and only that controller: the engine sees it as pad 0, every other pad is "not connected" |
| sound | no music and no announcer (like the second player of a real splitscreen); all effects stay on |
| audio device | runs as `mwx-p2.exe` (a hardlink to the same file), so Windows' per-app output can send player 2 to a second headset (see below) |
| screen | waiting screen with CREATE A CLASS, KILLSTREAKS, PERSONALIZATION, CONTROLS and OPTIONS while player 1 sets up; the normal frontend is hidden |
| focus | the window is borderless and never takes the focus away from player 1 |

The waiting screen follows player 1: *in the main menu* (no answer), *setting up
a match* (server up, no map), *joining…*, then the match. After a match it comes
back on its own, so a map rotation keeps both players in the game.

## How it works

Two `mwx.exe` processes, nothing injected:

- Player 1 is the client you started. `SPLITSCREEN` sets `r_fullscreen 0`, calls
  `window <w> <h>` (the same windowed resize HMW's display options use), strips
  the window frame and moves itself into its half. Then it starts player 2 with
  the same executable and the current directory set to `GAME\mwx-ss\p2`.
- That directory is a farm of junctions to the game content (`main`, `zone`,
  `mwx`, `hmw-mod`, `mods`, `raw`, ...) plus a hardlink to `h1_mp64_ship.exe`.
  The engine resolves `players2`, `mwx-logs`, `minidumps` and the crash marker
  relative to the current directory, so player 2 gets a profile of its own with
  no file hook at all.
- Player 2 polls player 1's `getInfo` on `127.0.0.1:<net_port>` every two
  seconds. No answer: player 1 is in the menus. `sv_running 0`: a lobby.
  `sv_running 1`: it connects with the normal server-browser path.
- Player 2's input layer (guest only, in-process detours):
  - `XInputGetState/SetState/GetCapabilities`: the assigned pad appears as index
    0, everything else is `ERROR_DEVICE_NOT_CONNECTED`; rumble follows.
  - the game window is subclassed so `WM_ACTIVATE`/`WM_ACTIVATEAPP` never report
    "inactive" and `WM_KILLFOCUS` is swallowed, and `GetForegroundWindow`,
    `GetActiveWindow`, `GetFocus` return the window itself. Without this the
    engine stops polling the controller entirely (measured: 0 polls/s unfocused,
    ~300/s with the spoof).
  - `ClipCursor`/`SetCursorPos`/`GetAsyncKeyState` are neutralised so the pad
    instance never traps, moves or reacts to player 1's mouse and keyboard.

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
| `mwx_ss_input2` | `pad0` | controller player 2 uses |
| `mwx_ss_role` | `0` | 0 normal, 1 player 1, 2 player 2 (read-only in practice) |
| `mwx_ss_state` | | waiting-screen state (`menu`, `lobby`, `joining`, `ingame`) |
| `mwx_ss_saved_w` / `_h` | `0` | the window size before splitscreen, restored on the next normal start if the game was closed while split |

They live in the normal config, so the layout and the cap survive a restart.

## Hardware and limits

- Two full clients: ~11 GB of private bytes each. 32 GB of RAM is enough, but not
  roomy — close other games. The component refuses to start player 2 when less
  than ~12 GB of commit is available and says so, instead of failing silently.
- Player 1 plays with keyboard and mouse; player 2 with the pad in
  `mwx_ss_input2`. While splitscreen is on, player 1's instance ignores every
  controller, so a button press on player 2's pad never moves player 1's menu.
- Both instances render, so the GPU does the work twice. The frame cap keeps the
  unfocused window from taking everything.
- Player 2 can edit classes, killstreaks and personalization from the waiting
  screen. The lobby menus behind those buttons pick their stats source from
  `Engine.GetOnlineGame()` **in C**, and on a fresh profile that is false, so the
  build fails inside LUI (`lui_common:103`, `operator < is not supported for
  number < nil`). The client therefore sets `onlinegame 1` only for the window in
  which the menu opens, opens it one frame later (the flag takes effect on the
  next frame) and sets it back to 0 as soon as the menu is gone — the frontend
  never runs in the online/matchmaking mode. This is also why the waiting screen
  is closed while the menu is open and re-pushed afterwards.
- PlayStation controllers are out of scope: the engine reads them over raw HID and
  each instance would open every DS4. Xbox/XInput pads are what this supports.

## Troubleshooting

- `mwx-logs\load_times.log` and `mwx-logs\console-errors.log` in
  `GAME\mwx-ss\p2` are player 2's; the `[ss]` lines show the state machine, the
  window placement and the controller poll rate.
- If player 2 does not appear, check that `GAME\mwx-ss\p2\zone` and `main` are
  junctions (`dir /AL`) — deleting that folder is safe, it is rebuilt on the next
  start.
