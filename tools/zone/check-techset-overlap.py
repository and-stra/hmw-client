#!/usr/bin/env python3
"""Build gate: an always-loaded zone must not ship a ported techset without its shaders.

Our zones load before the map, so their copy of a same-named techset wins for the whole map. On
15 Dec mwx_gameplay got 6 AW techsets (`..._s1`) without shaders: every AW map prop on those
techsets was drawn in one flat colour (CLEAN-FIX-5 item 1, proven 19 Dec by a build without them).

A finding is a techset with a port suffix (_s1 = AW, _iw5/_iw6/_iw7, _h2) whose techniques name a
shader that is not in the zone's source tree. The usermaps that ship the same name are listed with
it. An overlap with complete shaders is harmless (the weapon zones have many) and only counted.

    python tools\\zone\\check-techset-overlap.py                       # every mwx_* zone
    python tools\\zone\\check-techset-overlap.py mwx_gameplay          # one zone (repack.ps1 does this)

The usermap lists are GAME\\asset_listing\\h1\\<map>.zone (x64zt listzone). Exit code 1 = a finding.
"""
import glob
import os
import re
import sys

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
SUFFIX = re.compile(r"_(s1|iw\d|h2)$")
SHADERS = ("vs", "ps", "hs", "ds")


def techset_rows(csv):
    """Techsets the zone builds itself; `techset,,name` is only a reference."""
    names = set()
    with open(csv, encoding="utf-8-sig", errors="replace") as f:
        for line in f:
            p = line.strip().split(",")
            if len(p) == 2 and p[0] == "techset":
                names.add(p[1].strip().lower())
    return names


def usermap_techsets():
    owners, unlisted = {}, []
    for folder in sorted(glob.glob(os.path.join(GAME, "hmw-usermaps", "mp_*"))):
        name = os.path.basename(folder)
        listing = os.path.join(GAME, "asset_listing", "h1", name + ".zone")
        if not os.path.exists(listing):
            unlisted.append(name)
            continue
        with open(listing, encoding="utf-8", errors="replace") as f:
            for line in f:
                p = line.strip().split(",")
                if len(p) == 2 and p[0] in ("techset", "techniqueset"):
                    owners.setdefault(p[1].lower(), []).append(name)
    return owners, unlisted


def strings(path):
    with open(path, "rb") as f:
        return {s.decode() for s in re.findall(rb"[\x20-\x7e]{3,}", f.read())}


def missing_shaders(zone, name):
    tree = os.path.join(GAME, "zonetool", zone, "techsets")
    have = set()
    for sub in SHADERS:
        have |= {os.path.splitext(n)[0].lower() for n in os.listdir(os.path.join(tree, sub))} \
            if os.path.isdir(os.path.join(tree, sub)) else set()
    path = os.path.join(tree, name + ".techset")
    if not os.path.exists(path):
        return ["(no techset file)"]
    missing = set()
    with open(path + ".txt", encoding="utf-8", errors="replace") as f:
        techniques = set(re.findall(r"[\w.$~]+", f.read()))
    for t in techniques:
        tech = os.path.join(tree, t + ".technique")
        if not os.path.exists(tech):
            continue
        for s in strings(tech):
            m = re.search(r"([\w.]+\.hlsl\w*)", s)
            if m and m.group(1).lower() not in have:
                missing.add(m.group(1))
    return sorted(missing)


def main():
    zones = sys.argv[1:] or sorted(os.path.splitext(os.path.basename(p))[0] for p in
                                   glob.glob(os.path.join(GAME, "zone_source", "mwx_*.csv")))
    owners, unlisted = usermap_techsets()
    if unlisted:
        print("no asset list, not compared: " + ", ".join(unlisted))
    bad = 0
    for zone in zones:
        rows = techset_rows(os.path.join(GAME, "zone_source", zone + ".csv"))
        ported = sorted(n for n in rows if SUFFIX.search(n))
        found = shared = 0
        for name in ported:
            maps = owners.get(name, [])
            missing = missing_shaders(zone, name)
            shared += bool(maps)
            if missing:
                found += 1
                print("%s: %s%s%s" % (zone, name,
                      "; also in %d usermap(s): %s" % (len(maps), ", ".join(maps[:4])) if maps else "",
                      "; %d shader(s) missing: %s" % (len(missing), ", ".join(missing[:2])) if missing else ""))
        print("%-26s %3d techsets, %2d ported, %2d also in a usermap, %d without shaders" %
              (zone, len(rows), len(ported), shared, found))
        bad += found
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
