#!/usr/bin/env python3
"""Rename an x64-zt image asset (.h1Image) in place.

x64-zt prefixes every image it converts from S1/AW with "s1_" (an AW image that shares a name with
an H1 image would otherwise collide). The engine's map loadscreen, however, looks the briefing image
up by the map name (`loadscreen_mp_<map>`), so a ported AW map shows the checkerboard unless its
image carries that name.

The .h1Image is a sequential record: a 110-byte header, a 2-byte marker (06 01), the name as a
NUL-terminated string, then the mip chain. Nothing in the file stores an absolute offset, so
renaming rewrites the name and shifts the tail (verified by rebuilding the zone).

Usage:
    rename_image.py <file.h1Image> <new name>              # old name read from the file
    rename_image.py <file.h1Image> <old name> <new name>   # explicit, checked

The file keeps its name; rename it too if the pipeline lists assets by file name.
"""
import sys

MARKER = b"\x06\x01"


def find_name(data):
    """Return (start, end) of the name: the first printable run after a 06 01 marker."""
    pos = 64
    while True:
        i = data.find(MARKER, pos)
        if i < 0:
            return None
        start = i + len(MARKER)
        end = data.find(b"\x00", start, start + 256)
        if end > start:
            name = data[start:end]
            if 3 <= len(name) and all(0x20 <= c < 0x7F for c in name):
                return start, end
        pos = i + 1


def main(argv):
    if len(argv) == 3:
        path, old, new = argv[1], None, argv[2]
    elif len(argv) == 4:
        path, old, new = argv[1], argv[2], argv[3]
    else:
        raise SystemExit(__doc__)

    data = open(path, "rb").read()
    found = find_name(data)
    if found is None:
        raise SystemExit("no image name found in %s" % path)
    start, end = found
    current = data[start:end].decode("latin-1")
    if old is not None and current != old:
        raise SystemExit("%s carries %r, expected %r" % (path, current, old))
    if current == new:
        print("%s already named %s" % (path, new))
        return 0

    out = data[:start] + new.encode("ascii") + b"\x00" + data[end + 1:]
    open(path, "wb").write(out)
    print("%s: %s -> %s (%d -> %d bytes)" % (path, current, new, len(data), len(out)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
