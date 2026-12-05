"""asslist.py - read/write the H1 transient asset lists (`transient/<zone>.asslist`).

    py -3 tools/zone/asslist.py parse <file.asslist> [out.json]
    py -3 tools/zone/asslist.py write <in.json> <out.asslist>
    py -3 tools/zone/asslist.py roundtrip <file.asslist> [out.json]   # parse -> write -> compare

Format (little endian), reverse-engineered from
`F:\\refs\\dumps\\patch_common_mp\\transient\\patch_common_mp.asslist` (177,984 B) and
`F:\\refs\\dumps\\hmw_patch_common_mp\\transient\\common_mp.asslist` (7,302 B):

    u8   version (0xFE)
    u32  pool count (5)
    per pool:
        cstr name            ("mp_char_head", "mp_char_shirt", "mp_viewarm",
                              "mp_viewweap", "mp_worldweap")
        u32  slot size       (bytes, e.g. 6615040 = the 6.31 MB view-weapon slot)
        u32  file count
        u32  size[file count]        (the per-file memory size, descending)
        per file:
            cstr name                ("mp_vm_ak47_base_tr", ...)
            u8   entry count         (asset entries the file provides)
            u32  entry[entry count]  (asset name hashes - the hash function is NOT known yet;
                                      see handoff/BLOCKED-Z4-2.md. The file/zone name hash IS
                                      h = (h * 16777619) ^ c over the name bytes, proven by the
                                      hashed xsurface names: hash("mp_vm_ak47_base_tr") =
                                      0x53ea41fe = the `53ea41fe_<surface>_100` xsurface prefix,
                                      hash("mp_head_005_p_tr") = 0xff60f37e.)
    u8   tail (0xFF in both known lists; kept verbatim)

The engine loads a transient by file name from the list of the loaded zones' `.asslist`
rawfiles (which lists the engine actually reads is step 2 of Z4: try our own zone name first).
"""
import json
import struct
import sys


def parse(path):
    data = open(path, "rb").read()
    off = 0
    version = data[off]
    off += 1
    pool_count = struct.unpack_from("<I", data, off)[0]
    off += 4
    pools = []
    for _ in range(pool_count):
        end = data.index(b"\0", off)
        name = data[off:end].decode("latin1")
        off = end + 1
        slot, count = struct.unpack_from("<II", data, off)
        off += 8
        sizes = list(struct.unpack_from("<%dI" % count, data, off))
        off += 4 * count
        files = []
        for _ in range(count):
            end = data.index(b"\0", off)
            fname = data[off:end].decode("latin1")
            off = end + 1
            n = data[off]
            off += 1
            entries = list(struct.unpack_from("<%dI" % n, data, off))
            off += 4 * n
            files.append({"name": fname, "entries": entries})
        pools.append({"name": name, "slot": slot, "files": files,
                      "sizes": sizes})
    tail = data[off:]
    return {"version": version, "pools": pools, "tail": list(tail)}


def write(doc, path):
    out = bytearray()
    out.append(int(doc["version"]) & 0xFF)
    out += struct.pack("<I", len(doc["pools"]))
    for pool in doc["pools"]:
        out += pool["name"].encode("latin1") + b"\0"
        files = pool["files"]
        count = len(files)
        out += struct.pack("<II", int(pool["slot"]), count)
        sizes = pool.get("sizes")
        if sizes is None:
            sizes = [0] * count
        if len(sizes) != count:
            raise ValueError("size list length does not match the file count in " + pool["name"])
        out += struct.pack("<%dI" % count, *[int(x) for x in sizes])
        for f in files:
            out += f["name"].encode("latin1") + b"\0"
            entries = [int(x) for x in f.get("entries", [])]
            out.append(len(entries) & 0xFF)
            out += struct.pack("<%dI" % len(entries), *entries)
    out += bytes(int(b) & 0xFF for b in doc.get("tail", []))
    open(path, "wb").write(bytes(out))


def hash_asset(asset_type, name):
    """The engine's asset-name hash (32-bit, case kept): seed with the XAssetType id, then
    h = (h * 0x01000193) ^ c per byte. Proven against the stock list:
    (7, 'head_sas_woodland_assault_mp_patch') = 0x825EC679,
    (7, 'wpn_h1_asl_xmlar_patch_vm_camo') = 0xC45A59DC, ..._wet_camo = 0xFF95418B,
    (7, 'wpn_h1_asl_ak47_vm_patch_camo') = 0x650F50EB, ..._wet_camo = 0xF72A87E0.
    XAssetType ids: xmodel 7, xmodelsurfs 6, xanimparts 5, material 8 (games/h1/structs.hpp)."""
    h = asset_type & 0xFFFFFFFF
    for c in name.encode("latin1"):
        h = ((h * 0x01000193) & 0xFFFFFFFF) ^ c
    return h


SELF_TEST = [
    (7, "head_sas_woodland_assault_mp_patch", 0x825EC679),
    (7, "wpn_h1_asl_xmlar_patch_vm_camo", 0xC45A59DC),
    (7, "wpn_h1_asl_xmlar_patch_vm_wet_camo", 0xFF95418B),
    (7, "wpn_h1_asl_ak47_vm_patch_camo", 0x650F50EB),
    (7, "wpn_h1_asl_ak47_vm_patch_wet_camo", 0xF72A87E0),
]


def selftest():
    bad = 0
    for asset_type, name, expected in SELF_TEST:
        got = hash_asset(asset_type, name)
        ok = got == expected
        bad += 0 if ok else 1
        print("%s type %d %s -> 0x%08X (want 0x%08X)" % ("ok" if ok else "FAIL", asset_type, name, got, expected))
    print("self-test: %s" % ("PASS" if bad == 0 else "FAIL"))
    return 0 if bad == 0 else 1


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    cmd = argv[1]
    if cmd == "selftest":
        return selftest()
    if cmd == "hash":
        # hash <type> <name>
        print("0x%08X" % hash_asset(int(argv[2]), argv[3]))
        return 0
    if cmd == "parse":
        doc = parse(argv[2])
        text = json.dumps(doc, indent=1)
        if len(argv) > 3:
            open(argv[3], "w", encoding="utf-8").write(text + "\n")
            print("wrote %s" % argv[3])
        else:
            print(text)
        return 0
    if cmd == "write":
        doc = json.load(open(argv[2], "r", encoding="utf-8"))
        write(doc, argv[3])
        print("wrote %s" % argv[3])
        return 0
    if cmd == "roundtrip":
        doc = parse(argv[2])
        tmp = argv[3] if len(argv) > 3 else argv[2] + ".json"
        open(tmp, "w", encoding="utf-8").write(json.dumps(doc, indent=1) + "\n")
        out = argv[2] + ".rebuilt"
        write(doc, out)
        a = open(argv[2], "rb").read()
        b = open(out, "rb").read()
        print("%s: %d -> %d bytes, %s" % (argv[2], len(a), len(b),
                                          "IDENTICAL" if a == b else "DIFFERENT"))
        return 0 if a == b else 1
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))