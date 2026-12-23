"""WaW specular maps in H1's range (23 Dec 2026), instead of $black.

Both games keep specular colour in RGB and gloss in alpha, but the scales differ: WaW's alpha is a cosine
power that reads as "nearly a mirror" in H1's gloss, so concrete and brick burned out white. The first
answer was $black everywhere - then metal, wet stone and guns are dead flat and almost black. This
writes a scaled copy (block endpoints only, no re-encoding) of every WaW image that sits in a specular
slot (semantic 8) and points the material to it.

    python waw-specular.py --dump <dump\\mp_waw_x> [--colour 0.6] [--gloss 0.45] [--write]

Run it after the images are staged (stage-waw-images.py) and before the csv generation.
"""
import argparse
import glob
import json
import os
import struct
import sys

SPECULAR = 8
BLACK = {'image': '$black', 'semantic': 8, 'samplerState': 19, 'lastCharacter': 107, 'firstCharacter': 98}
PREFIX = 'mwxs_'
ENVMAP = [0.04, 1.0, 5.0, 1.0]  # the value nearly every stock material has


def scale_colour(block, factor, cache):
    if block in cache:
        return cache[block]
    c0, c1, bits = struct.unpack('<HHI', block)

    def dim(c):
        return (int((c >> 11) * factor + .5) << 11) | (int(((c >> 5) & 63) * factor + .5) << 5) | int((c & 31) * factor + .5)
    d0, d1 = dim(c0), dim(c1)
    if c0 > c1 and d0 <= d1:
        # the order picks the block mode; endpoints this close are one colour
        d1, bits = d0, 0
    elif c0 <= c1 and d0 > d1:
        d0, bits = d1, 0
    out = struct.pack('<HHI', d0, d1, bits)
    cache[block] = out
    return out


def scale_alpha(block, factor, cache):
    if block in cache:
        return cache[block]
    a0, a1 = block[0], block[1]
    bits = int.from_bytes(block[2:8], 'little')
    b0, b1 = int(a0 * factor + .5), int(a1 * factor + .5)
    if a0 > a1:
        if b0 <= b1:
            b0 = b1 + 1
    else:
        # six-step mode: index 7 is a fixed 255, which would stay a mirror
        for i in range(16):
            if (bits >> (3 * i)) & 7 == 7:
                bits = (bits & ~(7 << (3 * i))) | (1 << (3 * i))
        if b0 > b1:
            b0 = b1
    out = bytes((b0, b1)) + bits.to_bytes(6, 'little')
    cache[block] = out
    return out


def load(path):
    """(fourcc, width, height, [mip data, largest first])"""
    with open(path, 'rb') as handle:
        data = handle.read()
    if data[:4] == b'DDS ':
        height, width = struct.unpack_from('<2I', data, 12)
        mips = max(1, struct.unpack_from('<I', data, 28)[0])
        fourcc, at, order = data[84:88], 128, range(mips)
    elif data[:3] == b'IWi':
        width, height = struct.unpack_from('<2H', data, 6)
        fourcc = {0x0B: b'DXT1', 0x0C: b'DXT3', 0x0D: b'DXT5'}.get(data[4])
        at, order = 28, None
    else:
        return None
    if fourcc not in (b'DXT1', b'DXT5'):
        return None
    unit = 8 if fourcc == b'DXT1' else 16

    def size(m):
        return max(1, ((width >> m) + 3) // 4) * max(1, ((height >> m) + 3) // 4) * unit
    out = []
    if order is not None:
        for m in order:
            if at + size(m) > len(data):
                break
            out.append(data[at:at + size(m)])
            at += size(m)
    else:
        end, m = len(data), 0
        while end - size(m) >= at and (m == 0 or max(width >> (m - 1), height >> (m - 1)) > 1):
            out.append(data[end - size(m):end])
            end -= size(m)
            m += 1
    return (fourcc, width, height, out) if out else None


def convert(source, target, colour, gloss):
    image = load(source)
    if image is None:
        return False
    fourcc, width, height, mips = image
    colours, alphas, body = {}, {}, []
    for data in mips:
        if fourcc == b'DXT1':
            # no alpha: H1 would read gloss 1; give it an even medium-low gloss
            flat = bytes((int(90 * gloss),) * 2) + b'\0' * 6
            body.append(b''.join(flat + scale_colour(data[i:i + 8], colour, colours) for i in range(0, len(data), 8)))
        else:
            body.append(b''.join(scale_alpha(data[i:i + 8], gloss, alphas) + scale_colour(data[i + 8:i + 16], colour, colours)
                                 for i in range(0, len(data), 16)))
    header = struct.pack('<4s7I44x', b'DDS ', 124, 0xA1007, height, width, len(body[0]), 0, len(mips))
    header += struct.pack('<2I4s5I', 32, 4, b'DXT5', 0, 0, 0, 0, 0) + struct.pack('<5I', 0x401008, 0, 0, 0, 0)
    with open(target, 'wb') as handle:
        handle.write(header + b''.join(body))
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dump', required=True)
    ap.add_argument('--colour', type=float, default=0.6)
    ap.add_argument('--gloss', type=float, default=0.45)
    ap.add_argument('--write', action='store_true')
    args = ap.parse_args()
    folder = os.path.join(args.dump, 'images')
    made, black, materials = {}, set(), 0
    for path in glob.glob(os.path.join(args.dump, 'materials', '**', '*.json'), recursive=True):
        with open(path, encoding='utf-8') as handle:
            material = json.load(handle)
        dirty = False
        # envMapParms (envMapParms1, 2 for the layers) is H1's fresnel (minimum, maximum, exponent, strength); WaW's numbers under the same
        # name mean something else, and its negative exponent makes H1's power infinite: burnt white, or
        # black where it meets a specular of 0. The water shader keeps its donor's values.
        if 'ocean' not in (material.get('techniqueSet->name') or ''):
            for constant in material.get('constantTable') or []:
                if constant['name'].startswith('envMapParms') and constant['literal'] != ENVMAP:
                    constant['literal'] = list(ENVMAP)
                    dirty = True
        for texture in material.get('textureTable') or []:
            name = texture.get('image') or ''
            if texture.get('semantic') == SPECULAR and name == '$identitynormalmap':
                texture['image'] = '$black'  # a normal map in a specular slot shines blue
                dirty = True
                continue
            if texture.get('semantic') != SPECULAR or name.startswith(('$', PREFIX)):
                continue
            if name not in made:
                source = next((f for f in (os.path.join(folder, name + e) for e in ('.dds', '.iwi')) if os.path.isfile(f)), None)
                target = PREFIX + name.strip('~').replace('~', '_')
                ok = source is not None and (not args.write or convert(source, os.path.join(folder, target + '.dds'),
                                                                       args.colour, args.gloss))
                made[name] = target if ok else None
            if made[name]:
                texture['image'] = made[name]
            else:
                black.add(name)
                kept = texture['typeHash']
                texture.update(BLACK)
                texture['typeHash'] = kept
            dirty = True
        if dirty:
            materials += 1
            if args.write:
                with open(path, 'w', encoding='utf-8', newline='\n') as handle:
                    json.dump(material, handle, indent=4)
    # check-material-inputs.py fills empty slots with these after the images were staged; without pixels the
    # build bakes its red placeholder (pink ground)
    if args.write:
        for name, value in (('$black', 0), ('$white', 0xFFFF)):
            if not any(os.path.isfile(os.path.join(folder, name + e)) for e in ('.dds', '.iwi', '.h1Image')):
                header = struct.pack('<4s7I44x', b'DDS ', 124, 0xA1007, 4, 4, 8, 0, 1)
                header += struct.pack('<2I4s5I', 32, 4, b'DXT1', 0, 0, 0, 0, 0) + struct.pack('<5I', 0x1000, 0, 0, 0, 0)
                with open(os.path.join(folder, name + '.dds'), 'wb') as handle:
                    handle.write(header + struct.pack('<HHI', value, value, 0))
    print('%d materials, %d specular maps scaled (colour %.2f, gloss %.2f), %d without usable pixels -> $black %s'
          % (materials, sum(1 for v in made.values() if v), args.colour, args.gloss, len(black), sorted(black)[:5]))
    return 0


if __name__ == '__main__':
    sys.exit(main())
