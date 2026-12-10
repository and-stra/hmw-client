#!/usr/bin/env python3
"""Make the wide map-vote/lobby-card preview of an AW loadscreen (AWFIX, 8 Dec).

Why: HMW's lobby map card sizes itself from the material's image aspect
(`LUI.MPLobbyMap.SetMapImage`: width = height * dims.x / dims.y, mplobbymap.lua) and looks up
`<mapimage>_vote`. The stock MWR vote materials use a dedicated 720x224 image
(`preview_mp_<map>_vote`, 3.2:1), so the card is 350 px wide. The AW ports reused the 16:9
loadscreen (1920x1080), so their card was 195 px wide (L9, 8 Dec).

This decodes the AW loadscreen (BC1/DXT1, 1 mip), scales it to 720 px wide, centre-crops 224 rows
and writes a PNG. x64zt builds an image from `images\\<name>.png` (DirectXTex LoadFromWICFile,
src/games/h1/assets/gfximage.cpp), so the zone source carries the PNG and no .h1Image surgery is
needed. Pure Python (zlib only), no PIL.

    python make-vote-preview.py <loadscreen.h1Image> <out.png>
"""
import struct
import sys
import zlib


def header(data):
    """Return (width, height, format_word, payload_offset, name)."""
    width, height = struct.unpack_from("<HH", data, 0x32)
    fmt = struct.unpack_from("<H", data, 0x2C)[0]
    pos = data.find(b"\x06\x01", 0x60)
    if pos < 0:
        raise SystemExit("no image name marker")
    start = pos + 2
    end = data.find(b"\x00", start, start + 256)
    name = data[start:end].decode("latin-1")
    per_pixel = 1.0 if fmt == 0x1F else 0.5  # 0x1f = BC3, 0x0f = BC1 in the S1/H1 dumps
    size = int(width * height * per_pixel)
    return width, height, fmt, len(data) - size, name


def from565(v):
    r = (v >> 11) & 0x1F
    g = (v >> 5) & 0x3F
    b = v & 0x1F
    return ((r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2))


def decode_bc1(data, width, height):
    out = bytearray(width * height * 3)
    off = 0
    for by in range((height + 3) // 4):
        for bx in range((width + 3) // 4):
            c0, c1, bits = struct.unpack_from("<HHI", data, off)
            off += 8
            p0, p1 = from565(c0), from565(c1)
            if c0 > c1:
                pal = [p0, p1,
                       tuple((2 * a + b) // 3 for a, b in zip(p0, p1)),
                       tuple((a + 2 * b) // 3 for a, b in zip(p0, p1))]
            else:
                pal = [p0, p1, tuple((a + b) // 2 for a, b in zip(p0, p1)), (0, 0, 0)]
            for y in range(4):
                if by * 4 + y >= height:
                    break
                for x in range(4):
                    if bx * 4 + x >= width:
                        break
                    r, g, b = pal[(bits >> (2 * (4 * y + x))) & 3]
                    px = ((by * 4 + y) * width + bx * 4 + x) * 3
                    out[px] = r
                    out[px + 1] = g
                    out[px + 2] = b
    return out


def tga(width, height, rgb):
    """Uncompressed 24-bit TGA (bottom-up). x64zt builds an image from images\\<name>.tga via
    DirectXTex LoadFromTGAFile - the PNG path was not exercised by any zone and came out empty."""
    header = bytearray(18)
    header[2] = 2  # uncompressed true-color
    header[12:14] = struct.pack("<H", width)
    header[14:16] = struct.pack("<H", height)
    header[16] = 24
    body = bytearray()
    for y in range(height - 1, -1, -1):
        row = rgb[y * width * 3:(y + 1) * width * 3]
        for x in range(0, len(row), 3):
            body += bytes((row[x + 2], row[x + 1], row[x]))
    return bytes(header) + bytes(body)


def main(argv):
    if len(argv) != 3:
        raise SystemExit(__doc__)
    src, dst = argv[1:3]
    data = open(src, "rb").read()
    width, height, fmt, offset, name = header(data)
    if fmt != 0x0F:
        raise SystemExit("%s: expected a BC1/DXT1 image, format word 0x%x (%s)" % (src, fmt, name))
    pixels = decode_bc1(data[offset:], width, height)

    # scale to 720 wide, then centre-crop 224 rows (the stock previews are wide crops)
    sw, sh = 720, max(224, int(round(height * 720.0 / width)))
    rgb = bytearray(720 * 224 * 3)
    xmap = [min(width - 1, int((x + 0.5) * width / sw)) for x in range(sw)]
    top = (sh - 224) // 2
    ymap = [min(height - 1, int((top + y + 0.5) * height / sh)) for y in range(224)]
    for y in range(224):
        sy = ymap[y]
        for x in range(sw):
            s = (sy * width + xmap[x]) * 3
            d = (y * sw + x) * 3
            rgb[d:d + 3] = pixels[s:s + 3]
    open(dst, "wb").write(tga(720, 224, rgb))
    print("%s: %dx%d BC1 -> %s (720x224)" % (name, width, height, dst))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
