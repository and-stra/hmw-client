#!/usr/bin/env python
"""image-check - the D3D11 rules a texture must satisfy, offline (ZONES v5 item 2).

The game creates every image with Create2DTexture(name, w, h, mips, format); if the numbers in the
GfxImage do not add up, D3D11 returns E_INVALIDARG and the client dies with
`Create2DTexture( <name>, w, h, mips, format ) failed`. This tool checks the same rules for a
zone's images, in the form the zone packs them:

  resident image (images/<name>.h1Image): levelCount, dataLen1 = sum of the mips
  streamed image (streamed_images/<name>.h1Image + _streamN.pixels): the stream table

Rules
  R1  mip count <= floor(log2(max(w, h))) + 1
  R2  a block-compressed format needs w % 4 == 0 and h % 4 == 0 (except 1x1-style images)
  R3  the format is a known DXGI format
  R4  resident: dataLen1 == sum of the mip sizes, levelCount >= 1
  R5  streamed: every used block's levelCount is cumulative and strictly increasing, the last
      used block carries the full mip count, the block sizes are cumulative too, and the top
      block's w/h are the image's w/h
  R6  streamed: the pixel files exist and their sizes are the block sizes

    python image-check.py --source <zone source dir> [--only <regex>] [--json out.json]
    python image-check.py --source <dir> --streamed-only      # only the streamed_images tree
"""
import argparse
import glob
import json
import os
import re
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib.util

spec = importlib.util.spec_from_file_location("msi", os.path.join(HERE, "mk-streamed-image.py"))
msi = importlib.util.module_from_spec(spec)
spec.loader.exec_module(msi)


def mip_count_limit(w, h):
    m = max(w, h)
    n = 0
    while m > 1:
        m >>= 1
        n += 1
    return n + 1


def read_header(path):
    data = open(path, "rb").read()
    s = 6
    img = {
        "format": struct.unpack_from("<I", data, s + 0x18)[0],
        "map_type": data[s + 0x1C],
        "width": struct.unpack_from("<H", data, s + 0x2C)[0],
        "height": struct.unpack_from("<H", data, s + 0x2E)[0],
        "level_count": data[s + 0x34],
        "streamed": data[s + 0x35],
        "data_len1": struct.unpack_from("<I", data, s + 0x24)[0],
        "data_len2": struct.unpack_from("<I", data, s + 0x28)[0],
        "streams": [],
    }
    for i in range(4):
        o = s + 0x40 + i * 8
        sw, sh = struct.unpack_from("<HH", data, o)
        lcs = struct.unpack_from("<I", data, o + 4)[0]
        img["streams"].append((sw, sh, lcs >> 26, lcs & 0x03FFFFFF))
    return img


def check_resident(img, name):
    bad = []
    w, h = img["width"], img["height"]
    if img["format"] not in msi.DXGI:
        bad.append("R3 unknown format %d" % img["format"])
        return bad
    if img["data_len1"] == 0:
        return ["STUB no pixel data"]          # a dump stub: nothing to create
    if img["level_count"] < 1 or img["level_count"] > mip_count_limit(w, h):
        bad.append("R1 levelCount %d for %dx%d (max %d)"
                   % (img["level_count"], w, h, mip_count_limit(w, h)))
    bw, bh, _nb = msi.DXGI[img["format"]]
    if bw == 4 and (w % 4 or h % 4) and w > 4 and h > 4:
        bad.append("R2 BC format on %dx%d" % (w, h))
    try:
        sizes = msi.mip_sizes(img)
    except ValueError as exc:
        bad.append("R3 %s" % exc)
        return bad
    if sum(sizes) != img["data_len1"]:
        # Stock H1 has images whose header says one level while the data holds the whole chain
        # (medal_advanced_uav_earned: fmt 77, 1024x1024, levelCount 1, dataLen1 1398128 - the same
        # bytes in hmw_dlc_killstreaks and in our zones). The game uploads one level and ignores
        # the rest, so accept the full-chain size as well.
        full = []
        sides = 6 if img.get("map_type") == 5 else 1
        ww, hh = w, h
        while True:
            full.append(msi.mip_size(img["format"], ww, hh) * sides)
            if ww == 1 and hh == 1:
                break
            ww = max(1, ww >> 1)
            hh = max(1, hh >> 1)
        if sum(full) != img["data_len1"]:
            bad.append("R4 dataLen1 %d != mip sum %d" % (img["data_len1"], sum(sizes)))
    return bad


def check_streamed(img, name, pixels_dir):
    bad = []
    w, h = img["width"], img["height"]
    if img["format"] not in msi.DXGI:
        bad.append("R3 unknown format %d" % img["format"])
        return bad
    # the base struct of a streamed image: 1x1, one level (as stock ships it)
    total_levels = 0
    used = [i for i in range(4) if img["streams"][i][2] or img["streams"][i][3]]
    if not used:
        return ["R5 streamed image without a stream block"]
    prev_levels = prev_bytes = 0
    top_dims = None
    block_sizes = []
    for i in used:
        sw, sh, levels, nbytes = img["streams"][i]
        if levels <= prev_levels:
            bad.append("R5 block %d levelCount %d not above %d" % (i, levels, prev_levels))
        if nbytes <= prev_bytes:
            bad.append("R5 block %d bytes %d not above %d" % (i, nbytes, prev_bytes))
        block_sizes.append((i, nbytes - prev_bytes))   # the table is cumulative, the file is not
        prev_levels, prev_bytes = levels, nbytes
        top_dims = (sw, sh)
    total_levels = prev_levels
    if total_levels > mip_count_limit(w, h) and max(w, h) > 1:
        bad.append("R1 streamed levelCount %d for %dx%d (max %d)"
                   % (total_levels, w, h, mip_count_limit(w, h)))
    if top_dims and max(w, h) > 1 and top_dims != (w, h):
        bad.append("R5 top block %dx%d is not the image's %dx%d" % (top_dims + (w, h)))
    if img["data_len2"] != prev_bytes:
        bad.append("R5 dataLen2 %d != last block bytes %d" % (img["data_len2"], prev_bytes))
    if pixels_dir is None:
        return bad                            # caller checks the payload sizes itself
    for i, size in block_sizes:
        path = os.path.join(pixels_dir, "%s_stream%d.pixels" % (name, i))
        if not os.path.exists(path):
            bad.append("R6 missing %s" % os.path.basename(path))
        elif os.path.getsize(path) != size:
            bad.append("R6 %s is %d bytes, table says %d"
                       % (os.path.basename(path), os.path.getsize(path), size))
    return bad


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", required=True)
    ap.add_argument("--only", default="")
    ap.add_argument("--json", default="")
    ap.add_argument("--show", type=int, default=6)
    args = ap.parse_args(argv)

    pattern = re.compile(args.only) if args.only else None
    images_dir = os.path.join(args.source, "images")
    streamed_dir = os.path.join(args.source, "streamed_images")
    bad_total = 0
    stubs = 0
    checked = 0
    examples = []
    for path in sorted(glob.glob(os.path.join(images_dir, "*.h1Image"))):
        name = os.path.basename(path)[:-8]
        if pattern and not pattern.search(name):
            continue
        img = read_header(path)
        checked += 1
        problems = check_resident(img, name)
        if problems and problems[0].startswith("STUB"):
            stubs += 1
            continue
        if problems:
            bad_total += 1
            if len(examples) < args.show:
                examples.append((name, problems))
    for path in sorted(glob.glob(os.path.join(streamed_dir, "*.h1Image"))):
        name = os.path.basename(path)[:-8]
        if pattern and not pattern.search(name):
            continue
        img = read_header(path)
        checked += 1
        problems = check_streamed(img, name, streamed_dir)
        if problems:
            bad_total += 1
            if len(examples) < args.show:
                examples.append((name, problems))
    result = {"source": args.source, "checked": checked, "failed": bad_total, "stubs": stubs,
              "pass": bad_total == 0, "examples": examples}
    print(json.dumps(result, indent=1))
    if args.json:
        with open(args.json, "w", encoding="utf-8", newline="\n") as f:
            json.dump(result, f, indent=1)
    return 0 if bad_total == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))



