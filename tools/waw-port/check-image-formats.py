"""Every image format a WaW port ships against the formats stock H1 zones use (WAW-PILOT-1-20 item 5).

The lightmaps were the first silent format mismatch (H1 builds those textures with fixed formats);
this lists all of them so no other one is left. Reads the x64-zt `.h1Image` header
(GfxImage: imageFormat 24, dataLen1 40, width 48, height 50, depth 52, numElements 54, levelCount 56,
streamed 57) and the staged `.dds`/`.iwi` files of every map, and compares the set with the stock
H1 zone dumps in `GAME\\zonetool_paths`.

    python tools\\waw-port\\check-image-formats.py [--root <pipeline>] [--stock <zonetool_paths>]
"""
import argparse
import collections
import io
import os
import struct
import sys

DXGI = {2: 'R32G32B32A32_FLOAT', 10: 'R16G16B16A16_FLOAT', 28: 'R8G8B8A8_UNORM',
        29: 'R8G8B8A8_UNORM_SRGB', 49: 'R8G8_UNORM', 61: 'R8_UNORM', 70: 'BC1_UNORM',
        71: 'BC1_UNORM_SRGB', 72: 'BC2_UNORM', 74: 'BC2_UNORM_SRGB', 77: 'BC3_UNORM',
        78: 'BC3_UNORM_SRGB', 80: 'BC4_UNORM', 83: 'BC5_UNORM', 87: 'B8G8R8A8_UNORM',
        88: 'B8G8R8X8_UNORM', 95: 'BC6H_UF16', 98: 'BC7_UNORM'}

DDS = {b'DXT1': 'BC1_UNORM', b'DXT3': 'BC2_UNORM', b'DXT5': 'BC3_UNORM'}


def h1_image(path):
    data = open(path, 'rb').read(64)
    # the dump writes the struct 2 bytes tighter than the compiled one: the format is a u16 at 30
    image_format, = struct.unpack_from('<H', data, 30)
    width, height, depth, elements = struct.unpack_from('<4H', data, 48)
    levels, streamed = data[56], data[57]
    return {'format': DXGI.get(image_format, 'dxgi%d' % image_format), 'w': width, 'h': height,
            'levels': levels, 'streamed': streamed, 'size': os.path.getsize(path)}


def dds_image(path):
    data = open(path, 'rb').read(128)
    height, width = struct.unpack_from('<II', data, 12)
    fourcc = data[84:88]
    levels, = struct.unpack_from('<I', data, 28)
    if fourcc in DDS:
        fmt = DDS[fourcc]
    else:
        bits, = struct.unpack_from('<I', data, 88)
        fmt = {8: 'L8', 16: 'A8L8', 24: 'RGB8', 32: 'R8G8B8A8_UNORM_SRGB'}.get(bits, 'bits%d' % bits)
    return {'format': fmt, 'w': width, 'h': height, 'levels': levels or 1, 'streamed': 0,
            'size': os.path.getsize(path)}


def iwi_image(path):
    data = open(path, 'rb').read(32)
    if data[:3] != b'IWi':
        return None
    # IWi format byte (x64-zt iwi.hpp): 0x1..0x5 bitmaps, 0x6..0xA wavelets, 0xB..0x16 DXT
    fmt = {0x1: 'RGBA8', 0x2: 'RGB8', 0x3: 'L8A8', 0x4: 'L8', 0x5: 'A8',
           0xB: 'DXT1', 0xC: 'DXT3', 0xD: 'DXT5', 0xE: 'DXN'}.get(data[4], 'iwi0x%X' % data[4])
    width, height = struct.unpack_from('<2h', data, 8)
    return {'format': fmt, 'w': width, 'h': height, 'levels': 1, 'streamed': 0,
            'size': os.path.getsize(path)}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--root', default=r'F:\hmw-workspace\work\waw\pipeline')
    ap.add_argument('--stock', default=r'F:\games\Call of Duty Modern Warfare Remastered\zonetool_paths')
    ap.add_argument('--verbose', action='store_true')
    args = ap.parse_args()

    stock = collections.Counter()
    for zone in os.listdir(args.stock):
        images = os.path.join(args.stock, zone, 'images')
        if not os.path.isdir(images):
            continue
        for f in os.listdir(images):
            if f.endswith('.h1Image'):
                stock[h1_image(os.path.join(images, f))['format']] += 1
    print('stock H1 zones: %s' % ', '.join('%s=%d' % kv for kv in stock.most_common()))

    problems = 0
    for port in sorted(d for d in os.listdir(args.root) if d.startswith('mp_waw_')):
        images = os.path.join(args.root, port, 'dump', port, 'images')
        if not os.path.isdir(images):
            continue
        formats = collections.Counter()
        unstreamed = single = 0
        for f in os.listdir(images):
            path = os.path.join(images, f)
            if f.endswith('.h1Image'):
                info = h1_image(path)
            elif f.endswith('.dds'):
                info = dds_image(path)
            elif f.endswith('.iwi'):
                info = iwi_image(path)
            else:
                continue
            formats[info['format']] += 1
            if not info['streamed']:
                unstreamed += 1
            if info['levels'] <= 1:
                single += 1
        unknown = [fmt for fmt in formats if fmt not in stock and not fmt.startswith(('L8', 'RGB8', 'RGBA8'))]
        mark = '' if not unknown else '  UNKNOWN TO STOCK: ' + ', '.join(unknown)
        print('%-22s %3d images, %2d single level: %s%s'
              % (port, sum(formats.values()), single,
                 ', '.join('%s=%d' % kv for kv in formats.most_common()), mark))
        if unknown:
            problems += 1
        if args.verbose:
            for f in sorted(os.listdir(images)):
                path = os.path.join(images, f)
                info = h1_image(path) if f.endswith('.h1Image') else (
                    dds_image(path) if f.endswith('.dds') else iwi_image(path))
                if info:
                    print('    %-46s %-18s %dx%d levels %d' % (f, info['format'], info['w'],
                                                               info['h'], info['levels']))
    print('%d map(s) with a format the stock zones do not use' % problems)
    return 1 if problems else 0


if __name__ == '__main__':
    raise SystemExit(main())
