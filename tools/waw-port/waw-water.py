"""WaW's water surfaces on H1's own water shader (23 Dec 2026).

A `wc_water` surface carries no lightmap (index 31), so every lightmapped H1 techset (l_sm_*) draws it
black. H1's ocean techset for Shipment is made without one (`nolm`): sky reflection, two scrolling
ripple layers, depth fade. This gives each WaW water material that techset with the tables of the stock
donor material, and puts in what belongs to the map: its own sky for the reflection, WaW's ripple
normal map and WaW's water colour (`waterColor`, written as a small solid image, because `case64blue` is
only WaW's placeholder). The waves are flat: WaW's water sheets have too few vertices to displace.

    python waw-water.py --dump <dump\\mp_waw_x> --paths <GAME\\zonetool_paths> [--write]

Run it before the csv generation (new images) and before check-material-inputs.py.
"""
import argparse
import glob
import json
import os
import shutil
import struct
import sys

TECHSET = 'wc_ocean_nolm_displace_depth_gloss_ssr_detail_flatdn_cltrans_hdr'
DONOR = ('techsets_mp_shipment', 'wc/h1_cargoship_water_shipment')
WATER = ('wc_water', 'wc_water_dynamic')


def materials(folder):
    for path in glob.glob(os.path.join(folder, '**', '*.json'), recursive=True):
        with open(path, encoding='utf-8') as handle:
            yield path, json.load(handle)


def solid_dds(path, rgb):
    """64x64 BC1 with its mips, one colour"""
    r, g, b = (max(0.0, min(1.0, c)) for c in rgb)
    c565 = (int(r * 31 + .5) << 11) | (int(g * 63 + .5) << 5) | int(b * 31 + .5)
    block = struct.pack('<HHI', c565, c565, 0)
    blocks = sum(max(1, (64 >> m) // 4) ** 2 for m in range(7))
    header = struct.pack('<4s7I44x', b'DDS ', 124, 0xA1007, 64, 64, 2048, 0, 7)
    header += struct.pack('<2I4s5I', 32, 4, b'DXT1', 0, 0, 0, 0, 0)
    header += struct.pack('<5I', 0x401008, 0, 0, 0, 0)
    with open(path, 'wb') as handle:
        handle.write(header + block * blocks)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dump', required=True)
    ap.add_argument('--paths', required=True)
    ap.add_argument('--write', action='store_true')
    args = ap.parse_args()

    donor = next((m for _p, m in materials(os.path.join(args.paths, DONOR[0], 'materials')) if m['name'] == DONOR[1]), None)
    if donor is None:
        print('no donor material ' + DONOR[1])
        return 1

    waters, sky = [], None
    for path, material in materials(os.path.join(args.dump, 'materials')):
        og = material.get('techniqueSet->og_name') or ''
        if og in WATER and material.get('techniqueSet->name') != TECHSET:
            waters.append((path, material))
        elif og == 'wc_sky' or material.get('techniqueSet->name', '').startswith('wc_sky'):
            sky = next((t['image'] for t in material['textureTable'] if t['image'].endswith('_ft')), sky)
    if not waters:
        print('no water')
        return 0
    if sky is None:
        print('no sky image for the reflection')
        return 1

    for path, material in waters:
        normal = next((t['image'] for t in material['textureTable'] if t['semantic'] == 5 and not t['image'].startswith('$')), None)
        own = {c['name']: c['literal'] for c in material.get('constantTable') or []}
        colour = (own.get('waterColor') or [.2, .2, .16, 1])[:3]
        if max(colour) - min(colour) > 0.6:
            # `water_dynamic`: 1 0 0. A placeholder WaW never shows, our water would be bright red
            colour = [.17, .19, .17]
        image = 'mwx_' + os.path.basename(material['name'])
        table = []
        for texture in donor['textureTable']:
            entry = dict(texture)
            name = entry['image']
            if name.endswith('_ft'):
                entry['image'] = sky
            elif name == 'ocean_generic_color':
                entry['image'] = image
            elif 'waterripple' in name:
                entry['image'] = normal or '$identitynormalmap'
            table.append(entry)
        constants = []
        for constant in donor['constantTable']:
            entry = dict(constant)
            if entry['name'].startswith('oceanAmplitu'):
                entry['literal'] = [0.0, 0.0] + list(entry['literal'][2:])
            constants.append(entry)
        material['techniqueSet->name'] = TECHSET
        material['textureTable'] = table
        material['constantTable'] = constants
        for key in ('sortKey', 'cameraRegion', 'stateFlags', 'renderFlags'):
            if key in donor:
                material[key] = donor[key]
        print('%s: sky %s, ripples %s, colour %s' % (material['name'], sky, normal, [round(c, 2) for c in colour]))
        if args.write:
            solid_dds(os.path.join(args.dump, 'images', image + '.dds'), colour)
            with open(path, 'w', encoding='utf-8', newline='\n') as handle:
                json.dump(material, handle, indent=4)
            # the build looks the state bits and constant buffers up per techset + material
            group, donor_name = DONOR[1].split('/')
            for kind in ('state', 'constantbuffer'):
                source = os.path.join(args.paths, DONOR[0], 'techsets', kind, TECHSET, group)
                target = os.path.join(args.dump, 'techsets', kind, TECHSET, *material['name'].split('/')[:-1])
                for file in glob.glob(os.path.join(source, donor_name + '.*')):
                    os.makedirs(target, exist_ok=True)
                    shutil.copyfile(file, os.path.join(target, os.path.basename(material['name'])
                                                       + os.path.basename(file)[len(donor_name):]))
    return 0


if __name__ == '__main__':
    sys.exit(main())
