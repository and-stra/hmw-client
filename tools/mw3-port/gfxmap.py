"""Read a dumped H1 .gfxmap (x64-zt v1 dump format) and print what the ported world carries.

The dump is written by assetmanager::dumper (src/core/io/assetmanager.hpp) and read back by
gfx_world::parse (src/games/h1/assets/gfxworld.cpp): a tagged stream, not the raw struct.
Every read (array, string, asset) appends one entry to a global table; a repeated read is
written as DUMP_TYPE_OFFSET with (entry index, element index) into that table. This script
replays the walk in the same order up to the surface table, which is all the checks here need.

usage:
    python gfxmap.py <map.gfxmap>                      # surfaces, lights, lightmap indices
    python gfxmap.py <map.gfxmap> --brushes            # brush model bounds (*N of the ents)
    python gfxmap.py <map.gfxmap> --brush 31 --point 2338 -271 -481.875
"""
import argparse
import io
import json
import struct
import sys

# struct sizes, src/games/h1/structs.hpp
GFXWORLD = 0xB30
SKY = 56
CPLANE = 20
CELLTREECOUNT = 4
CELLTREE = 8
AABBTREE = 48
CELL = 56
PORTAL = 80
PORTALGROUP = 24
PORTALGROUPINFO = 4
VEC4 = 16
REFLPROBE = 32
REFLVOLUME = 16
RAWTEXTURE = 32
REFLREFORIGIN = 12
REFLREF = 1
LIGHTMAPARRAY = 16
WORLDVERTEX = 44
DISPLACEMENT = 16
LIGHTGRIDENTRY = 8
LIGHTGRIDCOLORS = 336
BRUSHMODEL = 96
MATERIALMEMORY = 16
SCENEDYNMODEL = 6
SCENEDYNBRUSH = 4
SHADOWGEOM = 24
LIGHTREGION = 16
LIGHTREGIONHULL = 88
LIGHTREGIONAXIS = 20
SURFACE = 40

# GfxWorld offsets
O_SURFACECOUNT = 28
O_SKYCOUNT = 32
O_PORTALGROUPCOUNT = 48
O_LASTSUN = 52
O_LIGHTCOUNT = 56
O_LIGHTENVCOUNT = 60
O_CELLCOUNT = 96
O_PORTALDISTANCECOUNT = 160
O_DRAW = 176
O_REFLPROBECOUNT = O_DRAW + 0
O_REFLREFCOUNT = O_DRAW + 32
O_LIGHTMAPCOUNT = O_DRAW + 56
O_MODELCOUNT = 1512
O_MATERIALMEMORYCOUNT = 1580
O_DPVS = 1864
O_SMODELCOUNT = O_DPVS + 0
O_STATICSURFACECOUNT = O_DPVS + 8

T_ARRAY, T_OFFSET, T_STRING, T_ASSET = 8, 9, 6, 7


class GfxMap:
    def __init__(self, path):
        self.data = open(path, 'rb').read()
        self.pos = 0
        self.entries = []  # (data offset, element size, count)

    def u8(self):
        v = self.data[self.pos]
        self.pos += 1
        return v

    def u16(self):
        v = struct.unpack_from('<H', self.data, self.pos)[0]
        self.pos += 2
        return v

    def u32(self):
        v = struct.unpack_from('<I', self.data, self.pos)[0]
        self.pos += 4
        return v

    def string(self):
        kind = self.u8()
        if kind == T_STRING:
            if self.u8() == 0:
                return None
            end = self.data.index(b'\0', self.pos)
            text = self.data[self.pos:end].decode('utf-8', 'replace')
            self.pos = end + 1
            self.entries.append((None, 1, 0, text))
            return text
        if kind == T_OFFSET:
            index = self.u32()
            self.u32()
            return self.entries[index][3]
        raise ValueError('string tag %d at %#x' % (kind, self.pos))

    def asset(self):
        kind = self.u8()
        if kind == T_ASSET:
            if self.u8() == 0:
                return None
            end = self.data.index(b'\0', self.pos)
            name = self.data[self.pos:end].decode('utf-8', 'replace')
            self.pos = end + 1
            self.entries.append((None, 1, 0, name))
            return name
        if kind == T_OFFSET:
            index = self.u32()
            self.u32()
            return self.entries[index][3]
        raise ValueError('asset tag %d at %#x' % (kind, self.pos))

    def array(self, elem_size):
        """Returns the file offset of the array data (or None); the count lands in self.count."""
        kind = self.u8()
        self.count = 0
        if kind == T_ARRAY:
            if self.u8() == 0:
                return None
            count = self.u32()
            if count == 0:
                return None
            start = self.pos
            self.pos += count * elem_size
            self.entries.append((start, elem_size, count, None))
            self.count = count
            return start
        if kind == T_OFFSET:
            index = self.u32()
            array_index = self.u32()
            start, elem, count, _value = self.entries[index]
            if start is None:
                raise ValueError('offset into a non-data entry %d' % index)
            self.count = count - array_index
            return start + array_index * elem
        raise ValueError('array tag %d at %#x' % (kind, self.pos))

    def struct_at(self, offset, fmt, count=1):
        return struct.unpack_from(fmt, self.data, offset)

    def walk(self):
        """Replays gfx_world::parse up to the surface table."""
        head = self.array(GFXWORLD)  # read_single<GfxWorld>
        world = self.struct_at(head, '<%dI' % (GFXWORLD // 4))
        self.world = world
        self.string()  # name
        self.string()  # baseName

        sky_count = world[O_SKYCOUNT // 4]
        self.array(SKY)
        for i in range(sky_count):
            self.array(4)  # skyStartSurfs
            self.asset()   # skyImage

        self.array(CPLANE)
        self.array(2)  # dpvsPlanes.nodes
        self.array(4)  # sceneEntCellBits

        cell_count = world[O_CELLCOUNT // 4]
        counts = self.array(CELLTREECOUNT)
        self.array(CELLTREE)
        for i in range(cell_count):
            tree_count = self.struct_at(counts + i * CELLTREECOUNT, '<i')[0] if counts else 0
            self.array(AABBTREE)
            for j in range(tree_count):
                self.array(2)  # aabbTree[j].smodelIndexes

        cells = self.array(CELL)
        for i in range(cell_count):
            portal_count = self.u16_at(cells + i * CELL + 24) if cells else 0
            self.array(PORTAL)
            for j in range(portal_count):
                self.array(12)  # vertices float[3]
            self.array(1)  # reflectionProbes
            self.array(1)  # reflectionProbeReferences

        portal_group_count = world[O_PORTALGROUPCOUNT // 4]
        groups = self.array(PORTALGROUP)
        for i in range(portal_group_count if groups else 0):
            if self.struct_at(groups + i * PORTALGROUP, '<Q')[0] != 0:
                self.string()
            self.array(PORTALGROUPINFO)

        self.array(VEC4)  # portalDistanceAnchorsAndCloseDistSquared

        refl_probe_count = world[O_REFLPROBECOUNT // 4]
        self.array(8)
        for i in range(refl_probe_count):
            self.asset()
        probe_origins = self.array(REFLPROBE)
        for i in range(refl_probe_count if probe_origins else 0):
            volume_count = self.struct_at(probe_origins + i * REFLPROBE + 24, '<I')[0]
            volumes = self.array(REFLVOLUME)
            for j in range(volume_count if volumes else 0):
                self.array(2)  # probeVolumePlanes

        self.array(RAWTEXTURE)  # reflectionProbeTextures

        refl_ref_count = world[O_REFLREFCOUNT // 4]
        self.array(REFLREFORIGIN)
        for i in range(refl_ref_count):
            pass
        self.array(REFLREF)
        for i in range(refl_ref_count):
            pass

        lightmap_count = world[O_LIGHTMAPCOUNT // 4]
        self.array(LIGHTMAPARRAY)
        for i in range(lightmap_count):
            self.asset()
            self.asset()

        self.array(RAWTEXTURE)  # lightmapPrimaryTextures
        self.array(RAWTEXTURE)  # lightmapSecondaryTextures
        self.asset()            # lightmapOverridePrimary
        self.asset()            # lightmapOverrideSecondary

        self.array(WORLDVERTEX)  # draw.vd.vertices
        self.array(1)            # draw.vld.data
        self.array(2)            # draw.indices
        self.array(DISPLACEMENT)  # draw.displacementParms

        self.array(2)   # lightGrid.rowDataStart
        self.array(1)   # lightGrid.rawRowData
        self.array(LIGHTGRIDENTRY)
        self.array(LIGHTGRIDCOLORS)
        self.array(4)   # stageLightingContrastGain
        self.array(4)   # paletteEntryAddress
        self.array(1)   # paletteBitstream
        for i in range(3):
            self.array(4)  # tree[i].p_nodeTable
            self.array(1)  # tree[i].p_leafTable

        self.models = self.array(BRUSHMODEL)
        self.model_count = self.count

        material_memory_count = world[O_MATERIALMEMORYCOUNT // 4]
        self.array(MATERIALMEMORY)
        for i in range(material_memory_count):
            self.asset()

        self.asset()  # sun.spriteMaterial
        self.asset()  # sun.flareMaterial
        self.asset()  # outdoorImage

        self.array(4)  # cellCasterBits
        self.array(4)  # cellHasSunLitSurfsBits
        self.array(SCENEDYNMODEL)
        self.array(SCENEDYNBRUSH)
        self.array(4)  # primaryLightEntityShadowVis
        self.array(4)  # primaryLightDynEntShadowVis[0]
        self.array(4)  # primaryLightDynEntShadowVis[1]
        self.array(2)  # nonSunPrimaryLightForModelDynEnt

        light_count = world[O_LIGHTCOUNT // 4]
        geoms = self.array(SHADOWGEOM)
        if geoms is not None:
            for i in range(light_count):
                self.array(4)
                self.array(2)
        geoms_opt = self.array(SHADOWGEOM)
        if geoms_opt is not None:
            for i in range(light_count):
                self.array(4)
                self.array(2)

        regions = self.array(LIGHTREGION)
        for i in range(light_count):
            hull_count = self.struct_at(regions + i * LIGHTREGION, '<I')[0]
            self.array(LIGHTREGIONHULL)
            for j in range(hull_count):
                self.array(LIGHTREGIONAXIS)

        for i in range(4):
            self.array(4)
        for i in range(27):
            self.array(4)
        for i in range(4):
            self.array(4)
        for i in range(27):
            self.array(4)
        for i in range(4):
            self.array(4)
        for i in range(4):
            self.array(4)

        self.array(4)  # unknownSModelVisData1
        self.array(4)  # unknownSModelVisData2
        self.array(4)  # lodData
        self.array(4)  # tessellationCutoffVisData
        self.array(4)  # sortedSurfIndex
        self.array(36)  # smodelInsts (GfxStaticModelInst)
        self.surfaces = self.array(SURFACE)
        self.surface_array_count = self.count

        # the surface materials and their bounds: the names and the place of each surface
        surface_count = world[O_SURFACECOUNT // 4]
        self.materials = []
        for i in range(surface_count):
            self.materials.append(self.asset())
        self.surface_bounds = self.array(36)  # GfxSurfaceBounds: Bounds midPoint/halfSize + 12

    def u16_at(self, offset):
        return struct.unpack_from('<H', self.data, offset)[0]


def surfaces_report(map_path):
    m = GfxMap(map_path)
    m.walk()
    world = m.world
    static_surfaces = world[O_STATICSURFACECOUNT // 4]
    print('%s: surfaceCount %d, static %d, array %d, lights %d, lightmapCount %d, smodels %d'
          % (map_path.split('\\')[-1], world[O_SURFACECOUNT // 4], static_surfaces,
             m.surface_array_count, world[O_LIGHTCOUNT // 4], world[O_LIGHTMAPCOUNT // 4],
             world[O_SMODELCOUNT // 4]))
    if not m.surfaces:
        print('  no surface table')
        return
    lightmaps = {}
    envs = {}
    flags = {}
    count = m.surface_array_count
    for i in range(count):
        base = m.surfaces + i * SURFACE
        lightmap = m.data[base + 32]
        env = struct.unpack_from('<H', m.data, base + 34)[0]
        flag = m.data[base + 36]
        lightmaps[lightmap] = lightmaps.get(lightmap, 0) + 1
        envs[env] = envs.get(env, 0) + 1
        flags[flag] = flags.get(flag, 0) + 1
    print('  lightmapIndex: ' + ', '.join('%d:%d' % kv for kv in sorted(lightmaps.items())))
    print('  primaryLightEnvIndex: ' + ', '.join('%d:%d' % kv for kv in sorted(envs.items())))
    print('  laf.flags: ' + ', '.join('0x%x:%d' % kv for kv in sorted(flags.items())))


def brush_report(map_path, index, point):
    m = GfxMap(map_path)
    m.walk()
    if not m.models:
        print('no brush model table')
        return
    print('%d brush models' % m.model_count)
    if index is None:
        for i in range(m.model_count):
            base = m.models + i * BRUSHMODEL
            mins = struct.unpack_from('<3f', m.data, base + 56)
            maxs = struct.unpack_from('<3f', m.data, base + 68)
            origin = struct.unpack_from('<3f', m.data, base + 24)
            radius = struct.unpack_from('<f', m.data, base + 80)[0]
            print('*%-4d mins %8.1f %8.1f %8.1f  maxs %8.1f %8.1f %8.1f  origin %8.1f %8.1f %8.1f  r %7.1f'
                  % ((i, ) + mins + maxs + origin + (radius, )))
        return
    base = m.models + index * BRUSHMODEL
    mins = struct.unpack_from('<3f', m.data, base + 56)
    maxs = struct.unpack_from('<3f', m.data, base + 68)
    origin = struct.unpack_from('<3f', m.data, base + 24)
    radius = struct.unpack_from('<f', m.data, base + 80)[0]
    print('*%d mins %s maxs %s origin %s radius %.1f'
          % (index, mins, maxs, origin, radius))
    if point:
        inside = all(mins[k] - 0.1 <= point[k] <= maxs[k] + 0.1 for k in range(3))
        print('  point %s inside: %s' % (point, inside))


def near_report(map_path, point, radius, commap=None):
    """The surfaces around a point: which light each one has (env -> light), its lightmap, flags."""
    m = GfxMap(map_path)
    m.walk()
    types = None
    if commap:
        try:
            d = json.load(io.open(commap, encoding='utf-8'))
            types = [light.get('type', -1) for light in (d.get('primaryLight') or [])]
        except Exception as error:
            print('  (commap not read: %s)' % error)
    names = {0: 'none', 1: 'directional', 2: 'spot', 3: 'omni'}
    world = m.world
    count = min(m.surface_array_count, world[O_SURFACECOUNT // 4])
    rows = []
    for i in range(count):
        base = m.surface_bounds + i * 36
        mid = struct.unpack_from('<3f', m.data, base)
        half = struct.unpack_from('<3f', m.data, base + 12)
        dist = 0.0
        for k in range(3):
            low, high = mid[k] - half[k], mid[k] + half[k]
            if point[k] < low:
                dist += (low - point[k]) ** 2
            elif point[k] > high:
                dist += (point[k] - high) ** 2
        if dist > radius * radius:
            continue
        sbase = m.surfaces + i * SURFACE
        env = struct.unpack_from('<H', m.data, sbase + 34)[0]
        lightmap = m.data[sbase + 32]
        flags = m.data[sbase + 36]
        material = m.materials[i] if i < len(m.materials) else None
        rows.append((dist ** 0.5, i, material, env, lightmap, flags, mid, half))
    rows.sort()
    print('%s: %d surfaces within %.0f units of %s' % (map_path.split('\\')[-1], len(rows), radius, point))
    hist = {}
    for dist, i, material, env, lightmap, flags, mid, half in rows:
        kind = '?'
        if types is not None and env < len(types):
            kind = names.get(types[env], 'type %d' % types[env])
        elif types is not None and env == len(types):
            kind = 'sun sentinel'
        hist[(env, kind)] = hist.get((env, kind), 0) + 1
        print('  %6.1f  surf %5d  env %2d %-11s lightmap %2d flags 0x%x  %s  mid %.0f %.0f %.0f'
              % ((dist, i, env, kind, lightmap, flags, material) + mid))
    print('  env histogram: ' + ', '.join('env %d (%s):%d' % (env, kind, n)
                                         for (env, kind), n in sorted(hist.items())))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('gfxmap')
    ap.add_argument('--brushes', action='store_true')
    ap.add_argument('--brush', type=int)
    ap.add_argument('--point', type=float, nargs=3)
    ap.add_argument('--near', type=float, nargs=3)
    ap.add_argument('--radius', type=float, default=400.0)
    ap.add_argument('--commap')
    args = ap.parse_args()
    if args.near:
        near_report(args.gfxmap, args.near, args.radius, args.commap)
    elif args.brushes or args.brush is not None:
        brush_report(args.gfxmap, args.brush, args.point)
    else:
        surfaces_report(args.gfxmap)


if __name__ == '__main__':
    sys.exit(main())
