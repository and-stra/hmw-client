"""zone-blocks - read the XZoneMemory<7> block table of a zone without the game.

    python zone-blocks.py <zone.ff> [<zone.ff> ...]        # one line per zone
    python zone-blocks.py --dir <folder>                   # every .ff in a folder

Blocks in order: TEMP, PHYSICAL, RUNTIME, VIRTUAL, LARGE, CALLBACK, SCRIPT.
Handles both compression types the game ships: 1 = zlib, 4 = LZ4 block stream (repacked zones).
"""
import argparse
import glob
import os
import struct
import sys
import zlib

BLOCKS = ["TEMP", "PHYSICAL", "RUNTIME", "VIRTUAL", "LARGE", "CALLBACK", "SCRIPT"]


def lz4_decompress_block(src, usize):
    """Pure-Python LZ4 block decode (no lz4 package on this PC)."""
    dst = bytearray(usize)
    s = 0
    d = 0
    n = len(src)
    while s < n:
        token = src[s]
        s += 1
        lit = token >> 4
        if lit == 15:
            while True:
                b = src[s]
                s += 1
                lit += b
                if b != 255:
                    break
        dst[d:d + lit] = src[s:s + lit]
        s += lit
        d += lit
        if s >= n:
            break
        off = src[s] | (src[s + 1] << 8)
        s += 2
        mlen = token & 0x0F
        if mlen == 15:
            while True:
                b = src[s]
                s += 1
                mlen += b
                if b != 255:
                    break
        mlen += 4
        start = d - off
        if start < 0:
            raise ValueError("bad LZ4 offset")
        for i in range(mlen):
            dst[d] = dst[start + i]
            d += 1
    return bytes(dst[:d])


def lz4_block(data, offset, size):
    """The .pak/.ff LZ4 stream: u32 compressed_size, u32 uncompressed_size, then 64 KiB chunks."""
    out = bytearray()
    while len(out) < size and offset + 8 <= len(data):
        csize, usize = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset:offset + csize]
        offset += (csize + 3) & ~3
        out += lz4_decompress_block(chunk, usize)
    return bytes(out)


def strip_auth_blocks(data, block=0x4000, per_group=512):
    """Retail (signed) zones: [auth 16 KB][data 8 MB][auth 16 KB][data 8 MB]... (x64-zt xfile.cpp)."""
    out = bytearray()
    pos = min(block, len(data))
    while pos < len(data):
        pos += min(block, len(data) - pos)
        for _ in range(per_group):
            if pos >= len(data):
                break
            take = min(block, len(data) - pos)
            out += data[pos:pos + take]
            pos += take
    return bytes(out)


def read_blocks(path):
    data = open(path, "rb").read()
    if data[:4] != b"S1ff":
        return None
    signed = data[:8] == b"S1ff0100"
    ctype = data[0x0D]
    streams = struct.unpack_from("<I", data, 0x18)[0]
    body = data[0x1C + streams * 24 + 16:]
    if signed:
        body = strip_auth_blocks(body)
    if ctype == 1:
        raw = zlib.decompress(body)
    elif ctype == 4:
        # u64 image size, u32 flags (00 00 01 04), then 64 KiB blocks {u32 packed, u32 size, data}
        size = struct.unpack_from("<Q", body, 0)[0]
        raw = lz4_block(body, 12, size)
    else:
        return {"error": "compression type %d" % ctype}
    size, ext = struct.unpack_from("<QQ", raw, 0)
    blocks = struct.unpack_from("<7Q", raw, 16)
    return {"file": len(data), "streams": streams, "size": size, "externalsize": ext,
            "blocks": dict(zip(BLOCKS, blocks))}


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("zones", nargs="*")
    ap.add_argument("--dir", default="")
    ap.add_argument("--json", default="")
    args = ap.parse_args(argv)
    paths = list(args.zones)
    if args.dir:
        paths += sorted(glob.glob(os.path.join(args.dir, "*.ff")))
    import json
    out = {}
    for p in paths:
        name = os.path.basename(p)
        try:
            r = read_blocks(p)
        except Exception as exc:                      # a damaged or unusual zone must not stop the scan
            print("%-32s error: %s" % (name, exc))
            continue
        if r is None:
            print("%-32s not a zone" % name)
            continue
        out[name] = r
        if "error" in r:
            print("%-32s %s" % (name, r["error"]))
            continue
        b = r["blocks"]
        print("%-32s file %10d  %s" % (name, r["file"],
              "  ".join("%s %d" % (k[:4], v) for k, v in b.items() if v)))
    if args.json:
        open(args.json, "w", encoding="utf-8").write(json.dumps(out, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
