"""Stage WaW's own faction flag icons as 2d materials for the WaW faction rows (WAW-PILOT-1-18 item 5,
DAY-SIDE item 5).

Way 2 of PROPOSAL-WAW-FACTIONS.md: the four 64x64 `hudicon_*_ctf_flag` icons WaW ships in
`localized_common_mp.ff` (DXT3, with alpha), unchanged, as 2d materials plus an RGBA `.iwi` each, in
`work\\stage\\mwx_factions_waw` - adds only, the main worker builds that part. Also renders
`reports\\WAW-PILOT-1\\flags.png`: the four icons at 4x over a checkerboard, so size and alpha are
visible.

DAY-SIDE (23 Dec) adds what H1's HUD asks for beyond the flag itself:

  - `hudicon_<x>_ctf_flag_soft` - H1 appends `_soft` to a faction emblem material name for the soft
    (blended) variant; WaW ships none, so the same pixels go out under that name (`mwx-logs\\
    missing-assets.log` had `material,_soft` from the empty-name lookup of the same path).
  - the rest of WaW's own per-faction HUD set, unchanged: `hudicon_<x>_ctf_flag_carry`, `_x`,
    `hudicon_<x>_ctf_map_grey`, `hudicon_<x>_war`, `hudicon_<x>_war_grey`, `headicon_<x>` (and
    `hudicon_neutral`, `headicon_dead`).
  - `mwx_factions_waw.csv`: the part file (image + material rows) the main worker adds to
    `mwx_factions` (never a 10th zone).

    python tools\\waw-port\\gen-waw-flags.py [--dry]
"""
import argparse
import io
import os
import struct
import sys
import zlib

ROOT = r'F:\hmw-workspace\work\waw'
SOURCE = os.path.join(ROOT, 'common_localized_common_mp', 'images')
STAGE = r'F:\hmw-workspace\work\stage\mwx_factions_waw'
OUT = r'F:\hmw-workspace\reports\WAW-PILOT-1'
PART = 'mwx_factions_waw'

# ref -> the image WaW ships for it (the faction row's emblem and head icon)
FLAGS = {
    'marines_waw': 'hudicon_american_ctf_flag',
    'japanese': 'hudicon_japanese_ctf_flag',
    'russian': 'hudicon_russian_ctf_flag',
    'german': 'hudicon_german_ctf_flag',
}

# every other HUD icon of the same four factions, by the suffix WaW names it with
FACTION_ICONS = {
    'american': ['hudicon_american_ctf_flag_carry', 'hudicon_american_ctf_flag_x',
                 'hudicon_american_ctf_map_grey', 'hudicon_american_war',
                 'hudicon_american_war_grey', 'headicon_american'],
    'japanese': ['hudicon_japanese_ctf_flag_carry', 'hudicon_japanese_ctf_flag_x',
                 'hudicon_japanese_ctf_map_grey', 'hudicon_japanese_war',
                 'hudicon_japanese_war_grey', 'headicon_japanese'],
    'russian': ['hudicon_russian_ctf_flag_carry', 'hudicon_russian_ctf_flag_x',
                'hudicon_russian_ctf_map_grey', 'hudicon_russian_war',
                'hudicon_russian_war_grey', 'headicon_russian'],
    'german': ['hudicon_german_ctf_flag_carry', 'hudicon_german_ctf_flag_x',
               'hudicon_german_ctf_map_grey', 'hudicon_german_war',
               'hudicon_german_war_grey', 'headicon_german'],
}
NEUTRAL_ICONS = ['hudicon_neutral', 'headicon_dead']

MATERIAL = """{
    "name": "%NAME%",
    "techniqueSet->name": "2d",
    "gameFlags": 0,
    "sortKey": 60,
    "renderFlags": 0,
    "textureAtlasRowCount": 1,
    "textureAtlasColumnCount": 1,
    "textureAtlasFrameBlend": 0,
    "textureAtlasAsArray": 0,
    "surfaceTypeBits": 0,
    "cameraRegion": 12,
    "materialType": 0,
    "assetFlags": 0,
    "constantTable": null,
    "textureTable": [
        {
            "image": "%IMAGE%",
            "semantic": 0,
            "samplerState": 226,
            "lastCharacter": 112,
            "firstCharacter": 99,
            "typeHash": 2695565377
        }
    ],
    "subMaterials": null
}
"""


def rgb565(value):
    return ((value >> 11 & 31) * 255 // 31, (value >> 5 & 63) * 255 // 63, (value & 31) * 255 // 31)


def read_dds_rgba(path):
    """DXT1/DXT3/DXT5 -> (width, height, RGBA bytes), no mipmaps."""
    data = open(path, 'rb').read()
    height, width = struct.unpack_from('<II', data, 12)
    fourcc = data[84:88]
    block = 16 if fourcc in (b'DXT3', b'DXT5') else 8
    out = bytearray(width * height * 4)
    at = 128
    for by in range(0, height, 4):
        for bx in range(0, width, 4):
            chunk = data[at:at + block]
            at += block
            colour = chunk[8:16] if block == 16 else chunk
            c0, c1, bits = struct.unpack_from('<HHI', colour, 0)
            p0, p1 = rgb565(c0), rgb565(c1)
            if c0 > c1:
                palette = [p0, p1,
                           tuple((2 * p0[i] + p1[i]) // 3 for i in range(3)),
                           tuple((p0[i] + 2 * p1[i]) // 3 for i in range(3))]
            else:
                palette = [p0, p1, tuple((p0[i] + p1[i]) // 2 for i in range(3)), (0, 0, 0)]
            alpha = [255] * 16
            if fourcc == b'DXT3':
                packed = struct.unpack_from('<Q', chunk, 0)[0]
                alpha = [((packed >> (4 * i)) & 0xF) * 255 // 15 for i in range(16)]
            elif fourcc == b'DXT5':
                a0, a1 = chunk[0], chunk[1]
                abits = struct.unpack_from('<Q', chunk, 2)[0]
                table = [a0, a1]
                if a0 > a1:
                    table += [((7 - i) * a0 + i * a1) // 7 for i in range(1, 7)]
                else:
                    table += [((5 - i) * a0 + i * a1) // 5 for i in range(1, 5)] + [0, 255]
                alpha = [table[(abits >> (3 * i)) & 7] for i in range(16)]
            for i in range(16):
                x, y = bx + (i % 4), by + (i // 4)
                if x >= width or y >= height:
                    continue
                r, g, b = palette[(bits >> (2 * i)) & 3]
                o = (y * width + x) * 4
                out[o:o + 4] = bytes((r, g, b, alpha[i]))
    return width, height, bytes(out)


def write_iwi_rgba(w, h, rgba):
    """an IWi v8 BITMAP_RGBA file: tag, version, flags, format 1, dims, 4 x picmip size"""
    size = w * h * 4
    head = b'IWi' + bytes([8]) + struct.pack('<I', 0x173) + bytes([1, 0]) + \
        struct.pack('<3h', w, h, 1) + struct.pack('<4i', size + 32, size + 32, size + 32, size + 32)
    return head + rgba


def png(path, w, h, rgb):
    raw = b''.join(b'\x00' + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))

    def chunk(tag, data):
        c = struct.pack('>I', len(data)) + tag + data
        return c + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)

    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n'
                           + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                           + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def scale(w, h, rgba, factor):
    """nearest neighbour upscale, RGBA in / RGB over a checkerboard out (alpha visible)"""
    tw, th = w * factor, h * factor
    out = bytearray(tw * th * 3)
    for y in range(th):
        for x in range(tw):
            s = ((y // factor) * w + (x // factor)) * 4
            r, g, b, a = rgba[s:s + 4]
            shade = 60 if ((x // 8) + (y // 8)) % 2 else 96          # checkerboard
            d = (y * tw + x) * 3
            out[d:d + 3] = bytes((r * a // 255 + shade * (255 - a) // 255,
                                  g * a // 255 + shade * (255 - a) // 255,
                                  b * a // 255 + shade * (255 - a) // 255))
    return tw, th, bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dry', action='store_true')
    args = ap.parse_args()

    os.makedirs(os.path.join(STAGE, 'images'), exist_ok=True)
    os.makedirs(os.path.join(STAGE, 'materials'), exist_ok=True)
    os.makedirs(OUT, exist_ok=True)

    wanted = []
    for ref, image in FLAGS.items():
        wanted.append((ref, image, image + '_soft'))
    for _faction, icons in FACTION_ICONS.items():
        for image in icons:
            wanted.append(('', image, None))
    for image in NEUTRAL_ICONS:
        wanted.append(('', image, None))

    tiles = []
    rows = []
    for ref, image, soft in wanted:
        path = os.path.join(SOURCE, image + '.dds')
        if not os.path.isfile(path):
            print('%s: missing %s' % (image, path))
            return 1
        w, h, rgba = read_dds_rgba(path)
        opaque = sum(1 for i in range(3, len(rgba), 4) if rgba[i] > 0)
        print('%-34s %dx%d, %3d%% opaque%s' % (image, w, h, opaque * 100 // (w * h),
                                               '  (faction %s)' % ref if ref else ''))
        if ref:
            tiles.append((ref, image, w, h, rgba))
        names = [(image, image)]
        if soft:
            names.append((soft, image))      # same pixels, the name H1 asks for
        for name, source_image in names:
            rows.append('image,%s' % name)
            rows.append('material,%s' % name)
            if args.dry:
                continue
            io.open(os.path.join(STAGE, 'images', name + '.iwi'), 'wb').write(write_iwi_rgba(w, h, rgba))
            material = MATERIAL.replace('%NAME%', name).replace('%IMAGE%', name)
            io.open(os.path.join(STAGE, 'materials', name + '.json'), 'w', newline='\n').write(material)

    csv = ('// part "%s" of zone "mwx_factions" - WaW faction flag icons (DAY-SIDE 5)\n'
           '// source: WaW localized_common_mp.ff, images unchanged (2d materials); generated by\n'
           '// tools\\waw-port\\gen-waw-flags.py, do not edit by hand\n' % PART) + '\n'.join(rows) + '\n'
    if not args.dry:
        io.open(os.path.join(STAGE, PART + '.csv'), 'w', encoding='utf-8', newline='\n').write(csv)

    if args.dry:
        return 0
    # contact sheet: the four flags at 4x, side by side
    factor = 4
    scaled = [scale(w, h, rgba, factor) for _ref, _image, w, h, rgba in tiles]
    gap = 12
    tw = sum(t[0] for t in scaled) + gap * (len(scaled) + 1)
    th = max(t[1] for t in scaled) + gap * 2
    sheet = bytearray(b'\x18' * (tw * th * 3))
    x = gap
    for sw, sh, rgb in scaled:
        for y in range(sh):
            d = ((gap + y) * tw + x) * 3
            s = y * sw * 3
            sheet[d:d + sw * 3] = rgb[s:s + sw * 3]
        x += sw + gap
    png(os.path.join(OUT, 'flags.png'), tw, th, bytes(sheet))
    print('wrote %s (%dx%d: %s) and %s (%d rows)' % (
        os.path.join(OUT, 'flags.png'), tw, th, ', '.join(r for r, *_ in tiles),
        os.path.join(STAGE, PART + '.csv'), len(rows)))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
