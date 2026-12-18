"""Live check for images that are only a 1x1 stand-in: they draw as a red or flat square.

x64zt writes such an image when a material of the zone names it but the zone source has no pixels. Our zones load
before the one with the real image, so the stand-in wins. 18 Dec 2026: the SAS emblem was a red square on three maps,
plus 15 water, flare and rain images (fixed in tools\\zone\\stage-fx-images.py).

Prints the images grouped by their zone's memory block. Stock and HMW zones have a few of their own ($white, the
h1_depot_* images); look for names that mwx_* zones use.

    python image-check.py [--port 27099]   (a match should be running on that client)
"""
import argparse
import collections
import concurrent.futures
import json
import struct
import sys
import urllib.request

IMAGE = 16  # asset type
SIZE = 104


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=27099)
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')

    def rpc(method, params):
        body = json.dumps({'method': method, 'params': params}).encode()
        req = urllib.request.Request('http://127.0.0.1:%d/rpc' % args.port, body, {'Content-Type': 'application/json'})
        return json.load(urllib.request.urlopen(req, timeout=30)).get('result') or {}

    def read(addr, size):
        return bytes(rpc('read_memory', {'address': addr, 'size': size}).get('bytes') or b'')

    def name(addr):
        return read(addr, 64).split(b'\0')[0].decode('latin1') if 0x10000 < addr < 0x7FFFFFFFFFFF else ''

    info = rpc('asset_pool', {'type': IMAGE})
    start, total = info['pool'] + 8, info['size'] * SIZE  # the pool starts with its free-list head
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        raw = b''.join(p.ljust(n, b'\0') for p, n in pool.map(
            lambda o: (read(start + o, min(4096, total - o)), min(4096, total - o)), range(0, total, 4096)))
        found = []
        for i in range(info['size']):
            e = raw[i * SIZE:(i + 1) * SIZE]
            # 4 bytes of pixels, 1x1; a streamed image that is not loaded yet has 0 bytes
            if struct.unpack_from('<I', e, 36)[0] == 4 and struct.unpack_from('<2H', e, 44) == (1, 1):
                found.append((struct.unpack_from('<Q', e, 56)[0], struct.unpack_from('<Q', e, 96)[0]))
        names = list(pool.map(lambda f: name(f[1]), found))
    groups = collections.defaultdict(list)
    for (zone, _), n in zip(found, names):
        groups[zone].append(n)
    for zone, items in sorted(groups.items()):
        print('%x (%d): %s' % (zone, len(items), ' '.join(sorted(items))))
    return 0


if __name__ == '__main__':
    sys.exit(main())
