"""bc7-zone - re-encode the uncompressed (R8G8B8A8) images of a zone source in place.

ZONES v3 item 3: only images that are uncompressed today; same resolution, BC7 for colour and
BC5 for normal maps, so their largest block fits the 4 MB stream block (a 2048x2048 R8G8B8A8
image is 16 MB, its BC7 form is 4 MB). Uses bc-reencode.py's encoders.

    python bc7-zone.py <zone source dir> [--jobs 8] [--min-bytes 262144]
"""
import argparse
import glob
import importlib.util
import multiprocessing
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("bc", os.path.join(HERE, "bc-reencode.py"))
bc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bc)


def convert(path):
    try:
        img = bc.read_image(path)
        if img["format"] not in (28, 27, 29):
            return None
        before = len(img["pixels"])
        new = bc.reencode(img, None)
        bc.write_image(new, os.path.dirname(path))
        return (os.path.basename(path), before, len(new["pixels"]), new["format"])
    except Exception as exc:                     # noqa: BLE001 - report and keep the original
        return (os.path.basename(path), 0, 0, str(exc))


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("source")
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--min-bytes", type=int, default=262144)
    args = ap.parse_args(argv)

    images = os.path.join(args.source, "images")
    todo = []
    for p in sorted(glob.glob(os.path.join(images, "*.h1Image"))):
        try:
            head = open(p, "rb").read(64)
        except OSError:
            continue
        if len(head) < 64:
            continue
        fmt = struct.unpack_from("<I", head, 6 + 0x18)[0]
        size = struct.unpack_from("<I", head, 6 + 0x24)[0]
        if fmt in (28, 27, 29) and size >= args.min_bytes:
            todo.append(p)
    print("# %s: %d uncompressed image(s) to convert" % (os.path.basename(args.source.rstrip("\\")), len(todo)))
    if not todo:
        return 0
    before = after = 0
    errors = 0
    with multiprocessing.Pool(args.jobs) as pool:
        for result in pool.imap_unordered(convert, todo):
            if not result:
                continue
            name, b, a, fmt = result
            if a == 0:
                errors += 1
                print("  FAILED %s: %s" % (name, fmt))
                continue
            before += b
            after += a
    print("# converted %d image(s): %.0f MB -> %.0f MB, %d failed" % (
        len(todo) - errors, before / 1048576.0, after / 1048576.0, errors))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
