"""Compare a dumped map's GfxWorld head with the T4 source and a working port (WAW-PILOT-1-14 item 7).

The first-night placeholder left the whole `dpvs` empty: no static models, no surface ranges, zeroed
sortedSurfIndex/surfaceMaterials - the map would draw nothing and the runtime tables had nothing to
fill. This check reads the head of the dumped `.gfxmap` (the same offsets `tmp\\gfxhead.py` uses),
compares it with the side car wawport writes from the T4 source, and with a working H1 port dump
(mp_nuked), so the placeholder cannot come back unnoticed.

    python tools\\waw-port\\check-gfxhead.py --dump <dir> --map <map> --sidecar <zone>.gfxworld.json
        [--reference <mp_nuked gfxmap>] [--allow-null sceneDynModel,...]
"""
import argparse
import io
import json
import os
import struct
import sys

# offsets in the dumped .gfxmap (after the 6 byte asset header), from tmp\gfxhead.py
HEAD = {
    "smodelCount": 1864,
    "staticSurfaceCount": 1864 + 8,
    "litOpaqueB": 1864 + 12,
    "litOpaqueE": 1864 + 16,
    "litDecalB": 1864 + 28,
    "litDecalE": 1864 + 32,
    "litTransB": 1864 + 36,
    "litTransE": 1864 + 40,
    "shadowB": 1864 + 44,
    "shadowE": 1864 + 48,
    "emisB": 1864 + 52,
    "emisE": 1864 + 56,
    "smodelVisDataCount": 1864 + 60,
    "surfaceVisDataCount": 1864 + 64,
}
POINTERS = {
    "sceneEntCellBits": 120,
    "cells": 144,
    "models": 1520,
    "cellCasterBits": 1776,
    "cellHasSunLitSurfsBits": 1784,
    "sceneDynModel": 1792,
    "sceneDynBrush": 1800,
    "primaryLightEntityShadowVis": 1808,
    "primaryLightDynEntShadowVis0": 1816,
    "primaryLightDynEntShadowVis1": 1824,
    "nonSunPrimaryLightForModelDynEnt": 1832,
    "shadowGeom": 1840,
    "lightRegion": 1856,
    "sortedSurfIndex": 1864 + 648,
    "smodelInsts": 1864 + 656,
    "surfaces": 1864 + 664,
    "smodelDrawInsts": 1864 + 680,
    "surfaceMaterials": 1864 + 720,
    "surfaceCastsSunShadow": 1864 + 728,
    "surfaceCastsSunShadowOpt": 1864 + 744,
}


def read_head(path):
    data = io.open(path, "rb").read(3200)[6:]
    values = {name: struct.unpack_from("<I", data, offset)[0] for name, offset in HEAD.items()}
    nulls = {name for name, offset in POINTERS.items() if struct.unpack_from("<Q", data, offset)[0] == 0}
    return values, nulls


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dump", required=True)
    ap.add_argument("--map", required=True)
    ap.add_argument("--sidecar", required=True)
    ap.add_argument("--reference")
    ap.add_argument("--allow-null", default="",
                    help="pointer names that may be null (the runtime tables with count 0)")
    args = ap.parse_args()

    map_name = args.map
    gfxmap = os.path.join(args.dump, "maps", "mp", "%s.d3dbsp.gfxmap" % map_name)
    if not os.path.isfile(gfxmap):
        print("FAIL gfxmap %s missing" % gfxmap)
        return 2

    values, nulls = read_head(gfxmap)
    side = json.load(io.open(args.sidecar, encoding="utf-8", errors="replace"))
    allowed = {n for n in args.allow_null.split(",") if n}

    problems = []

    def expect(name, actual, wanted):
        if wanted is None:
            return
        if actual != wanted:
            problems.append("%s %s, the T4 source has %s" % (name, actual, wanted))

    expect("smodelCount", values["smodelCount"], side.get("smodelCount"))
    expect("staticSurfaceCount", values["staticSurfaceCount"], side.get("staticSurfaceCount"))
    expect("smodelVisDataCount", values["smodelVisDataCount"], side.get("smodelVisDataCount"))
    expect("surfaceVisDataCount", values["surfaceVisDataCount"], side.get("surfaceVisDataCount"))

    # the ranges must sit inside the static surfaces and not be inverted
    static_count = values["staticSurfaceCount"]
    for begin, end in (("litOpaqueB", "litOpaqueE"), ("litDecalB", "litDecalE"),
                       ("litTransB", "litTransE"), ("shadowB", "shadowE"), ("emisB", "emisE")):
        if values[begin] > values[end]:
            problems.append("range %s %u > %s %u" % (begin, values[begin], end, values[end]))
        if values[end] > static_count:
            problems.append("range %s %u outside the %u static surfaces" % (end, values[end], static_count))
    if values["litOpaqueE"] == 0 and static_count > 0:
        problems.append("the lit range is empty although the map has %u static surfaces" % static_count)
    if values["smodelCount"] == 0 and values["staticSurfaceCount"] > 0:
        problems.append("no static models at all")

    if side.get("sortedSurfIndexPermutationProblems", 0) != 0:
        problems.append("sortedSurfIndex is not a permutation (%s problems)"
                        % side.get("sortedSurfIndexPermutationProblems"))

    for name in ("sortedSurfIndex", "smodelDrawInsts", "surfaceMaterials", "surfaces", "smodelInsts"):
        if name in nulls:
            problems.append("%s is null" % name)

    reference_nulls = set()
    if args.reference and os.path.isfile(args.reference):
        _ref_values, reference_nulls = read_head(args.reference)
        for name in sorted(nulls - reference_nulls - allowed):
            problems.append("%s is null here but not in the working port (%s)"
                            % (name, os.path.basename(args.reference)))

    # xmodels in the csv: the draw instances must be backed by models
    csv = os.path.join(args.dump, "%s.csv" % map_name)
    xmodels = 0
    if os.path.isfile(csv):
        xmodels = sum(1 for line in io.open(csv, encoding="utf-8", errors="replace")
                      if line.startswith("xmodel,"))
    if values["smodelCount"] > 0 and xmodels == 0:
        problems.append("static models but no xmodel rows in the csv")

    if problems:
        for problem in problems:
            print("FAIL " + problem)
        return 2
    print("%s: gfx head ok (smodels %u, static surfaces %u, lit 0-%u, vis %u/%u, xmodels %d)"
          % (map_name, values["smodelCount"], static_count, values["litOpaqueE"],
             values["smodelVisDataCount"], values["surfaceVisDataCount"], xmodels))
    if nulls - allowed:
        print("  null pointers with count 0: %s" % ", ".join(sorted(nulls - allowed)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
