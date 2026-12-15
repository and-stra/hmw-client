# MWX — project overview

MWX is the LAN/modded client for **Call of Duty: Modern Warfare Remastered** built on HMW
(HorizonMW / H2M). It loads a client DLL replacement (`mwx.exe`, built from this repo,
`F:\hmw-client`) that adds dedicated/LAN support, a private-match lobby, party game modes,
Create-a-Class with ported weapons, zone loading and the debug/test tooling.

## Repository layout

| path | content |
|---|---|
| `src/` | the client (C++20, MSVC): components, hooks, RPC, game bindings |
| `data/mwx/` | mirrored to `GAME\mwx`: ui_scripts, GSC (`scripts/`, `maps/`), tests, mods |
| `data/cdata/` | HMW data overrides (ui_scripts, statstable patches) |
| `data/mods/` | optional mods (`mod.json` + GSC + zone csv) |
| `tools/` | build, test, zone, CAC, crash, loadscreen, weapon-icons tools |
| `assets/zones/` | zone sources (CSV + converted JSON + build scripts), one folder per zone |
| `docs/` | this documentation (index in [README.md](../README.md)) |

The game install is `F:\games\Call of Duty Modern Warfare Remastered` (`GAME`, `paths.json`
`games.mwr_hmw`; the workspace is `F:\hmw-workspace`). The build copies `mwx.exe` and mirrors
`data/mwx` into `GAME\mwx`.

## Rules (summary; the full set is in `AGENTS.md`)

- Work only inside `F:\`; `F:` takes all of it, no free-space floor beyond the next build/dump.
- Back up before changing an existing game/zone file; never edit HMW's zones.
- Never delete - move to `F:\archive\<YYYY-MM-DD>_<topic>\<origin>\<path>` and add a row to
  `F:\archive\README.md` (the only archive; there is no `E:` drive any more).
- Stop only processes you started.
- The name is `mwx` (`data\mwx`, `GAME\mwx`); the startup budget is <=9 loaded fastfiles
  (8 `mwx_*` zones + the mod).
- No secrets, game binaries or large game-derived binaries in git.

## Testing

`tools/test/run-tests.ps1` (suite from `data/mwx/tests/tests.json`), `menu-smoke.ps1` (frontend
flows), `cac-smoke.ps1` (weapon class matrix), `cac-warnings.ps1`. Details in
[guides/testing.md](../tooling/testing.md).

## Documentation

- Branch model and merge rules: [branches.md](../architecture/branches.md)
- Building: [../guides/building.md](building.md)
- Todo list: [../backlog.md](../backlog.md)
