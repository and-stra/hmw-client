#!/usr/bin/env python
"""find-asslist - locate the transient list inside a built zone, compressed or not.

The zone stores a rawfile's bytes either verbatim or as an own zlib stream; this tool
tries the plain bytes, then zlib streams at every level, then a scan of every zlib
header in the zone data (decompress + compare prefix).

    python find-asslist.py --ff <zone.ff> --asslist <file.asslist>
"""
import argparse
import struct
import zlib


def zone_raw(ff):
    data = open(ff, "rb").read()
    ctype = data[0x0D]
    streams = struct.unpack_from("<I", data, 0x18)[0]
    body = data[0x1C + streams * 24 + 16:]
    return zlib.decompress(body) if ctype == 1 else body


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ff", required=True)
    ap.add_argument("--asslist", required=True)
    args = ap.parse_args()
    raw = zone_raw(args.ff)
    want = open(args.asslist, "rb").read()
    print("%s: raw %d bytes" % (args.ff, len(raw)))
    at = raw.find(want)
    print("  plain        : %s" % (("PRESENT at %d" % at) if at >= 0 else "not present"))
    for level in range(1, 10):
        at = raw.find(zlib.compress(want, level))
        if at >= 0:
            print("  zlib level %d : PRESENT at %d" % (level, at))
    head = want[:48]
    hits = 0
    for off in range(len(raw) - 2):
        b = raw[off]
        if b != 0x78 or raw[off + 1] not in (0x01, 0x5E, 0x9C, 0xDA):
            continue
        try:
            d = zlib.decompressobj().decompress(raw[off:off + len(want) + 512])
        except zlib.error:
            continue
        if d[:len(head)] == head:
            hits += 1
            print("  zlib stream at %d: matches the first %d bytes (%d bytes decompressed)"
                  % (off, len(head), len(d)))
            if hits > 3:
                break
    if not hits:
        print("  zlib scan    : no stream starts with the list's bytes")


if __name__ == "__main__":
    main()
