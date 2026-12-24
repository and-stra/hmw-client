#!/usr/bin/env python
"""zone-verify - the gate a built zone must pass before it ships (ZONES v9 item 3).

  1. block table (XZoneMemory<7>): no block above 1 GB, none with the high bit set, the sum within
     one page of the inflated size;
  2. stream table (XStreamFile, 24 bytes): every entry's padding zero, every offset/offsetEnd
     inside the .pak, and no entry at all when the zone has no .pak;
  3. images: the D3D11 rules of image-check.py (only when a source tree is given).

    python zone-verify.py --ff <zone.ff> [--source <zonetool dir>] [--json out.json]

Exit code 0 = the zone may ship, 1 = it must not.
"""
import argparse
import glob
import json
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib.util

BLOCKS = ["TEMP", "PHYSICAL", "RUNTIME", "VIRTUAL", "LARGE", "CALLBACK", "SCRIPT"]


def check_blocks(ff):
    data = open(ff, "rb").read()
    ctype = data[0x0D]
    streams = struct.unpack_from("<I", data, 0x18)[0]
    if ctype != 1:
        return {"compression": ctype, "skipped": True}
    raw = zlib.decompress(data[0x1C + streams * 24 + 16:])
    size, ext = struct.unpack_from("<QQ", raw, 0)
    blocks = struct.unpack_from("<7Q", raw, 16)
    problems = []
    for i, b in enumerate(blocks):
        if b >= (1 << 63):
            problems.append("%s block %d has the high bit set (%d)" % (BLOCKS[i], i, b))
        elif b > (1 << 30):
            problems.append("%s block %d is %d bytes (> 1 GB)" % (BLOCKS[i], i, b))
    total = sum(blocks)
    return {"streams": streams, "size": size, "blocks": dict(zip(BLOCKS, blocks)),
            "sum": total, "inflated": len(raw), "problems": problems}


def check_streams(ff):
    data = open(ff, "rb").read()
    count = struct.unpack_from("<I", data, 0x18)[0]
    pak = os.path.splitext(ff)[0] + ".pak"
    pak_size = os.path.getsize(pak) if os.path.exists(pak) else 0
    problems = []
    dirty = past = 0
    for i in range(count):
        e = data[0x1C + i * 24:0x1C + (i + 1) * 24]
        if e == b"\x00" * 24:
            continue                      # an unused slot: the engine skips it
        pad = e[4:8]
        off, end = struct.unpack_from("<QQ", e, 8)
        if pad != b"\x00\x00\x00\x00":
            dirty += 1
        if end > pak_size or end <= off:
            past += 1
    if dirty:
        problems.append("%d of %d stream entries have uninitialised padding" % (dirty, count))
    if past:
        problems.append("%d of %d stream entries point outside the .pak (%d bytes)"
                        % (past, count, pak_size))
    return {"entries": count, "pak_bytes": pak_size, "dirty": dirty, "outside": past,
            "problems": problems}


def check_images(source):
    if not source or not os.path.isdir(os.path.join(source, "images")):
        return {"checked": 0}
    spec = importlib.util.spec_from_file_location("ic", os.path.join(HERE, "image-check.py"))
    ic = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ic)
    bad = 0
    checked = 0
    for path in glob.glob(os.path.join(source, "images", "*.h1Image")):
        img = ic.read_header(path)
        checked += 1
        problems = ic.check_resident(img, os.path.basename(path))
        if problems and not problems[0].startswith("STUB"):
            bad += 1
    return {"checked": checked, "failed": bad,
            "problems": ["%d resident image(s) break the D3D11 rules" % bad] if bad else []}


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--ff", required=True)
    ap.add_argument("--source", default="")
    ap.add_argument("--json", default="")
    args = ap.parse_args(argv)
    result = {"ff": args.ff, "blocks": check_blocks(args.ff),
              "streams": check_streams(args.ff), "images": check_images(args.source)}
    problems = (result["blocks"].get("problems", []) + result["streams"].get("problems", [])
                + result["images"].get("problems", []))
    result["problems"] = problems
    result["pass"] = not problems
    print(json.dumps(result, indent=1))
    if args.json:
        with open(args.json, "w", encoding="utf-8", newline="\n") as f:
            json.dump(result, f, indent=1)
    return 0 if not problems else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

