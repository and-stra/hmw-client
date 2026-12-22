"""Check that every image a ported WaW map's zone names has real pixels in the dump (WAW-PILOT-1-17).

The H1 build bakes a 1x1 red image for a missing one and only warns ("Image \"%s\" not found, it
will probably look messed up ingame!"), and the game then draws that red - the Nuketown fault.
So the pipeline fails the map here instead:

  * every `image,<name>` row of the dump csv (owned: the zone builds it) needs a pixel file in
    `dump\\<map>\\images` under the clean name (`*` -> `_`), any of .h1Image/.iwi/.dds/.tga/.png;
  * `image,,<name>` rows are references to an image an H1 zone ships and need nothing;
  * images only a material names (not in the csv, e.g. H1's `~envbrdflut_ggx_16-rg`) are listed as
    external - the build does not build them, so they are not a failure.

    python tools\\waw-port\\check-waw-images.py --dump <dump\\map> [--map <name>]
"""
import argparse
import io
import json
import os
import sys

EXTENSIONS = ('.h1image', '.iwi', '.dds', '.tga', '.png')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dump', required=True)
    ap.add_argument('--map', help='zone name, default the dump folder name')
    args = ap.parse_args()

    dump = os.path.abspath(args.dump)
    map_name = args.map or os.path.basename(dump)
    images_dir = os.path.join(dump, 'images')
    staged = {}
    if os.path.isdir(images_dir):
        for f in os.listdir(images_dir):
            stem, extension = os.path.splitext(f)
            if extension.lower() in EXTENSIONS:
                staged.setdefault(stem.lower(), f)

    owned, referenced, missing = [], 0, []
    for line in io.open(os.path.join(dump, map_name + '.csv'), encoding='utf-8', errors='replace'):
        line = line.rstrip('\r\n')
        if not line.startswith('image,'):
            continue
        rest = line[len('image,'):]
        if rest.startswith(','):
            referenced += 1
            continue
        owned.append(rest)

    for name in owned:
        if name.replace('*', '_').lower() not in staged:
            missing.append(name)

    external = []
    in_csv = {n.lower() for n in owned}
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
                if not name or name.lower() in in_csv:
                    continue
                if name.replace('*', '_').lower() not in staged and name not in external:
                    external.append(name)

    print('%s: %d owned images, %d references, %d staged pixel files, %d missing'
          % (map_name, len(owned), referenced, len(staged), len(missing)))
    for name in missing:
        print('  FAIL no pixels for image %s' % name)
    if external:
        print('  %d image(s) only a material names (an H1 zone must ship them): %s'
              % (len(external), ', '.join(sorted(external)[:6])))
    return 2 if missing else 0


if __name__ == '__main__':
    raise SystemExit(main())
