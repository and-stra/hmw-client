# Porting a Modern Warfare 3 (IW5) map to MWR (H1)

Worked example: `mp_hillside_ss`. Written 9 Dec 2026. State: the zone is read and analysed, the
build/deploy/menu steps are scripted and documented; the IW5 -> H1 asset conversion is the open
part (see §1). Everything else is in [`tools/mw3-port/`](../../../tools/mw3-port).

Paths used below:

| name | path |
|---|---|
| `MW3` | `F:\games\mw3-run` (run root on F:; root files copied, `zone`/`main`/`dlc`/`miles`/`Redist` are junctions to `MW3_SOURCE`, `dump`/`zonetool`/`asset_listing`/`players*`/`admin` are real folders) |
| `MW3_SOURCE` | `D:\Games\Call of Duty Modern Warfare 3` (the 32-bit copy, **read-only**: nothing is added, changed or deleted there; the tools refuse a run root on `D:`) |
| `STEAM_MW3` | `D:\SteamLibrary\steamapps\common\Call of Duty Modern Warfare 3` (the 64-bit Steam install, not used) |
| `GAME` | `F:\games\Call of Duty Modern Warfare Remastered` (MWR + MWX) |
| `X64ZT` | `F:\x64-zt` (x64-zt source and build) |

## 1. The route: 64-bit re-release, no 32-bit toolchain

**Fact (9 Dec 2026): the Steam build of MW3 is 64-bit.** `iw5mp.exe` in `STEAM_MW3` is
`PE32+`/`0x8664`, built 2026 (`C:\trees\iw5\game\pc\iw5mp_ship.pdb`), and it imports
`steam_api64.dll`/`bink2w64.dll`. `iw5mp_server.exe` is a 117 KB x64 stub; `iw5mp.exe -dedicated`
runs as the server. The zone files are still the 2011 32-bit format (`IWff0100`), which is why a
64-bit reader can load them.

Consequence: the documented IW5 route
(<https://docs.auroramod.dev/map-porting-iw5>, "Joelrau's zonetool DLL") **cannot run on this
install**. Both parts are 32-bit:

- `zonetool_iw5.exe` (ZoneTool/zonetool-binaries, built 2015) is a patched 32-bit *dedicated
  server* (`iw5mp_server.exe` module name) that imports the Steam API and d3d9 from
  `zonetool.dll`. On this PC it dies at startup: `0xC0000005` at `iw5mp_server+0x2581f0`, a
  `memcpy` from a null pointer (a per-index function table returns null). Tried: no args,
  `-dedicated`, `+map`, `steam_appid.txt` 42690/42750, no appid, MWR's x86 `steam_api.dll` renamed
  to `zonetool.dll`, Joelrau's release and debug DLL, from `MW3` and from `STEAM_MW3`, before and
  after the Steam install completed - same crash every time.
- Joelrau's `zonetool.dll` is x86 (`0x14c`); it cannot be loaded into the x64 client.

So the only route on this install is a **64-bit converter**: extend x64-zt (`src/convert/iw5_h1`)
so that the assets it already reads (§2) are converted to the H1 layout. That is a code project,
not a tool run; `src/convert/iw5_iw7` (same source game, v2 structure) and `src/convert/s1_h1`
(same target game) are the two references, and the legacy 32-bit IW5->H1 logic in
Joelrau/zonetool (`src/IW5/Dumper/H1/`) is the conversion reference.

Until that converter exists, an old 32-bit MW3 install (2011 depot, `iw5mp.exe` `PE32`/`0x14c`) is
the only way to use the tool route: it can run `zonetool_iw5.exe` + `zonetool.dll` exactly as the
docs describe.

What this PC has (checked 9 Dec 2026):

| file | state |
|---|---|
| `STEAM_MW3\iw5mp.exe` | present, x64, 2026 build, runs (`-dedicated` stays up) |
| `STEAM_MW3\iw5mp_server.exe` | 117 KB x64 stub |
| `STEAM_MW3\zone\dlc\*` | **not** in the Steam install; the DLC zones live in `MW3\zone\dlc\` |
| `MW3\zone\dlc\mp_hillside_ss.ff` | 44 605 461 B, `IWff0100`, 830 assets |
| Steam app 42690 | `StateFlags 4`, 23.4 GB on disk, download complete |

`F:\hmw-workspace\work\mwx3-hillside\wait-and-dump.ps1` is the watcher that waited for the Steam
install and tried the 32-bit dump; keep it only as the record of that attempt.

### 1b. Getting the 32-bit build (pre-2026 depots)

Activision replaced the 32-bit executables with 64-bit ones in September 2026; the 32-bit
content is still downloadable from the pre-2026 depot manifests, with the Steam account that owns
the game. Open the Steam console (`Win+R` -> `steam://open/console`), then run the lines one by
one and wait for `Depot download complete`:

```
download_depot 42690 42682 2661317971072643596      # content (main iwds, zones), 32-bit
download_depot 42690 42691 4104640605720756125      # MP binaries: iw5mp.exe (PE32/0x14c)
download_depot 42690 42683 1595601894688570808      # English localization
download_depot 42750 42751 9089183337461621316      # 32-bit dedicated server (iw5mp_server.exe, 4 077 480 B)
```

DLC (only the ones owned; the 32-bit map zones we already have are the same `IWff0100` format):

```
download_depot 42690 42695 9005316271397236436      # Collection 1
download_depot 42690 42696 2478272765185873756      # Collection 2
download_depot 42690 42697 5810618727794750362      # Collection 3: Chaos Pack
download_depot 42690 42698 5997898371746217629      # Collection 4: Final Assault
```

Then:

1. The depots land in `...\Steam\steamapps\content\app_<appid>\depot_<id>\`.
2. Build a **separate** 32-bit copy (do not overwrite the live install):
   `F:\games\Call of Duty Modern Warfare 3 32bit`, with `depot_42682`, `depot_42683`, the DLC
   depots and `depot_42751` merged into it, plus `zone\dlc` from the F: copy.
3. Check `iw5mp.exe` is `PE32`/`0x14c` and `iw5mp_server.exe` is 4 077 480 B before running
   anything.
4. Steam -> MW3 -> Properties -> Updates -> "Only update this game when I launch it", or it will
   put the 64-bit build back.

`zonetool_iw5.exe` is a patched 32-bit *dedicated server*: it needs the 32-bit `main\` iwds
(step 1), not `iw5mp.exe`. The 2015 binary cannot read the 2026 iwd set, which is the most likely
reason it dies at startup on the 64-bit install.

Sources: Steam guide "CoD MW3: How to Install the Old (Stable) 32-Bit Version (+DLC)"
(<https://steamcommunity.com/sharedfiles/filedetails/?id=3796576439>), gist "Alterware/Plutonium
compatible Steam depots" (<https://gist.github.com/Josu-A/b3698ee46b66225401a5583044f5789a>),
SteamDB depot 42682/42691 history. Manifests change; re-check before use.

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

## 3. Dump the map for H1 (only on a 32-bit install, see §1)

This section is the documented community route. It needs a **32-bit** MW3 (`iw5mp.exe` `PE32`,
2011 depot); on the 64-bit Steam build of this PC `zonetool_iw5.exe` crashes at startup (§1).
It is kept because it is the fastest route when an old install exists, and because its output is
the input that `mw3-build.ps1` expects - a `dump/<map>/` tree in H1 layout plus the CSV.

`zonetool_iw5.exe` opens an interactive console after the game finished loading; commands sent
before that are read and dropped. **Start it with no arguments**: it exits cleanly (code 0) on
`-dedicated`, on `+set` lines and on `-unbuffered-io` (that flag belongs to x64-zt, not to this
tool). Use `tools/mw3-port/mw3-dump.ps1 -Map mp_hillside_ss` (same stdin driver as the AW port),
or by hand:

```
cd MW3
zonetool_iw5.exe -unbuffered-io
# wait ~60-75 s for "initialization complete"
dumpzone mp_hillside_ss H1
```

- Output: `MW3\dump\mp_hillside_ss\` (H1-shaped assets) and `MW3\dump\mp_hillside_ss\mp_hillside_ss.csv`.
- **Use the Debug build of the DLL** (`Debug.zonetool.zip`). The release DLL (2026-08 build) crashes
  with `0xC0000005` after ~24 dumped files on both `mp_dome` and `mp_hillside_ss`, right after the
  first `PhysCollmap ... generated` line; the Debug DLL of the same release dumps `mp_dome`
  completely (2 312 files, 275 MB). Both DLLs are x86 and both import the same Steam/d3d9 proxies,
  so this is a release-build bug, not a setup problem.
- The tool writes to its **own console** and ignores stdin. Send commands with
  `F:\hmw-workspace\work\mwx3-hillside\zt-console.ps1 -ProcessId <pid> -Send "dumpzone <map> H1`r"`
  (`WriteConsoleInput`), and read the output with `-Read`; `zt-run.ps1` does both and keeps the
  console text in a log, which is the only way to see why a dump stopped.
- `H1` is the default target; `IW6`, `S1`, `IW7` are the other targets. Do not use `H2` (dump to
  H1, then convert H1 -> H2 with x64-zt).
- Expect a long run (the zone carries 1 337 images, 657 materials, 199 techsets). Wait until the
  folder stops growing (the driver waits for 150 s without a change), then stop the process.
- Unsupported by the DLL: `MenuFile`, `Menu`, `ImpactFx`, `Vehicle`, `AddonMapEnts`. These are
  dropped; `menu` (3) and `impactfx` (1) exist in this zone and will be missing after the port.
  Harmless for a map, but note it in the map report.
- Warnings such as `Could not find mapped X techset for Y techset` / `sortkey` are the normal
  first-pass output; see §6.

### A dump that crashes (`mp_park`, `mp_restrepo_ss`) - solved 15 Dec 2026

Use `tools\mw3-port\mw3-dump-cdb.ps1 -Map <map>`: it runs the DLL under cdb with a breakpoint
that works around the crash, and both maps dump completely (Liberation 2 735 files / 9 301 CSV
rows, Lookout 2 580 / 9 618; one fix each). The cause, from a full dump of the crash: the
physcollmap log line is only the last one printed. The fault is in the conversion of the weapon
`turret_minigun_mp`. A NULL `char*` field reaches the `strlen` loop of the DLL's
`std::string`-from-`char*` helper (`zonetool+0x1AC14`, called from `+0x18355`). The breakpoint
swaps a NULL there for `""` (`zonetool+3`, a zero byte in the PE header). The DLL on disk is not
changed. The weapon itself is replaced in the port anyway (misc_turret, §4).
cdb traps: the `-cf` commands run at the first stop, so do not pass `-g` (else the first stop is
the crash). Do not `sxi wos`: 32-bit breakpoints arrive as WOW64 breakpoints. Use forward slashes
in `.dump` paths inside a quoted `sxd -c2` command.

The old notes (before the fix):


Joelrau's Debug DLL can die inside the H1 physcollmap conversion. `mp_restrepo_ss` (Lookout) exits
with `0xC0000005` twice at the same place, right after
`PhysCollmap geom 0 (type 0) for com_cellphone_on generated` (7 067 788 B / 138 files), so the
zone is unusable - the dump must be restarted, there is no resume. What to try, in this order:
the Release DLL (`tools\release\ZoneTool.dll`, same tool, better optimised, crashes elsewhere),
another zone first (`common_mp`) so the shared asset is already converted, or skip the map until
the converter handles `type 0` physcollmap geometry. Do **not** build a zone from a truncated dump.

## 4. Stage, generate the CSV, build

```powershell
# 1. stage the dump where x64-zt looks for build sources (mw3-build.ps1 -Stage)
robocopy <MW3>\dump\mp_hillside_ss <GAME>\zonetool\mp_hillside_ss /E

# 2. H1 techsets into GAME\zonetool_paths\ (build-time only, never shipped). The build needs every
#    techset the converted materials reference; they are spread over the per-map techset zones and
#    the post-gfx zones, not only techsets_common_mp:
cd <GAME>
foreach ($z in (& .\x64zt.exe listzones) -match '^techsets') { .\x64zt.exe dumpzone ($z -replace '\.ff$','') }
.\x64zt.exe dumpzone code_post_gfx ; .\x64zt.exe dumpzone code_post_gfx_mp ; .\x64zt.exe dumpzone common_mp
#    move each dump\<zone> to zonetool_paths\<zone>

# 3. CSV from the staged tree (mw3-build.ps1 -Csv)
.\x64zt.exe generatecsv mp_hillside_ss          # -> GAME\zone_source\mp_hillside_ss.csv

# 3b. techsets that no zone provides: report, fill tools\mw3-port\techset-overrides.txt, apply
python tools\mw3-port\fix-materials.py --tree <GAME>\zonetool\mp_hillside_ss `
    --listing <GAME>\asset_listing\h1 --available <GAME>\zonetool_paths --report
python tools\mw3-port\fix-materials.py --tree <GAME>\zonetool\mp_hillside_ss `
    --listing <GAME>\asset_listing\h1 --available <GAME>\zonetool_paths `
    --apply tools\mw3-port\techset-overrides.txt --write

# 3c. particle effects: park them for the first build (see "fx" below)
Rename-Item <GAME>\zonetool\mp_hillside_ss\effects <GAME>\zonetool\mp_hillside_ss\effects.disabled

# 4. build (mw3-build.ps1 -Build)
.\x64zt.exe buildzone mp_hillside_ss            # -> GAME\zone\mp_hillside_ss.ff
.\x64zt.exe verifyzone mp_hillside_ss
```

Result for `mp_hillside_ss` (10 Dec 2026): `zone\mp_hillside_ss.ff` 167 330 859 B, `verifyzone`
passed, 13 488 asset base, deployed as `GAME\hmw-usermaps\mp_hillside_ss\` (`mp_hillside_ss.ff` +
`mp_hillside_ss.arena`).

### fx (particle effects)

- The DLL dumps effects as `effects\<name>.json`. x64-zt reads them natively: its `fx::json` reader
  expects exactly that schema (same keys as its own H1 dump: `name`, `flags`, `totalSize`,
  `msecLoopingLife`, `elemMaxRadius`, the occlusion fields, `occlusionQueryScaleRange`, `elems[]`;
  each elem has `type` = `looping`/`oneshot`/`emission`, the `spawn.*`/`atlas.*` fields with dotted
  keys, `elemType`/`elemLitType` as `FX_ELEM_TYPE_*`/`FX_ELEM_LIT_TYPE_*` names, `velSamples`,
  `visSamples`, `visuals[]`, `collBounds`, `effectOnImpact/Death/Emitted.handle`, `extended`).
- **x64-zt bug (fixed 10 Dec 2026)**: `sort_and_count_elems` inserted from
  `std::array<ordered_json, elem_type_count> categorized_data{}` whose unused categories stay
  *null*, so `data.insert(end, category.begin(), category.end())` threw
  `[json.exception.invalid_iterator.202] (/elems) iterators first and last must point to arrays` for
  every fx that has at least one elem (x64-zt's own dump too). Fix: initialise each category as an
  array. Committed in `F:\x64-zt` on branch **`mw3-fx-fix`**, commit **`cb42bda9`** (`h1: initialise
  the fx elem categories as arrays`); merge it into the x64-zt branch that builds the port before
  the next dump/build. After it, the map builds with 90 real fx assets (94 rows, 4 references).
- Proof set: `water/bubble_trail01`, `water/body_splash`, `water/player_water_wake` (all real assets
  in the built zone; `listzone` shows them without the `,,` reference marker).

### Images, compass, preview (streamed textures)

The DLL's `GfxImage::dump` only writes world images (`*light*`, `*refle*`, `$outdoor`); MW3 keeps the
material textures, the compass and the preview images streamed in `main\iw_*.iwd`. x64-zt's H1 image
asset falls back to `images\<name>.iwi` (`gfx_image::parse_custom` -> `iwi::parse`), so the textures
are extracted from the iwds into the staged tree:

```powershell
python tools\mw3-port\mw3-extract-textures.py --mw3 <MW3> --tree <GAME>\zonetool\<map> `    --csv <MW3>\dump\<map>\<map>.csv
```

The extractor takes the names from the dump's CSV **and from every material in the tree**
(`textureTable[*].image`) - the authored `zone_source\<map>.csv` only names a handful of images, so
without the material scan a map builds with 141-byte stubs for every texture (Aground: 3 images
found instead of 1 037).

- Getaway: 1 342 of 1 363 names extracted (the 21 missing are the world images the DLL already
  dumped); `hillside_grout_col` went from a 141-byte stub to a 22 KB image, the zone from 40 MB to
  167 MB. Aground: 1 037 of 1 038 (`~envbrdflut_ggx_16-rg` is H1-only), zone 206 MB.
- `compass_map_<map>` comes from `images\compass_map_<map>.iwi`, so the `setupminimap` call in the
  map script has its material.
- The preview images are added to the CSV (`image,preview_<map>`, `image,preview_<map>_lobby`) so
  the arena can use them as `mapimage`.
- **Run the extraction before the first build**, and **stop the game before every build**: a
  running `mwx.exe` keeps `<map>.ff` mapped, the build prints "Fastfile written" but the file stays
  the old one - the map keeps rendering with the stub textures (this cost an hour on Aground: three
  builds in a row produced the identical 57 788 660-byte zone).

### Arena / menu registration

The map is registered like the AW maps: a `<map>.arena` next to the zone in the usermap folder
(`tools\mw3-port\templates\<map>.arena` -> `-Deploy`). `arena.cpp` resets the arena list, parses
HMW's `mp/basemaps.arena`, then parses `hmw-usermaps/<ui_mapname>/<ui_mapname>.arena`; the client
caps the engine list at 128 entries; since ARENA-LAZY the engine only gets the base list plus the
current usermap ([../arena.md](../arena.md)). HMW's own list (75 entries in `mp/basemaps.arena`, in
`hmw_patch_code_post_gfx_mp`) does not contain `mp_hillside_ss`, and it lives inside HMW's zones
(never edited), which is why the per-map arena file is the route - the same one the AW maps use.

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
Write the H1 version instead - same shape as the AW port (`docs/subsystems/ports/aw-maps.md` step 4):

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

### The env table is one light per env, and the surfaces keep their light (23 Dec 2026, corrected)

**Correction of the 23 Dec morning note.** That note read `src\convert\iw5_iw7` and `s1_h1`. Our
ports are dumped with target **H1** (`tools\mw3-port\mw3-dump.ps1`: `$Target = 'H1'`), so the
converter is `src\convert\iw5_h1`, and there the surface keeps its light:

- `iw5_h1\assets\gfxworld.cpp:739` writes `laf.fields.primaryLightEnvIndex =
  source laf.fields.primaryLightIndex`. `iw5_h1\assets\comworld.cpp:119-129` builds
  `primaryLightEnvCount = primaryLightCount + 1` envs, env i = `{light i}`, and the last env =
  `{2047}`. `gfxworld.cpp:102` sets the same count. So "0 surfaces carry a primary light" is wrong.
- Every surface's `laf.flags` keeps the source bit 0x1 (`GFX_SURFACE_CASTS_SUN_SHADOW`); nothing else
  of `laf` is converted.

Measured with `work\mw3-port\gfxmap.py`, which replays `gfxworld::parse` over the real port data in
`GAME\zonetool\<map>` (surfaces, not the source):

| map | surfaces | primaryLightEnvIndex (env:count) | laf.flags | lightmapIndex |
|---|---|---|---|---|
| Lookout `mp_restrepo_ss` | 3085 | 0:1431 1:1285 2:153 3:109 4:30 5:18 6:59 | 0x0:294 0x1:2791 | 0 on all |
| Gulch `mp_moab` | 7008 | 0:3616 1:236 2:3031 4:28 5:38 6:59 | 0x0:517 0x1:6491 | 0 on all |
| Vortex `mp_six_ss` | 2481 | 0:1081 1:1318 2:17 3:40 4:13 5:6 6:6 | 0x0:444 0x1:2037 | 0 on all |
| stock `mp_shipment` | 10928 | 0:6192 1:4669 2:11 4:11 5:4 6:10 8:11 9:1 10:11 11:6 19:2 | 0x1:6806 0x5:5 0x9:4117 | 0:7619 1:3056 2:215 31:38 |
| stock `mp_crash` | 31583 | 0:19386 1:10612 2:34 ... 192:1 (66 distinct envs) | 0x0:653 0x1:18897 0x8:34 0x9:11999 | 0:27460 1:3648 31:475 |

The lights behind the envs (`work\mw3-port\light-inv.py` on the port's com_map): Lookout 7 lights
(`lastSunPrimaryLightIndex` 1) - light 0 type none, light 1 directional, lights 2-6 spot; Gulch 7
(`lastSun` 2) - 2 directional, 2 spot, 2 omni; Vortex 7 (`lastSun` 1) - 1 directional, 5 spot. Stock
`mp_crash` has light 0 type none too, so that entry is normal.

So the port's difference to stock is the **shape of the env table**, not a missing light: stock envs
are *sets* (`mp_shipment` 25 envs, 17 with 2-4 lights, 12 containing the sun; `mp_crash` 326 envs,
291 multi; `mp_carentan` 415, 347 multi), the port's are singletons. A surface whose primary light is
a spot therefore gets that spot alone: where the spot does not reach (cone, radius, or a shadowed
spot) the surface draws with its lightmap only. That fits Gulch's ground under the overhang and the
Vortex barn floor. It does **not** fit Lookout's black rock in the open: 2716 of 3085 Lookout
surfaces are on env 0/1, i.e. the two sun lights.

`lightmapIndex`: every port surface is 0 and `lightmapCount` is 1, so the `0x1F` -> 0 rewrite
(`iw5_h1\assets\gfxworld.cpp:742`) cannot be counted from the port dump - the dump holds the value
after the rewrite. Stock H1 keeps `0x1F` (`mp_shipment`: 38 of 10928 surfaces), so the rewrite does
erase a real value, and only a converter log can say how many surfaces a map has.

`work\mw3-port\gfxmap.py <map>.gfxmap [--near x y z --radius 600 --commap <map>.commap.json]` lists the
surfaces around a point with their material, env (and the light type behind it), lightmap and flags, so
a spot from a screenshot can be answered in one call once its `setviewpos` is known.

Next steps, cheapest first (no rebuild done):
1. Log in `iw5_h1\assets\gfxworld.cpp` the count of surfaces with source `lightmapIndex == 0x1F`, per
   map. One dump, no rebuild.
2. Give the env table stock shape: build the envs as *sets* from the surfaces (a first pass over
   `dpvs.surfaces`) - sun alone, spot alone, sun+spot (max 4) - instead of one env per light.
3. `laf.flags`: the port keeps 0x1 on 2791/6491/2037 surfaces; the 294/517/444 with 0x0 are worth a
   look once the envs are sets.

### Offshore smoke (23 Dec 2026, corrected)

Same correction: the effect conversion is `src\convert\iw5_h1\assets\fxeffectdef.cpp`, not
`iw5_iw7\assets\particle_system.cpp`. The port's effect data (`work\mw3-port\fx-offshore.py` on
`GAME\zonetool\mp_roughneck\effects\maps\mp_roughneck\`):

| effect | elemMaxRadius | max spawnFrustumCullRadius | life | fadeInfo/fadeOutInfo |
|---|---|---|---|---|
| `mp_rn_distantsmoke` | **0** | 0 | 20000 | 0 / 0 |
| `mp_rn_mist` | **0** | 0 | - | 0 / 0 |
| `mp_rn_roomsmoke` | 300 | 300 | 5000 | 0 / 0 |
| `mp_rn_lightsmoke` | 250 | 250 | 3000-4000 | 0 / 0 |
| `mp_rn_steam` | 100 | 100 | - | 0 / 0 |

All elements are `SPRITE_BILLBOARD`, `elemLitType LIGHTGRID_SPAWN_SINGLE`, `sortOrder 5`,
`hdrLightingFrac 1.0`, `shadowDensityScale 1.0`, `spawn.looping.count 2147483647`. What the converter
really does (`fxeffectdef.cpp`):

- `elemMaxRadius = max(spawnFrustumCullRadius)` over the elements (lines 200-203) - so it **is**
  written, and the two zero radii above are the source's own zeros, not a dropped field.
- `fadeInfo` from the source, **`fadeOutInfo = 0` unconditionally** (line 448), `emissiveScaleScale`
  0, `hdrLightingFrac` 1.0 (0.0 for unlit and for `distort` materials), `shadowDensityScale` 1.0.
- Materials come from the fixed name table in `iw5_h1\assets\material.cpp` (`wc_`/`mc_`/plain
  families), not from a per-material analysis, so a techset choice can only be changed in that table
  or in `tools\mw3-port\techset-forced.txt`.

Stock H1 control (`tmp\day3-look\dump\mp_crash\effects`, 90 `.fxe`): 62 of 90 effects have a non-zero
`elemMaxRadius`; the large smoke ones are 1500-2182 (`battlefield_smokebank_s` 2182,
`hallway_smoke_light` 1500, `smoldering_smk_thin_black` 1604). A 20000 ms billboard with radius 0 is
therefore outside what stock ships.

| symptom | candidate | cheapest test |
|---|---|---|
| flickers far while moving | `mp_rn_distantsmoke` / `mp_rn_mist` have `elemMaxRadius 0`: the effect's bounds are a point, so the frustum test pops it | set `elemMaxRadius` (and the elements' `spawnFrustumCullRadius`) in the fx JSON to the sprite extent (2048 fits the stock range), rebuild the fx zone only |
| too dense | `fadeOutInfo = 0` for every element: no fade-out, a puff vanishes at full opacity; and `fadeInfo 0` means no fade-in either | set `fadeOutInfo`/`fadeInfo` in the JSON (a stock value is 1-3, the field is an `FxFadeInfo` index) or make the converter copy the source's `fadeOutInfo` |
| near looks odd | the material: `_nofog` techsets and `featherParms` (1/z, z) with z 3 for fog (stock `gfx_mist`: 0.025, 40) | one build with the `_fog` techset for `gfx_fog_wisp_afm_z3_nofog`, same spot |

No rebuild was done; the JSON values above are the build input the next zone build reads.


### The dumper can map *to* the wrong H1 techset (`techset-forced.txt`)

`techset-overrides.txt` only sees techsets that no H1 zone provides. The dumper's own table can also
pick an H1 techset that *exists* but blends wrong, and nothing reports that - you only see it in
game. The `mc/` (material copy) family loses its suffix: MW3's additive
`mc_effect_zfeather_falloff_{add_lin_,add_}nofog_eyeoffset` (the pool/flood-light beam and lens-flare
planes of `hillside_light_exposed_can_on`) came out as `effect_blend_ndw` (**alpha** blend). Both
godray textures are opaque (DXT1 / `BITMAP_RGB`, no alpha), so the planes drew as **black squares
with the glow in the middle** - the "pool lights are broken" bug.

Forced remaps live in `tools/mw3-port/techset-forced.txt`, keyed by the IW5 name (the dumper writes
it to `techniqueSet->og_name`), applied with `--force` so the override also replaces a mapping that
"resolved":

```powershell
python tools\mw3-port\fix-materials.py --tree <GAME>\zonetool\<map> --listing <GAME>\asset_listing\h1 `
    --apply tools\mw3-port\techset-forced.txt --force --write
```

Audit every port for the same trap: a material whose IW5 techset has `_add`/`screen` but whose H1
techset has no `add` is suspect (one line of Python over the JSONs; for `mp_hillside_ss` this was
the only remaining mismatch after the fix). Also check the reverse: a blend/screen effect mapped to
`add` blows out to white.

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
| map | **Getaway** (the retail name of `mp_hillside_ss`; zone names and map names differ: `mp_courtyard_ss` = Erosion, `mp_meteora` = Sanctuary, `mp_italy` = Piazza, `mp_park` = Liberation, `mp_moab` = Gulch, `mp_nola` = Parish, `mp_qadeem` = Oasis, `mp_cement` = Foundation, `mp_burn_ss` = U-Turn, `mp_crosswalk_ss` = Intersection, `mp_restrepo_ss` = Lookout, `mp_six_ss` = Vortex, `mp_shipbreaker` = Decommission, `mp_roughneck` = Offshore, `mp_morningwood` = Blackbox). It reuses Meteora effects (`..._mp_meteora`) |

The map is self-contained (it ships its own images/materials/techsets), so the port does not
depend on MW3 `common_mp` assets - only the techset mapping does.

State of the build (10 Dec 2026):

| item | state |
|---|---|
| zone | `zone\mp_hillside_ss.ff` 167 330 859 B, assetbase 13 488, `verifyzone` passed |
| world | gfx_map, com_map, col_map_mp, map_ents, glass_map, fx_map, phys_worldmap all present |
| content | 1 342 real textures (from the iwds), 508 materials, 299 xmodels, 46 phys_collmaps, 54 loaded sounds |
| fx | 90 real fx assets (94 rows, 4 references) - `bubble_trail01`, `body_splash`, `player_water_wake`, ... |
| deployed | `GAME\hmw-usermaps\mp_hillside_ss\` = `.ff` + `.arena` (arena name "Getaway", image `preview_mp_hillside_ss`) |
| compass | `compass_map_mp_hillside_ss` present (from `images\compass_map_mp_hillside_ss.iwi`) |
| aipaths | **missing**: the dumper writes no `aipaths` -> no native bot pathing; Bot Warfare's `wps_getaway` is the fallback (§10b) |
| netconststrings | 24 rows as references, the DLL did not generate the `ncs_*_level` tables |
| techsets | 9 remapped by hand (24 materials), provisional |

## 7b. Ports so far

| map | retail name | zone (deployed) | assets | notes |
|---|---|---|---|---|
| `mp_hillside_ss` | Getaway | 167 340 262 B | 4 148 | villa/pool map; the two godray light materials needed `techset-forced.txt` (additive), the rest was covered by `techset-overrides.txt`; **first map with engine bot paths** (172 nodes, §10c) |
| `mp_aground_ss` | Aground | 206 165 339 B | 3 058 | ship graveyard at night; no new techset work, but the first builds rendered red until the textures were extracted (see the traps above); engine bot paths: 189 nodes (§10c) |
| `mp_burn_ss` | U-Turn | 219 044 480 B | - | desert scrap yard; no techset work, ported in one `port-map.ps1 -All` run after the dump. Its two missing effects (`fx/misc/fluorescent_glow`, `fx/misc/tower_light_red_steady`) live in MW3's shared zones, like Getaway's flies; engine bot paths: 170 nodes (§10c) |
| `mp_six_ss` | Vortex | 199 614 185 B | - | farm map with a tornado in the sky; the dumper's `mc/` table dropped the feature names (`mc_effect_zf_add_nofog_ndw`, the tornado's `m_unlit_blend_lin_ndw_ua_cltrans`), new rows in `techset-overrides.txt`; the only port with a completely empty missing-asset log; engine bot paths: 120 nodes (§10c, tested on a dedicated server: client `devmap` stalls, L16) |
| `mp_crosswalk_ss` | Intersection | 259 083 974 B | - | city alley map; building its marquee/track-light materials crashes the client at `0x1406ADAF4` (deterministic, before the first frame), the build that leaves them as references plays fine with an empty missing-asset log; engine bot paths: 161 nodes (§10c); client `devmap` loops in the frontend (DS loads in 5.6 s, L16 class); the DS **crashed at match end** (`0xC0000005` `0x140509F09`, same `G_ShutdownGame` stack as L17) |
| `mp_moab` | Gulch | 305 768 554 B | - | desert village and oil field; ported before MW3-BOTS-3 (no row until now); engine bot paths: 173 nodes (§10c); client `devmap` freezes the bots after ~4 min (same frontend loop as Intersection), the DS runs a full match cleanly |
| `mp_park` | Liberation | 310 339 975 B | 4 567 | Central Park at night (15 Dec 2026). Dump only under cdb (§3, turret NULL string); 2 `misc_turret` swapped to the Backlot SAW (§14); bots stood still until the spawn nodes (§10c: 364 + 40 nodes); `explosions/aa_explosion_night` (the AA tracers' death effect) from MW3 `common_mp` (`fx-gaps.csv` source `mw3:common_mp`); card `preview_mp_park` from `main\iw_23.iwd`. war: 4/4 bots move, 0 missing assets, check-map 9/9 |
| `mp_restrepo_ss` | Lookout | 208 750 178 B | 3 798 | Afghan hilltop outpost (15 Dec 2026). Same dumper fix; 3 turrets swapped; 128 + 6 spawn nodes; 2 staged fx gaps; card from `iw_23.iwd`. war: 4/4 bots move, 0 missing assets, check-map 9/9 |

All five load on a dedicated server with `spawnBot 4`, run `dm`/`war`/`dom`/`hp` with bots alive on
both teams, and pass `verifyzone`. Bots **walk** on `mp_hillside_ss` (engine path data, §10c); the
other four still need the `-Bots` step (waypoint files exist for all MW3 maps, §7). `check-map.ps1`
reports the same three AW-parity gaps for all of them (no `.pak`, no `_load.ff`, card material not
in `mwx_ui`, no `MPUI_*` strings). Liberation and Lookout were the last two (15 Dec 2026), see their rows.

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
set (all 20 DLC/Face Off zones, Getaway first) to that table. The tab then lists them like
stock maps, and only entries whose usermap folder exists are shown (`mwx_usermaps` dvar, built by
the client from `GAME\hmw-usermaps`).

Entry fields (same shape as `ui_scripts/aw_maps`):

```lua
{ loadName = "mp_hillside_ss", name = "Getaway", description = "Modern Warfare 3 DLC",
  image = "loadscreen_mp_hillside_ss", game = "Modern Warfare 3" }
```

- `loadName` is the usermap folder and the map id.
- `image` is an H1 image name used by the map card; the map zone must contain it. MW3's own
  loadscreen cannot be extracted without the client (x64-zt has no IW5 image dumper), so the
  image is a TODO for the first port: dump the H1 `loadscreen_*` of a similar map, or add the
  image to the zone later.
- Text is shown with `Engine.Localize(name)`, so a plain string works; the `MPUI_<map>` keys are
  only needed for stock HMW maps.

### The gametype string in the arena is MW3's, not HMW's

`gametype "dm war dom conf sd hp sr twar infect ball"` is copied from MW3's arena and is **the same
string HMW ships in its own `mp/basemaps.arena`** (dumped from
`hmw-mod\zone\hmw_patch_code_post_gfx_mp.ff`), so every stock map carries it too. `sr`, `twar` and
`ball` are not gametypes this client implements: a dedicated server started with
`+set g_gametype "ball"` resolves `g_gametype` to `dm` (the dvars such as `scr_ball_scorelimit`
exist, the gametype does not). Nothing is missing on the map side - keep the string identical to
HMW's for parity, and test the modes that exist: `dm war dom conf sd hp koth sab ctf dd gun infect
oic` (+ the derived ones in `gamemodes.cpp`).

### What the end-of-match vote screen needs

The vote card (and the scoreboard) does not read the arena's `longname`: with a plain "Getaway" it
shows a checkerboard image and the literal text `MPUI_ - MPUI_`. The AW maps get their card from
`loadscreen_<map>` / `loadscreen_<map>_vote` (`mwx_ui`) plus the `MPUI_<NAME>` /
`MPUI_DESC_MAP_<NAME>` strings (`src\client\component\aw_map_strings.cpp`). For the next ports:
name the card material `loadscreen_<map>` (the `2d` material + image staged by
`tools\zone\stage-loadscreens.ps1`), and either add the `MPUI_*` rows there or put the two keys in
a `stringtable` inside the map zone (no client change needed).

AW-parity items `tools/aw-port/check-map.ps1` checks (state for Getaway, 10 Dec 2026):

| check | Getaway |
|---|---|
| files `<map>.ff` / `.pak` / `_load.ff` / `.arena` | `.ff` + `.arena` yes; no `.pak` (images are inline) and no `_load.ff` (see below) |
| zone | pass (verifyzone, 4 148 assets) |
| arena | pass (longname "Getaway", image `preview_mp_hillside_ss`, marines/opfor, 10 modes) |
| loadscreen material+image in `mwx_ui` | staged (`work\stage\mwx_ui`, image + `2d` material); needs the next `repack.ps1` run |
| map GSC | pass (`setupminimap` present; `level.mapsize` not set, not needed) |
| `MPUI_<MAP>` strings | not used: the arena carries plain text, which the client shows as is |

The `_load.ff` of an AW map (`mp_bigben2_load.ff`) is the loading-screen package: references to
`$victorybackdrop`, `$defeatbackdrop`, `$levelbriefing`, `$levelbriefingcrossfade`, the map's
`loadscreen_<map>` image, the `2d` techset and a rawfile named `<map>_load`. Getaway has none yet;
the client loads the map without it (`usermap_exists` checks `<map>.ff`), the loading screen falls
back to HMW's default. Building it is the remaining parity item.

## 10. Test list (per map)

1. `map <map>` on a dedicated server, then `spawnBot 4`: bots join and score.
2. `load_times`/`mwx-logs`: the zone loads without a missing-asset fallback (default
   material/image/model/sound/fx must not appear in the log).
3. Each mode: dm, war, dom, sd, ctf, koth, sab, conf, grnd, gun, infect, jugg, oic, tdef, tjugg,
   dd - spawns work and the minimap shows the compass material.
4. Collision: ladders, mantle, water, glass.
5. Look: no fullbright models, no red/white materials, fog and sun match the MW3 map.
6. Menu: the map appears in the MW3 tab, card image, name and description, vote/preview.

Measured on Getaway (11 Dec 2026, DS + `spawnBot 4`): `dm`, `war`, `dom`, `hp`, `infect` run with
bots alive and split across `allies`/`axis`; `sd`, `conf` load the map. `spawnBot` needs a settle
(~10 s after `---- server running ----`) before it takes effect, otherwise the command is dropped.

**Do not restart the map in a running DS**: `map <name>` (and a gametype switch followed by it)
leaves the server with "main thread busy", `uptime_ms` frozen and `sv_running 1` - restart the
process instead. That is the same path the end-of-match vote takes, so it needs a look before a
map can be played twice in one server session.

Client-side missing assets for Getaway: `fx,misc/insects_carcass_flies` (lives in MW3 `common_mp`;
x64-zt dumps it only as a native `.fxe`, the H1 JSON needs the DLL), `sound,cgo_glass_bottle_break`
(an MW3 soundalias of the bottle physpreset), plus `sound,spawn_music` and `material,_soft`, which
appear on other maps too (HMW side, not map specific).

## 10b. Bots

The map must carry its `aipaths` (`PathData`) for native bot pathing; the conversion produces it
from the IW5 `PathData` of the zone. **Finding (10 Dec 2026): the IW5->H1 dumper does not write
`aipaths` at all** - the Getaway dump has no `aipaths` row in its CSV, and the built zone has no
`aipaths` asset, so native bot pathing is missing until that is converted.

Reference and fallback: [ineedbots/iw5_bot_warfare](https://github.com/ineedbots/iw5_bot_warfare)
ships waypoint data per MW3 map, including this one: `scripts/mp/mp_hillside_ss/wps_getaway.gsc`
(51 KB, the retail name is Getaway). The waypoints are GSC for Plutonium IW5, so they are not
loaded by HMW; keep them as (a) proof that the map is meant to be bot-playable, (b) the expected
walkable areas, and (c) the source for a waypoint set if the native `aipaths` stay missing. The
folder names there are also the authoritative zone -> retail name list (§7).

Creating or editing waypoints needs the game running (the mod's in-game editor, `bots_main_debug 2`),
so this is a task for a session where the client may be started.

### Measured: HMW's bots do not move on a ported map (11 Dec 2026)

`spawnBot 4` works (the bots join, pick classes, count as players, and shoot), but they **stand
still**: on `mp_six_ss` four bots had byte-identical origins after 15 s, while the same test on
stock `mp_shipment` moved them hundreds of units (e.g. (16, 160) -> (-220, -261)). The stock map
and the port differ in exactly one thing - path data:

| where | `aipaths` / path asset |
|---|---|
| our built zones (Getaway, Aground, U-Turn, Vortex, Intersection, Gulch) | 0 built, 0 referenced |
| the MW3 source zone (`mp_six_ss`, read with x64zt `-game iw5`): 6 313 assets | **none** (no `aipaths`, `pathdata` or navmesh row) |
| a stock HMW map (`mp_shipment`: 4 678 assets) | no `aipaths` row either, but 2 unnamed `scriptfile`s |

So MW3 MP never shipped engine path data - there is nothing for the dumper to convert. HMW's bots
(`maps/mp/bots/_bots*`, 51 stripped `.gscbin` files in `patch_common_bots_mp.ff`) get their
walkable graph from the engine's `PathData`, which HMW builds for its own MW3 port from Bot
Warfare waypoints. **Solved in §10c**: `bw-waypoints.py` writes the aipaths CSV, x64-zt builds the
`PathData`, and the map ents carry the `node_pathnode` entities. Getaway: 172 nodes, bots walk.

## 10c. Bot paths from Bot Warfare (working, 11 Dec 2026)

MW3 MP zones carry **no path data** (6 313 assets in `mp_six_ss`, read with `x64zt -game iw5`:
no `aipaths`, no `pathdata`), so a port starts with an empty node graph. HMW's bots are GSC
(`maps/mp/bots/_bots*` in `patch_common_bots_mp.ff`) and navigate through the engine's path nodes:
`getallnodes()` / `botsetscriptgoalnode()` (seen in the decompiled `_bots_strategy`; decompile with
the client's `deps/gsc-tool`: `build\bin\x64\release\gsc-tool.exe decomp h1 pc <file>.gscbin`).

**The reference is HMW's own MW3 port, Erosion** (`hmw-usermaps\mp_courtyard_ss`). It works: with 4
bots, `getallnodes()` returns 196 and the bots walk. Its two halves:

| asset | content |
|---|---|
| `aipaths` (`maps/mp/mp_courtyard_ss.d3dbsp`) | `nodeCount=196 version=0 visBytes=0 tree=147`, every derived array empty (`exposure`, `noPeek`, `zones`, `dynStates` all 0) |
| `map_ents` | 196 `node_pathnode` entities (one per path node, same order as the asset) |

Erosion's node count does not match Bot Warfare's file for that map (135 waypoints), so HMW used
another node source. Copy the **shape** from Erosion, not its source: `version 0`, empty derived
arrays, one entity per node. The tree ratio matches ours (Erosion 147/196 = 0.75 trees per node,
Getaway 131/172 = 0.76), which is why x64-zt's node tree builder needs no change.

The engine spawns the path nodes from the **`node_pathnode` entities** and pairs them with the
asset's nodes by index: the origin and links come from the asset, the count is
`min(entities, nodeCount)`. Both halves are required - with 21 entities the engine builds 21 nodes
(Getaway, trap 1 below), with 177 entities and 172 asset nodes it builds 172.

The recipe for a port:

```powershell
# 1. Bot Warfare waypoints -> x64-zt aipaths CSV (node count, then x y z,links,type,pitch yaw roll)
python tools\mw3-port\bw-waypoints.py --gsc wps_getaway.gsc --map mp_hillside_ss `
    --csv-out <GAME>\zonetool\mp_hillside_ss\aipaths\mp_hillside_ss.csv
# 2. zone row: aipaths,aipaths/<map>.csv  -- it must be ABOVE the map_ents row (see the trap)
# both steps in one run (then -Build -Deploy):
port-map.ps1 -Map <map> -Waypoints <wps_<name>.gsc> -Bots
```

**Spawns far from the graph (Liberation, 15 Dec 2026).** Bot Warfare's IW5 bots start from the
nearest waypoint at any distance. The engine does not: on `mp_park`, bots that spawned 211-454 units
from every node stood still for the whole match (0/4 moved, 3 runs), and the same bots teleported onto
a node walked off at once. Liberation's spawns are far out: median 159, 65 of 253 over 256, max 626;
Getaway's worst is 168. `bw-waypoints.py --spawn-ents <map ents>` (port-map `-Bots` passes it) adds
a node at every spawn more than 128 units from the graph. Each new node links both ways to the two
nearest nodes at about the same height, using only nodes with a free link slot so no graph link is
lost; spawns within 64 of an added node share it. Liberation: +40 nodes (404), worst spawn 127,
4/4 bots move. Lookout: +6 (134). **Mode objectives too (B5, 15 Dec):** the same pass adds a node at every hp/koth radio (`hq_hardpoint`), dom flag and bomb/ctf/dd zone more than 64 units (`--goal-gap`) from the graph: on `mp_aground_ss` hp zone 3 sat 120 units from the nearest node (none within 100) and the hp bots stood. Aground +12 nodes (201), Boardwalk +33 (235). Dropping the map's 331 `node_cover_*`/`node_concealment_*`
entities made no difference, so they stay.

x64-zt builds the asset from the CSV (`parse_from_botwarfare`, branch `mw3-aipaths`). The generated
asset copies Erosion's shape: `version 0`, every derived array empty, all nodes `NODE_PATHNODE`
(1). Bot Warfare waypoint types are navigation stances and tactical spots, not H1 cover types.

Measured on `mp_hillside_ss` (Getaway, 172 waypoints): `getallnodes()` **172**, and all four bots
move in every 30-second sample of a full 10-minute match.

Every MW3 port now carries engine paths (`port-map.ps1 -Bots -Build -Deploy`, 11 Dec 2026, 4 bots,
one match per map; samples are 30 s apart, "moved" = origin changed between samples):

| map | BW waypoints | `nodeCount` (tree) | `node_pathnode` entities | `getallnodes()` | bots move |
|---|---|---|---|---|---|
| `mp_hillside_ss` Getaway | 172 | 172 (131) | 177 | 172 | 20 samples (MW3-BOTS-2) |
| `mp_aground_ss` Aground | 189 | 189 (149) | 190 | 189 | 15 samples, 14/14 moved |
| `mp_burn_ss` U-Turn | 170 | 170 (141) | 171 | 170 | 21 samples, 20/20 moved |
| `mp_six_ss` Vortex | 120 | 120 (103) | 121 | 120 | 21 samples, 20/20 moved (DS) |
| `mp_crosswalk_ss` Intersection | 161 | 161 (127) | 170 | 161 | 22 samples, 21/21 moved (DS, L16 class; DS match end crashed, L17) |
| `mp_moab` Gulch | 173 | 173 (147) | 537 | 173 | 22 samples, 21/21 moved (DS, client devmap freezes) |

**Trap 1: CSV row order.** `map_ents::add_entity_string` appends the node entities while the
`map_ents` asset is parsed. An `aipaths` row below `map_ents` in `zone_source\<map>.csv` drops all
of them: the built zone then holds only the map's own 21 node entities (`node_cover_*` and
`node_pathnode` from the MW3 source), the engine spawns 21 of the 172 nodes, their links point at
nodes that were never spawned, and the bot think loop spins at 100 % CPU (the MCP reports "main
thread busy"). Check the build: dump `map_ents` and count `node_pathnode` (Getaway: 5 source + 172
= 177).

**Trap 2: the asset shape.** With `version 26` plus `zoneCount`/`zonesBytes` arrays the client
crashes with `0xC0000005` at `h1_mp64_ship+0x3F6870`. In the 1.15 dump that address is
`pathnode_t::GetPos+0`, called from `AI_AddNodeToEntranceResults` <- `Bot_UpdateSearchLook` <-
`Bot_UpdateIdleLook` <- `Bot_UpdateViewAngles` <- `SV_BotThink`: the bot walk got a bad node
pointer, i.e. the path data the engine kept was not the path data we wrote. HMW's own asset uses
`version 0` with no derived arrays; write that shape.

**The GSC fallback** (`bw-waypoints.py --gsc-out`, `level.teleportgetactivenodesfunc` and
`level.bot_random_path_function`) is not usable in a usermap: HMW does not run the map script of a
usermap zone (markers `level.mwx_src_zone` and `level.mwx_src_mod` stay undefined), so the module
never loads. Keep it only for maps that are loaded as a `-mod` folder.

**This is MW3-only.** Measured on 11 Dec 2026, same method (`getallnodes()` after `spawnBot 4`, bot
origins 12-20 s apart):

| maps | path nodes | bots move |
|---|---|---|
| HMW's own maps (MW2 remakes, e.g. `mp_shipment`) | 459 | yes |
| HMW's MW3 port (`mp_courtyard_ss`, Erosion) | 196 | yes |
| AW ports (`mp_dam`) | 2 924 | yes - all four bots crossed the map in 12 s |
| MW3 ports before this work | **0** | **no** |

The AW ports carry an `aipaths` asset (`mp_bigben2`, `mp_dam`, `mp_laser2`: 1 built row each), i.e.
the AW pipeline already converts S1 path data; MW2/HMW maps bring their own. Only the MW3 source
zones have none, which is why the waypoint conversion is needed there alone.

## 11. Checklist for the next MW3 map

- [ ] a 32-bit MW3 install (then §3) **or** the `iw5_h1` converter (§13)
- [ ] `tools/mw3-port/mw3-analyze.ps1 -Map <map>` (offline sanity: verifyzone + CSV + scripts)
- [ ] the dump: `F:\hmw-workspace\work\mwx3-hillside\zt-run.ps1 -Map <map> -Target H1` (§3;
      `mw3-dump.ps1` writes to stdin, which the tool's console does not read)
- [ ] `tools/mw3-port/port-map.ps1 -Map <map> -Stage -Csv -Textures -Materials -Build -Deploy`
      (one run, stops on the first error; never build with the game running)
- [ ] `fix-materials.py --report` - the catalogue lands in `work\mw3-port\<map>-techsets.txt`; new
      families go into `techset-overrides.txt`, wrong dumper mappings into `techset-forced.txt` (§6)
- [ ] map GSC + `.arena` templates in `tools\mw3-port\templates\` (§5, §8)
- [ ] bot paths: `bw-waypoints.py --csv-out` + the `aipaths,aipaths/<map>.csv` row **above**
      `map_ents` (§10c); check the built `map_ents` has `<n>` `node_pathnode` entities
      (one run: `port-map.ps1 -Map <map> -Waypoints <wps_<name>.gsc> -Bots -Build -Deploy`)
- [ ] test list (§10) on the DS with bots, every mode
- [ ] menu entry in `mw3_maps/__init__.lua` (all 20 zones are already listed) + card image
- [ ] one paragraph in this file: map name, zone size, asset count, what was special

## 11b. Tools in `tools/mw3-port/`

| file | job |
|---|---|
| `port-map.ps1` | the whole port of one map: stage, CSV, textures, techsets, bot paths, build, deploy |
| `mw3-analyze.ps1` | offline read of the MW3 zone with x64-zt: verifyzone, asset list, rawfiles, numbers |
| `mw3-dump-cdb.ps1` | **the dump to use**: `zonetool_iw5.exe` under cdb with the NULL-string fix (§3), commands through `zt-input.py`, waits until the file count is stable |
| `zt-input.py` | writes a command into / reads the console of the dumper (it ignores stdin) |
| `mw3-dump.ps1` | drives `zonetool_iw5.exe` + `zonetool.dll` and waits for the H1 dump (stdin path; prefer `zt-run.ps1`) |
| `mw3-build.ps1` | stage, `generatecsv`, script-block fix, `buildzone`, `verifyzone`, deploy to usermaps |
| `mw3-extract-textures.py` | `.iwi` from `main\iw_*.iwd` for every image the materials and the CSV name |
| `fix-materials.py` | report/apply the unmapped techsets of a dump (§6) |
| `techset-overrides.txt` | the hand-written `iw5_name,h1_name` table that `fix-materials.py` applies |
| `techset-forced.txt` | remaps the dumper got *wrong* (applied with `--force`), e.g. additive godray lights |

Ports measured so far: `mp_hillside_ss` (Getaway, 167 340 262 B, 4 148 assets, bot paths) and
`mp_aground_ss` (Aground, 206 151 754 B, 3 058 assets). Neither needed manual techset work beyond
the two tables, and both were in game with bots on the first build.

## 13. The 64-bit route: `src/convert/iw5_h1` in x64-zt

On the 64-bit Steam build (§1) the dump has to come from a converter inside x64-zt. The reader is
already there (§2), so the work is the conversion only. Order it by "smallest type that the next
one needs", and prove each step with `dumpzone mp_hillside_ss --target h1` + `buildzone` +
`verifyzone`:

| step | asset | IW5 source side | H1 target side |
|---|---|---|---|
| 1 | `image` | `src/games/iw5/assets/gfximage.cpp`, `src/convert/iw5_iw7/assets/gfx_image.cpp` | `src/games/h1/assets/gfximage.cpp`, `src/convert/s1_h1/assets/gfximage.cpp` |
| 2 | `material`, `techset` | `src/convert/iw5_iw7/assets/material.cpp` (1292 lines) | `s1_h1/material.cpp` + `s1_h1/techset.cpp` (685), the mapping rules in §6 |
| 3 | `xmodel`, `xmodelsurfs`, `xanim` | `iw5_iw7/xmodel.cpp`, `xsurface.cpp`, `xanim_parts.cpp` | `s1_h1` copies these structs unchanged |
| 4 | `com_map`, `glass_map`, `fx_map`, `map_ents` | `iw5_iw7/comworld.cpp`, `glass_world.cpp`, `mapents.cpp` | `s1_h1` copies them; the entity string needs the token conversion |
| 5 | `col_map_mp` | `iw5_iw7/clipmap.cpp` (1292) + `clipmap_collision.cpp` (1708) | `s1_h1` copies it |
| 6 | `gfx_map` (+ umbra) | `iw5_iw7/gfxworld.cpp` (2223) + `gfxworld_umbra.cpp` (414) + `lightgrid/*` | `s1_h1/gfxworld.cpp` (176) |
| 7 | `aipaths`, `fx`, `sound`, `rawfile`, `stringtable`, `scriptfile`, `netconststrings` | `iw5_iw7` | `s1_h1` |

Rules:

- The map does not load until `gfx_map`, `com_map`, `col_map_mp`, `map_ents`, `glass_map`, `fx_map`,
  the materials, the techsets, the images and the models are all converted. That is the minimum set
  for the first load; everything else can follow.
- The IW5 entity string is tokenised (numeric keys). Convert each id with the IW5 token table
  (gsc-tool in `deps/gsc-tool`, MW3 scripts in `F:\refs\source\iw5-scripts`) and re-emit it with
  H1 ids, the same way `src/convert/iw7_h1` does for IW7.
- `netconststrings` (`ncs_*_level`) does not exist in IW5; generate it like `iw5_iw7/level.cpp`
  does, and check it against a stock H1 map zone (`mp_courtyard_ss` has 24 of them).
- Register the converter in premake (`ZONETOOL_CONVERTERS`) and build with `--games=h1,iw5`.
- Keep the techset/sortkey table in one place (§6) so every MW3 map benefits.

## 14. Known issues to watch for

- **MW3 `misc_turret` (`turret_minigun_mp`, Liberation 2, Lookout 3)**: the weapon is not an H1
  weapon, and the load stops at a modal `Bad weaponinfo "turret_minigun_mp" specified for turret`
  (it looks like a hang). Since 15 Dec, `port-map.ps1` (`-Csv`/`-Build`) swaps every MW3 turret to
  Backlot's SAW turret, like the AW port: entity keys, the MW3 weapon row dropped, and 17 assets
  from `mp_backlot`. Add new turret weaponinfo names to `$mw3Turrets`.

- Dedicated-server abort `0xC0000409` after a converted map loads: seen once on the AW port
  (`docs/subsystems/ports/aw-maps.md`); the same fail-fast would need a cdb run with
  `sxe -c "kv; ~*k; .dump /ma ...; q" 0xC0000409`.
- Match-end `0xC0000005` in `AddRefToObject` <- `Scr_CancelNotifyList` <- `Scr_FreeEntityList` <-
  `Scr_ShutdownSystem` <- `G_ShutdownGame` when a match ends and the map restarts with an empty
  `sv_map_rotation`. Getaway DS `0x1405090D9` (1 of 3 full matches, MW3-BOTS-3; also on the 11 Dec
  06:59 and 10 Dec 22:27 builds, with and without aipaths) and Intersection DS `0x140509F09` (1 of 1);
  Vortex and Gulch DS and the Aground/U-Turn listen servers ended their matches cleanly. **Not the
  missing `_load.ff`**: a dedicated server does load `<map>_load.ff` (Getaway: `mp_hillside_ss_load`
  9 ms in its load_times) and a stub `_load` zone (image + `2d` + the `$` references, 410 981 B) left
  all 3 matches clean, while the map without it crashed 1 of 3. Intermittent, so a script
  object/notify-list lifetime bug at shutdown; `map_restart` and a one-minute match survive it. Open.
- "waiting for more players": add a `script_model` entity at `0 0 0` to the `.ents`
  (<https://docs.auroramod.dev/zonetool-extra>).
- MW3 `Menu`/`ImpactFx`/`Vehicle` assets are dropped by the DLL; do not add them to the CSV.
- The MW3 zone's `stringtable` configstrings (`mp/configstrings/cs_pc_<map>_<mode>.csv`) are mode
  spawn tables; HMW's gametypes do not read them. Spawns come from the entity string, so check
  each mode's spawns in game.

## Inlined helpers go stale (B5, 15 Dec 2026)

The map scripts carry their own copy of `mode_tags.gsc` (and, for AW, `heli_path.gsc`), so a fix to the shared helper does not reach a map that is already ported. On 15 Dec only mp_radar had L21's hp spawn selector: on every other port each hp respawn went to `mp_global_intermission` (on mp_aground_ss bots dropped off the map from there: 0 kills, 0 score). After any change to `data\mwx\scripts\mode_tags.gsc` or `heli_path.gsc` run `python -I tools\mw3-port\gen-map-scripts.py --write` and `python -I tools\aw-port\refresh-helpers.py --write`, then the client build (it mirrors `data\mwx`). The loose `data\mwx\maps\mp\<map>.gsc` wins over the zone's rawfile at load time, so no zone rebuild is needed; both dry runs must report nothing to update before a merge.

## Light sets (18 Dec 2026)

The engine reads `maps/createart/<map>_lightsets_hdr.csv` (loader 0x1401090B0). The MW3 ports have none; without a
set the engine stays in tone mapping mode 3 and things with their own brightness (red dots) draw black. The client
(`map_patches.cpp`, `load_light_sets_stub`) gives such a map one set: mode 2, straight curve, fixed exposure 12.5,
which draws the same picture as mode 3. A map that ships its own table is not touched.

## The look on the MW3 ports (20 Dec 2026)

H1 asks for the empty vision set name (`visionsetnaked( "", t )`) at the end of the countdown and after most killstreaks. On
our MW3 ports "" means "keep the last one". At the match start there is none, so any fade goes wrong: 5-8 s after a hard hit,
while the player heals, the whole screen went solid grey. After an EMP it stayed white, after `black_bw` black.

`scripts/mp/mwx_mw3_vision.gsc` (list of map names; add a new port there) gives every player `default` after each spawn and
after a remote killstreak, and maps "" to `default` in HMW's `_visionsetnaked` / `_visionsetnakedforplayer`. A call in the map
script is too early: the client is not connected yet and nothing changes. `default` draws the same picture as before (H1's
colours). The maps' own MW3 look (`vision/<map>.vision`, cooler, more contrast) is not used: user decision, 20 Dec.

Test trap: look at 6-8 s after the damage, not right after it. The fade at the hit is too short to see the fault.
