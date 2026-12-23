r"""Check zonetool .colmap dumps for leaf brush lists that point past the brush array.

A zonetool asset dump is a tag stream: one byte before every value (8 = array + 1 existing byte +
u32 count, 9 = reference + u32 index + u32 array index, 6 = string + existing byte + NUL-terminated
text, 10 = raw + existing byte + u32 byte count). The clipmap reader's order is in
F:\\x64-zt-develop\\src\\core\\assets\\clipmap.hpp (parse_info).

Two classes of bad entry show up in the dumps:
  * every WaW port (mp_waw_*) has exactly one node entry equal to numBrushes (one past the end),
  * mp_cha_quad has 19 entries in 8 node lists with stale source indices (e.g. 29888 with 13027
    brushes), which is the crash 0x1404D2801 ("brush index 29888 in a leafbrush list").

    python tools\\zone\\check-colmaps.py                      # every .colmap under GAME\zonetool
    python tools\\zone\\check-colmaps.py --colmap <file>      # one dump, verbose
"""
import argparse
import glob
import io
import os
import struct
import sys

TAG_STRING, TAG_ARRAY, TAG_OFFSET, TAG_RAW = 6, 8, 9, 10
CLIPMAP_SIZE = 0x280
CLIPINFO_OFF = 0x10
CPLANE_SIZE = 20
CLIPMATERIAL_SIZE = 16
LEAFBRUSHNODE_SIZE = 24
LEAFBRUSH_SIZE = 2
DEFAULT_ROOT = r"F:\games\Call of Duty Modern Warfare Remastered\zonetool"


class Reader:
    def __init__(self, data):
        self.data = data
        self.at = 0

    def u8(self):
        value = self.data[self.at]
        self.at += 1
        return value

    def u32(self):
        value = struct.unpack_from("<I", self.data, self.at)[0]
        self.at += 4
        return value

    def raw(self, size):
        value = self.data[self.at:self.at + size]
        self.at += size
        return value

    def single(self, size):
        tag = self.u8()
        if tag != TAG_ARRAY:
            raise ValueError("expected an array tag for a single value, got %d at 0x%X" % (tag, self.at - 1))
        self.u8()
        if self.u32() != 1:
            raise ValueError("expected one element at 0x%X" % self.at)
        return self.raw(size)

    def array(self, elem_size):
        tag = self.u8()
        if tag == TAG_OFFSET:
            self.u32()
            self.u32()
            return None, None
        if tag == TAG_RAW:
            if self.u8() == 0:
                return None, None
            count = self.u32()
            start = self.at
            self.at += count
            return count, start
        if tag != TAG_ARRAY:
            raise ValueError("expected an array tag, got %d at 0x%X" % (tag, self.at - 1))
        if self.u8() == 0:
            return None, None
        count = self.u32()
        start = self.at
        self.at += count * elem_size
        return count, start

    def string(self):
        tag = self.u8()
        if tag == TAG_OFFSET:
            self.u32()
            self.u32()
            return None
        if tag != TAG_STRING:
            raise ValueError("expected a string tag, got %d at 0x%X" % (tag, self.at - 1))
        self.u8()
        end = self.data.find(b"\0", self.at)
        value = self.data[self.at:end].decode("latin-1")
        self.at = end + 1
        return value


def check(path):
    data = io.open(path, "rb").read()
    r = Reader(data)
    clipmap = r.single(CLIPMAP_SIZE)
    info = clipmap[CLIPINFO_OFF:CLIPINFO_OFF + 0xF8]
    planes = struct.unpack_from("<i", info, 0)[0]
    materials = struct.unpack_from("<I", info, 16)[0]
    node_count = struct.unpack_from("<I", info, 32)[0]
    leafbrush_count = struct.unpack_from("<I", info, 48)[0]
    brush_sides = struct.unpack_from("<I", info, 96)[0]
    brush_edges = struct.unpack_from("<I", info, 112)[0]
    brushes = struct.unpack_from("<I", info, 128)[0]

    r.string()  # the asset name follows the struct
    r.array(CPLANE_SIZE)
    material_count, _ = r.array(CLIPMATERIAL_SIZE)
    for _ in range(material_count or 0):
        r.string()
    nodes, node_start = r.array(LEAFBRUSHNODE_SIZE)
    bad = []
    bad_offsets = []        # byte offsets of the offending u16 values (for --fix)
    for i in range(nodes or 0):
        off = node_start + i * LEAFBRUSHNODE_SIZE
        count = struct.unpack_from("<h", data, off + 2)[0]
        if count <= 0:
            continue
        brushes_in_node, start = r.array(LEAFBRUSH_SIZE)
        if not brushes_in_node:
            continue
        values = [struct.unpack_from("<H", data, start + 2 * k)[0] for k in range(brushes_in_node)]
        over = [v for v in values if v >= brushes]
        if over:
            bad.append((i, count, over))
            bad_offsets += [start + 2 * k for k, v in enumerate(values) if v >= brushes]
    leafbrushes, start = r.array(LEAFBRUSH_SIZE)
    leaf_bad = 0
    if leafbrushes:
        leaf_bad = sum(1 for k in range(leafbrushes)
                       if struct.unpack_from("<H", data, start + 2 * k)[0] >= brushes)
        bad_offsets += [start + 2 * k for k in range(leafbrushes)
                        if struct.unpack_from("<H", data, start + 2 * k)[0] >= brushes]
    return {
        "planes": planes, "materials": materials, "nodes": node_count,
        "leafbrushes": leafbrush_count, "brush_sides": brush_sides, "brush_edges": brush_edges,
        "brushes": brushes, "bad_nodes": bad, "leafbrush_bad": leaf_bad,
        "bad_offsets": bad_offsets, "data": data,
    }


def fix(source, target):
    """Write a copy of the dump with every out-of-range leaf brush index clamped to numBrushes-1.

    Same byte layout and size, so the copy is a drop-in replacement for the dump the zone build
    reads (the game keeps a brush index below numBrushes: the engine crashed on 29888 in
    handoff\\BLOCKED-...-cha_quad, 0x1404D2801). Only a script writes this - never by hand.
    """
    result = check(source)
    if not result["bad_offsets"]:
        print("%s: nothing to clamp" % os.path.basename(source))
        return 0
    data = bytearray(result["data"])
    limit = result["brushes"] - 1
    for off in result["bad_offsets"]:
        struct.pack_into("<H", data, off, limit)
    io.open(target, "wb").write(bytes(data))
    print("%s: clamped %d entries to %d -> %s" % (os.path.basename(source), len(result["bad_offsets"]), limit, target))
    after = check(target)
    print("re-check: %d node lists, %d leafbrushes out of range"
          % (len(after["bad_nodes"]), after["leafbrush_bad"]))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--colmap", help="one .colmap file (verbose)")
    ap.add_argument("--root", default=DEFAULT_ROOT, help="the zonetool folder to scan")
    ap.add_argument("--fix", metavar="OUT", help="write a copy of --colmap with the out-of-range "
                    "leaf brush indices clamped to numBrushes-1 (never edits the source)")
    args = ap.parse_args()

    if args.fix:
        if not args.colmap:
            ap.error("--fix needs --colmap")
        return fix(args.colmap, args.fix)

    if args.colmap:
        result = check(args.colmap)
        print("%s: planes %d materials %d leafbrushNodes %d leafbrushes %d brushSides %d brushEdges %d brushes %d"
              % (os.path.basename(args.colmap), result["planes"], result["materials"], result["nodes"],
                 result["leafbrushes"], result["brush_sides"], result["brush_edges"], result["brushes"]))
        print("global leafbrushes out of range: %d" % result["leafbrush_bad"])
        print("node lists with out-of-range brushes: %d" % len(result["bad_nodes"]))
        for node, count, values in result["bad_nodes"]:
            print("  node %d (%d brushes): %s" % (node, count, values))
        return 0

    files = sorted(glob.glob(os.path.join(args.root, "*", "maps", "mp", "*.colmap")))
    if not files:
        print("no .colmap under %s" % args.root)
        return 1
    print("%-28s %8s %8s %8s %5s %5s %5s" % ("map", "brushes", "nodes", "leafbr", "badN", "badE", "lbBad"))
    maps_with_bad = 0
    for path in files:
        name = os.path.basename(path).split(".d3dbsp")[0]
        try:
            result = check(path)
        except Exception as exc:  # a dump from another game/tool version
            print("%-28s not a clipmap dump: %s" % (name, exc))
            continue
        bad_entries = sum(len(v) for _n, _c, v in result["bad_nodes"])
        if result["bad_nodes"] or result["leafbrush_bad"]:
            maps_with_bad += 1
        print("%-28s %8d %8d %8d %5d %5d %5d%s"
              % (name, result["brushes"], result["nodes"], result["leafbrushes"],
                 len(result["bad_nodes"]), bad_entries, result["leafbrush_bad"],
                 "  <-- OUT OF RANGE" if result["bad_nodes"] or result["leafbrush_bad"] else ""))
    print("%d dumps checked, %d with out-of-range leaf brushes" % (len(files), maps_with_bad))
    return 0


if __name__ == "__main__":
    sys.exit(main())
