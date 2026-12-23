"""Re-encode a ported map's per-vertex layer data for the H1 techsets its materials really use.

A blended world surface (l_sm_*_b1c1..., t1c1...) reads one row per vertex from draw.vld: the texture
coordinates of the extra layers (8 bytes each), then one packed normal rotation per extra layer with a
normal map (4 bytes each). The row size belongs to the techset (worldVertFormat). WaW stores the
rows for ITS techset; ours often has fewer normal maps (l_sm_r0c0n0s0_b1c1n1s1 = 12 bytes ->
l_sm_lmpb_r0c0nl0_b1c1 = 8 bytes), so from the second vertex on the shader read garbage: the stripes
and the single-colour ground on every WaW port (found 23 Dec 2026).

Run it as the last step before the zone build, after every script that may change a techset:

    python repack-layer-data.py --dump <dump\\mp_waw_x> --map mp_waw_x --paths <GAME\\zonetool_paths> [--check]

It is idempotent: the source stride is measured from the data, not taken from a name.
"""
import argparse
import collections
import glob
import json
import os
import re
import struct
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'mw3-port'))
import gfxmap

NEUTRAL_ROT = struct.pack('<I', 0xFF8080FF)
SURFACE = 40


def format_table():
    """worldVertFormat -> (stride, uv count, rotation count), the engine's order (x64-zt h1_iw7)."""
    table = [(0, 0, 0)]
    extras = {1: (0, 4, 8), 2: (0, 4, 8, 12), 3: (0, 4, 8, 12, 16), 4: (4, 8, 12, 16, 20, 28),
              5: (4, 8, 12, 16, 20, 28, 32), 6: (4, 8, 12, 16, 20, 28, 32, 36),
              7: (4, 8, 12, 16, 20, 28, 32, 36, 40), 8: (4, 8, 12, 16, 20, 28, 32, 36, 40)}
    for uv in range(1, 9):
        for rot in range(0, min(uv, 4) + 1):
            for extra in extras[uv]:
                table.append((uv * 8 + rot * 4 + extra, uv, rot))
    return table


class Map(gfxmap.GfxMap):
    """gfxmap's walk, and where the layer data array sits in the file."""
    vld = None

    def array(self, elem_size):
        tag = self.pos
        start = super().array(elem_size)
        if elem_size == gfxmap.WORLDVERTEX and self.vld is None:
            self.vld = 'next'
        elif self.vld == 'next':
            self.vld = (tag, start, self.count)
        return start


def techset_formats(paths, dump, names):
    out = {}
    roots = [dump] + sorted(glob.glob(os.path.join(paths, '*')))
    for name in names:
        for root in roots:
            for sub in ('dumped_techsets', 'techsets'):
                path = os.path.join(root, sub, name + '.techset.json')
                if name not in out and os.path.isfile(path):
                    with open(path, encoding='utf-8') as handle:
                        value = json.load(handle).get('worldVertFormat')
                    if value is not None:
                        out[name] = value
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dump', required=True)
    ap.add_argument('--map', required=True)
    ap.add_argument('--paths', required=True)
    ap.add_argument('--check', action='store_true', help='report only, exit 1 when a surface needs it')
    args = ap.parse_args()

    path = os.path.join(args.dump, 'maps', 'mp', args.map + '.d3dbsp.gfxmap')
    world = Map(path)
    world.walk()
    tag, start, size = world.vld
    if start is None:
        print('no layer data')
        return 0

    materials = {}
    for file in glob.glob(os.path.join(args.dump, 'materials', '*.json')):
        with open(file, encoding='utf-8') as handle:
            data = json.load(handle)
        materials[data['name']] = (data.get('techniqueSet->name') or '', data.get('techniqueSet->og_name') or '')

    surfaces = []
    for i in range(world.surface_array_count):
        off, _first, _edge, _unk, verts, _tris, _base = struct.unpack_from('<IIfIHHI', world.data, world.surfaces + i * SURFACE)
        surfaces.append((off, verts))
    formats = techset_formats(args.paths, args.dump, {m[0] for m in materials.values()})
    table = format_table()
    assert len(table) == 234 and table[15] == (24, 2, 2) and table[233] == (120, 8, 4), 'format table'

    layered = [i for i in range(len(surfaces)) if re.search(r'_[abmt][1-9]c[1-9]', materials.get(world.materials[i], ('', ''))[0])]
    used = sorted({surfaces[i][0] for i in layered} | {s[0] for s in surfaces if s[0]})
    following = dict(zip(used, used[1:] + [size]))

    rows = world.data[start:start + size]
    out = bytearray()
    placed, new_offset = {}, {}
    stats, problems = collections.Counter(), collections.Counter()
    for i in layered:
        off, verts = surfaces[i]
        techset = materials[world.materials[i]][0]
        og = materials[world.materials[i]][1]
        if techset not in formats:
            problems['no format: ' + techset] += 1
            continue
        stride, uvs, rots = table[formats[techset]]
        old = (following[off] - off) // max(verts, 1)
        src_uvs = len(re.findall(r'_[abmt][1-9]c[1-9]', og or techset))
        if old < src_uvs * 8 or old > src_uvs * 12:
            # the last rows of the array can be padded; trust the name's normals then
            old = src_uvs * 8 + 4 * len(re.findall(r'_[abmt][1-9]c[1-9](?:d[1-9])?n[1-9]', og or techset))
        src_rots = (old - src_uvs * 8) // 4
        if off + old * verts > size:
            problems['data ends early: ' + techset] += 1
            continue
        key = (off, verts, old, stride)
        if key not in placed:
            placed[key] = len(out)
            for v in range(verts):
                row = rows[off + v * old:off + (v + 1) * old]
                line = b''.join(row[u * 8:u * 8 + 8] if u < src_uvs else row[:8] for u in range(uvs))
                line += b''.join(row[src_uvs * 8 + r * 4:src_uvs * 8 + r * 4 + 4] if r < src_rots else NEUTRAL_ROT
                                 for r in range(rots))
                out += line + b'\0' * (stride - len(line))
        new_offset[i] = placed[key]
        stats['%d -> %d bytes' % (old, stride)] += 1

    changed = sum(n for k, n in stats.items() if k.split()[0] != k.split()[2])
    print('%s: %d layered surfaces, %d need another row size' % (args.map, len(layered), changed))
    for key, count in sorted(stats.items()):
        print('  %5d x %s' % (count, key))
    for key, count in problems.most_common(12):
        print('  PROBLEM %d x %s' % (count, key))
    if args.check:
        return 1 if changed or problems else 0
    if problems:
        return 1
    if not changed:
        return 0

    data = bytearray(world.data)
    for i, offset in new_offset.items():
        struct.pack_into('<I', data, world.surfaces + i * SURFACE, offset)
    head = world.entries[0][0]
    fields = [o for o in range(gfxmap.O_DRAW, gfxmap.O_MODELCOUNT, 4) if struct.unpack_from('<I', data, head + o)[0] == size]
    if len(fields) != 1:
        print('  vertexLayerDataSize not found (%s)' % fields)
        return 1
    struct.pack_into('<I', data, head + fields[0], len(out))
    # array record: tag, present flag, u32 count, data
    struct.pack_into('<I', data, start - 4, len(out))
    data[start:start + size] = out
    with open(path, 'wb') as handle:
        handle.write(data)
    print('  layer data %d -> %d bytes' % (size, len(out)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
