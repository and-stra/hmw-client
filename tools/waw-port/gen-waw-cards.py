"""Stage the WaW ports' own loading screens and preview cards for mwx_ui_waw (WAW-PILOT-1-15 item 2).

WaW keeps `loadscreen_mp_<map>` in the map's *load* zone (`mp_<map>_load.ff`), not in the map zone, so
the pipeline OAT-dumps that zone (DDS, 1024x1024 DXT1) and this script writes, per map, into
work\\stage\\mwx_ui_waw (the same layout the Plutonium cards use in work\\stage\\mwx_ui):

    images/loadscreen_mp_waw_<x>.iwi        the screen at its own size (RGB IWi)
    images/preview_mp_waw_<x>.iwi           324x184 select card
    images/preview_mp_waw_<x>_vote.iwi      324x184 vote card
    materials/loadscreen_mp_waw_<x>.json    2d techset, samplerState 226
    materials/preview_mp_waw_<x>.json
    materials/loadscreen_mp_waw_<x>_vote.json

plus reports\\WAW-PILOT-1\\cards.png (contact sheet).

    python work\\waw\\gen_waw_cards.py [--dry]
"""
import os
import struct
import sys
import zlib

ROOT = r'F:\hmw-workspace\work\waw'
STAGE = r'F:\hmw-workspace\work\stage\mwx_ui_waw'   # NOT work\stage\mwx_ui (the main worker builds that one)
OUT = r'F:\hmw-workspace\reports\WAW-PILOT-1'
LOAD_DUMP = os.path.join(ROOT, 'ui')

# WaW ships "Temp" placeholder art as the loading screen of these two maps and no other picture
# (its `loadscreen_mp_<map>_ig` material uses the same image), so their card is the map's own
# compass/top-down image instead. Everything else uses the game's own loading screen.
COMPASS_CARDS = {'mp_docks', 'mp_subway'}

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


def read_dds(path):
    data = open(path, 'rb').read()
    height, width = struct.unpack_from('<II', data, 12)
    fourcc = data[84:88]
    out = bytearray(width * height * 3)
    if fourcc == b'DXT1':
        block, at = 8, 128
    elif fourcc == b'DXT3':
        block, at = 16, 128
    elif fourcc == b'DXT5':
        block, at = 16, 128
    else:
        raise SystemExit('%s: unsupported DDS format %r' % (path, fourcc))
    for by in range(0, height, 4):
        for bx in range(0, width, 4):
            b = data[at:at + block]
            at += block
            colour = b[8:16] if block == 16 else b
            c0, c1, bits = struct.unpack_from('<HHI', colour, 0)
            p0, p1 = rgb565(c0), rgb565(c1)
            if c0 > c1:
                palette = [p0, p1,
                           tuple((2 * p0[i] + p1[i]) // 3 for i in range(3)),
                           tuple((p0[i] + 2 * p1[i]) // 3 for i in range(3))]
            else:
                palette = [p0, p1, tuple((p0[i] + p1[i]) // 2 for i in range(3)), (0, 0, 0)]
            alpha = [15] * 16
            if block == 16:
                packed = struct.unpack_from('<Q', b, 0)[0]
                alpha = [(packed >> (4 * i)) & 0xF for i in range(16)]
            for i in range(16):
                x, y = bx + (i % 4), by + (i // 4)
                if x >= width or y >= height:
                    continue
                r, g, bl = palette[(bits >> (2 * i)) & 3]
                shade = alpha[i] / 15.0
                o = (y * width + x) * 3
                out[o:o + 3] = bytes((int(r * shade), int(g * shade), int(bl * shade)))
    return width, height, bytes(out)


def scale(w, h, rgb, tw, th):
    out = bytearray(tw * th * 3)
    for y in range(th):
        sy = min(h - 1, y * h // th)
        for x in range(tw):
            sx = min(w - 1, x * w // tw)
            s = (sy * w + sx) * 3
            d = (y * tw + x) * 3
            out[d:d + 3] = rgb[s:s + 3]
    return bytes(out)


def write_iwi_rgb(w, h, rgb):
    """an IWi v8 BITMAP_RGB file: tag, version, flags, format, unused, dims, 4 x picmip size"""
    size = w * h * 3
    head = b'IWi' + bytes([8]) + struct.pack('<I', 0x173) + bytes([2, 0]) + \
        struct.pack('<3h', w, h, 1) + struct.pack('<4i', size + 32, size + 32, size + 32, size + 32)
    return head + rgb


def png(path, w, h, rgb):
    raw = b''.join(b'\x00' + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))

    def chunk(tag, data):
        c = struct.pack('>I', len(data)) + tag + data
        return c + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)

    out = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
    open(path, 'wb').write(out)


def main():
    dry = '--dry' in sys.argv
    maps = sorted(d for d in os.listdir(os.path.join(ROOT, 'pipeline')) if d.startswith('mp_waw_'))
    os.makedirs(os.path.join(STAGE, 'images'), exist_ok=True)
    os.makedirs(os.path.join(STAGE, 'materials'), exist_ok=True)
    os.makedirs(OUT, exist_ok=True)
    thumbs, report = [], []
    for port in maps:
        waw = 'mp_' + port[len('mp_waw_'):]
        dds = os.path.join(LOAD_DUMP, 'load_' + waw[len('mp_'):], 'images', 'loadscreen_%s.dds' % waw)
        source = dds
        if waw in COMPASS_CARDS:
            # WaW ships its own "Temp" placeholder art for these two (a red Temp on a sketch), so
            # the card is the map's own compass/top-down picture, darkened to read as a map card
            compass = os.path.join(ROOT, 'pipeline', port, 'oat', 'images',
                                   'compass_map_%s.dds' % waw)
            if os.path.isfile(compass):
                source = compass
        if not os.path.isfile(source):
            report.append((port, 'MISSING %s' % source))
            continue
        w, h, rgb = read_dds(source)
        if source != dds:
            rgb = bytes(min(255, int(value * 0.45)) for value in rgb)
        thumbs.append((port, scale(w, h, rgb, 480, 270)))
        report.append((port, '%dx%d %s' % (w, h, 'compass card' if source != dds
                                           else '%d bytes' % os.path.getsize(source))))
        if dry:
            continue
        open(os.path.join(STAGE, 'images', 'loadscreen_%s.iwi' % port), 'wb').write(write_iwi_rgb(w, h, rgb))
        small = scale(w, h, rgb, 324, 184)
        for image in ('preview_%s' % port, 'preview_%s_vote' % port):
            open(os.path.join(STAGE, 'images', image + '.iwi'), 'wb').write(write_iwi_rgb(324, 184, small))
        for material, image in (('loadscreen_%s' % port, 'loadscreen_%s' % port),
                                ('preview_%s' % port, 'preview_%s' % port),
                                ('loadscreen_%s_vote' % port, 'preview_%s_vote' % port)):
            text = MATERIAL.replace('%NAME%', material).replace('%IMAGE%', image)
            open(os.path.join(STAGE, 'materials', material + '.json'), 'w', newline='\n').write(text)
    for port, info in report:
        print('%-22s %s' % (port, info))
    if dry or not thumbs:
        return 0
    cw, ch, gut = 480, 270, 8
    columns = 6
    rows = (len(thumbs) + columns - 1) // columns
    W, H = columns * cw + (columns + 1) * gut, rows * ch + (rows + 1) * gut
    sheet = bytearray(b'\x20' * (W * H * 3))
    for i, (_port, thumb) in enumerate(thumbs):
        ox = gut + (i % columns) * (cw + gut)
        oy = gut + (i // columns) * (ch + gut)
        for y in range(ch):
            d = ((oy + y) * W + ox) * 3
            s = y * cw * 3
            sheet[d:d + cw * 3] = thumb[s:s + cw * 3]
    png(os.path.join(OUT, 'cards.png'), W, H, bytes(sheet))
    print('wrote %s (%dx%d, %d cards)' % (os.path.join(OUT, 'cards.png'), W, H, len(thumbs)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
