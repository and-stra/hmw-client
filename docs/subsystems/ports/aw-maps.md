# Porting an Advanced Warfare map to MWR (worked example: `mp_greenband`)

Reproducible record of the `mp_greenband` port, done on 2026-11-22 with
[x64-zt](https://github.com/Joelrau/x64-zt) (`Release.zonetool.zip`, tag `latest`, build 0.0.0.560)
and the guide at <https://docs.auroramod.dev/map-porting-s1>.

Paths used here:

- `AW`   = `F:\games\Call of Duty Advanced Warfare`
- `GAME` = `F:\games\Call of Duty Modern Warfare Remastered`
- `REFS` = `F:\refs`

Expect **~20 GB of free disk** for the dump, the `zonetool_paths` dump, the zone folder copy and two builds.

## 0. Tools (one binary, two roles)

`Release.zonetool.zip` contains a single `zonetool.exe`. It picks the game from the executable in
the current directory:

| Directory | Game it loads | Role |
|---|---|---|
| `AW` (has `s1_mp64_ship.exe`) | S1 (Advanced Warfare) | dumping / `generatecsv` |
| `GAME` (has `h1_mp64_ship.exe`) | H1 (MWR) | `buildzone` |

```powershell
# download + extract (do not overwrite anything)
New-Item -ItemType Directory -Force "$REFS\tools\x64-zt"
Invoke-WebRequest "https://github.com/Joelrau/x64-zt/releases/download/latest/Release.zonetool.zip" `
  -OutFile "$REFS\tools\x64-zt\Release.zonetool.zip"
Expand-Archive "$REFS\tools\x64-zt\Release.zonetool.zip" "$REFS\tools\x64-zt\release"

# S1 role: a NEW file in AW
Copy-Item "$REFS\tools\x64-zt\release\zonetool.exe" "$AW\zonetool.exe"

# H1 role: a NEW file in GAME (HMW's own zonetool.exe 0.0.0.491 stays untouched)
Copy-Item "$REFS\tools\x64-zt\release\zonetool.exe" "$GAME\x64zt.exe"
```

## 1. Dumping is interactive (the part that costs time)

x64-zt is not a normal CLI for `dumpmap`/`generatecsv`: after loading the game it reads commands
from **stdin** with `std::getline` (`src/zonetool/component/s1/console.cpp`). Two consequences:

1. Commands that arrive before the game finishes loading are **read and dropped** (`ingame` is still
   false).
2. Without `-unbuffered-io`, redirected stdout is block-buffered, so logs look empty.

Drive it from PowerShell with a real stdin pipe (this is the exact method used):

```powershell
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = "$AW\zonetool.exe"; $psi.Arguments = '-unbuffered-io'
$psi.WorkingDirectory = $AW; $psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
$p = [System.Diagnostics.Process]::Start($psi)
$out = $p.StandardOutput.ReadToEndAsync()   # must keep draining stdout
Start-Sleep -Seconds 75                     # wait for "initialization complete"
$p.StandardInput.WriteLine('dumpmap h1 mp_greenband')   # target game + map
```

Then wait for `AW\dump\mp_greenband` to exist and stop growing (the driver used "no change for
150 s"), kill the process, and save `$out` to a log.

- **`dumpmap h1 mp_greenband`**: 43 477 files, 2.68 GB, ~25â€“35 min.
- Non-fatal: 72 Ã— `Unable to map code constant 84 for technique 'postfx_*'` (converter limitation).
- `dumpmap` already dumps the dependencies (common zones included unless you pass `_ true`).

The reusable drivers are in [`tools\aw-port\`](../../../tools/aw-port) (`legacy\` holds the one-off
pilot scripts): `aw-dumpmap.ps1` (dumpmap + stable-folder wait), `aw-dumpzone.ps1` (dumpzone),
`h1-command.ps1` (generatecsv in GAME), `server-test.ps1` and `client-test.ps1`.

## 2. Missing images / materials (`zonetool_paths`)

```powershell
# same driver, command: dumpzone h1 common_mp
# output: AW\dump\common_mp  (74 372 files, 9.33 GB, ~20 min)
Move-Item "$AW\dump\common_mp" "$GAME\zonetool_paths\common_mp"
```

`GAME\zonetool_paths\` is **build-time only** (x64-zt scans every folder inside it for assets); it is
not shipped with the map. This cut the build warnings from 112 to 85. The remaining ones are AW
*patch*-level assets (`patch_common_mp`); dump it the same way if you want zero red effects.

## 3. Move the dump and generate the CSV

```powershell
robocopy "$AW\dump\mp_greenband" "$GAME\zonetool\mp_greenband" /E
```

Then run `generatecsv mp_greenband` with the same stdin driver, in `GAME`
(`h1-command.ps1` in `_migration\archive\mwx-debug\aw-port`). It writes `GAME\zone_source\mp_greenband.csv`
(202 lines for greenband).

Do **not** use `x64zt.exe -dumpcsv mp_greenband`: that command dumps a CSV from a *loaded zone* and
fails with `Zone "mp_greenband" could not be found!` when the zone only exists as a folder.

The CSV ends with the script block (generatecsv adds it automatically):

```
// gsc
rawfile,maps/mp/mp_greenband.gsc
rawfile,maps/mp/mp_greenband_fx.gsc
rawfile,maps/createfx/mp_greenband_fx.gsc
rawfile,maps/mp/mp_greenband_precache.gsc
rawfile,maps/createart/mp_greenband_art.gsc
rawfile,maps/createart/mp_greenband_fog.gsc
rawfile,maps/createart/mp_greenband_fog_hdr.gsc
```

`rawfile` here means "GSC source shipped in the zone"; the game compiles it on demand.

## 4. Replace the AW map script

Keep the dumped originals for reference (e.g. `_migration\archive\mwx-debug\aw-port\gsc-original`). The AW `main()`
calls AW-only script (`mp_greenband_precache`, `createart`, drones, `_water`, OSP overrides) and must
not be used as is.

Write this **minimal H1 script** to `GAME\zonetool\mp_greenband\maps\mp\mp_greenband.gsc`
(the rawfile entry above already points at it):

```gsc
main()
{
	maps\createfx\mp_greenband_fx::main();
	maps\mp\mp_greenband_fx::main();
	maps\mp\_load::main();
	maps\mp\_compass::setupminimap("compass_map_mp_greenband");
}
```

Order matters: map FX first, then `_load::main()` (spawn logic, gametype start), then the compass.
`mp_greenband_fx` (the `loadfx` table) and `createfx\mp_greenband_fx` (generatedCreateFX loop sounds)
are plain GSC and work in H1. The AW `_precache`/`createart` scripts are referenced by the CSV as
rawfiles but not called; they never run.

## 5. Build

```powershell
cd $GAME
.\x64zt.exe -buildzone mp_greenband          # CLI works for building
```

Result for greenband: **0 errors**, 85 warnings, ~60 s compilation (plus ~10 min parsing of 21 800
assets):

```
GAME\zone\mp_greenband.ff    274 404 824 bytes
GAME\zone\mp_greenband.pak   614 262 788 bytes
```

No `_load.ff` is produced by this flow (HMW's ported usermaps have one; this build does not).

## 6. Deploy as usermap

HMW usermap layout (see `GAME\hmw-usermaps\mp_rust`): one folder per map with
`<map>.ff`, `<map>.pak`, `<map>_load.ff`.

```powershell
New-Item -ItemType Directory -Force "$GAME\hmw-usermaps\mp_greenband"
Copy-Item "$GAME\zone\mp_greenband.ff"  "$GAME\hmw-usermaps\mp_greenband\"
Copy-Item "$GAME\zone\mp_greenband.pak" "$GAME\hmw-usermaps\mp_greenband\"
# no _load.ff: the build did not produce one
```

Test:

```powershell
# dedicated server (debug RPC on 27098, game port 27016)
Start-Process "$GAME\mwx.exe" -WorkingDirectory $GAME -ArgumentList `
  '-dedicated','-memoryfix','+set','net_port','27016','+set','mwx_gsc_print','1'
# then, through http://127.0.0.1:27098/rpc
#   {"method":"command","params":{"command":"set g_gametype war"}}
#   {"method":"command","params":{"command":"map mp_greenband"}}
#   {"method":"command","params":{"command":"spawnBot 4"}}
```

Observed: `Starting map: mp_greenband` â†’ `Loading fastfile mp_greenband` â†’
`[load_timing] 49709 ms start mp_greenband` â†’ status `map=mp_greenband`, 4 bots join.

## Known issue found with this port (2026-11-22)

The dedicated server loads the map (`map mp_greenband`, status `map=mp_greenband`) and `spawnBot 4`
joins bots, but `mwx.exe` then aborts (fail-fast). Windows Application log:

```
mwx.exe  0xC0000409 (BEX64)  fault offset 0x27b52d
```

Symbolizing the build's own PDB puts `0x27b52d` inside `abort()` (`__acrt_call_reportfault`, i.e.
`FAST_FAIL_FATAL_APP_EXIT`) â€” an unhandled C++ exception / `std::terminate`, not an access
violation. That is why no file appears in `GAME\minidumps\` (the HMW handler only dumps AVs); WER
keeps only a report.

Seen 4/4 on `-dedicated` (during the map load or within ~2 min of gameplay). The same map as a
**listen server** (client, `map mp_greenband`, `spawnBot 2`) ran 150 s with the player and both bots
alive and scoring (bot score 325), so it is not a bad asset in the zone. To get the throw site, run
the server under cdb with a fail-fast breakpoint:

```
sxe -c "kv; ~*k; .dump /ma C:\temp\abort.dmp; q" 0xC0000409
g
```

then trigger `map mp_greenband` through the debug server. The dump's call stack names the throwing
component.

Client check: `tools\aw-port\legacy\client-test.ps1` (client + `map mp_greenband` + class select).
Screenshots from this port are in `_migration\archive\mwx-debug\aw-port\` (`lighting.png`, `missing-textures.png`,
`fullbright-models.png`). Visible defect: the glass/water door panels render with a noisy
placeholder (the 78 remaining missing images include `glass_*`, `water_*`, and `smk_*`; dumping AW
`patch_common_mp` into `zonetool_paths` is the next fix).

## Q6 pipeline (6 Dec 2026) - the steps that actually work

`tools\aw-port\port-map.ps1 -Map <map>` runs steps 1-6 (and 7, the loadscreen zone) for one map;
re-run with `-SkipDump` / `-SkipBuild` to resume.

Measured on `mp_greenband` (mwx @ 9a861fda, x64-zt from `F:\refs\tools\x64-zt\release`):

1. `dumpmap h1 mp_greenband` (43,477 files), `dumpzone h1 common_mp` (74,372 files) into
   `GAME\zonetool_paths\common_mp` (build-time only; 86 instead of 112 warnings).
2. Build from `GAME`: `x64zt.exe buildzone mp_greenband` - **no dash**: `-buildzone` is parsed as a
   command and fails with the help text. 0 errors, 86 warnings, ~11 s compile + ~10 min parsing.
3. **Deploy the zone OUT of `GAME\zone`.** With `GAME\zone\mp_greenband.ff` present the game lists it
   as a stock zone, `is_stock_map()` is true, `usermap_exists()` false and the map never shows up in
   the AW tab (and, worse, `map mp_greenband` loads the zone from `zone\`, not from the usermap
   folder). Copy `<map>.ff`/`<map>.pak` to `hmw-usermaps\<map>\` and delete them from `GAME\zone`.
4. The loadscreen is the `_load.ff` mechanism: a zone named `<map>_load` with the image and the
   `$levelbriefing` / `$levelbriefingcrossfade` materials bound to it (`$victorybackdrop` and
   `$defeatbackdrop` as references, `techset,,2d` as a reference). Copy the four `2d` techset
   state/constant-buffer files per material from a dumped community `_load.ff`. The engine looks the
   loadscreen up through those two materials, not through `loadscreen_<map>`.
5. The map selection thumbnail (and the lobby map card) is a *material* named in the Lua map table
   (`data\mwx\ui_scripts\aw_maps\__init__.lua`), loaded from our `mwx_ui` zone (`tools\zone\repack.ps1`,
   part `loadscreens`, stage `work\stage\mwx_ui`). x64-zt prefixes S1 images with `s1_`; use
   `tools\aw-port\rename_image.py` on the staged `.h1Image` so the image is `loadscreen_mp_<map>`
   (the material needs the same image name).
6. `Lobby.GetMapName()` shows the raw name for usermaps ("mp_greenband"); `aw_maps\__init__.lua`
   wraps it for the AW maps so GAME SETUP and the lobby show "Greenband".

Mode entities (A2): AW tags objectives with `script_gameobjectname`; H1's gametypes read targetnames.
`mwx_mode_tags()` (data\mwx\scripts\mode_tags.gsc, inlined into the generated map script) renames
`dom onslaught` -> `flag_primary` for a domination match (H1 needs >= 2 and unique `script_label`), and
for a sabotage match reuses SD's `sd_bomb`/`bombzone` set as `sab_bomb`, `sab_bomb_allies/axis` with
spawned `sab_bomb_defuse_*` origins and a pickup trigger. hp/sd/war/conf names already match. koth is
not a rename: H1 wants >= 2 `hq_hardpoint` radios, each inside exactly one `radiotrigger`, else
`koth.gsc setupradios()` calls `error()` + `abortlevel()` and the match never starts (the client sits
on the loading screen; that was the "koth hang"). AW ships one radio per map (mp_dam 5, mp_prison 7)
or none, so for a koth match `mwx_mode_tags()` reuses the AW hp zones: every `hp_zone_trigger` brush
becomes a `radiotrigger` and a radio is spawned at its origin (model-less when the map does not ship
AW's HQ prop, `mp_prison_plasticcase_beige_big`, which 19 maps carry). `istouching` needs a brush
trigger, which is why the trigger is a renamed hp brush and not a spawned `trigger_radius`. The
arena's gametype line must list `koth` as well - the lobby refuses a mode the arena does not list
(that is the second half of the same symptom); `port-map.ps1` writes it when the map has >= 2 radios
or >= 2 hp zone centres.

Killstreaks: HMW's `_helicopter::init()` (called from `_hardpoints.gsc`) asserts on
`heli_start`/`heli_loop_start`/`heli_leave`/`heli_crash_start`; AW carries none of them, so the map
script spawns them (AW chopper path from the .ents, else a rectangle from the entity bounds) before
`_load::main()`.

Converter limit (6 Dec): `dumpmap h1` on **mp_dam** and **mp_torqued** dies in the main zone with
`FATAL Unable to map worldVertFormat 14 for technique 'l_sm_lmpb_..._nfwpf'` (the two names differ).
The zone never finishes (no `.ents`, gfxmap, colmap), so generatecsv says "Missing mapents" and no
build is possible. Both maps are blocked by the x64-zt converter, not by our pipeline.
`loadscreen_mp_greenband` still checkboards although the material and image resolve, and a known-good
H1 image renamed to it still checkboards: the *binding* is the suspect (the AW tab never updates the
map-select background/details either), not the image or its mips.

Known open: the S1-converted 1920x1080 loadscreen image (single mip) renders as the engine's
checkerboard in the map selection material (the stock H1 loadscreens carry two mips); the `_load`
zone itself does not crash the map load.

## Pitfalls / known issues

- **Interactive console**: commands sent before init are silently dropped; always wait ~75 s and keep
  stdin open. A `cmd` pipe with `ping -n 32` works too but is racy.
- **Redirected stdout of the dedicated server** stops at ~10.6 KB (buffered). Use the debug server
  `console` RPC (`http://127.0.0.1:27098/rpc`) or `hmw-mod\logs\games_mp.log` instead of the
  redirected file.
- **`generatecsv` â‰  `-dumpcsv`** (see step 3).
- **`common_mp` is not enough for zero warnings**: AW patch-level effects live in `patch_common_mp`.
- **First build vs. cached build**: the zone folder is 2.7 GB / 43 k files; parsing dominates the
  build time and is I/O-bound.
- **Do not modify game files**: all new files go to new folders (`zonetool\`, `zonetool_paths\`,
  `hmw-usermaps\`, `zone_source\`) plus `AW\zonetool.exe` and `GAME\x64zt.exe`.

## Lessons from the 8 Dec fix pass (read before porting the next maps)

- **A failed `_fx` script only costs fx - except for koth (13 Dec).** AW's `maps/mp/<map>_fx.gsc`
  can link a helper that exists only in an H1 gametype script no loaded zone ships (mp_lab2_fx:
  `spawnfx`/`triggerFX` from `maps/mp/gametypes/common_bomb_gameobject`); the compiler logs
  `Error: script link error ... unknown script`, the match still starts in war/sab/dom because the
  fx script is all it loses. koth is different: `mwx_mode_tags()` never runs, so no radio is spawned
  and `setupradios()` aborts the level - the client sits on the loading screen. Check
  `console-errors.log` for the link error before blaming the mode. Fix at the source (drop the
  function, `port-map.ps1` rule) - do not ship H1's gametype script into a startup zone.

- **Check that the map script loaded.** A GSC syntax error in `maps/mp/<map>.gsc` does not stop the
  match: the map loads, players spawn, and only `mwx-logs\console-errors.log` says
  `script 'maps/mp/<map>' failed to load!`. Without the map script nothing in `main()` runs: no
  minimap (checkerboard backing), no map FX, no heli nodes, no airstrike height. Quick check in game:
  `gsc_eval return level.mapsize;` is defined only when `setupminimap` ran. A mode sweep that counts
  runtime script errors does not catch it.
- **Culture**: PowerShell `-f` formats with the Windows locale; on a German system `27883.6` becomes
  `27883,6` (a 4-component vector, syntax error). Every number written into GSC goes through
  `[string]::Format([Globalization.CultureInfo]::InvariantCulture, ...)` (`Format-Node`).
- **PowerShell arrays**: `@(@(x, y, z))` flattens to three numbers; a one-node list is `,@(x, y, z)`.
- **The minimap needs no conversion.** AW's `compass_map_<map>` material (techset `2d_s1`) and its
  BC3 image work in H1 as dumped - but only when the map script asks for the material the zone really
  ships. AW renamed a few maps: mp_fracture's zone carries `compass_map_mp_cargoship2`, and the
  `material,,compass_map_mp_fracture*` rows are reference stubs (no data), so a script that names
  `compass_map_mp_fracture` gets the checkerboard backing with no error anywhere (13 Dec).
  port-map takes the map's own `compass_map_<map>.json` and only falls back to the dump's single
  `compass_map_*.json` when there is none; the check-map `minimap` check verifies the name is a
  material the zone carries. The checkerboard is the widget's `h1_hud_minimap_backing` showing
  through when `setminimap` was never called; `setminimap("black", ...)` from `gsc_eval` is a quick
  test that the widget itself works. (The zone listing's `material,,compass_map_<map>_dlc` reference
  is harmless: stock mp_crash has the same.)
- **Debugging assets live**: `asset_exists` (debug RPC) says loaded/default; for more, find the asset
  name string in process memory and the pointer to it (Material name at +0, GfxImage name at +0x60) and
  read the struct (scratch scripts `memscan.py` / `matinfo.py` from the 8 Dec session).
- **HMW usermaps are the reference**: `x64zt -game h1 listzone|dumpasset <type> <name> <full path to
  hmw-usermaps\<map>\<map>.ff>` works on a usermap by path; compare our asset with a working HMW one.
- **HMW can shadow the map script**: `hmw_patch_common_mp` ships `maps/mp/mp_bigben2.gsc` as an empty
  rawfile, which loads first and wins. Nothing is logged; the map runs an empty script. port-map now
  writes a loose copy to `data\mwx\maps\mp\<map>.gsc` (loose files load before zone rawfiles) whenever
  `GAME\dump\hmw_patch_common_mp\maps\mp\<map>.gsc` exists. Check the other 18 map names the same way.
- **AW turrets are not H1 weapons**: `misc_turret` with `weaponinfo turret_minigun_mp` (mp_dam) or
  `refraction_turret_mp` (mp_refraction) drops the server to the menu with `Bad weaponinfo
  "<name>". It likely needs to be precached in script.` port-map swaps it to Backlot's SAW turret
  (`saw_bipod_crouch_mp`, model `weapon_saw_MG_setup`) and dumps its 17 assets from `mp_backlot` into
  the map. Add any new AW turret weaponinfo to `$awTurrets` in port-map. The error is a modal box: an
  unattended run looks like a hang (the main thread spins in the dialog loop, load_times stops).
- **The minimap-icon configstring block holds 15 names** (engine `G_FindConfigstringIndex` at
  0x8B530, block start 4273, error text "minimap icon"). The AW maps precache more objective icons
  than the stock ones; mp_seoul2 was the 16th (`reaper_friendly_mp`, an HMW killstreak icon) and the
  whole load dropped with `G_FindConfigstringIndex: overflow (4273, max is 15)`. mwx raises the block
  to the 29 slots the layout has before the next block at 4302 (`patches.cpp`) and logs every icon to
  `load_times.log` as `[minimap] icon <n>: <name>`. Check that line after a port: 16 on seoul2.
- **A modal error during a load looks exactly like a deadlock.** In test mode mwx now writes the
  diagnostic dump and exits on a `Com_Error` while a zone load is open, and the hang watchdog covers
  the transient `mp_vm_*`/`mp_wm_*` zones (they get a finish mark when the load returns).
- **verifyzone of a usermap**: give the full `.ff` path; the bare name only searches `GAME\zone`.
- **Map texts**: the `.arena` uses `longname MPUI_<NAME>` / `description MPUI_DESC_MAP_<NAME>`
  (strings in `aw_map_strings.cpp`; official texts are in AW's `eng_patch_code_post_gfx_mp`; DLC keys
  drop the suffix, e.g. `MPUI_CLIMATE`). Since the arena list holds the AW maps (`arena.cpp`, 128
  slots) the frontend answers from it: with `ui_scripts/aw_map_names` disabled, `Lobby.GetMapName()`
  returns "Atlas Gorge" for `ui_mapname mp_dam` and the private-match card shows the real image and
  name (9 Dec). **In a match** the same call returns the load name (`mp_dam`) without the wrapper, so
  `aw_map_names` stays - it is the in-match half only now. `Game.GetMapDisplayName` (CHANGE TEAM)
  cannot be called from `lua_eval` (it errors outside the HUD), so it stays wrapped unverified.
- **Checkerboard card**: gone with the arena list (the lobby now passes the arena `mapimage`; the
  `LUI.MPLobbyMap.SetMapImage` wrapper was removed 9 Dec). The material still has to be in `mwx_ui`
  (`tools/zone/loadscreens.txt`).
- **`mwx.exe -mcp`** (child of opencode-cli, ~20 MB, no window) is not a running game.
- **Factions**: the ports use Atlas vs Sentinel (arena `allieschar "atlas"` / `axischar "sentinel"`,
  AW's own emblems, head icons and music since 13 Dec; [../factions.md](../factions.md)). Before that they used
  Delta Force vs PMC (`delta` / `pmcmw3`). The arena is the single source - the engine's in-match `getmapcustom()`
  reads the client's 128-slot arena list, so a map script must **not** set `game["allies"]` /
  `game["axis"]` (the 10 Dec hybrid was removed after `getmapcustom("allieschar")` returned "delta"
  on mp_dam both with `+map` and with `map mp_dam` from the menu). The MW2/MW3 maps keep HMW's
  `mp/basemaps.arena` factions (mp_dome delta vs ic, mp_bootleg pmcmw3 vs africa).

## New map checklist (run before a map counts as ported)

`tools\aw-port\check-map.ps1` runs every automatic check; `-Port` adds the live ones in a running
match. A map is ported only when every line says PASS and the manual list below is done.

```
powershell -File tools\aw-port\check-map.ps1 -Map mp_dam
powershell -File tools\aw-port\check-map.ps1 -All            # every installed port, offline checks
powershell -File tools\aw-port\check-map.ps1 -Map mp_dam -Port 27099   # + live (in a match)
```

| check | what it proves |
|---|---|
| files | `<map>.ff`, `<map>.pak`, `<map>_load.ff`, `<map>.arena` exist and are not empty |
| zone | `x64zt verifyzone` says passed and the listing has >1000 assets |
| arena | longname/description/mapimage/factions/gametypes set; longname is not the load name |
| loadscreen | the `mapimage` material **and** image are in `mwx_ui` |
| script | the map GSC exists (loose copy or in the zone) and calls `setupminimap` + sets `level.mapsize` |
| minimap | the `setupminimap` material of the map script is a material the map zone ships (AW renamed maps: mp_fracture -> `compass_map_mp_cargoship2`) |
| materials | every material the zone ships resolves: its techset/technique/images are in the zone or the stock set; a material with no build-source json must be a stock asset of the game's own zones, else it fails |
| strings | `MPUI_<NAME>` and `MPUI_DESC_MAP_<NAME>` are in `aw_map_strings.cpp` |
| live | in a match: the loadscreen material resolves, `level.mapsize` is defined |

Manual (needs a screenshot or a log line each, never "looks fine"):

1. **Loads and plays**: private match start (not `+map`), spawn in bounds, walk the map once.
2. **Menu**: AW tab entry, card image, details name/description, loading screen name, no `mp_<name>`.
3. **Minimap**: `[minimap] icon <n>` lines in `load_times.log` end below 29, no
   `G_FindConfigstringIndex` error, the minimap draws the map (not the checkerboard backing).
4. **Turrets**: every `misc_turret` is Backlot's SAW (port-map swaps it); mount, fire, kill.
5. **Killstreaks**: `tools\aw-port\ks-gate.ps1` green, airdrop markers thrown by hand.
6. **Modes**: every mode in the arena `gametype` line starts, objectives exist and are reachable.
   **Prop hunt** needs a per-map `mp\ph_props_<map>.csv` (`_hodgepodge_ph.gsc` builds its list from it)
   with models the map really ships, plus the 7 madprops models in a zone - an AW map without the
   table has no props (backlog N39).
7. **Missing assets**: `mwx-logs\missing-assets.log` stays empty over the run (test mode).
8. **Pool**: `zone-pools.log` shows the map's material count with headroom (>= 1,500 free).

## Inlined helpers go stale (B5, 15 Dec 2026)

The map scripts carry their own copy of `mode_tags.gsc` (and, for AW, `heli_path.gsc`), so a fix to the shared helper does not reach a map that is already ported. On 15 Dec only mp_radar had L21's hp spawn selector: on every other port each hp respawn went to `mp_global_intermission` (on mp_aground_ss bots dropped off the map from there: 0 kills, 0 score). After any change to `data\mwx\scripts\mode_tags.gsc` or `heli_path.gsc` run `python -I tools\mw3-port\gen-map-scripts.py --write` and `python -I tools\aw-port\refresh-helpers.py --write`, then the client build (it mirrors `data\mwx`). The loose `data\mwx\maps\mp\<map>.gsc` wins over the zone's rawfile at load time, so no zone rebuild is needed; both dry runs must report nothing to update before a merge.
