#!/usr/bin/env python
"""fix-streams - drop the garbage stream-table entries x64-zt writes for streamed sound aliases.

The tool writes an `XStreamFile` (24 bytes: u16 isLocalized, u16 fileIndex, char pad[4],
u64 offset, u64 offsetEnd) for every streamed sound alias it parses. For aliases whose stream is a
raw name (not a pak offset) the struct holds uninitialised memory: a bogus offsetEnd and text in
the padding. The game allocates per entry at zone load and dies (Sys_OutOfMemory) - ZONES v9/v10.

This tool rewrites the header of a built zone: it keeps only entries whose padding is zero and
whose offsets lie inside the zone's `.pak` (or that are entirely zero), compacts the table, and
adjusts the two length fields. The compressed data blob is not touched.

    python fix-streams.py --ff <zone.ff> [--out <fixed.ff>] [--dry-run]
"""
import argparse
import os
import shutil
import struct
import sys

HEADER = 0x1C


def entries_of(data):
    count = struct.unpack_from("<I", data, 0x18)[0]
    out = []
    for i in range(count):
        e = data[HEADER + i * 24:HEADER + (i + 1) * 24]
        out.append(e)
    return out


def valid(entry, pak_size):
    loc, idx = struct.unpack_from("<HH", entry, 0)
    pad = entry[4:8]
    off, end = struct.unpack_from("<QQ", entry, 8)
    if entry == b"\x00" * 24:
        return True                      # an unused slot
    if pad != b"\x00\x00\x00\x00":
        return False
    return off < end <= pak_size and off >= 44


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--ff", required=True)
    ap.add_argument("--out", default="")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--lengths-only", action="store_true",
                    help="keep every entry, only recompute baseFileLen/totalFileLen")
    args = ap.parse_args(argv)

    data = open(args.ff, "rb").read()
    pak = os.path.splitext(args.ff)[0] + ".pak"
    pak_size = os.path.getsize(pak) if os.path.exists(pak) else 0
    entries = entries_of(data)
    kept = entries if args.lengths_only else [e for e in entries if valid(e, pak_size)]
    dropped = len(entries) - len(kept)
    print("%-40s entries %4d -> %4d (dropped %d), pak %d"
          % (os.path.basename(args.ff), len(entries), len(kept), dropped, pak_size))
    if not dropped and not args.lengths_only:
        print("   nothing to do")
        return 0
    if args.dry_run:
        return 0

    removed_bytes = dropped * 24
    lengths_at = HEADER + len(entries) * 24
    base_len, total_len = struct.unpack_from("<QQ", data, lengths_at)
    blob = data[lengths_at + 16:]
    head = bytearray(data[:HEADER])
    struct.pack_into("<I", head, 0x18, len(kept))
    out = bytes(head) + b"".join(kept)
    new_base = base_len - removed_bytes
    # totalFileLen = base + the stream data the table promises. With no .pak and only unused slots
    # there is nothing to promise, so it equals the file length (the shape of the A zone, which the
    # game loads); the raw tool value keeps the size of the entries it wrote before the fix.
    new_total = new_base
    for e in kept:
        if e != b"\x00" * 24:
            new_total = max(new_total, struct.unpack_from("<Q", e, 16)[0])
    out += struct.pack("<QQ", new_base, new_total)
    out += blob
    target = args.out or args.ff
    if not args.out:
        shutil.copy2(args.ff, args.ff + ".orig-streams")
    open(target, "wb").write(out)
    print("   wrote %s (%d -> %d bytes)" % (target, len(data), len(out)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
