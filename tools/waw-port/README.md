# tools/waw-port - T4 (World at War, PC) fastfiles

Task WAW-PILOT-1 (21 Dec 2026). Route: T4 zone -> IW3-shaped dump -> x64-zt
`iw3_h1` -> H1 zone. Everything here is a read-only reader of the user's own
WaW install; no WaW asset is ever committed.

## Container (measured on all 23 stock MP maps, 21 Dec)

`zone\english\mp_*.ff`, magic `IWffu100`, version **387** (0x183), then one
zlib stream from byte 12 to the end of the compressed data (0-31 padding bytes
follow). Inflated zone:

```
u32 payload_size
u32 0x80000                    constant, meaning unknown
u32 block_size[7]              temp, physical, runtime, virtual, large, callback, ?
payload[payload_size]          the stream the game loader reads
```

`8 + 4 * 7 = 36` header bytes; `36 + payload_size == inflated size` on all 23
maps and all load/localized zones. The 7 blocks differ from the 8-block IW4
layout (`x64-zt src/core/xfile`, `F:\waw-recomp launcher/mapport`); a zone
written by IW4 tooling does not fit it.

Payload starts with the XAssetList:

```
u32 script_string_count
u32 script_strings        pointer
u32 asset_count
u32 assets                pointer
```

Pointers are `1 + (block << 28) + offset`; `0` is null and `0xFFFFFFFF` means
"the data follows inline", which every stock zone uses for both arrays. The
script-string pointer array is followed by the inline strings, then the asset
array of `asset_count` `(u32 type, u32 header pointer)` entries.

## What is proven and what is not

Proven (`t4ff.py`, all 23 maps, and OpenAssetTools' T4 loader on mp_dome.ff):

- container, header, payload size, block table, script strings, asset array;
- **asset type enum**: OpenAssetTools `src/Common/Game/T4/T4.h` order, 35 types, and
  `T4_Commands.txt` blocks: temp, runtime, large_runtime, physical_runtime, virtual, large,
  physical (7, matching the header);
- per-map asset type counts (`inventory.tsv`). Top-level array only: a zone writes images,
  materials and loaded sounds **inline** under the assets that use them, so a map array holds
  457 techsets, 43 xmodels, 18 sounds, 13 rawfiles, 4 physpresets, 2 lightdefs, 1 each of
  gfxworld/clipmap/comworld/gameworldmp/mapents/weapon, and the walk finds 394 images and
  338 materials that are not array entries;
- `OAT Unlinker.exe --list mp_dome.ff` lists exactly those assets, and
  `Unlinker.exe -o ... --search-path "<WaW>\main"` dumps the whole map with 0 errors:
  368 DDS images, 318 material JSONs, 40 models (113 model_export files), 46 sounds,
  the scripts (`maps/mp/mp_dome.gsc`, `_amb`, `_fx`, `createart`, `createfx`) and
  `maps/mp/mp_dome.d3dbsp.ents` (87 977 B entity string).

Image pixel data is **not** in the zone: it lives in the 36 `.iwd` archives of
`<WaW>\main`. Without that search path 351 images fail with "Could not find data for image".

Not proven: a T4 -> IW3 world conversion. OpenAssetTools walks GfxWorld, clipMap_t, ComWorld,
GameWorldMp but has no writer for them (`docs/SupportedAssetTypes.md`), and `x64-zt`'s iw3
side has no `gfx_world::dump` either (read only).

## Commands

```
python tools\waw-port\t4ff.py info      <map>.ff          container + type histogram
python tools\waw-port\t4ff.py types     <map>.ff          asset list (type, pointer)
python tools\waw-port\t4ff.py inventory <zone folder> --out inventory.tsv
```

Outputs go to `F:\hmw-workspace\work\waw\` (not in git).

## Reference tooling (local, not in this repo)

- `F:\refs\source\OpenAssetTools` (GPL-3.0, built 21 Dec): `build\bin\Release_x64\Unlinker.exe`.
  `--list mp_dome.ff` prints the asset list; `-o <dir> --search-path "<WaW>\main" mp_dome.ff`
  dumps images/materials/models/sounds/scripts/ents with 0 errors. Its T4 ZoneCode rules
  (`src/ZoneCode/Game/T4`) and headers (`src/Common/Game/T4/T4_Assets.h`) are the reference for
  the type enum, blocks and layouts.
- `F:\refs\source\codport` and `F:\refs\source\CoD-RE`: read only; codport has no LICENSE, so
  never copy its code into ours.

## Reading the T4 world assets (gfxworld, clipmap, comworld, gameworldmp)

OpenAssetTools walks these four but cannot write them, and they are TEMP-blocked in an
interleaved stream, so they cannot be found by scanning the file. A local OAT patch (never
pushed, `F:\refs\source\OpenAssetTools`, 21 Dec) makes the walk hand them over:

- `src/ZoneCommon/Zone/ZoneMemory.h`: `GetBlocks()` accessor.
- `src/ZoneLoading/Game/T4/ContentLoaderT4.cpp`: with `OAT_MEMDUMP=<dir>` set, writes every
  zone memory block to `<dir>/<block>.bin` plus `blocks.txt` (name, index, base address,
  size) and `assets.txt` (asset count, then `type address` per array entry), and writes
  `gfxworld.bin`, `clipmap.bin`, `comworld.bin`, `gameworldmp.bin`, `mapents.bin`
  (`sizeof` of each). Build the x86 configuration: in x86 OAT allocates into the zone blocks,
  so the block dumps hold every array. Run `Unlinker.exe --list mp_dome.ff`.

`t4world.py` then maps a pointer address to a block and an offset, so the structs and their
arrays are readable in Python. Measured on mp_dome: GfxWorld 800 B, clipMap_t 332 B,
ComWorld 64 B, GameWorldMp 44 B, MapEnts 12 B; name `maps/mp/mp_dome.d3dbsp`, baseName
`mp_dome`, planeCount 10 659, nodeCount 11 971, skyBoxModel `skybox_ber3b`, 8 724 indices
(233, 234, 235, 148, 149, 150, ...), ComWorld 10 primary lights.

## Route verdict for G0 (the BSP gate)

`maps/mp/<map>.d3dbsp` is **not** a file inside the zone: it is the *name* of
the gfx_map/clipMap/MapEnts assets (found once per map, e.g. at payload
0x64718F of `mp_dome.ff`, inside a GfxWorld-sized struct: `FF FF FF 7F`
bounds, name pointer inline). There is no rawfile to extract and no `.map`
source to rebuild, so the plan's route A (`.d3dbsp` -> `.map` -> cod4map) has
nothing to start from. The struct route (T4 GfxWorld/clipMap/ComWorld/MapEnts
-> IW3 dump -> `x64-zt iw3_h1`) is the only route; G0 passes as "world data is
in the zone as structs", not as "a BSP file is extractable".

## The pipeline end to end (21-22 Dec, as run for mp_dome)

Inputs: a WaW PC install (read only, `D:`), OpenAssetTools (`F:\refs\source\OpenAssetTools`,
local branch `waw-t4-iw3`, never pushed), x64-zt develop (`F:\x64-zt-develop`, games iw3+h1),
the H1 game folder (read only, for `common_mp` and the target path).

```
1  tools\waw-port\t4ff.py inventory <WaW>\zone\english --out inventory.tsv
      per-map asset type counts (the type enum is proven; see above)

2  <OAT>\build\bin\Release_x86\wawport.exe "<WaW>\zone\english\mp_dome.ff" work\waw\pilot\mp_dome.ff
      T4 zone -> IW3 zone: map_ents, game_world_mp, com_world, clip_map (planes, nodes,
      leafs, brushsides, brushes with shared side/edge arrays, borders, partitions,
      aabb trees, submodels, static models, visibility), gfx_world (indices, vertices,
      vertex layer data, dpvs planes, cells+portals+cell aabb trees, lightmaps, models,
      light grid, surfaces, material memory, shadow geometry, light regions, sun) and the
      world's images (sky, lightmap pair, probes, outdoor). Materials are opt-in
      (WAWPORT_MATERIALS=1) and still crash - see reports\WAW-PILOT-1-night.md.
      Env: WAWPORT_SKIP=<field,...> drops parts, WAWPORT_ONLY=<asset,...> picks assets.

3  copy the zone into a scratch game folder (needs a "main" folder, see below):
      work\waw\iw3check\zone\mp_dome.ff  +  work\waw\iw3check\main\

4  <x64-zt-develop>\build\bin\x64\Release\zonetool.exe -game iw3 -path work\waw\iw3check verifyzone mp_dome
      "zone \"mp_dome\" passed"

5  zonetool.exe -game iw3 -path work\waw\iw3check -target_path "<H1 folder>" dumpzone mp_dome --target h1
      writes work\waw\iw3check\dump\mp_dome\: gfx_map, col_map, com_map, map_ents (+ spawn list,
      triggers, splines), phys_map, the H1 images and mp_dome.csv (21 assets for the world set)

6  (main worker / user, needs the game folder) zonetool -game h1 -path "<GAME>" generatecsv mp_dome,
      buildzone mp_dome -use_usermaps, then mwx +devmap mp_dome
```

Two traps that cost time:

- x64-zt's iw3 `prepare_paths` walks up from the zone folder until it finds a `main` folder.
  A scratch game folder without `main\` makes the loop run up to `F:\` and hang. Create
  `<scratch>\main\`.
- `Start-Process -ArgumentList` does not quote arguments; paths with spaces (`D:\Games\Call of
  Duty World at War`, the H1 folder) must be quoted by hand. `dumpzone` takes exactly
  `<zone> --target <game>`, and `-target_path` is a global option before the command.


## State after the night run (22:50, 21 Dec)

The converter now carries, for every stock WaW MP map:

| asset | state |
|---|---|
| map_ents, game_map_mp, com_map, clip_map | converted (brushes with shared side/edge arrays, partitions, aabb trees, submodels, static models) |
| gfx_map (GfxWorld) | converted (cells+portals+cell aabb trees, surfaces, models, light grid, shadow geometry, light regions, sun) |
| images | converted; the pixels come from the DDS that OAT dumps out of the `.iwd` (`WAWPORT_IMAGE_DIR`) |
| xmodels | converted (surfaces, verts, lodInfo, collSurfs, boneInfo); the T4 script string table is copied so bone names resolve |
| materials + techniquesets | converted (`WAWPORT_MATERIALS=1`); the techset mapping covers 295 of 301 WaW techsets |
| fx | converted (opt-in `WAWPORT_FX=1`): mp_dome dumps all 25 effects to H1; mp_airfield crashes the zone writer |
| sound aliases | converted (18-27 lists/map); audio data only with `WAWPORT_SOUND_DATA=1`, and the H1 stage drops SOUND/LOADED_SOUND |
| rawfiles | convert 1:1 |

`zonetool -game iw3 verifyzone <map>` passes for all 23 maps and `dumpzone --target h1` writes
their world set (`work\waw\pipeline\<map>\dump\`).

## Pipeline (state 23:20, 21 Dec)

```
1. Unlinker.exe (x86) on D:\...\zone\english\<map>.ff   -> images (DDS), materials (json), maps\mp\*.gsc
2. wawport.exe <map>.ff <map-iw3>.ff                     -> IW3 zone (world, images, xmodels,
                                                            materials + techsets, sound aliases,
                                                            optionally fx)
3. zonetool -game iw3 verifyzone <map>
4. zonetool -game iw3 -target_path "<GAME>" dumpzone <map> --target h1
5. fix-waw-materials.py --only-fallbacks --apply         -> repair the 2d/unknown techsets
6. gen-waw-scripts.py --bots-dir <bots> --write          -> H1 map script set
7. waw-waypoints.py                                      -> <map>_bots.gsc + <map>_paths.csv
```

Environment variables of `wawport`: `WAWPORT_MATERIALS=1` (materials + techsets, on in the
pipeline), `WAWPORT_IMAGE_DIR=<OAT images dir>` (real pixels), `WAWPORT_FX=1` (fx effect defs; mp_dome works, mp_airfield's 45 effects crash the IW3 zone writer - opt-in), `WAWPORT_SOUND_DATA=1` (PCM LoadedSound data; the H1 stage has no SOUND/LOADED_SOUND case yet), `WAWPORT_FX_FILTER=<substrings;>` (convert only matching effects), `WAWPORT_DROP_VEHICLES=1` (strip
the `script_vehicle` entities of the tank maps), `WAWPORT_ONLY=<assets>` and `WAWPORT_SKIP=<fields>`
for debugging.

`tools\waw-port\techset_map.py` builds the WaW -> H1 techset table from the real name sets (301 WaW
techsets in the material dumps, 1333 H1 names in the techset zones) and writes
`techset-overrides.txt` (295 mapped, 6 unmapped: the water family and `m_rope`).
`fix-waw-materials.py` applies it to a dump; `--only-fallbacks` keeps x64-zt's own choice when it
already produced a real H1 techset.

## Material references and the null-techset trap (22 Dec)

A WaW map zone only *references* many materials (`material,,wc/decal_flag_nazi_dirty`); the real
asset lives in a common zone. wawport resolves those by name from `common_mp`, `code_post_gfx_mp`,
`common`, `ui_mp` and **`localized_common_mp`** (the last one holds mp_dome's three decal materials
`wc/decal_flag_nazi_dirty`, `wc/decal_flag_nazi_burnt`, `wc/decal_german_propaganda`).

If a reference still cannot be resolved, the material has **no techniqueSet** and the H1 build stops
with `techniqueSet->name = null`. wawport therefore:
- keeps the pointer valid while converting (no null material in a surface) but tracks it,
- does not ship it as an asset (`DROPPED material without a techniqueSet: <name>` in the log),
- nulls every gfx/xmodel surface reference to it,
- clears the clipmap `dmaterial_t` name if it belongs to such a material (those names have no
  `wc/`/`mc/` prefix; names H1 resolves itself stay).

`wawport` also writes `<zone>.materials.tsv` (material -> WaW techset) next to the zone: materials
pulled from an extra zone are not in the map's OAT dump, so `fix-waw-materials.py --waw-map <file>`
needs it (mp_dome: 166 materials had no WaW techset before, 0 after).

`fix-waw-materials.py --require-techset` fails a map (exit 2) when any dumped material has no
`techniqueSet->name`; `pipeline.ps1` runs it as step 6 and records `material check failed`.

