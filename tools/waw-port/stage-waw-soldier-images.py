"""Stage the WaW player-character textures into the soldier dump (DAY-SIDE item 1).

The converted WaW soldier bodies/heads have materials with all texture slots named (color, normal,
specular, parallax, ...) but no pixels: WaW keeps those images outside the localized zone the models
come from, so `wawport`/the H1 dump wrote 0 images and every surface renders the checker.

This resolves each material's `textureTable[].image` against the WaW DDS dumps (the names in the
dump are the same "~<truncated>~<hash>" names the DDS files carry, so a plain name match works; a
`~name~hash` reference also falls back to the longest DDS name that starts with the middle part)
and writes, per dump:

  images/<name>.dds      the exact DDS, for the H1 zone build (x64zt reads images\\<name>.dds)
  images/<name>.h1Image  the same mip0 chain as an H1 GfxImage stream, for the workbench render

    python tools\\waw-port\\stage-waw-soldier-images.py --dry
    python tools\\waw-port\\stage-waw-soldier-images.py --write
"""
import argparse
import glob
import io
import json
import os
import shutil
import struct
import sys

DUMPS = [r'F:\hmw-workspace\work\dump\waw_soldier2',
         r'F:\hmw-workspace\work\dump\waw_soldier3']
SOURCES = [r'F:\hmw-workspace\work\waw\loc_dome\images',
           r'F:\hmw-workspace\work\waw\loc_makin\images',
           r'F:\hmw-workspace\work\waw\common_common\images',
           r'F:\hmw-workspace\work\waw\common_common_mp\images',
           r'F:\hmw-workspace\work\waw\common_localized_common_mp\images',
           r'F:\hmw-workspace\work\waw-armies\soldier2\oat\images',
           r'F:\hmw-workspace\work\waw\next\castle-layered-full\images',
           r'F:\hmw-workspace\work\waw\next\night\pipeline\mp_waw_dome\dump\mp_waw_dome\images',
           r'F:\hmw-workspace\work\waw\next\night\pipeline\mp_waw_makin\dump\mp_waw_makin\images',
           r'F:\hmw-workspace\work\waw\next\night\pipeline\mp_waw_castle\dump\mp_waw_castle\images']

# DDS_PIXELFORMAT fourCC -> DXGI_FORMAT (the H1 GfxImage carries DirectXTex's format value)
FOURCC = {b'DXT1': 71, b'DXT3': 74, b'DXT5': 77, b'ATI1': 80, b'BC4U': 80, b'ATI2': 83, b'BC5U': 83,
          b'BC5S': 84, b'\x00\x00\x00\x00': 87}
DX10 = {70: 71, 71: 71, 72: 72, 73: 74, 74: 74, 75: 75, 76: 77, 77: 77, 78: 78, 79: 80, 80: 80,
        81: 81, 82: 83, 83: 83, 84: 84, 95: 95, 96: 96, 98: 98, 99: 99, 28: 28, 87: 87}
BLOCK = {71: 8, 72: 8, 74: 16, 75: 16, 77: 16, 78: 16, 80: 8, 81: 8, 83: 16, 84: 16, 98: 16, 99: 16}
BPP = {28: 32, 87: 32, 88: 32}


def index_sources(sources):
    index = {}
    for folder in sources:
        for path in glob.glob(os.path.join(folder, '*.dds')):
            index.setdefault(os.path.basename(path)[:-4].lower(), path)
    return index


def resolve(name, index):
    low = name.lower()
    if low in index:
        return index[low]
    if name.startswith('~'):
        parts = name.split('~')
        if len(parts) >= 3 and parts[1]:
            hits = [k for k in index if k.startswith(parts[1].lower())]
            if hits:
                return index[sorted(hits, key=len)[0]]
    return None


def read_dds(path):
    """-> (width, height, format, mip_sizes) or None when the format is not one we can carry."""
    data = io.open(path, 'rb').read()
    if data[:4] != b'DDS ':
        return None
    height, width = struct.unpack_from('<II', data, 12)
    mip_count = max(1, struct.unpack_from('<I', data, 28)[0])
    fourcc = data[84:88]
    header = 128
    if fourcc == b'DX10':
        fmt = struct.unpack_from('<I', data, 128)[0]
        fmt = DX10.get(fmt, fmt)
        header = 148
    else:
        fmt = FOURCC.get(fourcc)
        if fmt is None:
            return None
    sizes = []
    for level in range(mip_count):
        w = max(1, width >> level)
        h = max(1, height >> level)
        if fmt in BLOCK:
            size = max(1, (w + 3) // 4) * max(1, (h + 3) // 4) * BLOCK[fmt]
        elif fmt in BPP:
            size = w * h * BPP[fmt] // 8
        else:
            return None
        sizes.append(size)
    if header + sum(sizes) > len(data):
        # truncated mip chain: keep only the mips that are there
        keep = 0
        have = len(data) - header
        for size in sizes:
            if have < size:
                break
            have -= size
            keep += 1
        if keep == 0:
            return None
        sizes = sizes[:keep]
    return width, height, fmt, sizes, header, len(data)


def write_h1_image(path, name, width, height, fmt, sizes, source, header):
    """Write the workbench's H1 GfxImage stream: one 0x68 struct, the name string, the pixel array."""
    pixels = io.open(source, 'rb').read()[header:header + sum(sizes)]
    struct_raw = bytearray(0x68)
    struct.pack_into('<i', struct_raw, 24, fmt)       # imageFormat (DXGI value, as x64zt writes)
    struct_raw[28] = 3                                 # mapType: TEX_DIMENSION_TEXTURE2D
    struct_raw[29] = 2                                 # semantic (the material overrides it)
    struct_raw[30] = 1                                 # category: load-from-file
    struct.pack_into('<I', struct_raw, 36, len(pixels))
    struct.pack_into('<I', struct_raw, 40, len(pixels))
    struct.pack_into('<H', struct_raw, 44, width)
    struct.pack_into('<H', struct_raw, 46, height)
    struct.pack_into('<H', struct_raw, 48, 1)          # depth
    struct.pack_into('<H', struct_raw, 50, 1)          # numElements
    struct_raw[52] = len(sizes)                        # levelCount
    struct_raw[53] = 0                                 # streamed
    struct.pack_into('<Q', struct_raw, 56, 1)          # pixelData: non-zero = data follows
    with io.open(path, 'wb') as out:
        out.write(b'\x08\x01' + struct.pack('<I', 1))  # array, existing, count 1
        out.write(struct_raw)
        out.write(b'\x06\x01' + name.encode('ascii', 'replace') + b'\x00')
        out.write(b'\x08\x01' + struct.pack('<I', len(pixels)))
        out.write(pixels)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dump', action='append', default=[])
    ap.add_argument('--source', action='append', default=[])
    ap.add_argument('--write', action='store_true')
    ap.add_argument('--no-h1image', action='store_true', help='only copy the .dds (zone build)')
    args = ap.parse_args()
    dumps = args.dump or DUMPS
    index = index_sources(args.source or SOURCES)
    print('dds sources: %d names' % len(index))

    written = copied = 0
    unresolved = {}
    formats = {}
    for dump in dumps:
        materials = glob.glob(os.path.join(dump, 'materials', '**', '*.json'), recursive=True)
        images_dir = os.path.join(dump, 'images')
        if args.write:
            os.makedirs(images_dir, exist_ok=True)
        for path in materials:
            try:
                doc = json.load(io.open(path, encoding='utf-8', errors='replace'))
            except ValueError:
                continue
            mat = doc.get('name') or path
            for entry in doc.get('textureTable') or []:
                image = entry.get('image') if isinstance(entry, dict) else None
                if not image:
                    continue
                source = resolve(image, index)
                if not source:
                    unresolved.setdefault(image, mat)
                    continue
                info = read_dds(source)
                if info is None:
                    unresolved.setdefault(image, mat + ' (unsupported dds format)')
                    continue
                formats[info[2]] = formats.get(info[2], 0) + 1
                if not args.write:
                    continue
                target = os.path.join(images_dir, image + '.dds')
                if not os.path.exists(target):
                    shutil.copyfile(source, target)
                    copied += 1
                if not args.no_h1image:
                    write_h1_image(os.path.join(images_dir, image + '.h1Image'), image,
                                   info[0], info[1], info[2], info[3], source, info[4])
                    written += 1
        print('%s: %d materials' % (os.path.basename(dump), len(materials)))

    print('formats: %s' % ', '.join('%d x%d' % (k, v) for k, v in sorted(formats.items())))
    print('%d distinct images; %s' % (len(formats) and sum(formats.values()) or 0,
                                      'wrote %d dds, %d h1Image' % (copied, written) if args.write else 'dry run'))
    if unresolved:
        print('UNRESOLVED %d:' % len(unresolved))
        for image in sorted(unresolved):
            print('  %-46s %s' % (image, unresolved[image]))
        return 2
    print('all texture references resolved')
    return 0


if __name__ == '__main__':
    sys.exit(main())
