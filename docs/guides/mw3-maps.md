# Porting a Modern Warfare 3 (IW5) map to MWR (H1)

Worked example: `mp_hillside_ss`. Written 9 Dec 2026. State: the pipeline is proven up to the
dump; the dump itself needs the MW3 client binary (see "Prerequisite"). Everything after the
dump is scripted in [`tools/mw3-port/`](../../tools/mw3-port/) and documented here.

Paths used below:

| name | path |
|---|---|
| `MW3` | `F:\games\Call of Duty Modern Warfare 3` (zone data + dedicated-server stub only) |
| `GAME` | `F:\games\Call of Duty Modern Warfare Remastered` (MWR + MWX) |
| `X64ZT` | `F:\x64-zt` (x64-zt source and build) |

## 1. Prerequisite: the MW3 client binary

MW3 zones cannot be converted to H1 by a standalone tool today. The community route
(<https://docs.auroramod.dev/map-porting-iw5>) is a **DLL that runs inside the game process**:
Joelrau's `zonetool.dll` converts the assets of the loaded zone into the H1 layout and dumps
them; `x64zt.exe` then builds the H1 zone.

The game process is required because the DLL uses the game's own zone loader (the assets are
already parsed and resident when it dumps them). A dedicated-server stub is not enough.

What this PC has:

- `MW3\iw5mp_server.exe` (117 744 bytes, 6 sections, 3 404 bytes of code) - a launcher stub, no
  engine.
- `MW3\iw5mp.exe` - **missing**. Steam app `42690` ("Call of Duty: Modern Warfare 3 (2011) -
  Multiplayer") is installed in `D:\SteamLibrary` but its appmanifest has
  `StateFlags 68` (update required), `BytesToDownload 14654921632`, `BytesDownloaded 0`.
  Steam -> MW3 MP -> Properties -> Installed Files -> "Verify integrity of game files"
  restores the binary.
- `F:\games\Call of Duty Modern Warfare 3` and `D:\SteamLibrary\...\Call of Duty Modern Warfare 3`
  are the same content (dedicated-server install, shared folder).

Tools to place in `MW3\` once the binary is there:

| file | source |
|---|---|
| `zonetool_iw5.exe` | <https://github.com/ZoneTool/zonetool-binaries> (launcher for IW5) |
| `zonetool.dll` | <https://github.com/Joelrau/zonetool/releases/tag/latest> (`Release.zonetool.zip`, branch `x64`); the zip names it `ZoneTool.dll`, rename it to `zonetool.dll` - that is the name the launcher loads |

Do not overwrite anything in `MW3\`; both files are new.

Launcher details (from the binary's strings and the zonetool README):

- `zonetool_iw5.exe` starts the game with the DLL injected through `d3d9.dll`/`ddraw.dll`/
  `WINMM.dll`, and looks for the game exe as **`iw5mp_ship.exe`** (or `iw5sp_ship.exe`). The Steam
  install ships `iw5mp.exe`, so keep a copy named `iw5mp_ship.exe` next to it (a new file, nothing
  is modified).
- Run it from the folder that holds `zone\` and `main\`. A copy of the install outside the Steam
  library needs `steam_appid.txt` with `42690` (the MP app id) for the Steamworks check.
- On this PC Steam installs MW3 into `D:\SteamLibrary\steamapps\common\Call of Duty Modern
  Warfare 3`; `F:\games\Call of Duty Modern Warfare 3` is a separate copy that holds only the zone
  data (`zone\`, `main\`), so the client binaries have to be copied over after a Steam verify.
  `F:\hmw-workspace\work\mwx3-hillside\wait-and-dump.ps1` does that and then runs the dump.

## 2. What x64-zt can do without the game (verified 9 Dec 2026)

x64-zt 2 (`develop`) reads IW5 fastfiles directly - no game exe. Build it with the IW5 module:

```powershell
cd F:\x64-zt
tools\build.bat h1+iw5            # cmd splits a "," list, use "+"
# result: build\bin\x64\Release\zonetool.exe   (this set is required for every step in §3)
```

| command | result on `mp_hillside_ss` |
|---|---|
| `zonetool.exe -game iw5 -path <MW3> listzones` | 226 zones (incl. `dlc\*` and `english\*`) |
| `... inspect mp_hillside_ss` | `IWff0100`, 830 assets, 593 script strings, 6 blocks |
| `... verifyzone mp_hillside_ss` | `zone "mp_hillside_ss" passed` |
| `... dumpzone mp_hillside_ss` | `dump\mp_hillside_ss\`: `.csv` (7 727 rows), `.ents`, 5 `.vision`, the 4 map GSC rawfiles, 16 configstring CSVs |
| `... dumpzone mp_hillside_ss --target h1` | `error: no converter from iw5 to h1 in this build` |

So the reader is complete for this map, and the **writers are not**: IW5 is a read-only game in
x64-zt (images, models, materials, worlds are not dumped) and there is no `iw5_h1` converter.
`tools/mw3-port/mw3-analyze.ps1` runs exactly these commands and writes the analysis artifacts
used in §7.

## 3. Dump the map for H1 (in `MW3`, with the game process)

`zonetool_iw5.exe` opens an interactive console after the game finished loading; commands sent
before that are read and dropped, and redirected stdout is block-buffered without
`-unbuffered-io`. Use `tools/mw3-port/mw3-dump.ps1 -Map mp_hillside_ss` (same stdin driver as
the AW port), or by hand:

```
cd MW3
zonetool_iw5.exe -unbuffered-io
# wait ~60-75 s for "initialization complete"
dumpzone mp_hillside_ss H1
```

- Output: `MW3\dump\mp_hillside_ss\` (H1-shaped assets) and `MW3\dump\mp_hillside_ss\mp_hillside_ss.csv`.
- `H1` is the default target; `IW6`, `S1`, `IW7` are the other targets. Do not use `H2` (dump to
  H1, then convert H1 -> H2 with x64-zt).
- Expect a long run (the zone carries 1 337 images, 657 materials, 199 techsets). Wait until the
  folder stops growing (the driver waits for 150 s without a change), then stop the process.
- Unsupported by the DLL: `MenuFile`, `Menu`, `ImpactFx`, `Vehicle`, `AddonMapEnts`. These are
  dropped; `menu` (3) and `impactfx` (1) exist in this zone and will be missing after the port.
  Harmless for a map, but note it in the map report.
- Warnings such as `Could not find mapped X techset for Y techset` / `sortkey` are the normal
  first-pass output; see §6.

## 4. Stage, generate the CSV, build

```powershell
# 1. stage the dump where x64-zt looks for build sources
robocopy <MW3>\dump\mp_hillside_ss <GAME>\zonetool\mp_hillside_ss /E

# 2. common techsets of MWR, so the build stops reporting common ones
cd <GAME>
.\x64zt.exe dumpzone techsets_common_mp
.\x64zt.exe dumpzone techsets_mp_killhouse      # optional, same purpose
# move every dumped techset zone into GAME\zonetool_paths\ (build-time only, never shipped)

# 3. CSV from the staged tree
.\x64zt.exe generatecsv mp_hillside_ss          # -> GAME\zone_source\mp_hillside_ss.csv

# 3b. unmapped techsets (report, then the override table, see section 6)
python tools\mw3-port\fix-materials.py --tree <GAME>\zonetool\mp_hillside_ss --listing <GAME>\asset_listing\h1 --report

# 4. build
.\x64zt.exe buildzone mp_hillside_ss            # -> GAME\zone\mp_hillside_ss.ff (+ .pak)
.\x64zt.exe verifyzone mp_hillside_ss
```

CSV rules that decide whether the map loads at all:

- Every row must use an **H1** type name. A source type name (`col_map_mp` in an IW5 CSV is the
  same in H1, but e.g. `loaded_sound` is not) leaves the zone without that asset.
- The script block at the end of the CSV is written by `generatecsv`:
  `rawfile,maps/mp/<map>.gsc`, `..._fx.gsc`, `maps/createfx/..._fx.gsc`,
  `maps/createart/..._fog.gsc` (and `_precache`/`_art` if present). Keep every row, the files are
  plain GSC and are compiled by the game.
- `rename,<old>,<new>` when the zone name and the map id differ.
- `require,<zone>` when a build needs another zone loaded first (not needed for a self-contained
  map like this one).

## 5. Map script (the part that must be written by hand)

MW3 map scripts are bytecode in the zone; the decompiled sources of MW3 are in
`F:\refs\source\iw5-scripts\` (`maps\mp\mp_dome.gsc` is a good MP example). The MW3 script calls
MW3-only helpers (`_precache`, `createart/_art`, `setdvar r_lightGrid*`, `_audio::add_reverb`).
Write the H1 version instead - same shape as the AW port (`docs/guides/aw-maps.md` step 4):

```gsc
main()
{
	maps\createfx\mp_hillside_ss_fx::main();
	maps\mp\mp_hillside_ss_fx::main();
	maps\mp\_load::main();
	maps\mp\_compass::setupminimap( "compass_map_mp_hillside_ss" );
	game["attackers"] = "allies";
	game["defenders"] = "axis";
}
```

Order matters: effects first, then `_load::main()` (spawn logic, gametype start), then the
compass. `mp_hillside_ss_fx` (the `loadfx` table) and `createfx\mp_hillside_ss_fx` (123 placed
loop sounds) are plain GSC and work unchanged. The `_precache`/`_art` rawfiles stay in the CSV
but are never called.

The vision rawfiles (`vision/*.vision`) are portable text and give the map its look; the
`createart/_fog` script is only called if the script calls it - keep the rawfile, do not call it
until the fog reads correctly.

The compass material `compass_map_mp_hillside_ss` is not in the MW3 map zone (the zone has no
`compass_map_*` image). Until one is made, `setupminimap` shows the default compass; drop the line
if the missing image spams the log, and add the image later (it is a top-down render of the world,
`compass_map_*` in HMW's zones are the reference).

## 6. Techsets, sortkeys, lighting

The first build will report unmapped techsets/sortkeys. That is expected for a DX9 (IW5) -> DX11
(H1) port. Follow <https://docs.auroramod.dev/map-porting-iw5>. The dumper already does most of it
(its table is `src/IW5/Dumper/H1/Assets/Material.cpp` in Joelrau/zonetool):

- Strip `_sat`, `.5x`, `_z`, `iw3/` from the IW5 name.
- Feature names change shape in H1: `s0` -> `sd0`, `o0` -> `om0`.
- The variant follows the material sort key: opaque -> `_nfwpf`, decal -> `_nfwpf_frt_aat`,
  blend -> `_cltrans`.
- Sort keys are remapped (`0`->`1` ambient, `1`->`2` opaque, `2`->`3` sky, `6..16`->`7..17` decal,
  `29..31`->`31..33` blend, `54`->`60` 2d, ...), and then corrected to match the chosen techset.
- Camera region follows the techset (`_cltrans` -> `LIT_TRANS`, `_frt_aat` -> `LIT_DECAL`,
  `_nfwpf` -> `LIT_OPAQUE`).
- `_lmpb_` techsets get `envMapParms.x * 0.1`; `d0`/`q0`/`sd0`/`sr0`/`flag`/`cso`/`zf`/`ct`/
  `shadowcaster`/`objective2` techsets need their extra constant added.
- IW5 state flag `0x2` is not "cull front" and must be cleared.

What is left over is the manual work. `tools/mw3-port/fix-materials.py` lists it and applies a
hand-written table:

```powershell
# after the dump, in the staged tree
python tools\mw3-port\fix-materials.py --tree <GAME>\zonetool\<map> `
    --listing <GAME>\asset_listing\h1 --report
# then fill tools\mw3-port\techset-overrides.txt and apply it
python tools\mw3-port\fix-materials.py --tree <GAME>\zonetool\<map> `
    --listing <GAME>\asset_listing\h1 --apply tools\mw3-port\techset-overrides.txt --write
```

`mp_hillside_ss` measured against the H1 listing (4957 techsets):

| item | value |
|---|---|
| techsets in the zone | 200 |
| names the dumper's own table covers | 85 |
| names that need a mapping (77 `_hsm_`, 2 ocean, 36 variants/effect/unlit) | 115 |
| H1 techsets with `_hsm_` | 0 - the family does not exist in H1 |

`_hsm_` is the biggest group for this map. Map it to the `_sm_` family of the same feature set and
check the speculars in game (`_lmpb_`-style over-bright speculars are a known symptom).

Other first-pass fixes:

- Reference rows (`type,,name`) are not usable as build sources; use a zone dump instead.
- `mc_ambient_t0c0_nfwpf` / `..._nocast` give fullbright foliage; replace with `mc_l_sm_t0c0_nfwpf`.
- Still fullbright: `r_lightGridNonCompressed 1` (test only, not a fix).
- Crash `0x1406B33F4` at map load = a bad material. From the private match screen:
  `devmap mp_hillside_ss;debug_materials 1`, the last material printed before the crash is the
  broken one.
- Keep every mapping in one place (the dumper's table or `techset-overrides.txt`) so the next map
  benefits.

For reference, `GAME\hmw-usermaps\mp_courtyard_ss` is an existing MW3 -> H1 port. Its zone is the
target layout to compare against: `netconststrings` `ncs_*_level` (24), `aipaths`, `phys_worldmap`,
`lightdef`, and H1 techsets (`mc_l_sm_r0c0n0sd0p0_nfwpf`, `wc_l_sm_*`).

## 7. `mp_hillside_ss` in numbers (measured with the offline reader)

| item | value |
|---|---|
| zone | `zone\dlc\mp_hillside_ss.ff` 44 605 461 B; patch `zone\english\patch_mp_hillside_ss.ff` 24 597 B |
| zone asset list | 830 assets |
| assets incl. dependencies | 6 374 in-zone + 1 353 referenced |
| in-zone types | pixelshader 1789, image 1337, xmodelsurfs 874, material 657, vertexshader 565, xmodel 438, techset 199, sound 184, fx 131, phys_collmap 80, physpreset 30, loaded_sound 25, stringtable 16, scriptfile 11, rawfile 9, vertexdecl 8, xanim 7, menu 3, lightdef 2, and 1 each of gfx_map, com_map, col_map_mp, map_ents, glass_map, fx_map, impactfx, menufile, sndcurve |
| game modes in the zone | 16 configstring tables: conf, ctf, dd, dm, dom, grnd, gun, infect, jugg, koth, oic, sab, sd, tdef, tjugg, war |
| scripts | `maps/mp/mp_hillside_ss_fx.gsc` (loadfx table), `maps/createfx/mp_hillside_ss_fx.gsc` (123 CreateFX entities), `maps/createart/mp_hillside_ss_fog.gsc` (vision set), 5 `vision/*.vision` |
| entities | `maps/mp/mp_hillside_ss.d3dbsp.ents`, 49 490 chars, tokenized (numeric keys) - the DLL converts it to H1 tokens |
| map | Hillside, one of the cut/unreleased MW3 maps; it reuses Meteora effects (`..._mp_meteora`) |

The map is self-contained (it ships its own images/materials/techsets), so the port does not
depend on MW3 `common_mp` assets - only the techset mapping does.

## 8. Deploy as an MWX usermap

HMW usermap layout: `GAME\hmw-usermaps\<map>\<map>.ff` (+ `<map>.pak`; HMW's stock usermaps
also have `<map>_load.ff`, this flow does not produce one and the client does not need it:
`usermap_exists()` checks `<map>.ff` only).

```powershell
New-Item -ItemType Directory -Force <GAME>\hmw-usermaps\mp_hillside_ss
Copy-Item <GAME>\zone\mp_hillside_ss.ff,<GAME>\zone\mp_hillside_ss.pak <GAME>\hmw-usermaps\mp_hillside_ss\
```

`tools/mw3-port/mw3-build.ps1 -Deploy` does steps 4 and 8 in one run.

## 9. Menu integration

The MWX menu already has HMW's "Modern Warfare 3" tab: its map data lives in
`package.loaded["data.iw5_maps"]`. `data/mwx/ui_scripts/mw3_maps/__init__.lua` appends the MW3
set (Hillside first, then the other 14 MW3 zones) to that table. The tab then lists them like
stock maps, and only entries whose usermap folder exists are shown (`mwx_usermaps` dvar, built by
the client from `GAME\hmw-usermaps`).

Entry fields (same shape as `ui_scripts/aw_maps`):

```lua
{ loadName = "mp_hillside_ss", name = "Hillside", description = "Modern Warfare 3",
  image = "loadscreen_mp_hillside_ss", game = "Modern Warfare 3" }
```

- `loadName` is the usermap folder and the map id.
- `image` is an H1 image name used by the map card; the map zone must contain it. MW3's own
  loadscreen cannot be extracted without the client (x64-zt has no IW5 image dumper), so the
  image is a TODO for the first port: dump the H1 `loadscreen_*` of a similar map, or add the
  image to the zone later.
- Text is shown with `Engine.Localize(name)`, so a plain string works; the `MPUI_<map>` keys are
  only needed for stock HMW maps.

## 10. Test list (per map)

1. `map <map>` on a dedicated server, then `spawnBot 4`: bots join and score.
2. `load_times`/`mwx-logs`: the zone loads without a missing-asset fallback (default
   material/image/model/sound/fx must not appear in the log).
3. Each mode: dm, war, dom, sd, ctf, koth, sab, conf, grnd, gun, infect, jugg, oic, tdef, tjugg,
   dd - spawns work and the minimap shows the compass material.
4. Collision: ladders, mantle, water, glass.
5. Look: no fullbright models, no red/white materials, fog and sun match the MW3 map.
6. Menu: the map appears in the MW3 tab, card image, name and description, vote/preview.

## 11. Checklist for the next MW3 map

- [ ] `iw5mp.exe` present (§1), `zonetool_iw5.exe` + `zonetool.dll` in `MW3\`
- [ ] `tools/mw3-port/mw3-analyze.ps1 -Map <map>` (offline sanity: verifyzone + CSV + scripts)
- [ ] `tools/mw3-port/mw3-dump.ps1 -Map <map>` (H1 dump)
- [ ] `tools/mw3-port/mw3-build.ps1 -Map <map> -Stage -Csv -Build -Deploy`
- [ ] `fix-materials.py --report` and the override table (§6)
- [ ] map GSC (§5), CSV script block, `rename` rows
- [ ] test list (§10) on the DS with bots, every mode
- [ ] menu entry in `mw3_maps/__init__.lua` + card image
- [ ] one paragraph in this file: map name, zone size, asset count, what was special

## 11b. Tools in `tools/mw3-port/`

| file | job |
|---|---|
| `mw3-analyze.ps1` | offline read of the MW3 zone with x64-zt: verifyzone, asset list, rawfiles, numbers |
| `mw3-dump.ps1` | drives `zonetool_iw5.exe` + `zonetool.dll` and waits for the H1 dump |
| `mw3-build.ps1` | stage, `generatecsv`, script-block fix, `buildzone`, `verifyzone`, deploy to usermaps |
| `fix-materials.py` | report/apply the unmapped techsets of a dump (§6) |
| `techset-overrides.txt` | the hand-written `iw5_name,h1_name` table that `fix-materials.py` applies |

## 12. Known issues to watch for

- Dedicated-server abort `0xC0000409` after a converted map loads: seen once on the AW port
  (`docs/guides/aw-maps.md`); the same fail-fast would need a cdb run with
  `sxe -c "kv; ~*k; .dump /ma ...; q" 0xC0000409`.
- "waiting for more players": add a `script_model` entity at `0 0 0` to the `.ents`
  (<https://docs.auroramod.dev/zonetool-extra>).
- MW3 `Menu`/`ImpactFx`/`Vehicle` assets are dropped by the DLL; do not add them to the CSV.
- The MW3 zone's `stringtable` configstrings (`mp/configstrings/cs_pc_<map>_<mode>.csv`) are mode
  spawn tables; HMW's gametypes do not read them. Spawns come from the entity string, so check
  each mode's spawns in game.
