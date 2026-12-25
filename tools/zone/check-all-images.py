"""check-all-images - the D3D11 rules for EVERY image of a zone, in memory (ZONES v6 item 1).

For each `images/<name>.h1Image` of the game's zone sources: split it with the fixed splitter,
build the streamed header, and apply the same rules `image-check.py` applies (mip count, BC on
w/4, dataLen, cumulative stream blocks, top block dims, pixel sizes) - without writing anything.

    python check-all-images.py [--jobs 8] [zone ...]
"""
import argparse
import glob
import multiprocessing
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib.util


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


msi = load("msi", "mk-streamed-image.py")
ic = load("ic", "image-check.py")

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
ZONES = ["mwx_weapons", "mwx_gameplay", "mwx_attachments", "mwx_factions", "mwx_ui",
         "mwx_mw2_rifles", "mwx_mw2_secondaries", "mwx_mw2_smg_lmg_sniper"]


def check_one(path):
    name = os.path.basename(path)[:-8]
    try:
        img = msi.parse(path)
    except Exception:                          # noqa: BLE001 - stub / already streamed
        return (name, "stub", [])
    try:
        blocks, sizes = msi.split(img)
        if any(sum(sizes[m] for m in b) > 0x400000 for b in blocks):
            return (name, "oversized", [])
        header, payloads = msi.build_streamed(img, blocks, sizes)
    except Exception as exc:                   # noqa: BLE001
        return (name, "error", [str(exc)])
    # the header bytes -> the same dict image-check builds
    s = 6
    hdr = {
        "format": struct.unpack_from("<I", header, s + 0x18)[0],
        "width": struct.unpack_from("<H", header, s + 0x2C)[0],
        "height": struct.unpack_from("<H", header, s + 0x2E)[0],
        "level_count": header[s + 0x34],
        "streamed": header[s + 0x35],
        "data_len1": struct.unpack_from("<I", header, s + 0x24)[0],
        "data_len2": struct.unpack_from("<I", header, s + 0x28)[0],
        "streams": [],
    }
    for i in range(4):
        o = s + 0x40 + i * 8
        sw, sh = struct.unpack_from("<HH", header, o)
        lcs = struct.unpack_from("<I", header, o + 4)[0]
        hdr["streams"].append((sw, sh, lcs >> 26, lcs & 0x03FFFFFF))
    problems = ic.check_streamed(hdr, name, None)  # R6 (payload sizes) is checked below
    sizes_ok = []
    prev = 0
    for i in range(4):
        sw, sh, levels, nbytes = hdr["streams"][i]
        if levels:
            sizes_ok.append(nbytes - prev)
            prev = nbytes
    if [len(p) for _, p in payloads] != sizes_ok:
        problems = problems + ["R6 payload sizes %s != table %s"
                               % ([len(p) for _, p in payloads], sizes_ok)]
    return (name, "ok" if not problems else "fail", problems)


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("zones", nargs="*")
    ap.add_argument("--jobs", type=int, default=8)
    args = ap.parse_args(argv)
    zones = args.zones or ZONES
    total = failed = stubs = oversized = 0
    for zone in zones:
        src = os.path.join(GAME, "zonetool", zone, "images")
        if not os.path.isdir(src):
            print("%-26s no source" % zone)
            continue
        files = sorted(glob.glob(os.path.join(src, "*.h1Image")))
        z_fail = []
        with multiprocessing.Pool(args.jobs) as pool:
            for name, state, problems in pool.imap_unordered(check_one, files):
                if state == "stub":
                    stubs += 1
                elif state == "oversized":
                    oversized += 1
                elif state == "error":
                    failed += 1
                    z_fail.append((name, problems))
                elif state == "fail":
                    failed += 1
                    z_fail.append((name, problems))
                else:
                    total += 1
        print("%-26s %5d images: %d ok, %d failed, %d stubs, %d oversized"
              % (zone, len(files), len(files) - len(z_fail) - stubs - oversized, len(z_fail),
                 stubs, oversized))
        for name, problems in z_fail[:5]:
            print("    %-40s %s" % (name, problems))
        stubs = oversized = 0
    print("TOTAL passed %d, failed %d" % (total, failed))
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

