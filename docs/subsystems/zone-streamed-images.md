# Streamed images in our zones (M3, ZONES item 3, 24 Dec 2026)

Our weapon zones carry their textures **resident** (`XFILE_BLOCK_TEMP`): 88 % of the
8.96 GB the 8 zones measure is image data. Stock MWR streams the same kind of image into an
`imagefile*.pak` and keeps nothing resident. `x64-zt` can write both forms, but it has no
step that turns a resident image into the streamed form.

## What the tool expects (x64-zt `h1\assets\gfximage.cpp`)

- resident image: `zonetool\<zone>\images\<name>.h1Image` = dump array header
  (`08 01`, `u32 count=1`), the 104-byte `GfxImage`, the name string, then the pixel block
  (`08 01`, `u32 dataLen1`, all mips concatenated).
- streamed image: `zonetool\<zone>\streamed_images\<name>.h1Image` = the same header with
  `streamed=1`, `dataLen1=0`, `dataLen2` = full pixel size, `pixelData=0`, width/height/depth/
  numElements = 1, `levelCount=1`, and `streams[4]` filled; plus `_stream<N>.pixels`
  (`_stream<N>.dds` also accepted) for every used block. `buildzone` compresses each block
  (LZ4) into `<zone>.pak` and writes the stream table into the `.ff` header.
- `streams[i]` = `{u16 width, u16 height, u32 levelCount:6|pixelSize:26}` of the largest mip
  in block `i`, with level count and byte size **cumulative** through that block.
- Block split (stock rule, checked against 8 dump pairs that are byte-identical): mip0 ->
  block3, mip1 -> block2, mip2 -> block1, the rest -> block0; when block0 would be smaller
  than 1024 bytes one more mip moves into it and the own blocks shift down (a 256x256 image
  uses 3 blocks, not 4).

`tools\zone\mk-streamed-image.py` does that split; `tools\zone\ffhdr.py` reads a fastfile
header (streams, file/base/total length, uncompressed resident size for zlib and LZ4 zones).

## Measured on `mwx_mw2_rifles` (292 of 306 images streamed)

| | before | after |
|---|---|---|
| .ff | 187.4 MB | 55.4 MB |
| .pak | 68.1 MB | 216.4 MB |
| resident | 573.7 MB | 178.7 MB |
| stream files | 248 | 1,416 |

Asset count unchanged (2,031 both). 14 images stay resident: 12 x 2048x2048 R8G8B8A8
(one 16 MB block, above the stock 4 MB block) and 2 with no pixel data.

## Build isolation (important)

`x64-zt` searches `zonetool\<zone>\`, then `zonetool\`, then `zonetool_paths\`. A zone built
next to the others can therefore pick up another zone's `images\<name>.h1Image` and silently
build that image resident. Build in a shadow game folder that contains only the zone being
built (junctions for the read-only dirs, a real `zone\`); the game folder itself is only read.
