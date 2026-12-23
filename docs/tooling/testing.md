# Game mode tests

MWX has logic tests for the game modes. They run on a dedicated server (no rendering), report
through the debug interface and are collected by the MCP bridge, so a full run needs nothing but
`run_all_tests` (or `tools\test\run-tests.ps1` without the MCP, see below).

```
run_all_tests -> a background job; for every entry in mwx\tests\tests.json:
                   start_server (+map, +set g_gametype, +set mwx_test=<script>, test dvars, -mod)
                   wait for sv_running, spawn the bots
                   follow the event stream: test_action -> run its console command
                                            test_done   -> stop
                   stop_instance
                 -> test_status {job} -> {tests: [...], passed, failed}
```

A run takes ~1.5 min per test (most of it is the map load), so today's 37-test manifest is ~15 min at `-Parallel 4` (~38 min serial).
`run_test` / `run_all_tests` return a job id at once; a single MCP tool call must stay under the
client's request timeout (~60 s), so the result is polled with `test_status`.

## What proves a change (in game > static)

The dump side of a tool can be stale or a placeholder; only the running game (or the workbench for
assets the game loads from a zone we cannot dump) proves a visual change. Use the cheapest check
that actually runs the thing:

| kind of change | what proves it |
|---|---|
| weapon / attachment / camo visual | `tools\weapon-check\weapon-shots.ps1 -Weapon <ref>` sheet (in-game capture, one row per kit/camo) **and** `runtime-tags.ps1` for the tags (`getnumparts` on the model the game loaded) |
| model/tag edit (workbench) | the workbench render + `weapon-shots` after the zone is rebuilt (the game must load the new model: `getweaponmodel` shows the name) |
| asset override (same name as an HMW/MWR asset) | in-game check of the loaded asset (name + zone); a dump or a zone CSV never proves it - a same-name asset does not replace one loaded earlier (`guides/zones.md`) |
| CAC / HUD icon | the in-game CAC grid (weapon list + header), not the render file |
| game mode / party mode | the mode test (`run_test <name>`) and one manual round for the lobby side |
| startup / load time | `start-rate.ps1` with N starts (a single start proves nothing) |
| private match options | the lobby's GAME SETUP page (the recipe the lobby shows), then the match itself |

Known infra flakes: ~5% of cold starts die in Arxan (STAB-16) and a parallel start can hang in the
startup lock; both are retried once by the runners (`start-rate.ps1`, `run-tests.ps1`,
`menu-smoke.ps1`). A test that fails after the retry is a real failure - rerun it alone before
calling it a flake.

## Parallel runs (`-Parallel N`)

`tools\test\run-tests.ps1 -Parallel N` (and `run_all_tests {parallel: N}`) runs up to N dedicated
servers at the same time. Every test keeps its own debug port, its own net port and its own log
file; the per-test result JSONs are merged into the one `test-results-<time>.json` in manifest
order. `-Parallel 1` is the default.

Two processes must **not** run their early startup at the same time: the engine exits the second
one with no console output and no crash dump while the first is still initialising its zones (the
window is ~15 s; a 6 s gap was not enough, a fixed 30 s gap worked most of the time but still
flaked). This is fixed in two places:

- The client serialises its init phase with the named mutex `Local\mwx-startup-lock`
  (`load_timing::acquire_startup_lock`, released on the first main-thread frame, with a 45 s
  watchdog and a 180 s wait timeout). Four clients started in the same second now all reach the
  menu; the measured `---- startup lock acquired after N ms ----` lines show the queue.
- `run-tests.ps1` starts the next parallel worker only after the previous game answers the debug
  RPC (no fixed sleep), and both this runner and `menu-smoke.ps1` retry a silent startup exit once.
- Every parallel child has a hard watchdog (`-ChildTimeoutSec`, default 360 s = startup + the 300 s
  test timeout). A child that never writes its result file is killed with its own game process
  only (by PID, `Stop-Tree`) and reported as `FAIL hung`; the other slots keep running. The parent
  prints at the end which tests needed the silent-startup retry.

The parent also waits for a free net port before each start.

Measured full runs at the time (26 tests, commit `1ca2854e` + the parallel runner; the manifest is 37 tests since the 7 Dec cleanup, QUEUE-20 part 8):

| N | wall time | green | notes |
|---|---|---|---|
| 1 | 38:04 | 24/26 | `srescue` hit net port 27036 (Steam holds it); `survival` known (pre-B5) |
| 4 | **15:10** | 24/26 | same two: `srescue` port 27036, `survival` known |

N=4 is the default: 2.5x faster with the identical result. `-Parallel 1` stays available for
load-time-sensitive runs. The net-port picker skips ports that another program owns (Steam's
27036), so a fixed conflict cannot fail a test.

## Writing a test

A test is a GSC script in `data/mwx/tests/<name>.gsc` with a `main()` function:

```gsc
#include mwx\tests\_test;

main()
{
    test_step("what is being checked");

    test_assert(condition, "name", expected, actual);

    test_done(1);   // 1 = the test finished, not "everything passed"
}
```

`_test.gsc` provides:

| function | effect |
|---|---|
| `test_step(name)` | marks a step (event `test_step`) |
| `test_assert(condition, name, expected, actual)` | one check (event `test_assert`, `ok` = condition) |
| `test_done(ok)` | ends the test (event `test_done`) |
| `test_command("spawnBot 1")` | asks the runner to run a console command on the server (event `test_action`); used for a late joiner, a map change, ... |
| `test_has_perk(player, perk)` | `player.perks[perk]` as 0/1 |
| `test_kill(victim, attacker, weapon)` | `dodamage` with the attacker as the third argument (see "Damage in tests") |
| `test_wait_players(count, timeout)` | waits until `count` players are spawned on a team |
| `test_alive_on_team(team)` | living players of a team |
| `test_player_names()` / `test_find_new_player(names, team)` | late joiner detection |
| `mwx_test_escape(text)` | escapes text for the JSON the events carry |

The bridge builds the summary from the events: `passed` / `failed` counts, the `failures` list with
name, expected and actual, `steps`, `script_errors` (any GSC error the server printed during the
run) and `duration_s` (between `test_started` and `test_done`).

Rules:

- Never let `main()` block: it runs as a thread, `wait` is fine, but a test must always reach
  `test_done` (use bounded `while (waited < N)` loops).
- GSC has no ternary operator, no `local`, no `{}` blocks, no `;` at the end of statements that
  are not assignments. Strings are double quoted; `getsubstr(s, start, end)` has an exclusive end.
- Test scripts are only loaded when `mwx_test=<script>` is set: in that case
  `gsc::load_gametype_script_stub` also loads `mwx/tests/<script>` with the normal script pass and
  its `main()` runs via `load_main_handles()`. Nothing of this happens in a normal game.
- `run_test`/`run_all_tests` put the map on the server command line (`+map`): a `map` command
  issued after boot is not used by the tests (it crashes a dedicated server in this build).
- A test checks `isdefined(level.something)` only where 0 and undefined differ: `onstartgametype`
  initializes most counters with 0, so `!isdefined(x)` never fires for them. Compare the value.

## The manifest (`data/mwx/tests/tests.json`)

```json
[
  {
    "name": "infect",
    "script": "infect",
    "gametype": "infect",
    "map": "mp_shipment",
    "mod": "mods/sticksandstones",
    "timeout_s": 300,
    "dvars": { "scr_infect_timelimit": "2", "mwx_test_bots": 4 }
  }
]
```

| field | meaning |
|---|---|
| `name` | test id for `run_test {name}` (unique) |
| `script` | script in `mwx/tests/` to run (default: `name`) |
| `map` | map to load (default `mp_shipment`: small and flat, bots meet and kill fast) |
| `gametype` | `g_gametype` for the run |
| `mod` | optional `-mod` (e.g. `mods/sticksandstones`) |
| `dvars` | extra dvars (also `mwx_test_bots`, the number of bots to spawn) |
| `timeout_s` | how long the bridge waits for `test_done` |
| `listen` | `true` = run on a client that hosts (listen server) instead of a dedicated server |

Party modes run as their virtual gametype (`gametype: "slasher"`, `"rpg"`), not as
`war` + `scr_game_hodgepodgeMode`: `gamemodes.cpp` translates the ref to `war` + the hodgepodge dvar
at script load and resets the dvar for every other gametype, so a `+set scr_game_hodgepodgeMode 2`
next to `g_gametype war` is reset to 0 again (the slasher test hung on that).

The extra runs (`infect_rust`, `war_rust`, `war_terrace`) reuse the scripts on other maps: HMW
usermap loading (`mp_rust`) and an AW map port (`mp_terrace`, factions + helicopter).

Objective modes (`sd`, `dom`, `dz`) check that the objective entities spawn; they use `mp_crash`
because their objectives are map-placed.

The per-gun weapon tests (`mwr_h1_*`, `mwr_h2_*`, `hmw_*`, `z4_*`, 29 entries on the `mwr_weapon`
script) were removed (Q20 part 8): each started a full client+server only to assert "clip > 0", and
the three `mwr_variants_*` groups assert the same for every gun of the port in one match. A new gun
goes into the group list of `data\mwx\tests\mwr_variants.gsc`, not into the manifest.

`listen: true` is used for AW ported maps: `mp_terrace` loads on a client but not on a dedicated
server (the DS hangs during the map load, see the report).

### Round ends

`war.gsc`/`objective.gsc` end the round through the gametype's own path
(`maps\mp\gametypes\_gamelogic::endgame`) instead of waiting for a time limit, so a test takes
~85 s instead of several minutes. The real end path is still what runs. The same is done for
endings that depend on the clock: `infect_time` calls the gametype's `ontimelimit` handler because
`infect.gsc` extends `scr_infect_timelimit` dynamically while the match runs, so a one minute
`+set` would not end it.

### Damage in tests

`dodamage(damage, point, attacker, inflictor, mod, weapon)` is the form HMW's own scripts use
(`maps\mp\gametypes\_weapons.gsc`, `_hodgepodge_ph.gsc`): the **third** argument is the attacker.
`test_kill(victim, attacker, weapon)` wraps it, so a test can produce a real "killed by player X"
death (kill feed, team change, scavenger bag, bankrupt, ...) instead of a world suicide.

An earlier note in this file claimed only the 2 argument form works - that came from passing the
attacker as the second argument (the point), which makes the engine credit the world. Without an
attacker the gametypes treat the death as a suicide.

## Tools

| Tool | Arguments | Result |
|---|---|---|
| `list_tests` | – | the names from `tests.json` |
| `run_test` | `name` | starts a job: `{job, name, state, hint}` |
| `run_all_tests` | `name` (optional) | starts a job for every test (or one) |
| `test_status` | `job` (optional) | `{jobs: [{job, name, state, elapsed_ms, result}]}`, newest first |
| `cancel_test` | `job` | stops the running job's server |

Weapon ports have one more gate than the suite: **full attachment support** - an in-game sheet of
every attachment of the class plus the runtime tags of the model the game draws (`_wet_camo`
included). The rule and the two proofs are in
[weapons.md](../subsystems/weapons/adding.md#6b-porting-rule-full-attachment-support-user-7-dec-2026).

A single test result: `{test, script, map, gametype, mod, passed, failed, failures, steps,
script_errors, done, kills, kill_weapons, duration_s, total_s}`. `kills` / `kill_weapons` come from
the event stream (the weapons the match was actually fought with).

Only one test job runs at a time (a second `run_test` answers with an error): two game instances on
one PC block each other's map load.

## Without the MCP

`tools\test\run-tests.ps1` does the same through the debug HTTP interface (start the server with
`Start-Process`, poll `/rpc`, collect the events, stop it) and writes `test-results-<time>.json`.
It is the fallback when the MCP bridge is not connected, and it is what the Windows regression
check uses.

## Two clients on one PC (identity)

Every process derived its identity from the machine (`auth::get_key_entropy()`: SMBIOS UUID, HW
profile GUID, DPAPI blob, C: serial), so a second client was the same player: same GUID, same
default `net_port` 27017, and the server disconnected the first join.

- `-guid <seed>` is appended to the key entropy (`auth.cpp`), so the key hash, the GUID
  (`auth::get_guid()`) and the SteamID/xuid (`steam::SteamUser()->GetSteamID()`, which calls
  `get_guid()`) all change. `mcp.cpp` `start_client` gives every client its own `net_port`
  (27030 + index, e.g. 27030, 27031, ... — a range no dedicated server uses, those are
  27016 + n; client debug ports stop at 27107, dedicated start at 27108) and passes
  `-guid client-<debug port>` to the 2nd and later clients; the first client and a normal
  start keep `43cc7df72ccf7d58`. An explicit `port` below 27099 gets neither.
- The console shows the proof at startup: `auth: guid seed '<seed>' -> <hash>` (read it with
  `console_log`).
- Verified 2026-11-30 (old net_port scheme): server `+map_rotate`, client 1 `net_port 27017` -> `43cc7df72ccf7d58`,
  client 2 `-guid client-27100 net_port 27018` -> `4a73d528ea3a8f95`; both stayed connected
  (60 s+, `in_game` true) and the server's `join` events carried two distinct ids. Note: the
  `players` RPC has no GUID field — the join events (from `games_mp.log`, `J;<xuid>;<num>;<name>`)
  are the place to look.

## Menu smoke test

`tools\test\menu-smoke.ps1` drives a **client** through the private match menus over the debug RPC:
main menu -> PLAY ONLINE -> PRIVATE MATCH -> GAME SETUP -> MODE -> every Party mode and
Domination/Team Deathmatch -> START (checks `g_gametype`, `ui_gametype`/loading screen name,
`mwx_gamemode`) -> back to the lobby -> START again -> main menu -> PLAY ONLINE -> MODS menu
open/close. A crash, a new file in `minidumps\`, a Lua error or a wrong mode fails it.

```
powershell -File tools\test\menu-smoke.ps1 -Runs 5        # the release check
powershell -File tools\test\menu-smoke.ps1 -Runs 1 -Quick -Modes ph,dom   # quick pass
```

It starts a fresh client per run (debug ports 27201+), so it does not use `tests.json` servers.

**After a profile reset the EULA is not accepted**: the main menu draws the license dialog over
PLAY ONLINE, so every run fails "PLAY ONLINE did not open menu_xboxlive" and no Lua error is logged.
Click `accept_button` once (debug RPC `ui_click {id: "accept_button"}`) in a client, then re-run.
9 Dec: this was mistaken for a regression - the pre-change build failed the same way.

## Startup reliability (`start-rate.ps1`)

`tools\test\start-rate.ps1` starts `mwx.exe` N times (optionally `-Parallel 4`) and classifies each
start as `clean`, `crash` (a `STAB-16`/`execute fault at 0x0` line whose thread matches the start's
`==== MWX start (client pid N thread T) ====` header), `silent` (exited with no log line) or `hang`.
A crashed child that still holds `Local\mwx-startup-lock` is killed 30 s after its crash line.

```
powershell -File tools\test\start-rate.ps1 -Exe mwx.exe -Runs 40 -Parallel 4 -Label q19-A
powershell -File tools\test\start-rate.ps1 -Exe mwx.exe -Runs 40 -Parallel 4 -Label q19-B -ExtraArgs "-boost-startup"
powershell -File tools\test\start-rate.ps1 -Exe mwx.exe -Runs 40 -Parallel 4 -Label q19-C -ExtraArgs "-boost-startup-thread"
```

`-boost-startup` raises the process to ABOVE_NORMAL from the first hook until the main menu (then
back to NORMAL); `-boost-startup-thread` also sets the main thread to HIGHEST for that window (logged
as `---- startup boost: ... ----`). They are measurement switches, not defaults.

## Class menu (CAC) checks

The class menu is driven over the debug RPC (`ui_click`, `ui_snapshot`, `lua_eval`), never with
`sv_cheats` + `give`: in a listen host `sv_cheats` is registered with `DVAR_FLAG_READ` and cannot
be set, and `give` refuses with "Cheats are not enabled on this server". To give a weapon in a
test, use the test dvar/script path (`aw_crossbow`) or pick it in the class menu.

A saved class can be read back without the UI: `Engine.GetPlayerData(0,
CoD.GetStatsGroupForGameMode(), "customClasses", <slot>, "weaponSetups", 0, "weapon")` from
`lua_eval`; `Engine.SetPlayerData` with the same path writes it and returns false when the
weapon name is not a member of the playerdata `Weapon` DDL enum (that is the "picking does
nothing" failure). `rpc ddl_dump` dumps that enum; `rpc ddl_extend` adds the ported names
(see docs/history/aw-plan.md).

## Shortening timers

The mode scripts register their dvars (`scr_<mode>_scorelimit`, `scr_<mode>_timelimit`, ...) and
the test can set them in `dvars`. Values the script hard-codes as `#define` (e.g. the 15 s
first-infected countdown in `infect.gsc`) can only be shortened by changing that define.

`timescale` is deliberately **not** used: it speeds the whole simulation (physics, bot AI, network
snapshots) and makes raw numbers (move speed, distances) meaningless. Instead a test shortens the
match dvars, calls the gametype's end handler (`_gamelogic::endgame`, `[[level.ontimelimit]]`) where
the clock itself is the thing under test, or sets a state field to its last step (cranked:
`cranked_end_time = gettime() + 300` instead of waiting 30 s).

## Test list

| test | script | map | gametype | what it checks |
|---|---|---|---|---|
| mwr_variants_primary | mwr_variants | mp_crash | war | every MWR stock DLC + CoD4 gun (19 refs): every attachment singly and the first/last camo build a valid weapon, clip > 0 |
| mwr_variants_hmwdlc | mwr_variants | mp_crash | war | the HMW DLC guns (18 refs, incl. the M4): same check |
| mwr_variants_melee | mwr_variants | mp_crash | war | every ported melee weapon (22 refs) |
| aw_crossbow | aw_crossbow | mp_crash | war | the same body for the crossbow (explosive bolt, zoom) |
| infect | infect | mp_shipment | infect | first infected, both loadouts, infection, team counts, late joiner, scavenger bag, no killstreaks, survivors eliminated -> axis wins |
| infect_time | infect | mp_shipment | infect | time limit with survivors alive -> allies win |
| war | war | mp_shipment | war | spawn state, a kill, normal end |
| dm | war | mp_shipment | dm | free-for-all smoke |
| sd / dom / dz | objective | mp_crash | sd / dom / dz | objectives exist + normal end |
| slasher | slasher | mp_shipment | slasher | one life, one slasher, survivor bots may fire, last survivor gets the powers, all survivors dead |
| rpg | rpg | mp_shipment | rpg | RPG only, ammo refill |
| oic | oic | mp_shipment | oic | revolver with 1 round, +1 round per kill, 3 lives, last alive wins |
| aon | aon | mp_shipment | aon | empty USP + throwing knife + 3 perks, 20 kills, never-died bonus |
| cranked | cranked | mp_shipment | cranked | kill makes cranked, 30 s timer, resets and double team score, explosion = suicide without score loss |
| sas | sas | mp_shipment | sas (+mod) | crossbow/hatchet/throwing knife, throwing knife kill and suicide bankrupt |
| infect_rust / war_rust | infect / war | mp_rust | infect / war | HMW usermap loading |
| war_terrace | war | mp_terrace | war | AW port (factions, helicopter) |
| gridiron | gridiron | mp_afghan | gridiron | ball, goals, carry/throw/reset, scoring |
| gridiron_bots | gridiron_bots | mp_afghan | gridiron | a bot takes the ball and a team scores without the test touching it |
| gunfight | gunfight | mp_rust | gunfight | one shared loadout, one life, no respawn, the overtime flag |
| gunfight_bots | gunfight_bots | mp_rust | gunfight | every bot carries the shared loadout and a bot kills a bot (8 bots, 5 min round) |
| hunted | hunted | mp_dome | hunted | start pistol without reserve ammo, crate weapon with one magazine, kill scores |
| hunted_bots | hunted_bots | mp_dome | hunted | the drop timer's crate, and a bot walks to it and takes the weapon |
| hp_waw | hp_waw | mp_waw_castle | hp | `level.all_hp_zones` from the map's HQ radios, radios kept + tagged + paired |
| koth_waw | koth_waw | mp_waw_castle | koth | koth's radios survive the gameobject cleanup, tagged, each with its trigger |

The four `*_bots` rows are the mode gates: the mode's own bot logic has to produce the result, the
test never moves a player and never kills anyone (DAY-MODES, 23 Dec 2026).

## First full run

See `<archive>\mwx-debug\autonomous\report.md` (`paths.json` → `archive`, `HMW_ARCHIVE_DIR`) for the results of the first full run and
for the bugs it found.

### gsc_eval limits

gsc_eval compiles the code as a standalone script (mwx/tests/_eval_N). A bare function
call as a statement must resolve at link time, so:

- 
eturn <expr>; is the way to read a value (the wrapper turns it into mwx_result(<expr>)).
- println is not a builtin in that context ("couldn't resolve builtin method id"); use
  print/iprintln only in real scripts, not in eval code.
- Helper functions from the game's common scripts (common_scripts\utility::...) fail to link
  ("unknown function"); call only functions of the loaded gametype scripts, or pass literal
  values (e.g. the stats group as a number).
- Do not call _persistence::writebufferedstats() from eval code: it stalled the test client
  (main thread busy, debug port stopped answering).

## Game-run tools

Scripts in `tools\test\` that start the real client. All use the debug RPC (127.0.0.1:27099 and up) and stay on F:. Do not run two at once on the same ports; two game processes must not start at the same time (`AGENTS.md`).

| script | what it does |
|---|---|
| `mode-run.ps1` | one private-match run of one map + gametype; the worker of the e2e checker |
| `e2e-map.ps1` | the end-to-end check of one ported map (checks a-e), see [../subsystems/ports/common.md](../subsystems/ports/common.md) |
| `e2e-all.ps1` | `e2e-map.ps1` over several maps (`-Maps`, `-Lanes`, `-Deadline`, writes the AW-FINISH matrix) |
| `cac-smoke.ps1` | picks every ported weapon in Create-a-Class and reads the saved class back |
| `start-rate.ps1` | cold-start reliability of one build |
| `streaks.ps1` | gives the player every killstreak and uses it, see below |
| `material-check.py`, `smodel-check.py`, `image-check.py` | read a running match: materials without a texture their shader needs (crash), static models that fell back to the default model, images that are a 1x1 stand-in (red or flat squares). `--port N` |
| `run-tests.ps1` | the mode tests of `tests.json` through the RPC, no MCP |

### mode-run.ps1

`powershell -File tools\test\mode-run.ps1 -Map mp_greenband -Gametype war -Bots 6 -Spawn -StayS 45`
Starts a test-mode client, goes through the private-match lobby, sets map and gametype, waits in game, adds bots, spawns the player and stays N seconds (the crash gate).
- `-Map`, `-Gametype`, `-Bots` (default 0), `-Spawn` (spawn the player), `-StayS` (seconds in game), `-LoadTimeoutS` (240).
- `-MoveCheck`: two `players` samples `-MoveWaitS` (10) apart give bots that moved and the bot score.
- `-ShotDir` with `-ShotEveryS` (3): screenshots during the stay. Also `-Eval`/`-EvalFile`/`-LateEval` (gsc_eval before/after), `-UseStreaks`, `-Out` (full JSON), `-MissingLogOut`, `-ConsoleOut`, `-PlayersOut`, `-NoQuit`, `-Port`/`-NetPort`.
- Last stdout line is a one-line JSON summary: `map`, `gametype`, `in_game`, `stayed_s`, `died`, `crash_dump`, `new_dumps` (every minidump that appeared during the run, commit de1a0c05), `bots`, `moved_bots`, `bot_score`, `bot_kills`, `level`, `missing` (count of missing-asset lines), `errors`, `evals`.

- `rules` (18 Dec): time limit, score limit and lives of the match. The script picks the mode through the menu's own `LoadGameTypeRecipe`; before that every mode ran on Team Deathmatch's rules, so older objective results prove less.

### streaks.ps1

Gives the host (100,000 health) all 13 streaks one after the other and presses the keys a player would. `triggered` counts a streak only when it left the player's list. One second try, written to `notes` (a helicopter waits for free airspace); `problems` names streaks that were never used or a remote view that did not end. The e2e gate wants 13 of 13.

### e2e-map.ps1 and e2e-all.ps1

`powershell -File tools\test\e2e-map.ps1 -Map mp_dam` (every mode of the arena), `-CoreModes`, `-Modes war,koth`, `-SkipStreaks`, `-StayS 45`, `-ObjectiveS 180`, `-Bots 6`, `-NotRun` (write a "not run" row), `-RowOnly` (rebuild the row from earlier JSONs).
- Output `work\awfinish\e2e\<map>.json`, one row in `F:\hmw-workspace\reports\AW-FINISH-matrix.md`, shots in `reports\shots\awfinish`.
- A crash fails that mode's row and the run goes on.

### cac-smoke.ps1

`powershell -File tools\test\cac-smoke.ps1 [-Port 27260] [-Limit N] [-Skip N] [-KeepOpen] [-NoShots]`
- The weapon list is `tools\test\gen_cac_manifest.py` (every row we add to `mp/customweapons.csv`). Per weapon: open Primary/Secondary, switch tab, click the row by position, compare the stored class value with the ref. Then one HMW weapon preview, attachments and camo screens, and a console scan for Lua errors.
- `cac-smoke-all.ps1 -Slice 8` runs it in slices with a fresh client each: the CAC LUI errors after about 12 list rebuilds in one session.
- Also `-ExternalShots` (window capture from outside, the in-game readback crashed the driver), `-Exe` to test another build.

### start-rate.ps1

`start-rate.ps1 -Exe mwx.exe -Runs 40 [-Parallel 4] [-ExtraArgs "..."] [-Label x] [-NoRpc]` - details in "Startup reliability" above. Refuses to start when free commit is under 15 GB. Prints `SUMMARY <label>: runs clean crash silent hang exit restarted avg` and writes `start-rate-<label>-<time>.json` next to the script.

### run-tests.ps1

`.\run-tests.ps1 [-Name <test>|all] [-Match <regex>] [-Parallel 4] [-KeepServer] [-Exe <build>]`. One dedicated server per test (own debug and net port); `-Parallel N` splits over N child runners with `-ChildTimeoutSec` 360. Writes `test-results-<time>.json` next to the script. T1 weapon tests: `-Match "^(mwr_|hmw_)"`.

### Test tiers

From `F:\hmw-workspace\docs\workflow\workflow.md` ("How much to test"):
- T0 targeted (default, per fix): build and deploy, then only the tests that cover the change (1-3). Add MenuSmoke only for startup, menu, UI or LUI changes.
- T1 quick (end of a queue, if client code changed): one test per area (`war`, `sd`, `infect`, `ph`, `mwr_variants_primary`, `mwr_melee`) plus MenuSmoke.
- T2 full (only as the gate of a merge into `mwx`, or for shared code such as the scheduler, renderer hooks, network, script loader or weapon tables): `-Parallel 4` plus MenuSmoke, failures rerun alone up to 2x. Never two full suites back to back.
- open: `tools\test` collects hundreds of `test-results-*.json` and `start-rate-*.json` files from past runs; archive them (move, not delete).
