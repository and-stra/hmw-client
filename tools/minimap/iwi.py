"""Decode the two image containers our dumps use, without external libraries.

* `.iwi`     - zonetool/IW image: 'IWi' magic, 32-byte header, mip chain smallest-first.
* `.h1Image` - H1 serialized image: 142-byte header (payload size at 0x2A), mip chain
               largest-first.

Both hold the compass/minimap images as 1024x1024 BC3 (DXT5) with an 11-level chain, so
`decode()` only needs BC3; `_dxt1_block` is there for the odd BC1 image.
"""

import struct

from png import PNG

BC1 = 1
BC3 = 3


def _rgb565(v):
    r = (v >> 11) & 0x1F
    g = (v >> 5) & 0x3F
    b = v & 0x1F
    return (r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)


def _dxt5_block(buf, off, out, w, x0, y0):
    a0, a1 = buf[off], buf[off + 1]
    if a0 > a1:
        alpha = [a0, a1] + [((7 - i) * a0 + i * a1) // 7 for i in range(1, 7)]
    else:
        alpha = [a0, a1] + [((5 - i) * a0 + i * a1) // 5 for i in range(1, 5)] + [0, 255]
    bits = int.from_bytes(buf[off + 2:off + 8], "little")
    c0 = buf[off + 8] | (buf[off + 9] << 8)
    c1 = buf[off + 10] | (buf[off + 11] << 8)
    r0, g0, b0 = _rgb565(c0)
    r1, g1, b1 = _rgb565(c1)
    if c0 > c1:
        pal = ((r0, g0, b0), (r1, g1, b1),
               ((2 * r0 + r1) // 3, (2 * g0 + g1) // 3, (2 * b0 + b1) // 3),
               ((r0 + 2 * r1) // 3, (g0 + 2 * g1) // 3, (b0 + 2 * b1) // 3))
    else:
        pal = ((r0, g0, b0), (r1, g1, b1),
               ((r0 + r1) // 2, (g0 + g1) // 2, (b0 + b1) // 2), (0, 0, 0))
    cbits = int.from_bytes(buf[off + 12:off + 16], "little")
    for py in range(4):
        row = ((y0 + py) * w + x0) * 4
        for px in range(4):
            i = py * 4 + px
            r, g, b = pal[(cbits >> (2 * i)) & 3]
            d = row + px * 4
            out[d] = r
            out[d + 1] = g
            out[d + 2] = b
            out[d + 3] = alpha[(bits >> (3 * i)) & 7]


def _dxt1_block(buf, off, out, w, x0, y0):
    c0 = buf[off] | (buf[off + 1] << 8)
    c1 = buf[off + 2] | (buf[off + 3] << 8)
    r0, g0, b0 = _rgb565(c0)
    r1, g1, b1 = _rgb565(c1)
    if c0 > c1:
        pal = ((r0, g0, b0), (r1, g1, b1),
               ((2 * r0 + r1) // 3, (2 * g0 + g1) // 3, (2 * b0 + b1) // 3),
               ((r0 + 2 * r1) // 3, (g0 + 2 * g1) // 3, (b0 + 2 * b1) // 3))
        amask = (255, 255, 255, 255)
    else:
        pal = ((r0, g0, b0), (r1, g1, b1),
               ((r0 + r1) // 2, (g0 + g1) // 2, (b0 + b1) // 2), (0, 0, 0))
        amask = (255, 255, 255, 0)
    cbits = int.from_bytes(buf[off + 4:off + 8], "little")
    for py in range(4):
        row = ((y0 + py) * w + x0) * 4
        for px in range(4):
            k = (cbits >> (2 * (py * 4 + px))) & 3
            r, g, b = pal[k]
            d = row + px * 4
            out[d] = r
            out[d + 1] = g
            out[d + 2] = b
            out[d + 3] = amask[k]


def _decode_mip(payload, w, h, fmt):
    out = bytearray(w * h * 4)
    block = _dxt1_block if fmt == BC1 else _dxt5_block
    size = 8 if fmt == BC1 else 16
    off = 0
    for by in range((h + 3) // 4):
        for bx in range((w + 3) // 4):
            block(payload, off, out, w, bx * 4, by * 4)
            off += size
    return out


def _mip_sizes(w, h, fmt):
    sizes = []
    while True:
        bw, bh = max(1, (w + 3) // 4), max(1, (h + 3) // 4)
        sizes.append(bw * bh * (8 if fmt == BC1 else 16))
        if w == 1 and h == 1:
            return sizes
        w, h = max(1, w // 2), max(1, h // 2)


def parse_header(data):
    """Return (mip0_offset, width, height, format) for a .iwi / .h1Image blob."""
    if data[:3] == b"IWi":
        ver = data[3]
        if ver != 8:
            raise ValueError("unsupported IWI version %d" % ver)
        fmt = {12: BC1, 13: BC3}.get(struct.unpack_from("<H", data, 8)[0], -1)
        w, h = struct.unpack_from("<HH", data, 12)
        # zonetool writes the chain smallest-first, so mip0 sits at the end of the payload
        off = len(data) - _mip_sizes(w, h, fmt)[0]
        return off, w, h, fmt
    if data[:2] == b"\x08\x01":
        fmt = {1: BC1, 3: BC3}.get(struct.unpack_from("<H", data, 0x22)[0], -1)
        w, h = struct.unpack_from("<HH", data, 0x32)
        (payload_size,) = struct.unpack_from("<I", data, 0x2A)
        # h1Image keeps mip0 first
        off = len(data) - payload_size
        if not 0 < off < 512:
            raise ValueError("h1Image payload offset %d out of range" % off)
        return off, w, h, fmt
    raise ValueError("unknown image container (magic %r)" % data[:4])


def decode(path):
    data = open(path, "rb").read()
    off, w, h, fmt = parse_header(data)
    if fmt not in (BC1, BC3):
        raise ValueError("%s: unsupported image format %d" % (path, fmt))
    return PNG(w, h, _decode_mip(data[off:], w, h, fmt))
