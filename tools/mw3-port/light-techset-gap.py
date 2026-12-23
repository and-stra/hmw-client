"""Which ported surfaces have a primary light that their techset cannot draw (DAY6-MODES item 1).

The WaW work proved the mechanism on mp_waw_bgate (handoff\\DONE-DAY2-LIGHT.md): a surface whose
primary light is a spot draws black when its techset has no TECHNIQUE_LIT_SPOT, and the same holds
for an omni light without TECHNIQUE_LIT_OMNI. The MW3 ports use the family with both for most world
materials, but donor variants differ, so the check has to run on the real port data:

  surface (GAME\\zonetool\\<map>\\...gfxmap)   -> material, laf.primaryLightEnvIndex
  com_map (<map>.commap.json)                 -> the light type behind each env (env i = light i)
  materials (<map>\\materials\\**\\*.json)        -> the techset the material names
  dumped_techsets (zonetool_paths\\*\\dumped_techsets, <map>\\dumped_techsets)
                                             -> does that techset have LIT_SPOT / LIT_OMNI

usage: python light-techset-gap.py <map> [<map> ...]        (names under GAME\\zonetool)
       python light-techset-gap.py --all                   (every port map in that folder)
       python light-techset-gap.py <map> --positions       (print every flagged surface)
"""
import glob
import io
import json
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gfxmap as G  # noqa: E402

GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
ZONETOOL = os.path.join(GAME, 'zonetool')
PATHS = os.path.join(GAME, 'zonetool_paths')
LIGHT = {0: 'none', 1: 'directional', 2: 'spot', 3: 'omni'}
NEED = {2: 'TECHNIQUE_LIT_SPOT', 3: 'TECHNIQUE_LIT_OMNI'}


def load_json(path):
    try:
        return json.load(io.open(path, encoding='utf-8-sig', errors='replace'))
    except Exception:
        return None


CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'techset-cache.json')


def shared_table():
    """The shared zonetool_paths trees, parsed once and kept in techset-cache.json (the trees do not
    change between runs; delete the cache after a techset dump)."""
    if os.path.exists(CACHE):
        try:
            return json.load(io.open(CACHE, encoding='utf-8'))
        except Exception:
            pass
    cache = {}
    for root in sorted(glob.glob(os.path.join(PATHS, '*', 'dumped_techsets'))):
        tree = os.path.basename(os.path.dirname(root))
        for name in sorted(os.listdir(root)):
            if not name.endswith('.techset.json'):
                continue
            tech = load_json(os.path.join(root, name))
            if not tech:
                continue
            techniques = tech.get('techniques') or {}
            cache.setdefault(name[:-len('.techset.json')], []).append(
                [tree, bool(techniques.get('TECHNIQUE_LIT_SPOT')),
                 bool(techniques.get('TECHNIQUE_LIT_OMNI'))])
    with io.open(CACHE, 'w', encoding='utf-8') as fh:
        json.dump(cache, fh)
    return cache


def techset_table(map_dir, cache=None):
    """techset name -> list of (tree, LIT_SPOT, LIT_OMNI) in the build's search order.

    x64zt's search paths are `zonetool\\<map>\\`, `zonetool\\`, then every folder of
    `zonetool_paths` in directory order (filesystem.cpp: set_fastfile + load_extra_search_paths), so
    the first tree that holds a name is the copy that reaches the built zone."""
    if cache is None:
        cache = shared_table()
    table = dict(cache)
    own = os.path.join(map_dir, 'dumped_techsets')
    if os.path.isdir(own):
        tree = os.path.basename(os.path.dirname(own))
        for name in sorted(os.listdir(own)):
            if not name.endswith('.techset.json'):
                continue
            tech = load_json(os.path.join(own, name))
            if not tech:
                continue
            techniques = tech.get('techniques') or {}
            key = name[:-len('.techset.json')]
            table[key] = [[tree, bool(techniques.get('TECHNIQUE_LIT_SPOT')),
                           bool(techniques.get('TECHNIQUE_LIT_OMNI'))]] + cache.get(key, [])
    return table


def material_techsets(map_dir, wanted):
    """material name (as the gfxmap writes it, e.g. wc/afr_rock_01) -> techset name.

    Only the materials the surfaces name are read: a port tree has thousands of material JSONs and
    parsing them all dominated the run time (DAY6-MODES)."""
    root = os.path.join(map_dir, 'materials')
    out = {}
    for name in wanted:
        if not name:
            continue
        path = os.path.join(root, name.replace('/', os.sep) + '.json')
        doc = load_json(path)
        if doc:
            out[name] = doc.get('techniqueSet->name') or ''
    return out


def light_types(map_dir):
    hits = glob.glob(os.path.join(map_dir, 'maps', 'mp', '*.commap.json'))
    if not hits:
        return None
    doc = load_json(hits[0]) or {}
    return [light.get('type', -1) for light in (doc.get('primaryLight') or [])]


def scan(map_name, positions=False, cache=None):
    map_dir = os.path.join(ZONETOOL, map_name)
    gfx = glob.glob(os.path.join(map_dir, 'maps', 'mp', '*.gfxmap'))
    if not gfx:
        print('%s: no gfxmap' % map_name)
        return
    types = light_types(map_dir)
    if types is None:
        print('%s: no com_map, skipped' % map_name)
        return
    techsets = techset_table(map_dir, cache)

    world = G.GfxMap(gfx[0])
    world.walk()
    count = min(world.surface_array_count, world.world[G.O_SURFACECOUNT // 4])

    # first pass: which materials does a spot/omni-lit surface name? (only those are read)
    wanted = set()
    for i in range(count):
        base = world.surfaces + i * G.SURFACE
        env = struct.unpack_from('<H', world.data, base + 34)[0]
        if env < len(types) and types[env] in NEED and i < len(world.materials):
            wanted.add(world.materials[i])
    materials = material_techsets(map_dir, sorted(wanted))

    flagged = {}
    unresolved = 0
    for i in range(count):
        base = world.surfaces + i * G.SURFACE
        env = struct.unpack_from('<H', world.data, base + 34)[0]
        if env >= len(types):
            continue
        kind = types[env]
        if kind not in NEED:
            continue
        material = world.materials[i] if i < len(world.materials) else None
        techset = materials.get(material)
        if not techset:
            unresolved += 1
            continue
        variants = techsets.get(techset)
        if not variants:
            flagged.setdefault((techset, 'no techset json', kind), []).append((material, i, None))
            continue
        slot = 1 if kind == 2 else 2
        winner = variants[0]
        if winner[slot]:
            continue
        others = [v[0] for v in variants[1:] if v[slot]]
        note = 'first %s; %d later tree(s) have it' % (winner[0], len(others)) if others else \
               'no tree has it (%d)' % len(variants)
        bbase = world.surface_bounds + i * 36
        mid = struct.unpack_from('<3f', world.data, bbase) if world.surface_bounds else None
        flagged.setdefault((techset, note, kind), []).append((material, i, mid))

    total = sum(len(v) for v in flagged.values())
    print('%s: %d surfaces, %d with a light their techset cannot draw%s'
          % (map_name, count, total, '' if not unresolved else ', %d material(s) not in the map tree' % unresolved))
    for (techset, trees, kind), rows in sorted(flagged.items(), key=lambda kv: -len(kv[1])):
        print('   %5d  %-11s %-52s missing in %s  (%d material(s): %s)'
              % (len(rows), LIGHT[kind], techset, trees, len({r[0] for r in rows}),
                 ' '.join(sorted({r[0] for r in rows})[:4])))
        if positions:
            for material, index, mid in rows:
                where = 'no bounds' if mid is None else '%.0f %.0f %.0f' % mid
                print('           surf %5d %-40s %s' % (index, material, where))
    return total


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    positions = '--positions' in sys.argv
    if '--all' in sys.argv:
        args = sorted(n for n in os.listdir(ZONETOOL) if os.path.isdir(os.path.join(ZONETOOL, n))
                      and glob.glob(os.path.join(ZONETOOL, n, 'maps', 'mp', '*.gfxmap')))
    if not args:
        print(__doc__)
        return 2
    for name in args:
        scan(name, positions)
    return 0


if __name__ == '__main__':
    sys.exit(main())
