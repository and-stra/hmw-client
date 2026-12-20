"""Live check of the loaded map's static models (GfxWorld.dpvs.smodelDrawInsts).

A draw instance carries firstMtlSkinIndex; the renderer reads
model->materialHandles[lod0.surfIndex + firstMtlSkinIndex]. When the model is missing the engine puts
the default model there (tag_origin, one material) and the read runs past its array: crash 0x14064DF31
(mp_torqued, 18 Dec 2026). Prints every instance whose model is the default or whose material pointers are bad.

    python smodel-check.py [--port 27099] [--all]      (a match must be running on that client)
"""
import argparse
import collections
import json
import struct
import sys
import urllib.request

WORLD = 0x14E973AE0
# instances that already point at the default model in the Advanced Warfare map itself (nothing of ours is missing)
KNOWN = {('mp_torqued', 3252), ('mp_kremlin', 2402)}
DPVS = 1864


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=27099)
    ap.add_argument('--all', action='store_true', help='list every model used, not only the bad ones')
    args = ap.parse_args()

    def read(addr, size):
        out = b''
        while len(out) < size:
            n = min(4096, size - len(out))
            body = json.dumps({'method': 'read_memory', 'params': {'address': addr + len(out), 'size': n}}).encode()
            req = urllib.request.Request('http://127.0.0.1:%d/rpc' % args.port, body,
                                         {'Content-Type': 'application/json'})
            r = json.load(urllib.request.urlopen(req, timeout=20))['result']
            if 'bytes' not in r:
                raise ValueError('%x: %s' % (addr, r.get('error')))
            out += bytes(r['bytes'])
        return out

    def cstr(p):
        try:
            return read(p, 128).split(b'\0')[0].decode('latin1')
        except ValueError:
            return '<bad name %x>' % p

    world = struct.unpack('<Q', read(WORLD, 8))[0]
    if not world:
        sys.exit('no world loaded')
    map_name = cstr(struct.unpack('<Q', read(world, 8))[0]).split('/')[-1].split('.')[0]
    count = struct.unpack('<I', read(world + DPVS, 4))[0]
    insts = struct.unpack('<Q', read(world + DPVS + 680, 8))[0]
    raw = read(insts, count * 80)
    print('map %s: %d static model instances' % (cstr(struct.unpack('<Q', read(world, 8))[0]), count))

    groups = collections.defaultdict(list)
    for i in range(count):
        b = raw[i * 80:i * 80 + 80]
        origin = struct.unpack_from('<3f', b, 0)
        model = struct.unpack_from('<Q', b, 56)[0]
        cull, flags = struct.unpack_from('<2H', b, 64)
        groups[(model, b[78])].append((i, origin, cull, flags))

    models = {}
    bad = 0
    for (model, skin), items in sorted(groups.items()):
        if model not in models:
            m = read(model, 0x2A8)
            name = cstr(struct.unpack_from('<Q', m, 0)[0])
            lods = [(struct.unpack_from('<f', m, 128 + k * 64)[0],) + struct.unpack_from('<2H', m, 132 + k * 64)
                    for k in range(max(0, min(6, m[512])))]
            models[model] = (name, m[10], struct.unpack_from('<Q', m, 120)[0], lods)
        name, numsurfs, mats, lods = models[model]
        why = []
        if name == 'tag_origin' and any((map_name, item[0]) not in KNOWN for item in items):
            why.append('default model')
        first = lods[0][2] if lods else 0
        if first + skin >= numsurfs:
            why.append('material index %d of %d' % (first + skin, numsurfs))
        else:
            try:
                read(struct.unpack('<Q', read(mats + (first + skin) * 8, 8))[0], 8)
            except ValueError:
                why.append('bad material pointer')
        bad += bool(why) * len(items)
        if why or args.all:
            i, o, cull, flags = items[0]
            print('%-40s skin %d x%d surfs %d lods %s  first #%d at %.0f %.0f %.0f cull %d flags %x  %s'
                  % (name, skin, len(items), numsurfs, lods, i, o[0], o[1], o[2], cull, flags, '; '.join(why)))
    print('bad instances: %d' % bad)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
