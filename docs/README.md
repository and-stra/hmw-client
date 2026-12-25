# MWX docs

Index of the project documentation, one line per document. [backlog.md](backlog.md) is the only todo list.

## Getting started

| doc | what it is |
|---|---|
| [getting-started/overview.md](getting-started/overview.md) | what MWX is, repository layout, safety rules, machine paths |
| [getting-started/building.md](getting-started/building.md) | build requirements, `build-mwx.bat`, deploy, PDB archive |

## Architecture

| doc | what it is |
|---|---|
| [architecture/branches.md](architecture/branches.md) | branch model, review/merge rules |
| [architecture/mods.md](architecture/mods.md) | mods (`data/mods`, mod.json, GSC loading) |
| [architecture/localization.md](architecture/localization.md) | localized strings, menu text, loading screens |
| [architecture/memory.md](architecture/memory.md) | memory on a 16 GB PC: commit numbers, page file, texture quality (N24) |
| [architecture/splitscreen.md](architecture/splitscreen.md) | two players on one PC: menu entry, player 2 profile, input remap |
| [architecture/private-match.md](architecture/private-match.md) | the private-match lobby and gametype selection |

## Subsystems

| doc | what it is |
|---|---|
| [subsystems/zones.md](subsystems/zones.md) | zone build, zone-check, the startup zone list and budget |
| [subsystems/usermap-size.md](subsystems/usermap-size.md) | usermap disk size: the 62 GB breakdown, image duplication, 1024 px cap (L14) |
| [subsystems/modes.md](subsystems/modes.md) | the game modes and party modes (prop hunt, cranked, arena, ...) |
| [subsystems/callsigns.md](subsystems/callsigns.md) | player card / emblem on LAN |
| [subsystems/arena.md](subsystems/arena.md) | the 128-entry arena limit and on-demand usermap arenas (ARENA-LAZY) |
| [subsystems/usermaps.md](subsystems/usermaps.md) | usermap layout, UI tabs, loading, map cards |
| [subsystems/factions.md](subsystems/factions.md) | AW/MW3 factions, emblems, environment |
| [subsystems/bots.md](subsystems/bots.md) | bot scripts per mode, our own bot think, waypoints and aipaths |
| [subsystems/arxan.md](subsystems/arxan.md) | the Arxan start crashes C1/C5: cause, fix, emulator tool |
| [subsystems/eras.md](subsystems/eras.md) | the era frame: era.cpp, eras.json, the GSC/Lua readers, the run-time switch, the hmw = no difference test |

## Weapons

| doc | what it is |
|---|---|
| [subsystems/weapons/adding.md](subsystems/weapons/adding.md) | add a weapon end to end (row, name, whitelist, zone, CAC, camos, tests) |
| [subsystems/weapons/porting.md](subsystems/weapons/porting.md) | port a weapon: recipe + every pitfall (F1) |
| [subsystems/weapons/mwr.md](subsystems/weapons/mwr.md) | the MWR weapon port (DLC + melee) |
| [subsystems/weapons/cac.md](subsystems/weapons/cac.md) | Create-a-Class: the ported rows and the weapon enum mapping |
| [subsystems/weapons/icons.md](subsystems/weapons/icons.md) | the MWR-style weapon icon renderer |
| [subsystems/weapons/hmw-reference.md](subsystems/weapons/hmw-reference.md) | HMW weapon/perk reference tables |
| [subsystems/weapons/scope.md](subsystems/weapons/scope.md) | weapon scope rules: what is in CAC, attachments, icons |
| [subsystems/weapons/riot-shield.md](subsystems/weapons/riot-shield.md) | Riot Shield: what ships, what is missing, where it could come from (findings only) |

## Map ports

| doc | what it is |
|---|---|
| [subsystems/ports/common.md](subsystems/ports/common.md) | shared port toolchain (x64-zt, scripts), stock gaps, the compat gate, e2e checker |
| [subsystems/ports/aw-maps.md](subsystems/ports/aw-maps.md) | AW (S1) map porting |
| [subsystems/ports/mw3-maps.md](subsystems/ports/mw3-maps.md) | MW3 (IW5) map porting: toolchain, dump, CSV, techsets, usermap, menu, checklist |
| [subsystems/ports/faction-table.md](subsystems/ports/faction-table.md) | every MW3/AW port's factions: arena, names, emblem, bodies, hands, voice, music, crate (generated: `tools\factions\faction-table.ps1`, data in `faction-table.tsv`) |
| [subsystems/ports/map-texts.md](subsystems/ports/map-texts.md) | every MW3/AW port's map text + game line (generated: `tools\map-texts\map-texts.ps1`, data in `map-texts.tsv`) |

## Tooling and tests

| doc | what it is |
|---|---|
| [tooling/testing.md](tooling/testing.md) | the test runner, test manifest, menu-smoke, CAC smoke |
| [tooling/mcp.md](tooling/mcp.md) | the debug MCP server and the RPC bridge |
| [tooling/lint.md](tooling/lint.md) | the reference lint: strings, assets, transients, MAP SELECT |
| [tooling/static-checks.md](tooling/static-checks.md) | map-doctor: per-map material/techset/ents/table checks + screenshot fallback scan |
| [tooling/crash-read.md](tooling/crash-read.md) | a crash read in one minute: cdbX64 + the symbol folder of the commit |
| [tooling/hooks.md](tooling/hooks.md) | hooked addresses and collisions, flags, `-mwx-test` tools, Lua wrappers |

## History (kept, not maintained)

Superseded docs. Read them for background; do not follow their steps or paths.

| doc | what it was |
|---|---|
| [history/milestones.md](history/milestones.md) | the autonomous-run milestones (Nov-Dec) |
| [history/hw-features.md](history/hw-features.md) | HMW's features and how MWX built on them (shipped) |
| [history/zone-load-stall.md](history/zone-load-stall.md) | the vlobby I/O stall (fixed 27 Nov) |
| [history/menu-load-times.md](history/menu-load-times.md) | menu/lobby load times, F4 LUI list limit |
| [history/menu-load-crash.md](history/menu-load-crash.md) | the 0x1400BCB13 LUI-load crash (closed as C9, 15 Dec) |
| [history/startup-crash.md](history/startup-crash.md) | startup crash buckets |
| [history/hmw-diff.md](history/hmw-diff.md) | HMW binary/menu differences (v1.6.7) |
| [history/usermap-map-command.md](history/usermap-map-command.md) | the usermap `map` command fallback (26 Nov) |
| [history/README.md](history/README.md) | why each older doc was archived (survival, AW weapon plans, M5 zones, one-off reports) |

## Workflow

How Claude and the worker split tasks, the task template and the report format live in the workspace:
`F:\hmw-workspace\docs` (workflow, tools, plans) and `F:\hmw-workspace\AGENTS.md`.
