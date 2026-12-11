# Usermap disk size: where the 62 GB is, and what can be saved (11 Dec 2026)

Question (user, 11 Dec): the AW usermaps are much bigger than the others. Could the common parts move
into an `mwx_common_<game>` zone loaded only when a map of that game loads, or is a quality reduction to
the HMW level cheaper?

Decision (user, 11 Dec): HMW's own ports and the MW3 ports stay as they are. The AW group is the target,
the work goes to the backlog (L14) and runs after AWFIX C-F and L1.

## Summary

- 70 usermaps = 62.1 GB. AW 30 maps = 38.2 GB, HMW's own 33 ports = 22.5 GB, MW3 7 maps = 1.4 GB.
- 74 % of all AW image entries exist in another AW map (42,720 of 57,855). A shared zone is possible,
  but the union is big: images used by >= 2 maps are 10,141 distinct, ~10.2 GB estimated.
- The AW maps are **not** unusually high-quality for this install. mp_quarry (an HMW port) is 78 % >1024
  px, mp_greenband 55 %. "Reduce to the HMW level" is therefore not a rule; a pixel cap is.
- A 1024 px cap on the longest side removes 55-63 % of an AW map's image bytes: mp_greenband
  847 -> ~606 MB (-28 %), mp_lab2 940 -> ~624 MB (-34 %). Over all 30 AW maps that is 38.2 -> ~25-27 GB
  (-12 GB), which brings the group next to HMW's 22.5 GB.
- Moving images from the `.pak` into the `.ff` (resident) saves no disk (measured 0.41 pak vs 0.44-0.59
  resident ff). It only reduces stream blocks, and costs zone memory.
- A single `mwx_common_aw` would have to load the union: 10.2 GB at "used by >= 2 maps", 0.9 GB at
  ">= 10 maps". The shared-zone design only works with a high threshold or several per-family zones.

## Totals (`GAME\hmw-usermaps`, measured 11 Dec)

| group | maps | `.ff` | `.pak` | total | per map |
|---|---|---|---|---|---|
| Advanced Warfare | 30 | 8,312 MB | 30,783 MB | 38.2 GB | 1,273 MB (929 - 2,120) |
| HMW's own ports (MW2/MW3 DLC) | 33 | 13,486 MB | 9,545 MB | 22.5 GB | 682 MB (148 - 1,937) |
| MW3 ports (new) | 7 | 1,435 MB | 0 | 1.4 GB | 200 MB (159 - 292) |

`.ff` holds asset structs, the world, resident images; `.pak` holds streamed image mips only.

The MW3 group has no `.pak` because its textures are extracted from MW3's `.iwd` files as `.iwi` and
built as **resident** images (x64-zt `gfx_image::parse_custom` -> `iwi::parse`). The pixels are in the
`.ff`'s TEMP block (mp_hillside_ss: 243 MB of 363 MB zone data). That is a route difference, not
missing content, and it will stay that way while the ports use the IWI route.

## Duplication (image assets, from `listzone` of every usermap)

| group | image entries | distinct | copies in >= 2 maps | share |
|---|---|---|---|---|
| AW (30) | 57,855 | 25,276 | 42,720 | 74 % |
| HMW ports (33) | 62,005 | 16,894 | 54,422 | 88 % |

AW shared set by threshold:

| in >= N maps | distinct images | copies | reuse | est. union size |
|---|---|---|---|---|
| 2 | 10,141 | 42,720 | 4.2x | ~10.2 GB |
| 5 | 2,633 | 23,403 | 8.9x | ~2.9 GB |
| 10 | 743 | 11,446 | 15.4x | ~0.9 GB |
| 20 | 155 | 3,911 | 25x | ~0.2 GB |

6,379 image copies in the usermaps also exist in our 8 startup zones (67 of 70 maps have at least one;
mp_terminal 290, mostly H1 character skins and FX atlases). Those could be stripped without any new zone,
but it is outside the user's scope (HMW and MW3 stay unchanged).

## Image quality (measured on the dumped images of 5 maps)

| map | image assets | streamed bytes | 2048x2048 | > 1024 px longest side |
|---|---|---|---|---|
| mp_greenband (AW) | 1,441 (1,325 streamed + 116 resident) | 1,315 MB | 632 MB, 147 images | 720 MB (55 %) |
| mp_lab2 (AW) | 1,393 (1,253 streamed) | 1,722 MB | 960 MB, 223 images | 1,079 MB (63 %) |
| mp_quarry (HMW) | 4,139 (2,014 streamed) | 3,209 MB | 2,136 MB, 491 images | 2,519 MB (78 %) |
| mp_rust (HMW) | 487 (65 streamed) | 116 MB | 80 MB, 20 images | 90 MB |
| mp_crash (stock MWR) | 5,626 (all resident) | 739 MB | present (e.g. `ch46e_body_damaged_col` 2,048x2,048 BC1) | not measured |

Formats: BC3 (colour+alpha), BC5_SNORM (normal), BC1 (colour), BC4, BC2, BC6H (HDR), all at full mip
chains. Normal + specular + sem16 (an AW semantic that H1 does not name) are 66 % of greenband's bytes,
68 % of mp_lab2's and 71 % of mp_quarry's.

## The 1024 cap estimate

| map | images >1024 px | after halving | image bytes | `.pak` | `.ff` | map total |
|---|---|---|---|---|---|---|
| mp_greenband | 720 of 1,315 MB (55 %) | 180 MB | 775 MB (-41 %) | 586 -> ~345 MB | 261 MB | 847 -> ~606 MB (-28 %) |
| mp_lab2 | 1,079 of 1,722 MB (63 %) | 270 MB | 913 MB (-47 %) | 672 -> ~356 MB | 268 MB | 940 -> ~624 MB (-34 %) |

For the 30 AW maps that is **38.2 -> ~25-27 GB (-12 GB)** if the two measured maps bracket the group.
Fallback: cap 1536 (0.56 of the area) keeps about 60 % of the win with a smaller visual cost.

Implementation: x64-zt `-max_image_size <n>` on the h1 build path (today it exists only for
`iw7_iw8`/`s4_iw8`). Resize with DirectXTex, keep the DXGI format, re-derive the 3-stream mip split, skip
cubemaps, arrays, 3D and a keep list (lightmaps, probes).

## `.pak` -> `.ff` (resident) saves no disk

| build | bytes in | on disk | ratio |
|---|---|---|---|
| mp_greenband streamed | 1,315 MB | 586 MB `.pak` | 0.41 |
| mp_hillside_ss resident | 363 MB zone data | 159 MB `.ff` | 0.44 |
| mp_moab resident | 499 MB zone data | 292 MB `.ff` | 0.59 |

Same bytes, same zlib, no systematic difference. Resident costs RAM (all pixels decompressed at load),
the 2 GB build limit and load time; it only reduces stream blocks. Do not use it for storage.

## The engine limit for a shared zone

- Usermap zones are **level zones**: they go through `DB_LevelLoadAddZone` (`0x394A99`, mwx hook
  `db_level_load_add_zone_stub`) with `DB_ZONE_CUSTOM`, and are freed at level end.
- The measured "9 fastfiles" limit (`investigations/zone-load-stall.md`, ZL-1/ZL-5) applies to the
  **persistent** startup zones (the 8 `mwx_*` + `mod`, loaded in one `DB_LoadXAssets` with
  `DB_ZONE_COMMON|DB_ZONE_CUSTOM`). Every ZL-1 case added the 10th zone as a persistent zone; a map load
  already adds 30+ level zones without trouble.
- Unproven: whether a level zone added at map load also counts. If it does, one of the startup zones has
  to be merged away first (the three `mwx_mw2_*` could become one).

## Not verified

- Whether a level zone counts against the 9-fastfile budget (needs the E1 experiment: add a 180 B zone
  at map load, 3x `mp_crash`).
- Whether `dumpzone` of a built usermap `.ff` round-trips cleanly (needed for the pilot route).
- The per-map saving of the other 28 AW maps; only mp_greenband and mp_lab2 were measured, the 30-map
  figure extrapolates from them.
- The stock MWR resolution histogram: the parser is reliable for streamed images only; for mp_crash only
  the total and spot checks are used.

## Method

```
# asset lists (writes asset_listing\h1\<map>.zone)
x64zt -game h1 listzone hmw-usermaps\<map>\<map>.ff
# image data (writes dump\assets\streamed_images\<name>_streamN.pixels + <name>.h1Image)
x64zt -game h1 dumpasset image * hmw-usermaps\<map>\<map>.ff
# block sizes of a zone
x64zt -game h1 inspect hmw-usermaps\<map>\<map>.ff
```

The `.h1Image` is the assetmanager dump format: 1 byte type tag + 1 byte existing flag + 4 byte count,
then the raw `GfxImage` (0x68 bytes). Width/height are at struct +0x2C, the format at +0x18, the four
stream descriptors (width, height, size, levelCount) at +0x40. A streamed image keeps 1x1 at the top
level; the real mip sizes are in the stream descriptors, so the top resolution is the stream with the
highest level count.
