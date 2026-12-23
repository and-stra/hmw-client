"""Stage the WaW player bodies as the zone part `mwx_factions_waw_bodies` (DAY-SIDE item 4).

Source: the two converted H1 dumps of the WaW localized zones
(`work\\dump\\waw_soldier2` = mp_dome: German Wehrmacht + Red Army, `waw_soldier3` = mp_makin:
US Marine Raider + Imperial Japanese Infantry), after `stage-waw-soldier-images.py` (textures) and
`fix-waw-materials.py --only-fallbacks` (H1 techsets a donor zone holds).

Content (adds only - no name here exists in a stock or HMW zone, see the zone-check):
  20 bodies + 20 heads (5 classes x 4 armies, the WaW class scripts' own body/head pairs) and the
  6 WaW viewhands models, with every surface, material and texture they use.

    python tools\\waw-port\\stage-waw-bodies.py [--write]
    python tools\\waw-port\\stage-waw-bodies.py --write --stage F:\\hmw-workspace\\work\\stage\\mwx_factions_waw_bodies

The material list comes from the workbench `info` output of each model (the .xmb holds the surface
material names; the workbench reads them), one log per dump:
  wbmcp.py <info calls for bodies> -> bodies-info.log, <heads + hands> -> heads-hands-info.log
"""
import argparse
import glob
import io
import json
import os
import re
import shutil
import sys

DUMPS = [r'F:\hmw-workspace\work\dump\waw_soldier2',
         r'F:\hmw-workspace\work\dump\waw_soldier3']
INFO_LOGS = [r'F:\hmw-workspace\work\waw-armies\wb\bodies-info.log',
             r'F:\hmw-workspace\work\waw-armies\wb\heads-hands-info.log']
DEFAULT_STAGE = r'F:\hmw-workspace\work\stage\mwx_factions_waw_bodies'
ARMIES = ['char_ger_hnrgd_player', 'char_rus_guard_player', 'char_usa_raider_player',
          'char_jap_impinf_player']
CLASSES = ['assault', 'cqb', 'lmg', 'rifle', 'smg']
HANDS = ['viewmodel_ger_waffen_rolledup_arms', 'viewmodel_rus_guard_arms',
         'viewmodel_usa_marine_arms', 'viewmodel_jap_infantry_arms',
         'viewmodel_jap_infantry_ghillie_arms', 'viewmodel_hands_cloth']


def read_text(path):
    raw = io.open(path, 'rb').read()
    if raw[:2] in (b'\xff\xfe', b'\xfe\xff'):
        return raw.decode('utf-16')
    return raw.decode('utf-8', 'replace')


def materials_from_info(logs):
    """model -> [material names] out of the workbench info logs."""
    out = {}
    for log in logs:
        if not os.path.exists(log):
            continue
        lines = read_text(log).split('\n')
        asset = None
        for line in lines:
            m = re.match(r'\s*"asset": "([^"]+)"', line)
            if m:
                asset = m.group(1)
                continue
            m = re.match(r'\s*"text": "(.*)",?\s*$', line)
            if m and asset:
                raw = m.group(1)
                raw = raw[:-2] if raw.endswith('",') else (raw[:-1] if raw.endswith('"') else raw)
                try:
                    text = json.loads('"' + raw + '"')
                except ValueError:
                    text = raw
                names = []
                for entry in text.split('\n'):
                    s = re.match(r'\s*\[\s*\d+\].*material=(\S+)', entry)
                    if s:
                        names.append(s.group(1))
                out[asset] = names
                asset = None
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--stage', default=DEFAULT_STAGE)
    ap.add_argument('--write', action='store_true')
    ap.add_argument('--dump', action='append', default=[])
    args = ap.parse_args()
    dumps = args.dump or DUMPS
    stage = args.stage

    models = []
    for army in ARMIES:
        for cls in CLASSES:
            models.append('%s_body_%s' % (army, cls))
            models.append('%s_head_%s' % (army, cls))
    models.extend(HANDS)

    # model -> dump folder
    where = {}
    for dump in dumps:
        for path in glob.glob(os.path.join(dump, 'xmodel', '*.xmb')):
            where.setdefault(os.path.basename(path)[:-4], dump)

    material_names = materials_from_info(INFO_LOGS)
    missing_models = [m for m in models if m not in where]
    if missing_models:
        print('MISSING models: %s' % ', '.join(missing_models))
        return 2
    unknown = [m for m in models if m not in material_names]
    if unknown:
        print('MISSING material list (no info log entry): %s' % ', '.join(unknown))
        return 2

    wanted_materials = sorted({name for model in models for name in material_names[model]})
    # material json + its images, from whichever dump has it
    material_path = {}
    for dump in dumps:
        for path in glob.glob(os.path.join(dump, 'materials', '**', '*.json'), recursive=True):
            try:
                name = json.load(io.open(path, encoding='utf-8', errors='replace')).get('name')
            except ValueError:
                continue
            if name:
                material_path.setdefault(name, (path, dump))
    missing_materials = [m for m in wanted_materials if m not in material_path]
    if missing_materials:
        print('MISSING materials: %s' % ', '.join(missing_materials))
        return 2

    images = {}
    for name in wanted_materials:
        path, dump = material_path[name]
        doc = json.load(io.open(path, encoding='utf-8', errors='replace'))
        for entry in doc.get('textureTable') or []:
            image = entry.get('image') if isinstance(entry, dict) else None
            if image:
                images.setdefault(image, dump)

    sizes = {'xmodel': 0, 'xsurface': 0, 'material': 0, 'image': 0}
    rows = []
    copied = []

    def put(src, rel, kind):
        sizes[kind] += os.path.getsize(src)
        target = os.path.join(stage, rel)
        if args.write:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(src, target)
        copied.append(rel)

    for model in models:
        dump = where[model]
        put(os.path.join(dump, 'xmodel', model + '.xmb'), os.path.join('xmodel', model + '.xmb'), 'xmodel')
        rows.append('xmodel,%s' % model)
        surfaces = sorted(glob.glob(os.path.join(dump, 'xsurface', model + '_lod*.xsb')))
        if not surfaces:
            print('MISSING surfaces for %s' % model)
            return 2
        for path in surfaces:
            name = os.path.basename(path)[:-4]
            put(path, os.path.join('xsurface', name + '.xsb'), 'xsurface')
            rows.append('xsurface,%s' % name)

    for name in wanted_materials:
        path, dump = material_path[name]
        rel = os.path.relpath(path, os.path.join(dump, 'materials'))
        put(path, os.path.join('materials', rel), 'material')
        rows.append('material,%s' % name)

    for image, dump in sorted(images.items()):
        dds = os.path.join(dump, 'images', image + '.dds')
        if not os.path.exists(dds):
            print('MISSING image %s (%s)' % (image, dump))
            return 2
        put(dds, os.path.join('images', image + '.dds'), 'image')
        rows.append('image,%s' % image)

    csv = ('// part "mwx_factions_waw_bodies" - WaW player bodies (4 armies x 5 classes) + heads + viewhands\n'
           '// source: work\\dump\\waw_soldier2 (localized_mp_dome) + waw_soldier3 (localized_mp_makin),\n'
           '// converted by wawport, textured by stage-waw-soldier-images.py, techsets by fix-waw-materials.py\n'
           + '\n'.join(rows) + '\n')
    if args.write:
        os.makedirs(stage, exist_ok=True)
        io.open(os.path.join(stage, 'mwx_factions_waw_bodies.csv'), 'w', encoding='utf-8',
                newline='\n').write(csv)

    total = sum(sizes.values())
    print('%d models, %d surfaces, %d materials, %d images' % (
        len(models), sum(1 for r in rows if r.startswith('xsurface,')),
        len(wanted_materials), len(images)))
    for kind, size in sizes.items():
        print('  %-9s %8.2f MB' % (kind, size / 1048576.0))
    print('  %-9s %8.2f MB staged (%s)' % ('total', total / 1048576.0,
                                           'written' if args.write else 'dry run'))
    return 0


if __name__ == '__main__':
    sys.exit(main())
