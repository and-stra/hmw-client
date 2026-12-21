"""Minimal dependency-free PNG read/write (8-bit, non-interlaced).

Only what the minimap restyle needs: decode to RGBA bytes, encode from RGBA bytes.
Python's zlib is the only external requirement (stdlib).
"""

import struct
import zlib


class PNG:
    __slots__ = ("w", "h", "px")

    def __init__(self, w, h, px):
        self.w = w
        self.h = h
        self.px = px  # bytearray, RGBA, row-major


def _paeth(a, b, c):
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def read(path):
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a png: %s" % path)
    pos = 8
    idat = []
    w = h = depth = ctype = None
    palette = None
    trns = None
    interlace = 0
    while pos < len(data):
        (ln,) = struct.unpack_from(">I", data, pos)
        typ = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b"IHDR":
            w, h, depth, ctype, _comp, _filt, interlace = struct.unpack(">IIBBBBB", chunk)
        elif typ == b"PLTE":
            palette = chunk
        elif typ == b"tRNS":
            trns = chunk
        elif typ == b"IDAT":
            idat.append(chunk)
        elif typ == b"IEND":
            break
    if depth != 8:
        raise ValueError("only 8-bit png supported (%s: depth %d)" % (path, depth))
    if interlace:
        raise ValueError("interlaced png not supported: %s" % path)
    raw = zlib.decompress(b"".join(idat))

    nch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    stride = w * nch
    out = bytearray(w * h * 4)
    prev = bytearray(stride)
    pos = 0
    for y in range(h):
        ft = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        if ft == 0:
            pass
        elif ft == 1:
            for i in range(nch, stride):
                line[i] = (line[i] + line[i - nch]) & 0xFF
        elif ft == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif ft == 3:
            for i in range(stride):
                a = line[i - nch] if i >= nch else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ft == 4:
            for i in range(stride):
                a = line[i - nch] if i >= nch else 0
                c = prev[i - nch] if i >= nch else 0
                line[i] = (line[i] + _paeth(a, prev[i], c)) & 0xFF
        else:
            raise ValueError("bad filter %d in %s" % (ft, path))
        prev = line
        o = y * w * 4
        if ctype == 6:
            out[o:o + w * 4] = line
        elif ctype == 2:
            for x in range(w):
                s = x * 3
                d = o + x * 4
                out[d] = line[s]
                out[d + 1] = line[s + 1]
                out[d + 2] = line[s + 2]
                out[d + 3] = 255
        elif ctype == 0:
            for x in range(w):
                v = line[x]
                d = o + x * 4
                out[d] = out[d + 1] = out[d + 2] = v
                out[d + 3] = 255
        elif ctype == 4:
            for x in range(w):
                v = line[x * 2]
                d = o + x * 4
                out[d] = out[d + 1] = out[d + 2] = v
                out[d + 3] = line[x * 2 + 1]
        else:  # 3: palette
            for x in range(w):
                i = line[x]
                d = o + x * 4
                out[d] = palette[i * 3]
                out[d + 1] = palette[i * 3 + 1]
                out[d + 2] = palette[i * 3 + 2]
                out[d + 3] = trns[i] if trns and i < len(trns) else 255
    return PNG(w, h, out)


def write(path, img):
    w, h, px = img.w, img.h, img.px
    stride = w * 4
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw += px[y * stride:(y + 1) * stride]

    def chunk(typ, body):
        return (struct.pack(">I", len(body)) + typ + body
                + struct.pack(">I", zlib.crc32(typ + body) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", ihdr))
        f.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        f.write(chunk(b"IEND", b""))
