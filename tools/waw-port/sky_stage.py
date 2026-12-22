"""Bake every WaW map's skybox model into the cubemap H1 samples (WAW-PILOT-1-23 item 1).

WaW draws a sky *model* (`GfxWorld.skyBoxModel`, worldspawn `skyboxmodel`), an xmodel whose surfaces
carry the sky texture and its cloud/horizon layers with alpha; IW3/H1 have no such field and sample
the world's `skyImage` cubemap instead (WaW's own `*_ft` image is only a 64x64 reflection cube).
This runs OAT for the model as OBJ, bakes the six faces (skybake.py) and writes the result as the
map's sky image in the dump, so the material/techset chain (`wc_sky_cso_nfwpf`) is unchanged.

    python tools\\waw-port\\sky_stage.py --port mp_waw_dome --dump <dump> --zone <mp_dome.ff>
        [--size 1024] [--keep] [--dry]
    python tools\\waw-port\\sky_stage.py --all --root <pipeline> --waw-zone <dir> [--sheet <png>]
"""
import argparse
import io
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import skybake  # noqa: E402

UNLINKER = r'F:\refs\source\OpenAssetTools\build\bin\Release_x86\Unlinker.exe'
WAW_MAIN = r'D:\Games\Call of Duty World at War\main'
WAW_ZONE = r'D:\Games\Call of Duty World at War\zone\english'
TMP = r'F:\hmw-workspace\work\waw\next\skywork'


def worldspawn(ents_path):
    if not os.path.isfile(ents_path):
        return {}
    text = io.open(ents_path, encoding='latin-1', errors='replace').read()
    block = text.split('{', 1)[1].split('}', 1)[0] if '{' in text else ''
    return {m.group(1): m.group(2)
            for m in re.finditer(r'"([^"]+)"\s+"([^"]*)"', block)}


def sky_image_name(images_dir):
    """the map's sky cubemap image: WaW's `<x>_ft` (the world's skyImage)"""
    for name in sorted(os.listdir(images_dir)):
        if re.match(r'^.+_ft\.(dds|iwi|h1Image)$', name, re.I):
            return os.path.splitext(name)[0]
    return None


def dump_model(zone, model, out_dir):
    if os.path.isdir(out_dir):
        shutil.rmtree(out_dir)
    os.makedirs(out_dir, exist_ok=True)
    args = [UNLINKER, '--no-color', '--image-format', 'DDS', '--model-format', 'OBJ',
            '--search-path', WAW_MAIN, '-o', out_dir, 'dumpasset', 'xmodel', model, zone]
    result = subprocess.run(args, cwd=out_dir, capture_output=True, text=True)
    return result.returncode == 0, (result.stdout or '') + (result.stderr or '')


def stage_one(port, dump, zone, size, keep, dry, out_dir=None):
    ents = os.path.join(dump, 'maps', 'mp', port + '.d3dbsp.ents')
    spawn = worldspawn(ents)
    model = spawn.get('skyboxmodel')
    if not model:
        print('%-22s no skyboxmodel in the worldspawn' % port)
        return False
    images_dir = os.path.join(dump, 'images')
    sky_image = sky_image_name(images_dir)
    if not sky_image:
        print('%-22s no *_ft image staged, cannot place the baked sky' % port)
        return False
    work = os.path.join(TMP, port)
    ok, log = dump_model(zone, model, work)
    obj = os.path.join(work, 'model_export', model + '_lod0.obj')
    if not ok or not os.path.isfile(obj):
        # our rename also renamed the worldspawn's skyboxmodel (skybox_mp_bgate ->
        # skybox_mp_waw_bgate); the model itself is still there under its WaW name
        fallback = model.replace('mp_waw_', 'mp_')
        if fallback != model:
            ok, log = dump_model(zone, fallback, work)
            obj = os.path.join(work, 'model_export', fallback + '_lod0.obj')
            model = fallback
    if not ok or not os.path.isfile(obj):
        print('%-22s OAT could not dump %s' % (port, model))
        return False
    mtl = obj[:-4] + '.mtl'
    if not os.path.isfile(mtl):
        # OAT writes the material file under the model name, not the LOD name
        candidate = os.path.join(os.path.dirname(obj), model + '.mtl')
        if os.path.isfile(candidate):
            mtl = candidate
    target_dir = out_dir if out_dir else images_dir
    os.makedirs(target_dir, exist_ok=True)
    target = os.path.join(target_dir, sky_image + '.dds')
    if dry:
        print('%-22s would bake %s -> %s (%s, sun %s)' % (port, model, sky_image, size,
                                                          spawn.get('sundirection', '?')))
        return True
    argv = [sys.executable, os.path.join(HERE, 'skybake.py'), '--obj', obj, '--mtl', mtl,
            '--images', os.path.join(work, 'images'), '--out', target, '--size', str(size),
            '--sun', spawn.get('sundirection', '')]
    result = subprocess.run(argv, capture_output=True, text=True)
    if result.returncode != 0 or not os.path.isfile(target):
        print('%-22s bake failed: %s' % (port, (result.stderr or result.stdout or '').strip()[:160]))
        return False
    # the low-res copies of the same image name must not win over the baked cubemap
    if out_dir is None:
        for extension in ('.iwi', '.h1Image'):
            stale = os.path.join(images_dir, sky_image + extension)
            if os.path.isfile(stale):
                os.remove(stale)
    sun = [line for line in (result.stdout or '').splitlines() if line.startswith('brightest')]
    print('%-22s %-22s -> %s.dds %d bytes (sun %s) %s'
          % (port, model, sky_image, os.path.getsize(target),
             spawn.get('sundirection', '?'), sun[-1] if sun else ''))
    if not keep:
        shutil.rmtree(work, ignore_errors=True)
    return True


def sheet(root, path):
    """the six +Z (zenith) faces? no: the +X face of every map, side by side, as a quick look sheet"""
    tiles = []
    for port in sorted(d for d in os.listdir(root) if d.startswith('mp_waw_')):
        images = os.path.join(root, port, 'dump', port, 'images')
        name = sky_image_name(images)
        if not name:
            continue
        path_iwi = os.path.join(images, name + '.iwi')
        if not os.path.isfile(path_iwi):
            continue
        data = open(path_iwi, 'rb').read()
        if len(data) < 32 or data[:3] != b'IWi':
            continue
        width, height = struct.unpack_from('<2h', data, 10)   # IWi v8: dims after flags+format+unused
        # decode the +X face (first) as a 128x128 thumbnail by reading the DXT1 blocks
        face = data[32:32 + width * height // 2]
        tile = bytearray(128 * 128 * 3)
        blocks = width // 4
        step = max(1, width // 128)
        for by in range(0, width // 4, step):
            for bx in range(0, width // 4, step):
                at = (by * blocks + bx) * 8
                c0, c1, idx = struct.unpack_from('<HHI', face, at)
                p0, p1 = skybake.rgb565(c0), skybake.rgb565(c1)
                palette = [p0, p1,
                           tuple((2 * p0[i] + p1[i]) // 3 for i in range(3)),
                           tuple((p0[i] + 2 * p1[i]) // 3 for i in range(3))]
                for i in range(16):
                    x = (bx // step) * 4 + i % 4
                    y = (by // step) * 4 + i // 4
                    if x >= 128 or y >= 128:
                        continue
                    colour = palette[(idx >> (2 * i)) & 3]
                    o = (y * 128 + x) * 3
                    tile[o:o + 3] = bytes(colour)
        tiles.append(tile)
    if not tiles:
        print('no baked skies for the sheet')
        return
    columns = 6
    rows = (len(tiles) + columns - 1) // columns
    width, height = columns * 128, rows * 128
    sheet_buffer = bytearray(b'\x18' * (width * height * 3))
    for index, tile in enumerate(tiles):
        ox, oy = (index % columns) * 128, (index // columns) * 128
        for y in range(128):
            d = ((oy + y) * width + ox) * 3
            sheet_buffer[d:d + 384] = tile[y * 384:(y + 1) * 384]
    skybake.png(path, width, height, bytes(sheet_buffer))
    print('wrote %s (%d skies)' % (path, len(tiles)))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--port')
    ap.add_argument('--dump')
    ap.add_argument('--zone')
    ap.add_argument('--all', action='store_true')
    ap.add_argument('--root', default=r'F:\hmw-workspace\work\waw\pipeline')
    ap.add_argument('--sheet')
    ap.add_argument('--out-root', help='bake into <out-root>/<map>/images instead of the dump')
    ap.add_argument('--size', type=int, default=1024)
    ap.add_argument('--keep', action='store_true')
    ap.add_argument('--dry', action='store_true')
    args = ap.parse_args()

    if args.all:
        ok = 0
        for port in sorted(d for d in os.listdir(args.root) if d.startswith('mp_waw_')):
            waw = 'mp_' + port[len('mp_waw_'):]
            dump = os.path.join(args.root, port, 'dump', port)
            zone = os.path.join(WAW_ZONE, waw + '.ff')
            if not os.path.isfile(zone):
                print('%-22s no zone %s' % (port, zone))
                continue
            out_dir = os.path.join(args.out_root, port, 'images') if args.out_root else None
            if stage_one(port, dump, zone, args.size, args.keep, args.dry, out_dir):
                ok += 1
        print('%d map(s) baked' % ok)
        if args.sheet:
            sheet(args.root, args.sheet)
        return 0 if ok else 1
    if not (args.port and args.dump and args.zone):
        ap.error('--port/--dump/--zone or --all')
    return 0 if stage_one(args.port, args.dump, args.zone, args.size, args.keep, args.dry) else 1


if __name__ == '__main__':
    raise SystemExit(main())
