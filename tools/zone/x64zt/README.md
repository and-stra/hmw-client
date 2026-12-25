# x64-zt patch: the stream table of a dumped stub (ZONES v12 item 1)

`h1-stream-table.patch` applies to **`src/games/h1/assets/gfximage.cpp`** (the layout of the
`x64-zt` checkout on this PC, `F:\x64-zt`), in `gfx_image::parse`, at the block that reads the four
`XStreamFile` structs of a streamed image.

## Why

An `images\<name>.h1Image` that says `streamed` but carries **no pixel data** is a *stub* dumped
from a zone that streams the image (this is how HMW's and stock zones hand their textures out).
Its four `XStreamFile` structs belong to **that** zone: `fileIndex` points at its `.pak`, the
`pad[4]` bytes are uninitialised memory (we saw text like `on_mp` there) and `offsetEnd` can be
megabytes. `gfx_image::write` copies them into our zone's header verbatim, and the game allocates
per entry while the zone loads:

```
Sys_OutOfMemory (code 7) <- PMem_Alloc <- the zone's block/stream setup, before any asset
```

Measured on the merged `mwx_ui` (ZONES v9/v10): **364 entries, 360 with garbage padding, 364
pointing past a `.pak` that does not exist**. The shipped `mwx_weapons` has the same defect in
1,475 of 4,344 entries and still loads, so the entries alone are not the whole story - but they are
the one thing in the header that is unambiguously wrong, and they are what the game sizes its
allocation from.

## What the patch does

- zeroes `isLocalized` and the 4 padding bytes of every stream file read from such a stub;
- drops an entry whose `offsetEnd <= offset` or whose `offset` is inside the file header
  (`< sizeof(XPakHeader)`), i.e. the ones that cannot point into any `.pak`;
- leaves real entries (a dumped image that *does* carry stream data) untouched.

Real streamed images (from `streamed_images/`) never go through this path: their entries are built
by `imagefile::generate` when the zone is written.

## How to use it

```
cd F:\x64-zt
git checkout -b h1-stream-table develop
git apply F:\hmw-client-era-zones\tools\zone\x64zt\h1-stream-table.patch
tools\premake5 --games=h1 vs2022
msbuild build\x64-zt.sln -p:Configuration=Release -p:Platform=x64 -m
```

Not built here (ZONES has no build tree and the disk is at 4.6 GB). Until the patched tool exists,
`tools\zone\fix-streams.py` does the same thing to a built zone's header, and
`tools\zone\zone-verify.py` refuses a zone that still has such entries.
