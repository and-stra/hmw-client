#!/usr/bin/env python
"""mk-streamed-image - turn a resident `.h1Image` (zonetool image input) into the
streamed form x64-zt expects: `streamed_images/<name>.h1Image` + `_streamN.pixels`.

Why: our weapon zones carry their textures resident (TEMP block), 88 % of the
9 GB. Stock MWR streams the pixels into an `imagefile*.pak` and keeps nothing
resident. x64-zt already writes such images (dump `-dump_streamed_image`, build
`parse_streamed_image`), but it has no step that splits a resident image into
stream blocks - that is what this script adds (ZONE-DESIGN M3, ZONES item 3).

Format (x64-zt `src/zonetool/zonetool/h1/assets/gfximage.cpp` + `structs.hpp`):
    [u8 DUMP_TYPE_ARRAY=8][u8 DUMP_EXISTING=1][u32 count=1]
    [104-byte GfxImage]
    [u8 DUMP_TYPE_STRING=6][u8 DUMP_EXISTING=1][name + NUL]
    resident only: [u8 8][u8 1][u32 dataLen1][pixels]
GfxImage (offset from the start of the 104-byte struct):
    0x18 u32 imageFormat (DXGI), 0x1c mapType, 0x1d semantic, 0x1e category,
    0x1f flags, 0x20 picmip[2], 0x22 cardMemory[2], 0x24 dataLen1, 0x28 dataLen2,
    0x2c u16 width, 0x2e height, 0x30 depth, 0x32 numElements,
    0x34 levelCount, 0x35 streamed, 0x36 pad[2], 0x38 pixelData ptr,
    0x40 streams[4] = {u16 width, u16 height, u32 levelCount:6|pixelSize:26},
    0x60 name ptr
Stream blocks: mip0 -> block3, mip1 -> block2, mip2 -> block1, the rest -> block0;
when block0 would be smaller than MIN_BLOCK (1024, the engine's stream block unit)
one more mip moves into it and the own blocks shift down (stock: a 256x256 image
uses 3 blocks). `streams[i]` holds the largest mip of block i and the *cumulative*
level count / byte size up to and including it.

    python mk-streamed-image.py --zone mwx_mw2_rifles            # dry run, table
    python mk-streamed-image.py --zone mwx_mw2_rifles --limit 20 --write <dir>
    python mk-streamed-image.py --zone mwx_mw2_rifles --write <dir> [--all]
"""
import argparse
import os
import re
import struct
import sys

HEADER_BASE = 6          # type tag + existing tag + array size
STRUCT_SIZE = 0x68
MIN_BLOCK = 1024

# DXGI_FORMAT -> (block width, block height, bytes per block); 1x1 blocks = plain pixels
DXGI = {
    28: (1, 1, 4),    # R8G8B8A8_UNORM
    27: (1, 1, 4),    # R8G8B8A8_TYPELESS
    29: (1, 1, 4),    # R8G8B8A8_UNORM_SRGB
    49: (1, 1, 2),    # R8G8_UNORM
    61: (1, 1, 1),    # R8_UNORM
    71: (4, 4, 8),    # BC1_UNORM
    72: (4, 4, 8),    # BC1_UNORM_SRGB
    74: (4, 4, 16),   # BC2_UNORM
    77: (4, 4, 16),   # BC3_UNORM
    78: (4, 4, 16),   # BC3_UNORM_SRGB
    80: (4, 4, 8),    # BC4_UNORM
    83: (4, 4, 16),   # BC5_UNORM
    84: (4, 4, 16),   # BC5_SNORM (H1 uses it for normal maps)
    95: (4, 4, 16),   # BC6H_UF16
    98: (4, 4, 16),   # BC7_UNORM
    99: (4, 4, 16),   # BC7_UNORM_SRGB
    10: (1, 1, 8),    # R16G16B16A16_FLOAT
    11: (1, 1, 8),
    2:  (1, 1, 16),   # R32G32B32A32_FLOAT
    10: (1, 1, 8),    # R16G16B16A16_FLOAT
    11: (1, 1, 8),    # R16G16B16A16_UNORM
    34: (1, 1, 4),    # R16G16_FLOAT (env BRDF LUTs)
    35: (1, 1, 4),    # R16G16_UNORM
}


def mip_size(fmt, w, h):
    bw, bh, nbytes = DXGI[fmt]
    if bw == 1:
        return max(1, w) * max(1, h) * nbytes
    return max(1, (w + bw - 1) // bw) * max(1, (h + bh - 1) // bh) * nbytes


def parse(path):
    data = open(path, "rb").read()
    if len(data) < HEADER_BASE + STRUCT_SIZE:
        raise ValueError("too short")
    if data[0] != 8 or data[1] != 1:
        raise ValueError("not a dump array header (%02x %02x)" % (data[0], data[1]))
    count = struct.unpack_from("<I", data, 2)[0]
    if count != 1:
        raise ValueError("array count %d" % count)
    s = HEADER_BASE
    image = {
        "format": struct.unpack_from("<I", data, s + 0x18)[0],
        "map_type": data[s + 0x1C],
        "semantic": data[s + 0x1D],
        "category": data[s + 0x1E],
        "flags": data[s + 0x1F],
        "picmip": data[s + 0x20:s + 0x22],
        "card_memory": data[s + 0x22:s + 0x24],
        "data_len1": struct.unpack_from("<I", data, s + 0x24)[0],
        "data_len2": struct.unpack_from("<I", data, s + 0x28)[0],
        "width": struct.unpack_from("<H", data, s + 0x2C)[0],
        "height": struct.unpack_from("<H", data, s + 0x2E)[0],
        "depth": struct.unpack_from("<H", data, s + 0x30)[0],
        "num_elements": struct.unpack_from("<H", data, s + 0x32)[0],
        "level_count": data[s + 0x34],
        "streamed": data[s + 0x35],
        "struct": data[s:s + STRUCT_SIZE],
    }
    if data[s + 0x38:s + 0x40] == b"\x00" * 8:
        raise ValueError("no pixel data")
    if data[s + 0x40:s + 0x60] != b"\x00" * 32:
        # already has a stream table: do not touch
        raise ValueError("stream table already set")
    pos = s + STRUCT_SIZE
    if data[pos] != 6 or data[pos + 1] != 1:
        raise ValueError("no name string at %d" % pos)
    pos += 2
    end = data.index(b"\x00", pos)
    image["name"] = data[pos:end].decode("ascii")
    pos = end + 1
    if pos + 6 > len(data):
        raise ValueError("no pixel block")
    if data[pos] != 8 or data[pos + 1] != 1:
        raise ValueError("no pixel array at %d" % pos)
    size = struct.unpack_from("<I", data, pos + 2)[0]
    pixels = data[pos + 6:]
    if size != image["data_len1"] or len(pixels) != size:
        raise ValueError("pixel block %d bytes, dataLen1 %d, rest %d" % (
            size, image["data_len1"], len(pixels)))
    image["pixels"] = pixels
    return image


def mip_sizes(image):
    fmt = image["format"]
    if fmt not in DXGI:
        raise ValueError("unknown DXGI format %d" % fmt)
    sides = 6 if image.get("map_type") == 5 else 1     # MAPTYPE_CUBE (5): six faces per mip
    out = []
    w, h = image["width"], image["height"]
    for _ in range(image["level_count"]):
        out.append(mip_size(fmt, w, h) * sides)
        w = max(1, w >> 1)
        h = max(1, h >> 1)
    # Stock H1 has images whose header says one level while dataLen1 holds the whole chain
    # (medal_advanced_uav_earned: fmt 77, 1024x1024, levelCount 1, dataLen1 1398128, the same bytes
    # in hmw_dlc_killstreaks and in our zones). When the header count does not add up but the full
    # chain does, the data is the chain.
    if image.get("data_len1") and sum(out) != image["data_len1"]:
        full = []
        w, h = image["width"], image["height"]
        while True:
            full.append(mip_size(fmt, w, h) * sides)
            if w == 1 and h == 1:
                break
            w = max(1, w >> 1)
            h = max(1, h >> 1)
        if sum(full) == image["data_len1"]:
            return full
    return out


def split(image):
    """-> list of 4 blocks, each a list of mip indices (descending)"""
    sizes = mip_sizes(image)
    if sum(sizes) != image["data_len1"]:
        raise ValueError("mip sizes sum to %d, dataLen1 %d (format %d %dx%d levels %d)" % (
            sum(sizes), image["data_len1"], image["format"],
            image["width"], image["height"], image["level_count"]))
    own = min(3, len(sizes) - 1)          # mips that get a block of their own
    while own > 0 and sum(sizes[own:]) < MIN_BLOCK:
        own -= 1
    blocks = [[] for _ in range(4)]
    blocks[0] = list(range(own, len(sizes)))
    for i in range(own):
        blocks[own - i] = [i]
    return blocks, sizes


def build_streamed(image, blocks, sizes):
    """-> (header bytes, [(block index, payload bytes)])"""
    struct_bytes = bytearray(image["struct"])
    total = sum(sizes)
    struct.pack_into("<I", struct_bytes, 0x24, 0)          # dataLen1: no resident pixels
    struct.pack_into("<I", struct_bytes, 0x28, total)      # dataLen2: full pixel size
    struct.pack_into("<HHHH", struct_bytes, 0x2C, 1, 1, 1, 1)
    struct_bytes[0x34] = 1                                  # levelCount
    struct_bytes[0x35] = 1                                  # streamed
    struct.pack_into("<Q", struct_bytes, 0x38, 0)           # pixelData
    # stream table
    cum_levels = 0
    for i in range(4):
        off = 0x40 + i * 8
        if not blocks[i]:
            struct_bytes[off:off + 8] = b"\x00" * 8
            continue
        mips = blocks[i]
        top = mips[0]
        w = max(1, image["width"] >> top)
        h = max(1, image["height"] >> top)
        # levelCount is CUMULATIVE from the smallest mip up through this block (stock: a
        # 256x256 image has 7, 8, 9 in blocks 0..2), not the index of the top mip
        cum_levels += len(mips)
        size = sum(sizes[top:])
        lcs = (cum_levels << 26) | size
        struct.pack_into("<HHI", struct_bytes, off, w, h, lcs)
    struct.pack_into("<Q", struct_bytes, 0x60, 0)           # name pointer

    header = bytes([8, 1]) + struct.pack("<I", 1) + bytes(struct_bytes)
    header += bytes([6, 1]) + image["name"].encode("ascii") + b"\x00"

    payloads = []
    for i in range(4):
        if not blocks[i]:
            continue
        data = bytearray()
        for mip in blocks[i]:
            start = sum(sizes[:mip])
            data += image["pixels"][start:start + sizes[mip]]
        payloads.append((i, bytes(data)))
    return header, payloads


def write_streamed(outdir, image, header, payloads):
    target = os.path.join(outdir, "streamed_images")
    os.makedirs(target, exist_ok=True)
    with open(os.path.join(target, image["name"] + ".h1Image"), "wb") as f:
        f.write(header)
    for i, data in payloads:
        with open(os.path.join(target, "%s_stream%d.pixels" % (image["name"], i)), "wb") as f:
            f.write(data)


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--zone", required=True)
    ap.add_argument("--source", help="zonetool zone source dir (default: GAME\\zonetool\\<zone>)")
    ap.add_argument("--write", help="output dir for streamed_images\\ (no --write = dry run)")
    ap.add_argument("--move-resident", help="move the converted images\\<name>.h1Image here "
                                           "(the tool prefers images\\ over streamed_images\\)")
    ap.add_argument("--max-block", type=int, default=0x400000,
                    help="largest stream block in bytes (stock max, 4 MB); bigger images stay resident")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--only", default="", help="regex: convert only images whose name matches")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)

    game = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
    source = args.source or os.path.join(game, "zonetool", args.zone)
    images = os.path.join(source, "images")
    if not os.path.isdir(images):
        print("no images dir: %s" % images)
        return 1

    names = sorted(f[:-8] for f in os.listdir(images) if f.endswith(".h1Image"))
    if args.only:
        pattern = re.compile(args.only)
        names = [n for n in names if pattern.search(n)]
    if args.limit:
        names = names[:args.limit]

    ok = skip = 0
    resident = streamed = 0
    print("name\tformat\twxh\tlevels\tblocks\tresident\tstream\treason")
    for name in names:
        try:
            image = parse(os.path.join(images, name + ".h1Image"))
            blocks, sizes = split(image)
            block_bytes = [sum(sizes[m] for m in b) for b in blocks]
            if max(block_bytes) > args.max_block:
                raise ValueError("block of %d bytes > %d (needs a resize, stays resident)"
                                 % (max(block_bytes), args.max_block))
            header, payloads = build_streamed(image, blocks, sizes)
        except (ValueError, struct.error) as exc:
            skip += 1
            print("%s\t-\t-\t-\t-\t-\t-\t%s" % (name, exc))
            continue
        size_res = image["data_len1"]
        size_str = sum(len(d) for _, d in payloads)
        resident += size_res
        streamed += size_str
        ok += 1
        if not args.quiet:
            print("%s\t%d\t%dx%d\t%d\t%s\t%d\t%d\t-" % (
                name, image["format"], image["width"], image["height"],
                image["level_count"],
                ",".join("%d:%d" % (i, len(d)) for i, d in payloads),
                size_res, size_str))
        if args.write:
            write_streamed(args.write, image, header, payloads)
            if args.move_resident:
                os.makedirs(args.move_resident, exist_ok=True)
                os.replace(os.path.join(images, name + ".h1Image"),
                           os.path.join(args.move_resident, name + ".h1Image"))
    print("# %d converted, %d skipped; resident %d bytes -> %d, streamed %d bytes" % (
        ok, skip, resident, 0, streamed))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))



