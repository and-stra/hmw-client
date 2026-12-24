#!/usr/bin/env python
"""bc-reencode - shrink a resident image that is too big for a stream block (ZONES v3 item 3).

A stream block is at most 4 MB (the stock maximum the tool writes, see
docs\\subsystems\\zone-streamed-images.md). The 2048x2048 R8G8B8A8 images of the weapon zones
are 16 MB per mip, so `mk-streamed-image.py` leaves them resident. This tool re-encodes such
an image to a block format that fits:

  *_n / *_nml (normal maps)  -> BC5  (2 channels, 1 byte/px)
  everything else            -> BC1  (opaque) or BC3 (if the alpha channel is used)

It reads/writes the same `.h1Image` container as `mk-streamed-image.py`, so the result goes
straight through the streamed-image split.

    python bc-reencode.py --image <in.h1Image> --out <dir> [--png <dir>] [--name <name>]
    python bc-reencode.py --zone <zone> --source <dir> --out <dir> [--limit N]
"""
import argparse
import os
import struct
import sys
import zlib

BASE = 6
STRUCT = 0x68

# (block w, block h, bytes per block) for the formats we read
DXGI = {
    28: (1, 1, 4), 27: (1, 1, 4), 29: (1, 1, 4), 49: (1, 1, 2), 61: (1, 1, 1),
    71: (4, 4, 8), 72: (4, 4, 8), 74: (4, 4, 16), 77: (4, 4, 16), 78: (4, 4, 16),
    80: (4, 4, 8), 83: (4, 4, 16), 84: (4, 4, 16), 95: (4, 4, 16), 98: (4, 4, 16),
    99: (4, 4, 16),
}
BC1, BC3, BC5, BC7 = 71, 77, 83, 98


def read_image(path):
    data = open(path, "rb").read()
    if data[0] != 8 or data[1] != 1:
        raise ValueError("not a dump array")
    s = BASE
    img = {
        "format": struct.unpack_from("<I", data, s + 0x18)[0],
        "width": struct.unpack_from("<H", data, s + 0x2C)[0],
        "height": struct.unpack_from("<H", data, s + 0x2E)[0],
        "level_count": data[s + 0x34],
        "struct": bytearray(data[s:s + STRUCT]),
    }
    pos = s + STRUCT + 2                      # after name tag + existing
    end = data.index(b"\x00", pos)
    img["name"] = data[pos:end].decode("ascii")
    pos = end + 1 + 6                          # pixel array tag + size
    img["pixels"] = data[pos:]
    return img


def write_image(img, outdir):
    os.makedirs(outdir, exist_ok=True)
    header = bytes([8, 1]) + struct.pack("<I", 1) + bytes(img["struct"])
    header += bytes([6, 1]) + img["name"].encode("ascii") + b"\x00"
    header += bytes([8, 1]) + struct.pack("<I", len(img["pixels"]))
    with open(os.path.join(outdir, img["name"] + ".h1Image"), "wb") as f:
        f.write(header + img["pixels"])


def rgb565(r, g, b):
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


def unpack565(c):
    r = (c >> 11) & 0x1F
    g = (c >> 5) & 0x3F
    b = c & 0x1F
    return (r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)


def encode_bc1_block(pixels, w, h):
    """pixels: list of (r,g,b) of up to 16 entries; returns 8 bytes"""
    lo = [255, 255, 255]
    hi = [0, 0, 0]
    for p in pixels:
        for i in range(3):
            lo[i] = min(lo[i], p[i])
            hi[i] = max(hi[i], p[i])
    c0 = rgb565(*hi)
    c1 = rgb565(*lo)
    if c0 < c1:
        c0, c1 = c1, c0
    p0 = unpack565(c0)
    p1 = unpack565(c1)
    if c0 == c1:
        palette = [p0, p0, p0, p0]
    else:
        palette = [p0, p1,
                   tuple((2 * p0[i] + p1[i]) // 3 for i in range(3)),
                   tuple((p0[i] + 2 * p1[i]) // 3 for i in range(3))]
    bits = 0
    for idx, p in enumerate(pixels):
        best, bestd = 0, 1 << 30
        for j, q in enumerate(palette):
            d = (p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2
            if d < bestd:
                best, bestd = j, d
        bits |= best << (2 * idx)
    return struct.pack("<HHI", c0, c1, bits)


def encode_bc4_block(values):
    """values: list of up to 16 bytes (0..255); returns 8 bytes"""
    lo, hi = min(values), max(values)
    if lo == hi:
        palette = [lo] * 8
    else:
        palette = [hi, lo]
        for i in range(1, 7):
            palette.append(((7 - i) * hi + i * lo) // 7)
    bits = 0
    for idx, v in enumerate(values):
        best, bestd = 0, 1 << 30
        for j, q in enumerate(palette):
            d = abs(v - q)
            if d < bestd:
                best, bestd = j, d
        bits |= best << (3 * idx)
    return bytes([hi, lo]) + bits.to_bytes(6, "little")


def encode_bc1(img, pixels_rgba):
    w, h = img["width"], img["height"]
    out = bytearray()
    for by in range(0, h, 4):
        for bx in range(0, w, 4):
            block = []
            for y in range(4):
                for x in range(4):
                    px = min(bx + x, w - 1)
                    py = min(by + y, h - 1)
                    o = (py * w + px) * 4
                    block.append((pixels_rgba[o], pixels_rgba[o + 1], pixels_rgba[o + 2]))
            out += encode_bc1_block(block, 4, 4)
    return bytes(out)


def encode_bc5(img, pixels_rgba):
    """two BC4 channels from the RG channels of an RGBA8 normal map"""
    w, h = img["width"], img["height"]
    out = bytearray()
    for by in range(0, h, 4):
        for bx in range(0, w, 4):
            r, g = [], []
            for y in range(4):
                for x in range(4):
                    px = min(bx + x, w - 1)
                    py = min(by + y, h - 1)
                    o = (py * w + px) * 4
                    r.append(pixels_rgba[o])
                    g.append(pixels_rgba[o + 1])
            out += encode_bc4_block(r)
            out += encode_bc4_block(g)
    return bytes(out)


def encode_bc3(img, pixels_rgba):
    """BC1 colour + BC4 alpha (16 bytes per 4x4 block)"""
    w, h = img["width"], img["height"]
    out = bytearray()
    for by in range(0, h, 4):
        for bx in range(0, w, 4):
            block, alpha = [], []
            for y in range(4):
                for x in range(4):
                    px = min(bx + x, w - 1)
                    py = min(by + y, h - 1)
                    o = (py * w + px) * 4
                    block.append((pixels_rgba[o], pixels_rgba[o + 1], pixels_rgba[o + 2]))
                    alpha.append(pixels_rgba[o + 3])
            out += encode_bc4_block(alpha)
            out += encode_bc1_block(block, 4, 4)
    return bytes(out)


def pack_bits(fields):
    """fields: list of (value, bitcount) written LSB-first into 16 bytes (BC7)"""
    acc = 0
    pos = 0
    for value, bits in fields:
        acc |= (value & ((1 << bits) - 1)) << pos
        pos += bits
    return acc.to_bytes(16, "little")


def encode_bc7_block(pixels):
    """BC7 mode 6 (single subset, 2 RGBA endpoints, 4-bit indices) -> 16 bytes"""
    lo = [255, 255, 255, 255]
    hi = [0, 0, 0, 0]
    for p in pixels:
        for c in range(4):
            lo[c] = min(lo[c], p[c])
            hi[c] = max(hi[c], p[c])
    e0 = [v >> 1 for v in hi]      # 7-bit endpoints
    e1 = [v >> 1 for v in lo]
    if e0 == e1:
        palette = [(e0[0] << 1, e0[1] << 1, e0[2] << 1, e0[3] << 1)] * 16
    else:
        palette = []
        for i in range(16):
            palette.append(tuple(((e0[c] * (15 - i) + e1[c] * i) * 2 + 7) // 15
                                 for c in range(4)))
    indices = []
    for p in pixels:
        best, bestd = 0, 1 << 30
        for i, q in enumerate(palette):
            d = sum((p[c] - q[c]) ** 2 for c in range(4))
            if d < bestd:
                best, bestd = i, d
        indices.append(best)
    fields = [(0, 6), (1, 1)]                       # mode 6
    for c in range(4):
        fields.append((e0[c], 7))
        fields.append((e1[c], 7))
    for i in indices:
        fields.append((i, 4))
    return pack_bits(fields)


def encode_bc7(img, pixels_rgba):
    w, h = img["width"], img["height"]
    out = bytearray()
    for by in range(0, h, 4):
        for bx in range(0, w, 4):
            block = []
            for y in range(4):
                for x in range(4):
                    px = min(bx + x, w - 1)
                    py = min(by + y, h - 1)
                    o = (py * w + px) * 4
                    block.append((pixels_rgba[o], pixels_rgba[o + 1],
                                  pixels_rgba[o + 2], pixels_rgba[o + 3]))
            out += encode_bc7_block(block)
    return bytes(out)


def decode_bc7_block(blk):
    acc = int.from_bytes(blk, "little")
    if ((acc >> 6) & 1) != 1:
        raise ValueError("not a mode-6 block")
    pos = 7
    ep = []
    for _ in range(8):
        ep.append((acc >> pos) & 0x7F)
        pos += 7
    e0 = (ep[0], ep[2], ep[4], ep[6])
    e1 = (ep[1], ep[3], ep[5], ep[7])
    out = []
    for _ in range(16):
        i = (acc >> pos) & 0xF
        pos += 4
        out.append(tuple(((e0[c] * (15 - i) + e1[c] * i) * 2 + 7) // 15 for c in range(4)))
    return out


def decode_png(img, pixels_rgba, path, max_side=512):
    """RGBA buffer -> PNG (downsampled by an integer factor)"""
    w, h = img["width"], img["height"]
    step = max(1, max(w, h) // max_side)
    ow, oh = w // step, h // step
    raw = bytearray()
    for y in range(oh):
        raw.append(0)
        for x in range(ow):
            o = ((y * step) * w + (x * step)) * 4
            raw += bytes((pixels_rgba[o], pixels_rgba[o + 1], pixels_rgba[o + 2]))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data +
                struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", ow, oh, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def decode_after(img, block_data, fmt):
    """decode the encoded block data back to RGBA (for the 'after' picture)"""
    w, h = img["width"], img["height"]
    out = bytearray(w * h * 4)
    bs = 8 if fmt == BC1 else 16
    i = 0
    for by in range(0, h, 4):
        for bx in range(0, w, 4):
            blk = block_data[i:i + bs]
            i += bs
            if fmt == BC1:
                c0, c1, bits = struct.unpack("<HHI", blk)
                p0, p1 = unpack565(c0), unpack565(c1)
                pal = [p0, p1,
                       tuple((2 * p0[k] + p1[k]) // 3 for k in range(3)),
                       tuple((p0[k] + 2 * p1[k]) // 3 for k in range(3))]
            else:
                pal = None
            for n in range(16):
                y, x = by + n // 4, bx + n % 4
                if x >= w or y >= h:
                    continue
                o = (y * w + x) * 4
                if fmt == BC1:
                    c = pal[(bits >> (2 * n)) & 3]
                    out[o], out[o + 1], out[o + 2], out[o + 3] = c[0], c[1], c[2], 255
                elif fmt == BC3:
                    c0, c1, bits = struct.unpack("<HHI", blk[8:16])
                    p0, p1 = unpack565(c0), unpack565(c1)
                    pal2 = [p0, p1,
                            tuple((2 * p0[k] + p1[k]) // 3 for k in range(3)),
                            tuple((p0[k] + 2 * p1[k]) // 3 for k in range(3))]
                    c = pal2[(bits >> (2 * n)) & 3]
                    out[o], out[o + 1], out[o + 2] = c[0], c[1], c[2]
                    out[o + 3] = decode_bc4(blk[0:8], n)
                else:
                    r = decode_bc4(blk[0:8], n)
                    g = decode_bc4(blk[8:16], n)
                    out[o], out[o + 1], out[o + 2], out[o + 3] = r, g, 255, 255
    return out


def decode_bc4(block, n):
    hi, lo = block[0], block[1]
    bits = int.from_bytes(block[2:8], "little")
    pal = [hi, lo] + [((7 - i) * hi + i * lo) // 7 for i in range(1, 7)]
    return pal[(bits >> (3 * n)) & 7]


def reencode(img, png_dir=None):
    if img["format"] != 28 or img["level_count"] != 1:
        raise ValueError("only R8G8B8A8 with one level is handled (format %d, %d levels)"
                         % (img["format"], img["level_count"]))
    src = img["pixels"]
    if len(src) != img["width"] * img["height"] * 4:
        raise ValueError("pixel size %d does not match %dx%d" % (
            len(src), img["width"], img["height"]))
    name = img["name"].lower()
    if name.endswith(("_n", "_nml", "_nrm")):
        fmt, data = BC5, encode_bc5(img, src)
    else:
        fmt, data = BC7, encode_bc7(img, src)
    if png_dir:
        os.makedirs(png_dir, exist_ok=True)
        decode_png(img, src, os.path.join(png_dir, img["name"] + "-before.png"))
        decode_png(img, decode_after(img, data, fmt),
                   os.path.join(png_dir, img["name"] + "-after.png"))
    struct_bytes = bytearray(img["struct"])
    struct.pack_into("<I", struct_bytes, 0x18, fmt)
    struct.pack_into("<I", struct_bytes, 0x24, len(data))
    struct.pack_into("<I", struct_bytes, 0x28, len(data))
    struct.pack_into("<Q", struct_bytes, 0x38, 0)
    out = {"format": fmt, "width": img["width"], "height": img["height"],
           "level_count": 1, "struct": struct_bytes, "name": img["name"], "pixels": data}
    return out


def decode_bcn(img):
    """BC1/BC3/BC5 (or RGBA8) single-level image -> RGBA bytes"""
    fmt = img["format"]
    w, h = img["width"], img["height"]
    src = img["pixels"]
    if fmt in (28, 27, 29):
        return bytearray(src)
    if fmt not in (BC1, BC3, BC5, 84):
        raise ValueError("cannot decode format %d" % fmt)
    return decode_after(img, src, BC1 if fmt == BC1 else (BC3 if fmt == BC3 else BC5))


def downsample(rgba, w, h):
    """2x box filter -> (bytes, w//2, h//2)"""
    ow, oh = max(1, w // 2), max(1, h // 2)
    out = bytearray(ow * oh * 4)
    for y in range(oh):
        for x in range(ow):
            acc = [0, 0, 0, 0]
            n = 0
            for dy in (0, 1):
                for dx in (0, 1):
                    sx, sy = min(w - 1, 2 * x + dx), min(h - 1, 2 * y + dy)
                    o = (sy * w + sx) * 4
                    for c in range(4):
                        acc[c] += rgba[o + c]
                    n += 1
            o = (y * ow + x) * 4
            for c in range(4):
                out[o + c] = acc[c] // n
    return bytes(out), ow, oh


def resize_image(img, factor=2):
    """halve a BCn image (the 'BCn resizer'): decode, box-filter, re-encode in the same format"""
    rgba = decode_bcn(img)
    w, h = img["width"], img["height"]
    for _ in range(factor):
        rgba, w, h = downsample(rgba, w, h)
    sub = {"width": w, "height": h, "pixels": rgba, "name": img["name"], "format": 28}
    fmt = img["format"]
    if fmt in (BC5, 84):
        data, fmt = encode_bc5(sub, rgba), BC5
    elif fmt == BC3:
        data, fmt = encode_bc3(sub, rgba), BC3
    elif fmt == BC1:
        data, fmt = encode_bc1(sub, rgba), BC1
    else:
        alpha = any(rgba[i] < 250 for i in range(3, len(rgba), 4))
        fmt = BC3 if alpha else BC1
        data = encode_bc3(sub, rgba) if alpha else encode_bc1(sub, rgba)
    struct_bytes = bytearray(img["struct"])
    struct.pack_into("<I", struct_bytes, 0x18, fmt)
    struct.pack_into("<I", struct_bytes, 0x24, len(data))
    struct.pack_into("<I", struct_bytes, 0x28, len(data))
    struct.pack_into("<H", struct_bytes, 0x2C, w)
    struct.pack_into("<H", struct_bytes, 0x2E, h)
    struct.pack_into("<H", struct_bytes, 0x30, 1)
    struct_bytes[0x34] = 1
    struct.pack_into("<Q", struct_bytes, 0x38, 0)
    out = {"format": fmt, "width": w, "height": h, "level_count": 1,
           "struct": struct_bytes, "name": img["name"], "pixels": data}
    if True:
        out["_rgba_before"] = (img, decode_bcn(img))
        out["_rgba_after"] = (out, rgba)
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--image")
    ap.add_argument("--out", required=True)
    ap.add_argument("--png")
    ap.add_argument("--name")
    ap.add_argument("--mode", choices=("auto", "compress", "resize"), default="auto",
                    help="auto: compress R8G8B8A8, halve a BCn image that is too big")
    args = ap.parse_args(argv)
    img = read_image(args.image)
    if args.name:
        img["name"] = args.name
    before = len(img["pixels"])
    mode = args.mode
    if mode == "auto":
        mode = "compress" if img["format"] in (28, 27, 29) else "resize"
    if mode == "compress":
        new = reencode(img, args.png)
    else:
        new = resize_image(img)
        if args.png:
            os.makedirs(args.png, exist_ok=True)
            src_img, src_rgba = new["_rgba_before"]
            decode_png(src_img, src_rgba, os.path.join(args.png, img["name"] + "-before.png"))
            out_img, out_rgba = new["_rgba_after"]
            decode_png(out_img, out_rgba, os.path.join(args.png, img["name"] + "-after.png"))
    write_image(new, args.out)
    print("%s: %d -> %d bytes (format %d, %dx%d)" % (
        img["name"], before, len(new["pixels"]), new["format"],
        new["width"], new["height"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

