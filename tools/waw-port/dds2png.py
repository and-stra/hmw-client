"""DDS (DXT1/DXT3/DXT5, uncompressed RGBA) -> PNG, for comparing a ported map's compass image with
the top-down render (WAW-PILOT-1-14 item 8).

    python tools\\waw-port\\dds2png.py <in.dds> <out.png>
"""
import io
import struct
import sys
import zlib


def write_png(path, width, height, pixels):
    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)
        raw += pixels[y * stride:(y + 1) * stride]

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    io.open(path, "wb").write(png)


def rgb565(value):
    r = (value >> 11) & 0x1F
    g = (value >> 5) & 0x3F
    b = value & 0x1F
    return (r * 255 // 31, g * 255 // 63, b * 255 // 31)


def decode_color_block(block):
    c0, c1 = struct.unpack_from("<HH", block, 0)
    bits = struct.unpack_from("<I", block, 4)[0]
    p0, p1 = rgb565(c0), rgb565(c1)
    palette = [p0, p1]
    if c0 > c1:
        palette.append(tuple((2 * a + b) // 3 for a, b in zip(p0, p1)))
        palette.append(tuple((a + 2 * b) // 3 for a, b in zip(p0, p1)))
    else:
        palette.append(tuple((a + b) // 2 for a, b in zip(p0, p1)))
        palette.append((0, 0, 0))
    return [palette[(bits >> (2 * i)) & 3] for i in range(16)]


def main():
    src, out = sys.argv[1:3]
    data = io.open(src, "rb").read()
    height, width = struct.unpack_from("<II", data, 12)
    fourcc = data[84:88]
    pixels = bytearray(width * height * 3)

    if fourcc in (b"DXT3", b"DXT5"):
        block_size = 16
    elif fourcc == b"DXT1":
        block_size = 8
    else:
        raise SystemExit("unsupported DDS format %r" % fourcc)

    at = 128
    for by in range(0, height, 4):
        for bx in range(0, width, 4):
            block = data[at:at + block_size]
            at += block_size
            color = decode_color_block(block[8:16] if block_size == 16 else block)
            alpha = [15] * 16
            if fourcc == b"DXT3":
                a = struct.unpack_from("<Q", block, 0)[0]
                alpha = [(a >> (4 * i)) & 0xF for i in range(16)]
            for i in range(16):
                x = bx + (i % 4)
                y = by + (i // 4)
                if x >= width or y >= height:
                    continue
                r, g, b = color[i]
                shade = alpha[i] / 15.0
                o = (y * width + x) * 3
                pixels[o:o + 3] = bytes((int(r * shade), int(g * shade), int(b * shade)))

    write_png(out, width, height, pixels)
    print("%s (%dx%d %s) -> %s" % (src, width, height, fourcc.decode(), out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
