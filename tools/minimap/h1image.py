#!/usr/bin/env python3
"""Write an H1 image asset (`.h1Image`) that x64-zt reads back: BC3, mip chain.

`iwi.py` only decodes. This is the inverse, in the exact layout the dumps use, so
`zonetool.exe buildzone` parses a file this script wrote (src/games/h1/assets/gfximage.cpp
`gfx_image::parse`, `assetmanager::dumper`):

```
08 01 <u32 1> <GfxImage 104 bytes>     dump_single<GfxImage>()      type 8, existing 1, count 1
06 01 <name> 00                        dump_string(name)            type 6, existing 1
08 01 <u32 dataLen1> <pixels>          dump_array(pixelData, ...)   type 8, existing 1, count
[streamed only: 4 x XStreamFile]       dump_single<XStreamFile>()
```

The GfxImage fields (offsets inside the 104-byte struct) are the ones the AW compass
images carry, measured on two of them (`mp_sector17`, `mp_dam`, dumped from the built
map zones with `x64zt dumpasset image compass_map_<map> <map>`); the two differ only in
the pointer fields, so the template below is the shared header:

```
0x18 imageFormat 77 (DXGI_FORMAT_BC3_UNORM)   0x1C mapType 3 (MAPTYPE_2D)
0x1D semantic 0 (TS_2D)                       0x1E category 3 (IMG_CATEGORY_LOAD_FROM_FILE)
0x1F flags 2                                  0x20 picmip 0,0   0x22 cardMemory 0,0
0x24 dataLen1 = payload   0x28 dataLen2 = payload
0x2C width  0x2E height  0x30 depth 1  0x32 numElements 1
0x34 levelCount 11  0x35 streamed 0  0x38 pixelData (non-null)  0x40 streams[4] zero
0x60 name (non-null)
```

`pixelData` and `name` only have to be non-null: `parse()` replaces both and reads the
name and the pixel array from the records that follow the struct.

Usage:
    h1image.py roundtrip <orig.h1Image> [--work DIR]   decode -> encode -> decode, gate
    h1image.py convert <png> <out.h1Image> <name>      write one asset
    h1image.py batch <png dir> <out dir> [--maps a,b]  the 30 AW compass images
"""

import argparse
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import iwi
import png

BC3 = 77
STRUCT_SIZE = 0x68
LEVELS = 11          # 1024 -> 1

# AW renamed a few maps: mp_fracture's zone carries compass_map_mp_cargoship2
# (docs/subsystems/ports/aw-maps.md).
ALIAS = {"mp_fracture": "mp_cargoship2"}

AW_MAPS = [
    "mp_refraction", "mp_dam", "mp_lab2", "mp_spark", "mp_climate_3", "mp_comeback",
    "mp_sector17", "mp_lost", "mp_laser2", "mp_detroit", "mp_torqued", "mp_fracture",
    "mp_greenband", "mp_levity", "mp_instinct", "mp_kremlin", "mp_lair", "mp_bigben2",
    "mp_perplex_1", "mp_liberty", "mp_recovery", "mp_venus", "mp_prison", "mp_clowntown3",
    "mp_blackbox", "mp_highrise2", "mp_solar", "mp_seoul2", "mp_terrace", "mp_urban",
]


# --- BC3 (DXT5) encoder ---------------------------------------------------------------
def _rgb565(r, g, b):
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


def _quantize(r, g, b):
    """The value a 565 endpoint actually decodes to, so the index search uses the truth."""
    r5, g6, b5 = (r >> 3) & 0x1F, (g >> 2) & 0x3F, (b >> 3) & 0x1F
    return (r5 << 3) | (r5 >> 2), (g6 << 2) | (g6 >> 4), (b5 << 3) | (b5 >> 2)


def _alpha_block(a):
    lo, hi = min(a), max(a)
    if lo == hi:
        return bytes([hi, lo, 0, 0, 0, 0, 0, 0])
    # 8-value mode: a0 > a1, six interpolated steps
    pal = [hi, lo] + [((7 - i) * hi + i * lo) // 7 for i in range(1, 7)]
    bits = 0
    for i, v in enumerate(a):
        best, best_d = 0, 1 << 30
        for k, p in enumerate(pal):
            d = abs(p - v)
            if d < best_d:
                best, best_d = k, d
        bits |= best << (3 * i)
    return bytes([hi, lo]) + bits.to_bytes(6, "little")


def _color_block(px):
    """px: 16 (r, g, b) tuples in block order. Fit min/max, 4-colour mode (c0 > c1)."""
    rmin = gmin = bmin = 255
    rmax = gmax = bmax = 0
    for r, g, b in px:
        rmin = r if r < rmin else rmin
        rmax = r if r > rmax else rmax
        gmin = g if g < gmin else gmin
        gmax = g if g > gmax else gmax
        bmin = b if b < bmin else bmin
        bmax = b if b > bmax else bmax
    c0 = _rgb565(rmax, gmax, bmax)
    c1 = _rgb565(rmin, gmin, bmin)
    if c0 < c1:
        c0, c1 = c1, c0
    if c0 == c1:
        c1 = 0 if c0 else 1
        if c0 < c1:
            c0, c1 = c1, c0
    e0 = _quantize(*_unpack565(c0))
    e1 = _quantize(*_unpack565(c1))
    pal = (e0, e1,
           tuple((2 * a + b) // 3 for a, b in zip(e0, e1)),
           tuple((a + 2 * b) // 3 for a, b in zip(e0, e1)))
    bits = 0
    for i, (r, g, b) in enumerate(px):
        best, best_d = 0, 1 << 30
        for k, (pr, pg, pb) in enumerate(pal):
            d = (r - pr) ** 2 + (g - pg) ** 2 + (b - pb) ** 2
            if d < best_d:
                best, best_d = k, d
        bits |= best << (2 * i)
    return struct.pack("<HHI", c0, c1, bits)


def _unpack565(v):
    r = (v >> 11) & 0x1F
    g = (v >> 5) & 0x3F
    b = v & 0x1F
    return (r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)


def encode_bc3(w, h, px):
    """RGBA bytes -> BC3 payload of one mip (blocks row-major, 16 bytes each)."""
    out = bytearray()
    for by in range(0, h, 4):
        for bx in range(0, w, 4):
            alpha = []
            colors = []
            for py in range(4):
                y = min(by + py, h - 1)     # a mip smaller than one block repeats its edge
                row = (y * w) * 4
                for pxx in range(4):
                    x = min(bx + pxx, w - 1)
                    o = row + x * 4
                    colors.append((px[o], px[o + 1], px[o + 2]))
                    alpha.append(px[o + 3])
            out += _alpha_block(alpha)
            out += _color_block(colors)
    return bytes(out)


def mip_sizes(w, h, levels=None):
    sizes = []
    while True:
        sizes.append(((w + 3) // 4) * ((h + 3) // 4) * 16)
        if w == 1 and h == 1:
            break
        w, h = max(1, w // 2), max(1, h // 2)
    return sizes if levels is None else sizes[:levels]


def _halve(w, h, px):
    """Box filter to half size (odd sizes clamp), alpha included."""
    nw, nh = max(1, w // 2), max(1, h // 2)
    out = bytearray(nw * nh * 4)
    for y in range(nh):
        y0, y1 = y * 2, min(y * 2 + 2, h)
        for x in range(nw):
            x0, x1 = x * 2, min(x * 2 + 2, w)
            r = g = b = a = n = 0
            for yy in range(y0, y1):
                base = yy * w
                for xx in range(x0, x1):
                    o = (base + xx) * 4
                    r += px[o]
                    g += px[o + 1]
                    b += px[o + 2]
                    a += px[o + 3]
                    n += 1
            o = (y * nw + x) * 4
            out[o] = (r + n // 2) // n
            out[o + 1] = (g + n // 2) // n
            out[o + 2] = (b + n // 2) // n
            out[o + 3] = (a + n // 2) // n
    return nw, nh, out


def payload_for(img, levels=LEVELS):
    """BC3 chain, largest mip first, `levels` mips."""
    w, h, px = img.w, img.h, img.px
    parts = []
    for _ in range(levels):
        parts.append(encode_bc3(w, h, px))
        if w == 1 and h == 1:
            break
        w, h, px = _halve(w, h, px)
    return b"".join(parts)


# --- the container --------------------------------------------------------------------
def image_struct(width, height, data_len, levels=LEVELS, template=None):
    """The 104-byte GfxImage the dumps carry, with the size fields set."""
    if template is not None:
        buf = bytearray(template[:STRUCT_SIZE])
    else:
        buf = bytearray(STRUCT_SIZE)
        struct.pack_into("<I", buf, 0x18, BC3)     # imageFormat
        buf[0x1C] = 3                              # mapType MAPTYPE_2D
        buf[0x1D] = 0                              # semantic TS_2D
        buf[0x1E] = 3                              # category LOAD_FROM_FILE
        buf[0x1F] = 2                              # flags
        struct.pack_into("<H", buf, 0x30, 1)       # depth
        struct.pack_into("<H", buf, 0x32, 1)       # numElements
        struct.pack_into("<Q", buf, 0x38, 1)       # pixelData: non-null only
        struct.pack_into("<Q", buf, 0x60, 1)       # name: non-null only
    struct.pack_into("<II", buf, 0x24, data_len, data_len)
    struct.pack_into("<HH", buf, 0x2C, width, height)
    buf[0x34] = levels
    buf[0x35] = 0
    return bytes(buf)


def build(img, name, levels=LEVELS, template=None):
    """RGBA image + asset name -> the bytes of a .h1Image."""
    payload = payload_for(img, levels)
    sizes = mip_sizes(img.w, img.h)
    expected = sum(sizes[:min(levels, len(sizes))])
    if len(payload) != expected:
        raise ValueError("payload is %d bytes, a BC3 chain of %dx%d with %d mips is %d"
                         % (len(payload), img.w, img.h, levels, expected))
    out = bytearray()
    out += b"\x08\x01" + struct.pack("<I", 1)
    out += image_struct(img.w, img.h, len(payload), levels, template)
    out += b"\x06\x01" + name.encode("ascii") + b"\x00"
    out += b"\x08\x01" + struct.pack("<I", len(payload))
    out += payload
    return bytes(out)


def read_struct(data):
    """Return (struct bytes, name, pixel bytes) of a .h1Image written by the dumper."""
    if data[:2] != b"\x08\x01":
        raise ValueError("no dump_single record at the start")
    count = struct.unpack_from("<I", data, 2)[0]
    if count != 1:
        raise ValueError("dump_single count %d" % count)
    st = data[6:6 + STRUCT_SIZE]
    pos = 6 + STRUCT_SIZE
    if data[pos:pos + 2] != b"\x06\x01":
        raise ValueError("no name record at %d" % pos)
    end = data.index(b"\x00", pos + 2)
    name = data[pos + 2:end].decode("latin-1")
    pos = end + 1
    if data[pos:pos + 2] != b"\x08\x01":
        raise ValueError("no pixel record at %d" % pos)
    size = struct.unpack_from("<I", data, pos + 2)[0]
    return st, name, data[pos + 6:pos + 6 + size]


def fields(st):
    """Named view of the struct for a comparison in the gate."""
    return dict(
        image_format=struct.unpack_from("<I", st, 0x18)[0],
        map_type=st[0x1C], semantic=st[0x1D], category=st[0x1E], flags=st[0x1F],
        picmip=tuple(st[0x20:0x22]), card_memory=tuple(st[0x22:0x24]),
        data_len1=struct.unpack_from("<I", st, 0x24)[0],
        data_len2=struct.unpack_from("<I", st, 0x28)[0],
        width=struct.unpack_from("<H", st, 0x2C)[0],
        height=struct.unpack_from("<H", st, 0x2E)[0],
        depth=struct.unpack_from("<H", st, 0x30)[0],
        num_elements=struct.unpack_from("<H", st, 0x32)[0],
        level_count=st[0x34], streamed=st[0x35],
        pixel_data_nonnull=struct.unpack_from("<Q", st, 0x38)[0] != 0,
        streams_zero=st[0x40:0x60] == bytes(0x20),
        name_nonnull=struct.unpack_from("<Q", st, 0x60)[0] != 0,
    )


def write(path, img, name, levels=LEVELS, template=None):
    data = build(img, name, levels, template)
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    return len(data)


# --- gate -----------------------------------------------------------------------------
def compare(a, b):
    """Max abs diff per channel and the count of pixels that differ at all."""
    n = len(a)
    worst = 0
    diff_px = 0
    sumsq = 0
    for i in range(0, n, 4):
        d = 0
        for c in range(3):
            e = abs(a[i + c] - b[i + c])
            d = e if e > d else d
            sumsq += e * e
        worst = d if d > worst else worst
        if d:
            diff_px += 1
    return worst, diff_px, n // 4, sumsq


def roundtrip(path, work):
    os.makedirs(work, exist_ok=True)
    src = open(path, "rb").read()
    st0, name0, pay0 = read_struct(src)
    f0 = fields(st0)
    img0 = iwi.decode(path)

    png_path = os.path.join(work, name0 + ".src.png")
    png.write(png_path, img0)

    out_path = os.path.join(work, name0 + ".rt.h1Image")
    size = write(out_path, img0, name0, levels=f0["level_count"], template=st0)
    out = open(out_path, "rb").read()
    st1, name1, pay1 = read_struct(out)
    f1 = fields(st1)
    img1 = iwi.decode(out_path)

    # pointers are heap addresses of the dumping process: never part of the compare
    pointer_fields = ("pixel_data_nonnull", "name_nonnull")
    header_equal = all(f0[k] == f1[k] for k in f0 if k not in pointer_fields)

    worst, diff_px, total, sumsq = compare(img0.px, img1.px)
    mse = sumsq / (total * 3)
    psnr = 99.0 if mse == 0 else 10 * math.log10(255.0 * 255.0 / mse)

    print("source        %s (%d bytes)" % (os.path.basename(path), len(src)))
    print("name          %s -> %s" % (name0, name1))
    print("payload       %d -> %d bytes (BC3 %dx%d, %d mips)"
          % (len(pay0), len(pay1), f0["width"], f0["height"], f0["level_count"]))
    print("file size     %d -> %d bytes (%s)" % (len(src), size, "equal" if len(src) == size else "DIFFERS"))
    print("header        %s" % ("equal" if header_equal else "DIFFERS"))
    if not header_equal:
        for k in f0:
            if f0[k] != f1[k]:
                print("  %-20s %r != %r" % (k, f0[k], f1[k]))
    print("pixels        max diff %d, %d of %d px differ (%.1f%%), PSNR %.1f dB"
          % (worst, diff_px, total, 100.0 * diff_px / total, psnr))
    ok = header_equal and len(src) == size and len(pay0) == len(pay1) and worst <= 32
    print("gate          %s" % ("pass" if ok else "FAIL"))
    return 0 if ok else 1


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("roundtrip")
    p.add_argument("image")
    p.add_argument("--work", default=r"F:\hmw-workspace\work\minimap-install\roundtrip")

    p = sub.add_parser("convert")
    p.add_argument("png")
    p.add_argument("out")
    p.add_argument("name")

    p = sub.add_parser("batch")
    p.add_argument("srcdir")
    p.add_argument("outdir")
    p.add_argument("--maps", default="")
    args = ap.parse_args(argv[1:])

    if args.cmd == "roundtrip":
        return roundtrip(args.image, args.work)

    if args.cmd == "convert":
        img = png.read(args.png)
        size = write(args.out, img, args.name)
        print("%s -> %s (%dx%d, %d bytes)" % (args.png, args.out, img.w, img.h, size))
        return 0

    maps = [m for m in args.maps.split(",") if m] or AW_MAPS
    missing = []
    for m in maps:
        src = os.path.join(args.srcdir, m + ".png")
        if not os.path.exists(src):
            missing.append(m)
            continue
        name = "compass_map_" + ALIAS.get(m, m)
        dst = os.path.join(args.outdir, name + ".h1Image")
        img = png.read(src)
        size = write(dst, img, name)
        print("%-16s %s  %dx%d  %d bytes" % (m, name, img.w, img.h, size))
    if missing:
        print("missing png: %s" % ", ".join(missing))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
