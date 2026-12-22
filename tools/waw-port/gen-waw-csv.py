"""Write the complete zone_source csv of a ported WaW map (WAW-PILOT-1-17 item 3).

The tester builds with `x64zt.exe generatecsv <map>`, and generatecsv only knows what its own
zonetool folders contain: no `fx` / `sound` / `loaded_sound` rows (27 effects were missing in game
for that reason alone), no `image` rows for the WaW pixel files, and it *comments out* a script row
(`#rawfile,...`) when the file is not in the build tree, which is why
`maps/createfx/mp_waw_dome_fx` failed to link ("unknown script").

This writes the csv the build should use instead, from the dump's own asset list (the H1 dump's
`<map>.csv`, written by x64-zt) plus what the pipeline stages:

  * image rows: `image,<name>` when the pixel file is in dump\\<map>\\images (stage-waw-images.py),
    `image,,<name>` when the row only references an image an H1 zone ships;
  * glass_map / fx_map / aipaths rows (the pipeline stages the files, the dump does not list them);
  * `rawfile` rows for the map scripts, the createfx script, the art script, the arena and the
    aipaths csv, each only when the file is in the build tree (a commented row is never written);
  * every other row of the dump whose file exists; a row without a file is dropped and reported
    (`techset` rows always are: the build pulls a material's techniqueSet itself, and the dump lists
    the WaW techset names, not the stock H1 ones the materials were fixed to).

    python tools\\waw-port\\gen-waw-csv.py --dump <dump\\map> [--scripts <scripts dir>]
        [--out <zone_source\\<map>.csv>] [--dry]
"""
import argparse
import collections
import io
import json
import os
import sys

IMAGE_EXTENSIONS = ('.h1Image', '.iwi', '.dds', '.tga', '.png')

# asset type -> (folder, extension) of the file the H1 build reads for that row
FILES = {
    'material': ('materials', '.json'),
    'xmodel': ('xmodel', '.xmb'),
    'xmodelsurfs': ('xsurface', '.xsb'),
    'fx': ('effects', '.fxe'),
    'sound': ('sounds', '.json'),
    'clut': ('clut', '.clut'),
    'lightdef': ('lightdef', '.json'),
    'physpreset': ('physpreset', '.json'),
    'phys_collmap': ('phys_collmap', '.json'),
    'xanim': ('xanim', '.json'),
    'sndcurve': ('sndcurve', '.json'),
    'menu': ('ui', '.menu'),
    'menufile': ('ui', '.menufile'),
    'impactfx': (None, '.json'),
}

MAP_ASSETS = {
    'map_ents': '.ents',
    'com_map': '.commap.json',
    'col_map_mp': '.colmap',
    'gfx_map': '.gfxmap',
    'glass_map': '.glassmap',
    'fx_map': '.fxmap',
    'phys_worldmap': '.physmap',
}

# The map group is always written, in this order, like the working MW3 port's csv
# (zone_source\mp_nuked.csv): every one of them is a hard requirement of the H1 build (a zone
# without a PhysWorld crashes the game at 0x1404C3066), so a missing file fails the map.
MAP_GROUP = ('com_map', 'fx_map', 'gfx_map', 'aipaths', 'map_ents', 'glass_map', 'phys_worldmap',
             'col_map_mp')

# The 24 netconststrings of a level zone, as generatecsv writes them for every H1 map: the client
# dereferences them at load, so a zone without them is not complete either (BLOCKED-Q24-1-3).
NETCONSTSTRINGS = ('mdl', 'mat', 'rmb', 'veh', 'vfx', 'loc', 'snd', 'sbx', 'snl', 'shk', 'mnu',
                   'tag', 'hic', 'nps', 'mic', 'sel', 'wep', 'att', 'hnt', 'anm', 'fxt', 'acl',
                   'lui', 'lsr')

# Images the H1 converter adds to a material that WaW never had: H1's own, shipped by its zones
# (checked with findstr in code_post_gfx_mp.ff, techsets_common_mp.ff, common_mp.ff). They are
# referenced rows, never built: a built row would bake the red "not found" image.
H1_OWN_IMAGES = {
    '~envbrdflut_ggx_16-rg',   # the GGX environment BRDF LUT of the stock lit techsets
}

# game path of a script -> (folder of the generated scripts dir, file name)
SCRIPT_ROWS = (
    'maps/mp/%s.gsc',
    'maps/mp/%s_fx.gsc',
    'maps/mp/%s_amb.gsc',
    'maps/mp/%s_bots.gsc',
    'maps/createfx/%s_fx.gsc',
    'maps/createart/%s_art.gsc',
    'maps/createart/%s_fog.gsc',
    'maps/createart/%s_fog_hdr.gsc',
    '%s',  # the arena: a zone rawfile for the MW3 ports, and the usermap folder file
)


def read_rows(path):
    return [line.rstrip('\r\n') for line in io.open(path, encoding='utf-8', errors='replace')]


def split_row(row):
    """('image', name, referenced) - referenced is the `type,,name` form."""
    kind, rest = row.split(',', 1)
    referenced = rest.startswith(',')
    return kind, rest[1:] if referenced else rest, referenced


def file_of(dump, kind, name):
    """The file the H1 build reads for a row, or None when the type is not file based."""
    if kind == 'image':
        clean = name.replace('*', '_')
        for extension in IMAGE_EXTENSIONS:
            path = os.path.join(dump, 'images', clean + extension)
            if os.path.isfile(path):
                return path
        return None
    if kind == 'loaded_sound':
        return os.path.join(dump, 'loaded_sound', name)
    if kind in ('aipaths', 'rawfile'):
        return os.path.join(dump, name.replace('/', os.sep))
    if kind in MAP_ASSETS:
        return os.path.join(dump, name + MAP_ASSETS[kind])
    if kind in FILES:
        folder, extension = FILES[kind]
        # the H1 build reads an asset's file under its cleaned name (`*10_11` -> `_10_11.json`,
        # x64-zt clean_name), so the same substitution decides whether a row has a file
        clean = name.replace('*', '_')
        return os.path.join(dump, clean + extension) if folder is None \
            else os.path.join(dump, folder, clean + extension)
    return None


def script_source(scripts, name):
    """Where the generated scripts dir keeps the file of a game path."""
    if name.startswith('maps/'):
        return os.path.join(scripts, name[len('maps/'):].replace('/', os.sep))
    return os.path.join(scripts, name + '.arena')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dump', required=True)
    ap.add_argument('--map', help='zone name, default the dump folder name')
    ap.add_argument('--scripts', help='the generated scripts dir (mp/, <map>.arena)')
    ap.add_argument('--out', help='default <dump>\\..\\..\\zone_source\\<map>.csv')
    ap.add_argument('--dry', action='store_true')
    args = ap.parse_args()

    dump = os.path.abspath(args.dump)
    map_name = args.map or os.path.basename(dump)
    csv_path = os.path.join(dump, map_name + '.csv')
    out = args.out or os.path.join(os.path.dirname(os.path.dirname(dump)), 'zone_source',
                                   map_name + '.csv')

    out_rows, have = [], set()

    def add(row):
        if row not in have:
            have.add(row)
            out_rows.append(row)

    dropped = collections.Counter()
    dropped_names = collections.defaultdict(list)
    images_owned = images_referenced = 0
    for row in read_rows(csv_path):
        if not row or row.startswith('//'):
            out_rows.append(row)
            continue
        kind, name, referenced = split_row(row)
        if kind == 'techset' or kind == 'game_map_mp':
            dropped[kind] += 1          # a material dependency / not an H1 asset type
            continue
        if kind in MAP_ASSETS:
            continue                    # the map group is written below, in the reference's order
        if kind == 'image':
            if file_of(dump, kind, name):
                add('image,' + name)    # we ship the pixels: build them into the zone
                images_owned += 1
            else:
                add(row)
                images_referenced += 1 if referenced else 0
                if not referenced:
                    dropped['image (no pixels)'] += 1
                    dropped_names['image (no pixels)'].append(name)
            continue
        path = file_of(dump, kind, name)
        if path is not None and not os.path.isfile(path):
            dropped[kind] += 1
            dropped_names[kind].append(name)
            continue
        add(row)

    # the map group: always written, in the reference port's order, and a missing file fails the map
    group_missing = []
    out_rows.append('')
    out_rows.append('// map assets')
    for kind in MAP_GROUP:
        if kind == 'aipaths':
            name = 'aipaths/%s.csv' % map_name
            path = os.path.join(dump, 'aipaths', map_name + '.csv')
        else:
            name = 'maps/mp/%s.d3dbsp' % map_name
            path = os.path.join(dump, 'maps', 'mp', map_name + '.d3dbsp' + MAP_ASSETS[kind])
        if not os.path.isfile(path):
            group_missing.append('%s (%s)' % (kind, os.path.basename(path)))
            continue
        add('%s,%s' % (kind, name))

    # the 24 netconststrings of a level zone, as generatecsv writes them
    out_rows.append('')
    out_rows.append('// netconststrings')
    for entry in NETCONSTSTRINGS:
        add('netconststrings,ncs_%s_level' % entry)

    # images only a material names (the dump csv does not list them): an H1 own image is a
    # reference, anything else has no pixels and would be built red
    external = []
    for root, _, files in os.walk(os.path.join(dump, 'materials')):
        for f in files:
            if not f.endswith('.json'):
                continue
            try:
                data = json.load(io.open(os.path.join(root, f), encoding='utf-8', errors='replace'))
            except ValueError:
                continue
            for entry in (data.get('textureTable') or []):
                name = entry.get('image') if isinstance(entry, dict) else None
                if not name or 'image,' + name in have or 'image,,' + name in have:
                    continue
                if file_of(dump, 'image', name):
                    add('image,' + name)
                elif name in H1_OWN_IMAGES:
                    add('image,,' + name)
                    external.append(name)
                elif name not in external:
                    external.append(name)

    # scripts: a rawfile row only when the file is really there (never the commented `#` form)
    scripts_missing = []
    if args.scripts:
        for pattern in SCRIPT_ROWS:
            name = pattern % map_name
            if os.path.isfile(script_source(args.scripts, name)):
                add('rawfile,' + name)
            else:
                scripts_missing.append(name)

    total = len([r for r in out_rows if r and not r.startswith('//')])
    print('%s: %d rows (%d images with pixels, %d image references), %d script rows'
          % (map_name, total, images_owned, images_referenced,
             len(SCRIPT_ROWS) - len(scripts_missing)))
    for kind, count in sorted(dropped.items()):
        print('  dropped %-20s %4d  e.g. %s' % (kind, count, ', '.join(dropped_names[kind][:3])))
    for name in scripts_missing:
        print('  script not in the build tree: %s' % name)
    for name in external:
        print('  image only a material names, no pixels: %s%s'
              % (name, ' (H1 own, referenced)' if name in H1_OWN_IMAGES else ''))
    for name in group_missing:
        print('  FAIL map group file missing: %s' % name)

    if args.dry:
        return 1 if group_missing else 0
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    io.open(out, 'w', encoding='utf-8', newline='\n').write('\n'.join(out_rows) + '\n')
    print('wrote %s' % os.path.abspath(out))
    return 1 if group_missing else 0


if __name__ == '__main__':
    raise SystemExit(main())
