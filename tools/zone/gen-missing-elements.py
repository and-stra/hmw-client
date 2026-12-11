"""Generate the missing elemental camo materials (PT-FIX-3 item 2) into mwx_weapons, with their
techset state/constantbuffer files (same recipe as tools\\zone\\gen-elemental-camos.py).

The 5 parts whose *_camo exists but whose _<element> variants do not: h2_m1014 stock/handguard/
ironsight, h2_bolo_knife, weapon_honeybadger_360. The ACR element material is the template; the
gun's own texture slots come from the part's *_camo material.
"""
import io, json, os, shutil, sys

GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
TEMPLATE = r'F:\hmw-workspace\work\dump\hmw_ar1'
TEMPLATE_NAME = 'm/mtl_h2_acr_body_%s'
ELEMENTS = ['ice', 'lava', 'storm', 'water', 'fire', 'gas', 'doomsday', 'toxic_waste']
GUN_SLOTS = {2695565377, 1507003663, 887934131, 1610742065, 3135443286, 3447584578}
OUT = r'F:\hmw-workspace\work\dump\mwx_camos'

BASES = [
    os.path.join(GAME, 'zonetool', 'mwx_mw2_rifles', 'materials', 'mtl_h2_m1014_stock_camo.json'),
    os.path.join(GAME, 'zonetool', 'mwx_mw2_rifles', 'materials', 'mtl_h2_m1014_handguard_camo.json'),
    os.path.join(GAME, 'zonetool', 'mwx_mw2_rifles', 'materials', 'mtl_h2_m1014_ironsight_camo.json'),
    os.path.join(GAME, 'zonetool', 'mwx_mw2_rifles', 'materials', 'mtl_h2_bolo_knife_camo.json'),
    os.path.join(GAME, 'zonetool', 'hmw_weapons', 'materials', 'm', 'mtl_weapon_honeybadger_360_camo.json'),
]


def load(p):
    return json.load(io.open(p, 'r', encoding='utf-8'))


def element_material(source, template, name):
    out = dict(template)
    out['name'] = name
    for key in ('gameFlags', 'sortKey', 'surfaceTypeBits', 'cameraRegion', 'materialType'):
        out[key] = source[key]
    gun = {t['typeHash']: t for t in source['textureTable'] if t['typeHash'] in GUN_SLOTS}
    table = []
    for t in template['textureTable']:
        table.append(dict(gun[t['typeHash']]) if t['typeHash'] in gun else dict(t))
    out['textureTable'] = table
    return out


def main():
    write = '--write' in sys.argv
    templates = {e: load(os.path.join(TEMPLATE, 'materials', TEMPLATE_NAME % e + '.json')) for e in ELEMENTS}
    techset = templates['ice']['techniqueSet->name']
    count = 0
    for base_path in BASES:
        if not os.path.isfile(base_path):
            print('MISSING BASE', base_path)
            continue
        source = load(base_path)
        name = source['name']
        if not name.endswith('_camo'):
            continue
        stem = name[:-len('_camo')]
        for e in ELEMENTS:
            m = element_material(source, templates[e], '%s_%s' % (stem, e))
            count += 1
            if not write:
                continue
            path = os.path.join(OUT, 'materials', m['name'].replace('/', os.sep) + '.json')
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with io.open(path, 'w', encoding='utf-8', newline='\n') as f:
                json.dump(m, f, indent=4)
                f.write('\n')
            src_name = TEMPLATE_NAME % e
            for kind, exts in (('state', ('statebits', 'statebitsmap', 'stateinfo')), ('constantbuffer', ('cbi', 'cbt'))):
                for ext in exts:
                    src = os.path.join(TEMPLATE, 'techsets', kind, techset, src_name.replace('/', os.sep) + '.' + ext)
                    dst = os.path.join(OUT, 'techsets', kind, techset, m['name'].replace('/', os.sep) + '.' + ext)
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copyfile(src, dst)
    print('%d material(s) %s' % (count, 'written' if write else '(dry run)'))


if __name__ == '__main__':
    main()
