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

Proven (`t4ff.py`, all 23 maps):

- container, header, payload size, block table, script strings, asset array;
- per-map asset type counts (`inventory.tsv`) and the counts are stable across
  maps: 1 gfx_map-like, 1 map_ents-like, 1 col_map, 1 com_map, 1 game_map_mp,
  0-2 lightdef, 1 weapon-like, 12-18 rawfile, 260-531 "techset", 40-207
  "xmodel", 15-136 "fx", 15-295 "sound", 3 material + 1 rawfile in each load
  zone;
- the rawfile assets hold the map scripts as plain text (`mp_makin_load.ff`
  carries `clientscripts/mp/mp_makin.csc` with its source).

NOT proven: the asset type enum of build 387. `t4ff.TYPE_NAMES` is provisional.
Evidence:

- the name table at `CoDWaWmp.exe` 0x4d0b98 has 35 entries (xmodelpieces,
  physpreset, physconstraints, destructibledef, xanim, xmodel, material,
  techset, image, sound, ... packindex) and matches 11 of the 13 type numbers
  that stock map zones use, but it puts map_ents at 16 (0 assets) and has no
  vertexshader/vertexdecl/xmodelsurfs entry;
- the first asset of a map zone is a technique set (its data holds
  `*.hlsl`, `vs_3_0`, `ps_3_0`), so type 7 is a techset-like type, and each
  type-7 asset carries its shaders inline;
- type 6 (exactly 2 per map zone, 3 in a load zone) holds a name, then a
  `DXT1`/`DXT5` header and pixel data, i.e. an image with inline data.

Blocked: the per-asset walk. The stream is ordered by memory block, not by the
asset array: the first bytes after the array are a material (type 7 in the
array) while the last array entry is a rawfile. A reader must therefore know
per-type `block` and struct layout, i.e. a full ZoneCode ruleset for build 387.
The only ruleset on disk (`F:\waw-recomp\launcher\zone\defs_pc`, an
OpenAssetTools IW4 header reused by the WaW 360 recomp) desyncs in the map
zone (`MaterialTechniqueSet > techniques > passArray > args`), so no asset of a
map zone can be located yet. `work\waw\reftool` is that reference reader
(built from the recomp sources, read-only).

## Commands

```
python tools\waw-port\t4ff.py info      <map>.ff          container + type histogram
python tools\waw-port\t4ff.py types     <map>.ff          asset list (type, pointer)
python tools\waw-port\t4ff.py inventory <zone folder> --out inventory.tsv
```

Outputs go to `F:\hmw-workspace\work\waw\` (not in git).

## Route verdict for G0 (the BSP gate)

`maps/mp/<map>.d3dbsp` is **not** a file inside the zone: it is the *name* of
the gfx_map/clipMap/MapEnts assets (found once per map, e.g. at payload
0x64718F of `mp_dome.ff`, inside a GfxWorld-sized struct: `FF FF FF 7F`
bounds, name pointer inline). There is no rawfile to extract and no `.map`
source to rebuild, so the plan's route A (`.d3dbsp` -> `.map` -> cod4map) has
nothing to start from. The struct route (T4 GfxWorld/clipMap/ComWorld/MapEnts
-> IW3 dump -> `x64-zt iw3_h1`) is the only route; G0 passes as "world data is
in the zone as structs", not as "a BSP file is extractable".
