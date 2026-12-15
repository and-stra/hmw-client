# AGENTS.md

HMW client (`mwx.exe`): a LAN-only fork of the HorizonMW client (H1 / Call of Duty:
Modern Warfare Remastered), based on the last open-source HMW code (Oct 2024). No master server,
accounts or anti-cheat. Build, test and git rules for the worker are in
`F:\hmw-workspace\opencode\AGENTS.md`; this file is the project knowledge.

## Layout

| path | what |
|---|---|
| `src/client/component/lan.cpp` | LAN discovery: UDP `getInfo` broadcast on 27016–27030 (+ `mwx_servers` dvar) |
| `src/client/component/server_list.cpp`, `party.cpp` | server browser/connect via `lan`, no HTTP/master |
| `src/client/component/load_timing.cpp` | `mwx-logs\load_times.log`; startup mutex `Local\mwx-startup-lock` |
| `src/client/component/debug_server.cpp` | debug HTTP interface 127.0.0.1:27099 / 27098 |
| `src/client/mcp.cpp` | `mwx.exe -mcp` MCP server ([docs/tooling/mcp.md](docs/tooling/mcp.md)) |
| `src/client/repack.cpp` | `mwx.exe -repack all|usermaps|everything|<zone>`: zlib zones → LZ4 (`-repack-restore` undoes) |
| `data/mwx/` | deployed to `GAME\mwx\`; its `ui_scripts\` load after HMW's zone ui_scripts |
| `data/mwx/tests/` | game-mode tests: `<name>.gsc` + entry in `tests.json` |
| `docs/backlog.md` | the only todo list; docs index `docs/README.md` |

## Engine rules (hard-won, do not relearn)

- String dvars can't be registered in `post_unpack` (crash `MT_AllocIndex ... script string`);
  register them in `scheduler::once(..., scheduler::pipeline::main)`.
- HMW notifies **`applyloadout`** (lower case); H1 scripts (`handleprop`, `givecustomloadout`) wait
  for **`applyLoadout`**. GSC notifies are case-sensitive.
- H1's hodgepodge writes `scr_war_*`, `war.gsc` reads `scr_<level.gametype>_*`. Party modes need their
  own prefix, seeded before the map load (a `g_gametype` change is too late); every global dvar
  they change (`scr_player_healthregen`, `scr_game_hardpoints`, `scr_game_mmUavTime`,
  `g_oldschool`) is saved on first change and restored in `reset_mode_dvars`.
- Perk slots are MW2's (perk1–3 + equipment). Extra perks: `giveperk(perk, 0)` **after** spawn;
  the class table does not carry them. Reference: [docs/subsystems/weapons/hmw-reference.md](docs/subsystems/weapons/hmw-reference.md).
- Two game processes must not start up at the same time (the second exits silently); the client
  serialises startup with the mutex above, and the runners retry a silent exit once.
- A running `mwx.exe` can't be overwritten but can be renamed (`mwx-prev-*.exe`); the build does that.
- Game files are CRLF (`core.autocrlf=true`); keep line endings.

## Never

- Overwrite or modify `hmw-mod.exe` (official v1.6.7 client) or HMW's zones.
- Change game files or `.ff`/`.pak` without a backup; never delete (move to
  `F:\archive\<YYYY-MM-DD>_<topic>\<origin>\<path>` and add a row to `F:\archive\README.md`).

## Testing

- MCP tools: `start_client`, `start_server`, `wait_for`, `players`, `events`, `screenshot`,
  `ui_snapshot`/`ui_click`, `gsc_eval`, `run_test`, `run_all_tests`, `test_status`, `load_times`,
  `console_log`. One MCP call must stay under ~60 s: `run_test`/`run_all_tests` return a job
  (poll `test_status`), `wait_for` returns `still_waiting` after 45 s.
- Without the MCP: `F:\hmw-workspace\bin\test-client.ps1 -Name <test>` / `-Parallel 4`
  (full suite ~15 min parallel, ~38 min serial; `-Parallel 1` when load times matter).
- Test rule: affected tests 3x while working, one full suite at the end of a work part, never
  two full suites in a row (flakes need a targeted rerun). Known: ~5% of cold starts die in Arxan
  (STAB-16, docs/subsystems/weapons/adding.md "Stability"); runners retry once.
- GSC check before every commit: `powershell -File tools\gsc-check\check-all.ps1`.
- Logs (game folder): `mwx-logs\load_times.log`, `mwx-logs\repack.log`,
  `hmw-mod\logs\games_mp.log`; crash dumps in `minidumps\`. Details: [docs/tooling/testing.md](docs/tooling/testing.md).

## Building on this PC

`F:\hmw-workspace\bin\build-client.ps1 -Configuration Release -Deploy` is the normal build on this
PC: Release x64, deploys `mwx.exe` to the game, archives `mwx.pdb` per commit and mirrors
`data\mwx`/`data\mods`. From the repository, `tools\build\build-mwx.bat -nogit` does the same for a
work branch without the git checkout/fast-forward.
