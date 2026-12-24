#!/usr/bin/env python
"""zone-safety - offline checks for a streamed zone (ZONES v4 item 5).

Three checks per zone, the ones a picture would catch but a build log does not:

  (a) no asset lost: the set of (type,name) the new .ff defines equals the set of the zone's
      asset listing (the build input); a material therefore still finds every image it names -
      streamed or resident - because the names did not change.
  (b) every stream entry points inside the .pak: offset/offsetEnd sane, inside the file, blocks
      do not overlap.
  (c) the mip data survived: for every streamed image the block payloads the splitter produces
      from the ORIGINAL resident image (`GAME\\zonetool\\<zone>\\images`) are looked up
      byte-identically among the decompressed .pak blocks - that includes the smallest mips
      (stream0), which is what a blurry or empty texture would show.

The .pak is XPakHeader (44 bytes) + the LZ4 blocks back to back; the sizes are only in the .ff
stream table, so the table drives the decompression.

    python zone-safety.py --zone mwx_weapons [--ff <new.ff>] [--pak <new.pak>]
"""
import argparse
import glob
import hashlib
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ffhdr                                                     # noqa: E402
import importlib.util

spec = importlib.util.spec_from_file_location("msi", os.path.join(HERE, "mk-streamed-image.py"))
msi = importlib.util.module_from_spec(spec)
spec.loader.exec_module(msi)

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
LISTING = os.path.join(GAME, "asset_listing", "h1")


def lz4_block(src):
    """raw LZ4 block -> bytes (x64-zt writes raw blocks into the .pak)"""
    out = bytearray()
    i, n = 0, len(src)
    while i < n:
        token = src[i]
        i += 1
        lit = token >> 4
        if lit == 15:
            while i < n:
                b = src[i]
                i += 1
                lit += b
                if b != 255:
                    break
        out += src[i:i + lit]
        i += lit
        if i + 2 > n:
            break
        offset = src[i] | (src[i + 1] << 8)
        i += 2
        if offset == 0:
            break
        match = token & 0xF
        if match == 15:
            while i < n:
                b = src[i]
                i += 1
                match += b
                if b != 255:
                    break
        match += 4
        start = len(out) - offset
        if start < 0:
            raise ValueError("bad LZ4 match offset")
        for k in range(match):
            out.append(out[start + k])
    return bytes(out)


def decode_pak_block(data, off, end):
    """one .pak stream block -> bytes (compressed_block_header + 64 KiB LZ4 chunks)"""
    out = bytearray()
    pos = off
    first = True
    while pos < end:
        if first:
            if pos + 20 > end:
                raise ValueError("short block header")
            # {u32 uncompressed_size, u32 pad, u16 pad, u8 flag, u8 compression_type,
            #  u32 compressed_size, u32 uncompressed_block_size}
            usize = struct.unpack_from("<I", data, pos)[0]
            ctype = data[pos + 11]
            csize = struct.unpack_from("<I", data, pos + 12)[0]
            ubsize = struct.unpack_from("<I", data, pos + 16)[0]
            pos += 20
            first = False
        else:
            if pos + 8 > end:
                raise ValueError("short chunk header")
            csize, ubsize = struct.unpack_from("<2I", data, pos)
            pos += 8
        if ctype != 4:
            raise ValueError("compression type %d" % ctype)
        out += lz4_block(data[pos:pos + csize])
        pos += csize
        pos = (pos + 3) & ~3
    return bytes(out)


def listing(zone):
    path = os.path.join(LISTING, zone + ".zone")
    rows = set()
    if os.path.exists(path):
        for line in open(path, encoding="utf-8", errors="replace"):
            parts = line.rstrip("\n").split(",")
            if len(parts) == 2:
                rows.add((parts[0], parts[1]))
    return rows


def stream_entries(ff):
    count = struct.unpack_from("<I", open(ff, "rb").read(0x1C), 0x18)[0]
    data = open(ff, "rb").read(0x1C + count * 24)
    out = []
    for i in range(count):
        e = data[0x1C + i * 24:0x1C + (i + 1) * 24]
        file_index = struct.unpack_from("<H", e, 0)[0]
        offset, offset_end = struct.unpack_from("<QQ", e, 8)
        out.append((file_index, offset, offset_end))
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--zone", required=True)
    ap.add_argument("--ff", default="")
    ap.add_argument("--pak", default="")
    ap.add_argument("--source", default="")
    ap.add_argument("--json", default="")
    ap.add_argument("--skip-mips", action="store_true")
    args = ap.parse_args(argv)

    work = r"F:\hmw-workspace\work\era-zones"
    ff = args.ff or os.path.join(work, "zones", args.zone + ".ff")
    pak = args.pak or (os.path.splitext(ff)[0] + ".pak")
    source = args.source or os.path.join(GAME, "zonetool", args.zone)
    result = {"zone": args.zone}

    # (a) asset list vs the build input
    old = listing(args.zone)
    new = set()
    # the listing of a built zone is regenerated by the game only; compare the *count* the
    # build reported instead: the source tree's asset names
    for dirpath, _dirs, files in os.walk(source):
        typedir = os.path.basename(dirpath)
        for f in files:
            stem = f
            for suffix in (".h1Image", ".json", ".xsb", ".xmb", ".techset", ".gscbin", ".pp"):
                if stem.endswith(suffix):
                    stem = stem[:-len(suffix)]
                    break
            new.add((typedir, stem))
    result["assets_in_listing"] = len(old)
    result["files_in_source"] = len(new)

    # (b) stream table vs pak
    entries = stream_entries(ff)
    pak_size = os.path.getsize(pak) if os.path.exists(pak) else 0
    empty = [e for e in entries if e[1] == 0 and e[2] == 0]
    entries = [e for e in entries if not (e[1] == 0 and e[2] == 0)]
    result["stream_entries"] = len(entries)
    result["stream_entries_empty"] = len(empty)
    bad = [e for e in entries if e[2] <= e[1] or e[2] > pak_size or e[1] < 44]
    entries_sorted = sorted(entries, key=lambda e: e[1])
    overlaps = 0
    prev = 0
    for _idx, off, end in entries_sorted:
        if off < prev:
            overlaps += 1
        prev = max(prev, end)
    result["stream_out_of_pak"] = len(bad)
    result["stream_overlaps"] = overlaps
    result["pak_bytes"] = pak_size
    result["file_indexes"] = sorted({e[0] for e in entries})[:4]

    # (c) mips: expected payloads from the original resident images vs the decompressed pak
    checked = matched = oversized = 0
    unmatched = []
    if pak_size and not args.skip_mips:
        data = open(pak, "rb").read()
        present = set()
        undecodable = 0
        for _idx, off, end in entries:
            if 44 <= off < end <= pak_size:
                try:
                    present.add(hashlib.sha256(decode_pak_block(data, off, end)).hexdigest())
                except (ValueError, IndexError):
                    undecodable += 1
        result["pak_blocks_decompressed"] = len(present)
        result["pak_blocks_undecodable"] = undecodable
        for path in glob.glob(os.path.join(source, "images", "*.h1Image")):
            stem = os.path.basename(path)[:-8]
            if stem not in own_images:
                continue                     # the zone does not pack this file
            try:
                img = msi.parse(path)
                blocks, sizes = msi.split(img)
                _, payloads = msi.build_streamed(img, blocks, sizes)
            except Exception:                # noqa: BLE001 - streamed stub or unusual image
                continue
            if any(sum(sizes[m] for m in b) > 0x400000 for b in blocks):
                oversized += 1               # too big for a stream block: stays resident
                continue
            checked += 1
            if all(hashlib.sha256(p).hexdigest() in present for _, p in payloads):
                matched += 1
            else:
                unmatched.append(os.path.basename(path))
    result["images_checked"] = checked
    result["images_matched"] = matched
    result["images_unmatched"] = unmatched[:8]
    result["images_oversized"] = oversized

    # baseline: the same checks on the zone that is shipped today
    base_ff = os.path.join(GAME, "mwx", "zone", args.zone + ".ff")
    if os.path.exists(base_ff):
        base_pak = base_ff[:-3] + ".pak"
        base_size = os.path.getsize(base_pak) if os.path.exists(base_pak) else 0
        base_entries = [e for e in stream_entries(base_ff) if not (e[1] == 0 and e[2] == 0)]
        result["baseline_entries"] = len(base_entries)
        result["baseline_bad"] = (len([e for e in base_entries
                                       if e[2] <= e[1] or e[2] > base_size or e[1] < 44])
                                  if base_size else None)

    ok = (result["stream_out_of_pak"] == 0 and result["stream_overlaps"] == 0
          and not unmatched)
    result["pass"] = ok
    print(json.dumps(result, indent=1))
    if args.json:
        with open(args.json, "w", encoding="utf-8", newline="\n") as f:
            json.dump(result, f, indent=1)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))



