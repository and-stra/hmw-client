"""Ground decals of a port must not use a *_cltrans techset (the pitch-black shade, 25 Dec 2026).

IW5's blended ground layers (wc_l_sm_b0c0..., the `_dec` materials: dirt, clay, sand over the base
ground) were mapped to H1's `wc_l_sm_ndw_b0c0..._cltrans`, the TRANSPARENT pass (sortKey 31,
cameraRegion 3). That pass gets no indirect light on a world surface, so every part of such a layer
that lies in shade is black: Gulch's path, cliff holes and barn floor, Lookout's rocks.
H1's own maps draw these layers as decals: `wc_l_sm_ndw_b0c0..._nfwpf_frt_aat`, sortKey 2,
cameraRegion 2. Only the depth-blended ones are changed (stateFlags 49); water and cobwebs
(stateFlags 48, `_ua`, `lmpb`) stay transparent.

    python fix-ground-decals.py --dump <GAME\\zonetool\\mp_x> [--check]

Idempotent. Run after fix-materials.py, before the zone build.
"""
import argparse
import glob
import json
import os
import sys


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dump', required=True)
    ap.add_argument('--check', action='store_true', help='report only, exit 1 when a material needs it')
    args = ap.parse_args()
    changed = []
    for path in sorted(glob.glob(os.path.join(args.dump, 'materials', 'wc', '*.json'))):
        with open(path, encoding='utf-8') as handle:
            data = json.load(handle)
        techset = data.get('techniqueSet->name') or ''
        if not (techset.startswith('wc_l_sm_ndw_b0c0') and techset.endswith('_cltrans') and data.get('stateFlags') == 49):
            continue
        changed.append(data['name'])
        if args.check:
            continue
        data['techniqueSet->name'] = techset[:-len('_cltrans')] + '_nfwpf_frt_aat'
        data['sortKey'] = 2
        data['cameraRegion'] = 2
        with open(path, 'w', encoding='utf-8') as handle:
            json.dump(data, handle, indent=4)
    print('%s: %d ground decal material(s) %s' % (os.path.basename(args.dump.rstrip('/\\')), len(changed),
                                                'need the decal pass' if args.check else 'moved to the decal pass'))
    return 1 if args.check and changed else 0


if __name__ == '__main__':
    sys.exit(main())
