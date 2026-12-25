#!/usr/bin/env python
"""diff-names - the asset-list diff of a rebuilt zone against the installed one (STREAM).

The engine writes `GAME\\asset_listing\\h1\\<zone>.zone` when a zone loads; offline we take
the installed zone's own list from there and check every name against the new zone's data.
An asset name is stored verbatim somewhere in the zone data (name string, material path,
model name), so "not in the data" means the asset is not in the zone at all.

Every missing name is put in one of two classes:
  moved        - it is on the drop list this build applied (the plan) and the zone that
                 keeps it defines it; that is the dedupe, on purpose
  unexplained  - anything else: a real loss, to be looked at one by one

    python diff-names.py --zone mwx_attachments [--ff out\\mwx_attachments.ff]
"""
import argparse
import os
import re
import struct
import sys
import zlib

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
OUT = os.path.join(os.environ.get("MWX_STREAM_WORK") or r"F:\hmw-workspace\work\stream", "out")
TOKEN = re.compile(rb"[A-Za-z0-9_$./~-]{4,}")
STRICT = re.compile(rb"[A-Za-z0-9_$][A-Za-z0-9_$./~-]{5,}")


def zone_data(ff):
    data = open(ff, "rb").read()
    ctype = data[0x0D]
    streams = struct.unpack_from("<I", data, 0x18)[0]
    blob = data[0x1C + streams * 24 + 16:]
    return zlib.decompress(blob) if ctype == 1 else blob


def zone_names(zone):
    path = os.path.join(GAME, "asset_listing", "h1", zone + ".zone")
    out = {}
    if not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\n").split(",")
        if len(p) == 2 and p[1]:
            out[p[1]] = p[0]
    return out


def installed_names(zone):
    """the installed zone's asset list; a zone that was never loaded by the game has no
    listing file, so its own .ff's name-like strings stand in (marked type "?")"""
    names = zone_names(zone)
    if names:
        return names
    ff = os.path.join(GAME, "mwx", "zone", zone + ".ff")
    if not os.path.exists(ff):
        return names
    raw = zone_data(ff)
    for piece in raw.split(b"\x00"):
        if not (6 <= len(piece) <= 120):
            continue
        try:
            text = piece.decode("ascii")
        except UnicodeDecodeError:
            continue
        if "_" in text and STRICT.fullmatch(piece):
            names[text] = "?"
    return names


def csv_defined(zone):
    path = os.path.join(GAME, "zone_source", zone + ".csv")
    out = set()
    if not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8", errors="replace"):
        if line.startswith("//"):
            continue
        p = line.rstrip("\n").split(",")
        if len(p) >= 2 and p[1]:
            out.add(p[1])
    return out


def applied_drops(zone):
    """the plan's drops that the build really removed (a defined csv row for that name)"""
    plan = os.path.join(OUT, "plan-%s.tsv" % zone)
    if not os.path.exists(plan):
        return {}
    have = csv_defined(zone)
    out = {}
    for line in open(plan, encoding="utf-8"):
        p = line.rstrip("\n").split("\t")
        if len(p) >= 7 and p[0] == "drop" and p[4] in have:
            out[p[4]] = p[2]
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--zone", required=True)
    ap.add_argument("--ff", default="")
    args = ap.parse_args(argv)
    ff = args.ff or os.path.join(OUT, args.zone + ".ff")
    old = installed_names(args.zone)
    raw = zone_data(ff)
    tokens = set(TOKEN.findall(raw))
    drops = applied_drops(args.zone)
    keepers = {}
    missing = []
    for name in sorted(old):
        b = name.encode("ascii", "replace")
        if b in tokens or b in raw:
            continue
        missing.append(name)
    moved, unexplained = [], []
    for name in missing:
        if name in drops:
            keeper = drops[name]
            if keeper not in keepers:
                keepers[keeper] = zone_names(keeper)
            if name in keepers[keeper]:
                moved.append((name, keeper))
                continue
            unexplained.append((name, "drop planned to %s, not there either" % keeper))
        else:
            unexplained.append((name, "not on the drop list"))
    lines = ["# %s: the installed zone's asset list has %d names; %d are not in the new zone: "
             "%d moved (dedupe, keeper has it), %d unexplained"
             % (args.zone, len(old), len(missing), len(moved), len(unexplained))]
    for name, keeper in moved:
        lines.append("moved\t%s\t%s" % (name, keeper))
    for name, why in unexplained:
        lines.append("unexplained\t%s\t%s" % (name, why))
    open(os.path.join(OUT, args.zone + ".diff.txt"), "w", encoding="utf-8",
         newline="\n").write("\n".join(lines) + "\n")
    print("%-26s installed %5d  missing %4d  moved %4d  unexplained %4d" % (
        args.zone, len(old), len(missing), len(moved), len(unexplained)))
    return 0 if not unexplained else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
