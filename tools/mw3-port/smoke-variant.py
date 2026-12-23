"""Offshore smoke test variant (DAY6-MODES item 4): the two JSON edits, written into a scratch tree.

Two candidates from the DAY4 analysis, both measurable offline:
  1. cull radius: mp_rn_distantsmoke and mp_rn_mist have elemMaxRadius 0 (the source's own zero), so
     the effect's bounds are a point and the frustum test pops it - the "flickers far while moving".
     The sprite sizes in the effect give the radius: distantsmoke 1765.8, mist 800.0 (sum of the
     widest sample's width and height), and the stock H1 smoke effects sit at 1500-2182
     (battlefield_smokebank_s 2182, hallway_smoke_light 1500, smoldering_smk_thin_black 1604).
     Set elemMaxRadius and the element's spawnFrustumCullRadius to the sprite size.
  2. soft-particle feather: gfx_fog_wisp_afm_z3_nofog carries featherParms (1/3, 3) - a 3-unit fade
     where stock gfx_mist uses (0.025, 40). Set (0.025, 40) on both fog wisp materials.

usage: python smoke-variant.py [--write]      writes into work\\day6-smoke\\tree
"""
import io
import json
import os
import sys

MAP_TREE = r'F:\games\Call of Duty Modern Warfare Remastered\zonetool\mp_roughneck'
OUT = r'F:\hmw-workspace\work\day6-smoke\tree'
RADIUS = {'mp_rn_distantsmoke': 1766.0, 'mp_rn_mist': 800.0}
FEATHER = (0.025, 40.0)
MATERIALS = ('gfx_fog_wisp_afm_z3_nofog', 'gfx_fog1_wisp_afm_z3_nofog')


def read(path):
    return json.load(io.open(path, encoding='utf-8-sig'))


def write(path, doc):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with io.open(path, 'w', encoding='utf-8', newline='\n') as fh:
        json.dump(doc, fh, indent=4)
        fh.write('\n')


def main():
    if '--write' not in sys.argv:
        print(__doc__)
    for name, radius in RADIUS.items():
        src = os.path.join(MAP_TREE, 'effects', 'maps', 'mp_roughneck', name + '.json')
        doc = read(src)
        before = (doc.get('elemMaxRadius'), [e.get('spawnFrustumCullRadius') for e in doc['elems']])
        doc['elemMaxRadius'] = radius
        for elem in doc['elems']:
            if not elem.get('spawnFrustumCullRadius'):
                elem['spawnFrustumCullRadius'] = radius
        print('%-20s elemMaxRadius %s -> %s, cull %s -> %s'
              % (name, before[0], doc['elemMaxRadius'], before[1],
                 [e.get('spawnFrustumCullRadius') for e in doc['elems']]))
        if '--write' in sys.argv:
            write(os.path.join(OUT, 'effects', 'maps', 'mp_roughneck', name + '.json'), doc)

    for name in MATERIALS:
        src = os.path.join(MAP_TREE, 'materials', name + '.json')
        if not os.path.exists(src):
            print('%s: no material' % name)
            continue
        doc = read(src)
        before = None
        for const in doc.get('constantTable') or []:
            if const.get('name') == 'featherParms':
                before = const.get('literal')
                const['literal'] = [FEATHER[0], FEATHER[1], 0.0, 0.0]
        print('%-34s techset %-32s featherParms %s -> %s'
              % (name, doc.get('techniqueSet->name'), before, list(FEATHER) + [0.0, 0.0]))
        if '--write' in sys.argv:
            write(os.path.join(OUT, 'materials', name + '.json'), doc)
    if '--write' in sys.argv:
        print('wrote %s' % OUT)
    return 0


if __name__ == '__main__':
    sys.exit(main())
