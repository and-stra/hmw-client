"""Give the portals of a ported WaW map their target cells back (23 Dec 2026).

The world is split into cells; the game draws the cell the camera is in plus what it sees through the
cell's portals. In the T4 -> IW3 -> H1 chain the portal's cell pointer does not resolve and the converter
writes 0, so every portal of every WaW port led to cell 0: from most places whole streets and lower
floors were missing (see-through houses, black void), two steps further everything was there.

A portal is stored twice, once in each of the two cells, with the same corner points. So the target of a
portal is the other cell that has a portal with these corners. A portal without such a partner fails.

    python fix-portals.py --map-file <dump\\maps\\mp\\mp_waw_x.d3dbsp.gfxmap> [--write]
"""
import argparse
import os
import struct
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'mw3-port'))
import gfxmap

CELL, PORTAL, VERTEX = 56, 80, 12
O_VERTEXCOUNT, O_CELLINDEX = 52, 48


class World(gfxmap.GfxMap):
    def __init__(self, path):
        super().__init__(path)
        self.log = []

    def array(self, elem_size):
        start = super().array(elem_size)
        self.log.append((elem_size, start, self.count))
        return start


def portals_of(world):
    """[(cell, file offset of the portal, corner points)]"""
    first = next(i for i, (size, start, _n) in enumerate(world.log)
                 if size == CELL and start and world.log[i + 1][0] == PORTAL)
    cells_at, cell_count = world.log[first][1], world.log[first][2]
    out, i = [], first + 1
    for cell in range(cell_count):
        count = struct.unpack_from('<H', world.data, cells_at + cell * CELL + 24)[0]
        _size, start, _n = world.log[i]
        i += 1
        for j in range(count):
            size, corners_at, corners = world.log[i]
            assert size == VERTEX
            i += 1
            points = [struct.unpack_from('<3f', world.data, corners_at + VERTEX * k) for k in range(corners)]
            out.append((cell, start + j * PORTAL, points))
        i += 2  # reflection probes, probe references
    return cell_count, out


def same(a, b):
    """every corner of a lies on a corner of b and the other way round"""
    def near(p, group):
        return any(max(abs(p[k] - q[k]) for k in range(3)) < 0.1 for q in group)
    return all(near(p, b) for p in a) and all(near(p, a) for p in b)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--map-file', required=True)
    ap.add_argument('--write', action='store_true')
    args = ap.parse_args()
    world = World(args.map_file)
    world.walk()
    cells, portals = portals_of(world)
    data = bytearray(world.data)
    changed, lost = 0, []
    for cell, at, points in portals:
        partners = {c for c, _o, other in portals if c != cell and same(points, other)}
        old = struct.unpack_from('<H', data, at + O_CELLINDEX)[0]
        if len(partners) != 1:
            lost.append((cell, sorted(partners), [round(sum(p[k] for p in points) / len(points)) for k in range(3)]))
            continue
        target = partners.pop()
        if old != target:
            struct.pack_into('<H', data, at + O_CELLINDEX, target)
            changed += 1
    print('%s: %d cells, %d portals, %d targets corrected, %d without a clear partner %s'
          % (os.path.basename(args.map_file), cells, len(portals), changed, len(lost), lost[:4]))
    if lost:
        return 1
    if args.write and changed:
        with open(args.map_file, 'wb') as handle:
            handle.write(data)
    return 0


if __name__ == '__main__':
    sys.exit(main())
