#!/usr/bin/env python
"""ffhdr - read the H1 fastfile header (block sizes, stream table) of a .ff file.

Layout (src\\client\\repack.cpp, zone version 0x42):
  0x00 magic "S1ffu100" (unsigned) | "S1ff0100" (retail signed) | "S1ffs100" auth
  0x08 u32 version 0x42
  0x0c u8 compress, u8 compress type (1 zlib, 4 LZ4), u8 pointer size, u8 long size
  0x10 u32 x2 file time
  0x18 u32 image (stream) count, then count * 24-byte stream table entries
  lengths: u64 compressed image size, u64 uncompressed image size (after the table)
  data at 0x1c + count*24 + 16

The uncompressed image size is what the game commits when the zone loads: for a `_tr`
transient file that is the pool slot it needs (ZONE-SPLIT-STEP1 3).

    python ffhdr.py <file.ff> [...]        one line per file
    python ffhdr.py --tsv <dir>           scan a directory (no recursion)
"""
import os
import struct
import sys
import zlib


def header(path):
    with open(path, "rb") as f:
        data = f.read(0x1C)
        if len(data) < 0x1C:
            return None
        magic = data[0:8]
        version = struct.unpack_from("<I", data, 8)[0]
        compress = data[0x0C]
        compress_type = data[0x0D]
        streams = struct.unpack_from("<I", data, 0x18)[0]
        lengths_offset = 0x1C + streams * 24
        f.seek(lengths_offset)
        raw = f.read(16)
        if len(raw) < 16:
            return None
        packed, image = struct.unpack("<QQ", raw)
    return {
        "magic": magic.decode("ascii", "replace"),
        "version": version,
        "compress": compress,
        "compress_type": compress_type,
        "streams": streams,
        "packed": packed,
        "image": image,
        "file": os.path.getsize(path),
    }


def resident(path):
    """bytes the zone commits when it loads = length of the uncompressed zone data
    (zlib: one stream; LZ4: 64 KiB blocks with u32 packed/u32 size headers)"""
    h = header(path)
    if not h:
        return None
    with open(path, "rb") as f:
        data = f.read()
    offset = 0x1C + h["streams"] * 24 + 16
    if h["compress_type"] == 1:
        try:
            return len(zlib.decompress(data[offset:]))
        except zlib.error:
            return None
    if h["compress_type"] == 4:
        # retail LZ4 zones: no reliable length field at the start; the data is stored in
        # 64 KiB blocks of mostly incompressible xmodel/xanim data, so the file size is the
        # number STEP1 used ("file size = zone memory")
        return h["file"]
    return None


def main(argv):
    if not argv:
        print(__doc__)
        return 1
    if argv[0] == "--tsv":
        root = argv[1]
        print("file\tfile_bytes\tstreams\tbase_len\ttotal_len\tresident\tmagic\tcompress_type")
        for name in sorted(os.listdir(root)):
            if not name.lower().endswith(".ff"):
                continue
            path = os.path.join(root, name)
            h = header(path)
            if not h:
                continue
            res = resident(path)
            print("%s\t%d\t%d\t%d\t%d\t%s\t%s\t%d" % (
                name, h["file"], h["streams"], h["packed"], h["image"],
                res if res is not None else "-", h["magic"], h["compress_type"]))
        return 0
    for path in argv:
        h = header(path)
        if not h:
            print("%s: not a fastfile" % path)
            continue
        res = resident(path)
        print("%-44s %s v0x%X c%d streams=%-5d file=%9d base=%9d total=%9d resident=%s" % (
            os.path.basename(path), h["magic"], h["version"], h["compress_type"],
            h["streams"], h["file"], h["packed"], h["image"],
            res if res is not None else "-"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
