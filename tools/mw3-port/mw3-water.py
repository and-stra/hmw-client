"""MW3's ocean surfaces on H1's own water shader (25 Dec 2026).

`wc_ocean_*` has no counterpart in the dumper's techset table, so the ocean materials of the MW3 ports
came out on `2d`: a screen-space technique that knows nothing about the world, and the surface shows
whatever texture is bound at that moment (Aground: HMW's camo_cats). Same cure as WaW's water
(waw-water.py): the techset and tables of Shipment's stock water, with the map's own sky, ripple normal
map and water colour (all three sit in the MW3 material already).

    python mw3-water.py --tree <zonetool\\mp_x> --paths <zonetool_paths> [--write]

--write replaces the material file (never in place: the tree may be hard links).
"""
import argparse
import glob
import json
import os
import shutil
import sys

TECHSET = 'wc_ocean_nolm_displace_depth_gloss_ssr_detail_flatdn_cltrans_hdr'
DONOR = ('techsets_mp_shipment', 'wc/h1_cargoship_water_shipment')
SKY, RIPPLE, RIPPLE2, COLOUR = 2100898151, 2289643064, 2360956214, 2695565377


def load(path):
    with open(path, encoding='utf-8') as handle:
        return json.load(handle)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--tree', required=True)
    ap.add_argument('--paths', required=True)
    ap.add_argument('--write', action='store_true')
    args = ap.parse_args()
    donor = load(os.path.join(args.paths, DONOR[0], 'materials', *DONOR[1].split('/')) + '.json')
    done = 0
    for path in glob.glob(os.path.join(args.tree, 'materials', '**', '*.json'), recursive=True):
        material = load(path)
        if not (material.get('techniqueSet->og_name') or '').startswith('wc_ocean') or material['techniqueSet->name'] != '2d':
            continue
        own = {t['typeHash']: t['image'] for t in material['textureTable']}
        missing = [h for h in (SKY, RIPPLE, COLOUR) if not own.get(h)]
        if missing:
            print('%s: no image for %s - skipped' % (material['name'], missing))
            continue
        images = {SKY: own[SKY], RIPPLE: own[RIPPLE], RIPPLE2: own[RIPPLE], COLOUR: own[COLOUR]}
        material['textureTable'] = [dict(t, image=images.get(t['typeHash'], t['image'])) for t in donor['textureTable']]
        # flat: the surface keeps its height, the ripples are in the normal map
        material['constantTable'] = [dict(c, literal=[0.0, 0.0] + c['literal'][2:]) if c['name'] == 'oceanAmplitu' else c
                                     for c in donor['constantTable']]
        material['techniqueSet->name'] = TECHSET
        for key in ('sortKey', 'cameraRegion', 'stateFlags', 'renderFlags', 'materialType'):
            if key in donor:
                material[key] = donor[key]
        print('%s: %s' % (material['name'], images))
        done += 1
        if not args.write:
            continue
        temp = path + '.new'
        with open(temp, 'w', encoding='utf-8', newline='\n') as handle:
            json.dump(material, handle, indent=4)
        os.replace(temp, path)
        # the build looks the state bits and constant buffers up per techset + material
        group, donor_name = DONOR[1].split('/')
        base = os.path.basename(material['name'])
        for kind in ('state', 'constantbuffer'):
            source = os.path.join(args.paths, DONOR[0], 'techsets', kind, TECHSET, group)
            target = os.path.join(args.tree, 'techsets', kind, TECHSET, group)
            os.makedirs(target, exist_ok=True)
            for file in glob.glob(os.path.join(source, donor_name + '.*')):
                shutil.copyfile(file, os.path.join(target, base + os.path.basename(file)[len(donor_name):]))
    print('%d ocean material(s)' % done)
    return 0


if __name__ == '__main__':
    sys.exit(main())
