"""Live check of every loaded material: does its texture table hold each texture its shaders ask for?

The renderer (0x1406ADAD0) searches material->textureTable for the argument's name hash WITHOUT an end check. A
material whose technique wants a hash it does not have runs past its table and crashes when drawn: 0x1406B33F4.
18 Dec 2026: m/mtl_h2_mg_sentry_minigun_ammo_decal_base_obj_red (sentry held at a bad spot), on any map.

    python material-check.py [--port 27099] [--out file.tsv]   (best in a match: the map zone is loaded too)
"""
import argparse
import collections
import json
import struct
import sys
import urllib.request

PAGE = 4096
MAT = 0x250


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=27099)
    ap.add_argument('--out', default='')
    ap.add_argument('--debug', action='store_true')
    args = ap.parse_args()
    pages = {}

    def rpc(method, params):
        body = json.dumps({'method': method, 'params': params}).encode()
        req = urllib.request.Request('http://127.0.0.1:%d/rpc' % args.port, body, {'Content-Type': 'application/json'})
        return json.load(urllib.request.urlopen(req, timeout=30)).get('result') or {}

    def page(n):
        if n not in pages:
            r = rpc('read_memory', {'address': n * PAGE, 'size': PAGE})
            pages[n] = bytes(r['bytes']) if 'bytes' in r else None
        return pages[n]

    def read(addr, size):
        out = b''
        while size > 0:
            p = page(addr // PAGE)
            if p is None:
                raise ValueError('%x' % addr)
            part = p[addr % PAGE:addr % PAGE + size]
            out += part
            addr += len(part)
            size -= len(part)
        return out

    def cstr(addr):
        s = read(addr, 8)
        while b'\0' not in s and len(s) < 256:
            s += read(addr + len(s), 8)
        return s.split(b'\0')[0].decode('latin1')

    techniques = {}

    def technique(addr):
        """name + set of material texture/sampler hashes over all passes"""
        if addr not in techniques:
            name, _flags, passes = struct.unpack('<QHH', read(addr, 12))
            want = set()
            for i in range(passes):
                p = read(addr + 16 + i * 72, 72)
                count = p[41] + p[42] + p[43]
                ptr = struct.unpack_from('<Q', p, 64)[0]
                if count and ptr:
                    a = read(ptr, count * 16)
                    for k in range(count):
                        if a[k * 16] in (5, 6):
                            want.add(struct.unpack_from('<I', a, k * 16 + 8)[0])
            techniques[addr] = (cstr(name), want)
        return techniques[addr]

    pool = None
    for t in range(6, 16):
        r = rpc('asset_pool', {'type': t})
        if r.get('elem_size') == MAT:
            pool = r
            break
    if not pool:
        sys.exit('material pool not found')

    sets = {}
    rows = []
    checked = 0
    unread = 0
    for i in range(pool['size']):
        base = pool['pool'] + 8 + i * MAT   # the pool starts with its free-list head
        try:
            m = read(base, MAT)
            tc, tech, textures = m[0x120], struct.unpack_from('<Q', m, 0x128)[0], struct.unpack_from('<Q', m, 0x130)[0]
            if not tech:
                continue
            name = cstr(struct.unpack_from('<Q', m, 0)[0])
            if not name or not name.isprintable():
                continue
            if tech not in sets:
                raw = read(tech, 0x790)
                sets[tech] = (cstr(struct.unpack_from('<Q', raw, 0)[0]), struct.unpack_from('<240Q', raw, 16))
            set_name, techs = sets[tech]
            have = {struct.unpack_from('<I', read(textures + k * 16, 4))[0] for k in range(tc)} if tc else set()
            checked += 1
            missing = collections.defaultdict(list)
            for k in range(240):
                if techs[k] and m[0x30 + k] != 0xFF:
                    tn, want = technique(techs[k])
                    for h in want - have:
                        missing[h].append(k)
            for h, ks in missing.items():
                rows.append((name, set_name, tc, '0x%08X' % h, len(ks), ks[0]))
        except (ValueError, struct.error, UnicodeDecodeError) as e:
            if args.debug and unread < 5: print(i, hex(base), repr(e))
            unread += 1
    print('materials checked: %d, unreadable/free slots: %d, with missing textures: %d'
          % (checked, unread, len({r[0] for r in rows})))
    lines = ['material\ttechset\ttextures\tmissing hash\ttechniques\tfirst technique'] + ['\t'.join(map(str, r)) for r in sorted(rows)]
    if args.out:
        open(args.out, 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
    print('\n'.join(lines[:60]))
    return 1 if rows else 0


if __name__ == '__main__':
    sys.exit(main())
