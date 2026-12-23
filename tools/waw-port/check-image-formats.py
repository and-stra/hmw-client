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


def dxt_size(width, height, levels, block):
    total = 0
    w, h = width, height
    for _ in range(max(levels, 1)):
        total += max(1, (w + 3) // 4) * max(1, (h + 3) // 4) * block
        w, h = max(w // 2, 1), max(h // 2, 1)
    return total


def dds_image(path):
    data = open(path, 'rb').read(128)
    height, width = struct.unpack_from('<II', data, 12)
    fourcc = data[84:88]
    levels, = struct.unpack_from('<I', data, 28)
    alpha_mask, = struct.unpack_from('<I', data, 104)
    caps2, = struct.unpack_from('<I', data, 112)
    pixel_flags, = struct.unpack_from('<I', data, 80)
    dxgi = None
    if fourcc == b'DX10':
        dxgi, = struct.unpack_from('<I', data, 128)
    faces = 6 if caps2 & 0x200 else 1
    size_ok = True
    if dxgi is not None:
        block = 8 if dxgi in (70, 71) else 16
        expected = dxt_size(width, height, levels, block) * faces
        size_ok = os.path.getsize(path) == 148 + expected
        fmt = DXGI.get(dxgi, 'dxgi%d' % dxgi)
    elif fourcc in DDS:
        block = 8 if fourcc == b'DXT1' else 16
        expected = dxt_size(width, height, levels, block) * faces
        size_ok = os.path.getsize(path) == 128 + expected
    if dxgi is not None:
        pass                                          # the DX10 header already gave the format
    elif fourcc in DDS:
        fmt = DDS[fourcc]
    else:
        bits, = struct.unpack_from('<I', data, 88)
        if bits == 32:
            # DirectXTex decides on DDPF_ALPHAPIXELS, not on the mask: a mask without the flag is
            # read as X8 (format 88, the Create2DTexture failure, WAW-PILOT-1-24 item 4)
            r_mask, = struct.unpack_from('<I', data, 92)
            if not (pixel_flags & 0x1):
                fmt = 'B8G8R8X8_UNORM'
            elif r_mask == 0xFF:
                fmt = 'R8G8B8A8_UNORM'          # the staged form, stock H1 uses it
            else:
                fmt = 'B8G8R8A8_UNORM'
        else:
            fmt = {8: 'L8', 16: 'A8L8', 24: 'B8G8R8X8_UNORM'}.get(bits, 'bits%d' % bits)
    return {'format': fmt, 'w': width, 'h': height, 'levels': levels, 'streamed': 0,
            'faces': faces, 'size_ok': size_ok, 'size': os.path.getsize(path)}


def iwi_image(path):
    data = open(path, 'rb').read(32)
    if data[:3] != b'IWi':
        return None
    # IWi format byte (x64-zt iwi.hpp): 0x1..0x5 bitmaps, 0x6..0xA wavelets (iwi_wavelet.hpp decodes
    # them), 0xB..0x16 DXT
    fmt = {0x1: 'RGBA8', 0x2: 'RGB8', 0x3: 'L8A8', 0x4: 'L8', 0x5: 'A8',
           0x6: 'WAVELET_RGBA', 0x7: 'WAVELET_RGB', 0x8: 'WAVELET_LUMINANCE_ALPHA',
           0x9: 'WAVELET_LUMINANCE', 0xA: 'WAVELET_ALPHA',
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
        unstreamed = single = cubes = 0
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
            if info['levels'] == 0:
                formats['ZERO LEVELS ' + info['format']] += 1
            if info.get('faces', 1) == 6:
                cubes += 1
            if not info.get('size_ok', True):
                formats['SIZE ' + info['format']] += 1
        # the formats H1 creates: everything the stock zones use, plus the plain bitmap ones the
        # custom .dds/.iwi path converts (L8, RGB8, RGBA8); B8G8R8X8_UNORM is the one that fails
        KNOWN = set(stock) | {'L8', 'RGB8', 'RGBA8', 'A8L8', 'L8A8', 'A8', 'BC1_UNORM', 'BC2_UNORM',
                              'BC3_UNORM', 'DXT1', 'DXT3', 'DXT5', 'DXN',
                              'WAVELET_RGBA', 'WAVELET_RGB', 'WAVELET_LUMINANCE_ALPHA',
                              'WAVELET_LUMINANCE', 'WAVELET_ALPHA', 'R8G8B8A8_UNORM_SRGB'}
        unknown = [fmt for fmt in formats if fmt not in KNOWN]
        mark = '' if not unknown else '  UNKNOWN TO STOCK: ' + ', '.join(unknown)
        print('%-22s %3d images (%d cube, %2d single level): %s%s'
              % (port, sum(formats.values()), cubes, single,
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
