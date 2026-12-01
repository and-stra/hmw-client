# Backlog — the single todo list

The only todo list in the project. Sections: **NOW**, **NEXT**, **LATER**, **DONE** (recent, one
line, linked to the doc). IDs are stable (`N` = now, `X` = next, `L` = later). Historical detail lives
in `archive/backlog-history-2026-11.md` (the old `_migration/archive/mwx-debug/BACKLOG.md`) and in the linked docs.

Status legend: `open`, `blocked`, `in review`, `done`.

## NOW (in this order)

| ID | item | state | doc |
|---|---|---|---|
| S1 | **CAC regression 27 Nov.** `58f7e324` (MWR weapons) dropped `hmw_nightshade`, `hmw_dlc_factions`, `hmw_dlc_killstreaks` from the `ui_init_stub` startup list to make room for `hmw_aw_weapons` + `hmw_mwr_weapons`. Their content is HMW's DLC weapon names/icons/preview models (raw `WEAPON_CM901`, `WEAPON_IW5ACR`, `WEAPON_L118A`, `WEAPON_AS50`, `WEAPON_D25S`, `WEAPON_MSR`, `WEAPON_M320`, `WEAPON_KSG`), the checkerboard row backgrounds/icons and the team emblems. Fix on `stable-1`: the `d698d8ca` 9-zone list again (6 HMW + the 3 DLC zones, the limit at which a map loads - `investigations/zone-load-stall.md`), AW/MWR zones not loaded, `hmw_mwr_weapons`/`mwx_cac_enum` default 0, and `hmw_mwr_weapons 0` now gates the ported rows only (skipping the statstable entries left HMW's own melee rows blank). Open: the ported weapons come back only within the 9-zone budget (WZONE-1). | in review | `features/cac.md` |
| N1 | **F2: dedicated-server crashes + runner watchdog.** `war` (mp_shipment), `ph_terminal` (mp_terminal, 2/3 runs), `aw_m1garand` (mp_shipment once) exit with a heap-free `0xC0000005` on a thread-pool/RPC thread after the map loads. Candidate new engine-table writers: the statstable/customweapons StringTable copy and the DDL Weapon-enum extension (both run on dedicated servers). Next: run `ph_terminal` with `mwx_cac_enum 0`, then a build with the table patch off; symbolise with the archived PDB. Add a worker watchdog (a child that hangs before writing its result still stalls the parallel parent; the ConvertTo-Json crash itself is fixed in `9c646124`). Watchdog done (`dfc7fa96`: `-ChildTimeoutSec`, hung child killed by PID, `FAIL hung`). | open | `investigations/menu-load-crash.md`, `guides/testing.md` |
| N2 | **LUI-load crash regression `0xC0000005` at `0x1400BCB13`.** Menu-smoke: 2 crashes in 4 runs before `ac1c8bbc`, 0 in 4 after (same zone). Only new load-time engine call in a ui_script since `573afae4` was the `aw_weapons` gate (removed). Not proven; C++ load-time candidates listed. Next: symbolise a dump, re-measure `573afae4` vs HEAD with 4 runs each, then bisect. First item together with F2. | open | `investigations/menu-load-crash.md` |
| N3 | **Weapon icons into the game (1.8.3 rest).** (disabled until the zone-load stall is solved, S1) `tools/weapon-icons/` renders MWR-style list/header/HUD PNGs through hmw-workbench; the CAC row and preview still fall back to the world model and the M1/MP40 still warn about missing HUD icons. Blocked on the workbench (hide the orbit grid/axes, add `zonetool\hmw_aw_weapons` to its asset roots) and on a PNG → `.h1Image` + `_streamN.pixels` writer. Then: add to the zone CSV, statstable `image`, `hudIcon`/`killIcon`, contact sheet, screenshots. | blocked | `guides/weapon-icons.md`, `weapons/aw-plan.md` |
| N4 | **1.8.2 rest.** Runtime `asset_exists` pass for the 7 "NO DEF" MWR refs; locate the red "FX" placeholder models (did not reproduce with the current zones); finish the zone-check index with only actually-loaded zones (`common_mp`, `code_post_gfx_mp`, `pre_gfx`, `hmw_killstreak/smg/shotgun`), re-add missing assets; explain the yellow-striped MAC-10 rows (HMW not-owned/loot marker — turns on with `cg_unlockall_loot` in N8). | open | `guides/zones.md`, `features/cac.md` |
| N5 | **Knife textures.** The material uses AW `mp_tactical_knife_col/nml`, `~mp_tactical_knife_occ-l`, `~mp_tactical_knife_spc-rgb&mp~bf7c86a6` (+ `variable_grenade_lethal_*`); they are not in AW `common_mp` — dump them from AW `patch_common_mp` (8 images), add to the zone, rebuild. Until then the knife renders with default images. | blocked | `weapons/aw-plan.md` |
| N6 | **M1 Garand / MP40 lobby preview polish.** (disabled until the AW zone can load again, S1) Both render but are washed out (AW spec/gloss vs H1); crossbow is correct. Material conversion, cosmetic. | open | `weapons/aw-plan.md` |
| N7 | **F4 CAC list budget.** ~55 open/close cycles of a category list per frontend visit (stock 56), resets at a map load; measured, documented, stress test at 40 cycles is green. No safe fix (engine LUI pool; exe is packed). Keep as a known limit. | done (limit) | `investigations/menu-load-times.md` |
| N8 | **Part 2 "just play".** One Create-a-Class end to end, the STATS menu unlock buttons (`data/cdata/ui_scripts/stats`), turn on `cg_unlockall_loot`/items so the yellow "not owned" rows and the loot marker disappear, then re-check the CAC rows. | open | `features/cac.md` |

## NEXT

| ID | item | state | doc |
|---|---|---|---|
| X1 | **AW batches (after the zone packs).** (disabled: the AW zone cannot be a startup zone until the 9-zone stall is solved, S1) More AW weapons with the pilot recipe (M1/MP40/crossbow/knife work); the converters and zone source live under `tools/aw-weapon-port` and `assets/zones/`. | open | `guides/aw-weapon-porting.md`, `weapons/aw-plan.md` |
| X2 | **Zone packs L + R.** Repack and load-time budget; keep the startup list at ≤9 zones (8 used), nothing named "mwx". 1 Dec (QUEUE-6): the limit is the **number of loaded fastfiles (9), not their content** - a 180 B rawfile-only zone as the 10th stalls the next map's `imagefile48` load exactly like a 480 MB zone, so a pack has to **replace** content inside the 9 startup zones (merge/repack, or a zone that is unloaded before a map), never add a 10th; a lazy extra zone for the CAC is impossible for the same reason (`mwx_cac_zones` stays off). `zone_check.py` now fails on a startup list over the limit (`startup`, wired into `check`) and reports asset names shared between our zones / an HMW zone (`duplicates`; today 0 between our zones, 19 xanims in `hmw_mwr_weapons` that also exist in `hmw_patch_common_mp`). 1 Dec (REPACK-1/2): `tools\zone\repack.ps1` builds `hmw_weapons` (nightshade + MWR weapons, 273.5 MB) and `hmw_gameplay` (factions + killstreaks, 399.2 MB) from dumps, the client is on the 8-zone list - but the merge does **not** fix S-lobby: with nightshade resident the next zone load stops completing (vlobby stall, bisect in `zone-load-stall.md`), so repack-1 is not deployed and `stable-1` stays. Next: the residency deadlock (ZL-5) or keep nightshade out of every startup zone. | in review | `guides/zones.md`, `investigations/zone-load-stall.md` |
| X3 | **Player cards / callsigns.** The private-lobby card is white: patch/background come from the (stubbed) online party service; no snapshot field exists. Options and findings in the doc. | open | `features/callsigns.md` |
| X4 | **Flaky tests.** `war_rust`/`war_terrace` occasionally, `ph_terminal` (N1), silent dedicated startup exits (retried once by the runner), and the parallel-only class: after the host move the *MCP fallback* runner reported 39/52 with 13 failures (`infect`, `ph`, `arena`, `ph_shipment`, `mwr_h1_*`, `aw_knife`, `war`), but the real `run-tests.ps1 -Parallel 4` gives 48/52 (52 tests) where every failure passes alone on the first retry — the 13 were runner artefacts. Parallel-only failures seen since: `reinforce`, `mugger`, `arena`, `war_rust`, `aw_crossbow`, `oic`, `aw_m1garand` ("server exited" during the mp_shipment load, no dump — N1) and one hung child per run (`cranked`, `mwr_melee`; watchdog in `dfc7fa96`). Keep the list and evidence here, no product fix without a cause. | open | `guides/testing.md` |
| X5 | **Rename `mwx` → `hmw`.** Artifacts, folders (`data\mwx`, `GAME\mwx`), dvars and the MCP server name are still `mwx`; rename in one pass after the host migration. | open | — |
| X6 | **PATHS-1: host paths.** Done for `tools\test` and `tools\build` (host `HMW_GAME_DIR`/`paths.json`, parallel children inherit `-GameDir`, no `py -3`, `build-mwx.bat` from env, stale repo `opencode.json` archived). Still on old `C:\Games\cod-hwm` paths: `aw-port` 20 files, `cac` 9, `zone` 7, `weapons` 6, `agent` 6, `loadscreen` 4, `crash` 2, `weapon-icons` 2, `assets/zones/hmw_aw_weapons` 1, `docs` 12 (5 in `docs/archive`). | done (test+build) | `guides/building.md`, `guides/testing.md` |
| X7 | **Full-suite failures after the host move.** Closed: the 13 failures (`infect`, `ph`, `arena`, `ph_shipment`, `mwr_h1_mp44/skorpion/saw/dragunov/remington700/xmlar/febsmg`, `aw_knife`, `war`) were MCP-fallback runner artefacts — the real `run-tests.ps1 -Parallel 4` gives 48/52 and every failure passes alone. Evidence moved to X4. | done | `guides/testing.md` |
| X8 | **Two-client LAN check blocked by shared GUID.** Both clients report `43cc7df72ccf7d58`; the second join disconnects the first, so only one stays on the server. GUID-1: the identity is `auth::get_key().get_hash()` from machine-only entropy (SMBIOS UUID + HW profile + DPAPI blob + C: serial), the SteamID in the connect string's `xuid` comes from `SteamUser()->GetSteamID()`; the `-guid` seed reached the command line but the server still saw the old GUID, and both clients bind `net_port` 27017 (2nd needs its own). | open | `guides/testing.md` |
| X9 | **Workbench build script.** `hmw-workbench/tools/build/build.bat` is tracked on `main` (wb-2, `7ab0f86`, merged `bd1a9ee`): generates + MSBuild Release x64, prints `BUILD OK`. | done | `hmw-workbench/README.md` |

## LATER

| ID | item | doc |
|---|---|---|
| L1 | AW map ports (30+ maps, after the zone packs). | `guides/aw-maps.md` |
| L2 | Release prep: the "just play" branch stacked on `aw-weapons`, then a release checklist. | `overview/branches.md` |
| L3 | Ball gametype. | — |
| L4 | Startup time (zone list + load order; the vlobby "stall" was I/O starvation). | `investigations/zone-load-stall.md` |
| L5 | Ghosts weapons — the very last item. | `weapons/aw-plan.md` |

## DONE (recent)

| item | commit / doc |
|---|---|
| C0: `opencode/fixes` → `mwr-weapons` → `aw-weapons` merged into `mwx` (no conflicts), built, menu-smoke PASS, pushed (`mwx` = `5bfa3e7f`). | `overview/branches.md` |
| Survival archived on `archive/survival`, removed from the active code and the manifest (suite 52 tests). | `archive/survival-spike.md` |
| CAC: all 71 custom weapons in the class menu, 270/270 refs storable, enum extension documented. | `features/cac.md` |
| Zones: `hmw_aw_weapons` 848 assets / 0 collisions; `hmw_mwr_weapons` restored with 19 animation copies. | `guides/zones.md` |
| Screenshot R/B fix; CAC reference screenshots re-taken. | `guides/testing.md` |
| Weapon-stat saving off in matches (`level.disableweaponstats`); AW 3D previews in the lobby. | `weapons/aw-plan.md` |
| Combat knife ported and in the zone (`aw_knife` 5/5); textures still N5. | `weapons/aw-plan.md` |
