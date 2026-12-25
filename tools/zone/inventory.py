#!/usr/bin/env python
"""inventory - per-image state of one of our zone source trees (STREAM, 25 Dec).

For every image the zone source holds, say whether it is resident or already streamed,
how many bytes it puts in the zone (dataLen1 = resident pixels) and whether the streamer
can take it (block <= 4 MB, known DXGI format, pixel data present). Names that carry the
late-loading risk (HUD/menu art, scope overlays, first person weapon art) are flagged.

    python inventory.py --zone mwx_attachments [--source DIR] [--tsv out.tsv]

Writes one TSV row per image: zone, name, state, format, wxh, levels, resident_bytes,
stream_bytes, blocks, risk, reason.
"""
import argparse
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = HERE
sys.path.insert(0, TOOLS)
import importlib.util


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, os.path.join(TOOLS, filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


msi = load("msi", "mk-streamed-image.py")

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
MAX_BLOCK = 0x400000

# what the user must see sharp the moment it is needed: HUD/menu art drawn at once,
# scope overlays, first person (view model) art. Names only - the engine has no flag.
# The buckets overlap (an image can be menu art and a weapon texture); the era namespace
# (h1_/h2_/i_/iw5_...) is NOT a usage and is deliberately not a rule here.
RISK = [
    ("hud", ("hud_", "_hud", "hudicon", "crosshair", "compass", "scoreboard", "minimap")),
    ("menu", ("menu_", "_menu", "lobby_", "logo", "splash", "loadscreen", "emblem", "cac_",
              "perk_tablet", "preview", "medal", "depot", "sticker", "killfeed")),
    ("scope", ("scope", "reticle", "lens", "optics", "acog", "thermal", "nightvision",
               "holosight", "reflex", "iron_sight", "ironsight")),
    ("firstperson", ("vm_", "_vm", "viewmodel", "viewarm", "viewweap", "hands", "wpn_")),
    ("camo", ("camo",)),
]


def risk_of(name):
    low = name.lower()
    tags = []
    for tag, needles in RISK:
        for n in needles:
            if n in low:
                tags.append(tag)
                break
    return ",".join(tags) if tags else "-"


def read_streamed(path):
    """the 104-byte GfxImage struct of a streamed stub -> dict (no pixel data needed)"""
    data = open(path, "rb").read()
    s = 6
    if len(data) < s + 0x68:
        raise ValueError("too short")
    return {
        "format": struct.unpack_from("<I", data, s + 0x18)[0],
        "data_len1": struct.unpack_from("<I", data, s + 0x24)[0],
        "data_len2": struct.unpack_from("<I", data, s + 0x28)[0],
        "width": struct.unpack_from("<H", data, s + 0x2C)[0],
        "height": struct.unpack_from("<H", data, s + 0x2E)[0],
        "level_count": data[s + 0x34],
        "streamed": data[s + 0x35],
        "table": data[s + 0x40:s + 0x60],
    }


def rows_for(zone, source):
    out = []
    res_dir = os.path.join(source, "images")
    str_dir = os.path.join(source, "streamed_images")
    if os.path.isdir(res_dir):
        for f in sorted(os.listdir(res_dir)):
            if not f.endswith(".h1Image"):
                continue
            name = f[:-8]
            path = os.path.join(res_dir, f)
            try:
                img = msi.parse(path)
                blocks, sizes = msi.split(img)
                block_bytes = [sum(sizes[m] for m in b) for b in blocks]
                state = "resident"
                reason = "-"
                stream_bytes = sum(sizes)
                if max(block_bytes) > MAX_BLOCK:
                    state = "resident-kept"
                    reason = "mip block %d B > %d (4096-wide art: needs a resize)" % (
                        max(block_bytes), MAX_BLOCK)
                row = [zone, name, state, str(img["format"]),
                       "%dx%d" % (img["width"], img["height"]), str(img["level_count"]),
                       str(img["data_len1"]), str(stream_bytes),
                       ",".join("%d:%d" % (i, block_bytes[i]) for i, b in enumerate(blocks) if b),
                       risk_of(name), reason]
            except Exception as exc:                      # noqa: BLE001
                state = "not-streamable"
                row = [zone, name, state, "-", "-", "-", str(os.path.getsize(path)), "0", "-",
                       risk_of(name), str(exc)[:90]]
            out.append(row)
    if os.path.isdir(str_dir):
        for f in sorted(os.listdir(str_dir)):
            if not f.endswith(".h1Image"):
                continue
            name = f[:-8]
            try:
                img = read_streamed(os.path.join(str_dir, f))
                row = [zone, name, "streamed", str(img["format"]),
                       "%dx%d" % (img["width"], img["height"]), str(img["level_count"]),
                       "0", str(img["data_len2"]), "-", risk_of(name), "-"]
            except Exception as exc:                      # noqa: BLE001
                row = [zone, name, "streamed?", "-", "-", "-", "0", "0", "-", risk_of(name),
                       str(exc)[:90]]
            out.append(row)
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--zone", required=True)
    ap.add_argument("--source", default="")
    ap.add_argument("--tsv", default="")
    args = ap.parse_args(argv)
    source = args.source or os.path.join(GAME, "zonetool", args.zone)
    rows = rows_for(args.zone, source)
    head = ["zone", "name", "state", "format", "wxh", "levels", "resident_bytes",
            "stream_bytes", "blocks", "risk", "reason"]
    text = ["\t".join(head)] + ["\t".join(r) for r in rows]
    if args.tsv:
        open(args.tsv, "w", encoding="utf-8", newline="\n").write("\n".join(text) + "\n")
    # summary
    tot = {"resident": [0, 0, 0], "resident-kept": [0, 0, 0], "not-streamable": [0, 0, 0],
           "streamed": [0, 0, 0]}
    for r in rows:
        s = tot.get(r[2])
        if s is None:
            continue
        s[0] += 1
        s[1] += int(r[6])
        s[2] += int(r[7])
    for k, v in tot.items():
        print("%-15s %5d images  resident %9.1f MB  full %9.1f MB" % (
            k, v[0], v[1] / 1e6, v[2] / 1e6))
    print("%-15s %5d images  resident %9.1f MB  full %9.1f MB" % (
        "TOTAL", len(rows), sum(v[1] for v in tot.values()) / 1e6,
        sum(v[2] for v in tot.values()) / 1e6))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
