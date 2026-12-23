"""Top-down PNG of a ported map's dump (WAW-PILOT-1-14 item 8).

wawport writes one line per point with WAWPORT_TOPDOWN: `<x>\t<y>\t<surface|smodel>` (surface
triangle centroids and static model origins, T4 coordinates). This renders them to a PNG so the
result can be compared with the map's compass image - positions only, no depth, no lighting.

    python tools\\waw-port\\topdown.py <points.tsv> <out.png> [--size 1024]
"""
import argparse
import io
import struct
import sys
import zlib


def write_png(path, width, height, pixels):
    """pixels: bytearray of RGB triples, row major."""
    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)  # filter: none
        raw += pixels[y * stride:(y + 1) * stride]

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    io.open(path, "wb").write(png)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("points")
    ap.add_argument("out")
    ap.add_argument("--size", type=int, default=1024)
    ap.add_argument("--zoom", type=float, default=1.6,
                    help="frame = median +- zoom * (75%%-25%% quantile range)")
    args = ap.parse_args()

    points = []
    for line in io.open(args.points, encoding="utf-8", errors="replace"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 3:
            continue
        try:
            points.append((float(parts[0]), float(parts[1]), parts[2]))
        except ValueError:
            continue
    if not points:
        print("no points")
        return 1

    xs = sorted(p[0] for p in points)
    ys = sorted(p[1] for p in points)
    # the world also holds the (huge) sky surfaces, so the map is framed on the dense middle:
    # median +- zoom * (75 % - 25 %) quantile range
    def quantile(values, f):
        return values[min(len(values) - 1, max(0, int(len(values) * f)))]

    cx, cy = quantile(xs, 0.5), quantile(ys, 0.5)
    spread_x = (quantile(xs, 0.75) - quantile(xs, 0.25)) * args.zoom
    spread_y = (quantile(ys, 0.75) - quantile(ys, 0.25)) * args.zoom
    spread = max(spread_x, spread_y, 1.0)
    min_x, max_x = cx - spread, cx + spread
    min_y, max_y = cy - spread, cy + spread
    span = max(max_x - min_x, max_y - min_y) or 1.0
    size = args.size

    pixels = bytearray(b"\x14\x14\x18" * (size * size))
    for x, y, kind in points:
        px = int((x - min_x) / span * (size - 1))
        py = int((max_y - y) / span * (size - 1))   # north up
        if not (0 <= px < size and 0 <= py < size):
            continue
        i = (py * size + px) * 3
        if kind == "smodel":
            pixels[i:i + 3] = b"\xff\x60\x20"      # static models: orange
        else:
            pixels[i:i + 3] = b"\x90\xb0\xc8"      # surfaces: blue-grey

    write_png(args.out, size, size, pixels)
    print("%d points -> %s (%dx%d), x %.0f..%.0f y %.0f..%.0f"
          % (len(points), args.out, size, size, min_x, max_x, min_y, max_y))
    return 0


if __name__ == "__main__":
    sys.exit(main())
