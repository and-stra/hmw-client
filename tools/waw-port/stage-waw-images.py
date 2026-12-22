"""Give every image a ported WaW map's zone names real pixels in the H1 dump (WAW-PILOT-1-17 item 1).

The H1 build looks for `dump\\<map>\\images\\<name>.h1Image`, then `<name>.iwi` / `<name>.dds` in the
same folder (x64-zt games/h1/assets/gfximage.cpp: parse -> parse_streamed_image -> parse_custom ->
1x1 red "not found, it will probably look messed up ingame"). x64-zt's H1 dump only writes .h1Image
for the map images (lightmaps, probes, $outdoor) and otherwise dumps the `.iwi` it finds in the *iwd*
files, which WaW does not have for its zone images, so ~368 of the dome's images never reach the
dump and every material got the red fallback.

What this does, per image the dump's csv and its materials name:

  1. already in dump\\images (any of .h1Image/.iwi/.dds/.tga/.png)   -> nothing
  2. `<name>.dds` in the map's OAT dump or in WaW's common zones      -> copy (DirectXTex path)
  3. `images/<name>.iwi` inside WaW's iwd files                       -> extract (IWi v6, parse path)

Renamed images (`mp_waw_<x>` in the zone, `mp_<x>` in WaW) are found by trying the WaW name, and
`compass_map_<map>_vote` falls back to the compass image (the client asks for the same picture
twice). Images whose csv row is *referenced* (`image,,name`, e.g. `$white`, `empty_overlay`) are
H1's own and are left alone.

    python tools\\waw-port\\stage-waw-images.py --dump <dump\\map> [--port mp_waw_dome]
        [--oat <map oat dir>] [--common <dir>]... [--iwd <WaW main dir>] [--dry]
"""
import argparse
import io
import json
import os
import shutil
import sys
import zipfile

EXTENSIONS = ('.h1Image', '.iwi', '.dds', '.tga', '.png')


def image_rows(csv_path):
    """[(name, referenced)] in csv order, referenced = the `image,,name` form."""
    rows, seen = [], set()
    for line in io.open(csv_path, encoding='utf-8', errors='replace'):
        line = line.rstrip('\r\n')
        if not line.startswith('image,'):
            continue
        rest = line[len('image,'):]
        referenced = rest.startswith(',')
        name = rest[1:] if referenced else rest
        if name and name not in seen:
            seen.add(name)
            rows.append((name, referenced))
    return rows


def material_images(dump):
    names, seen = [], set()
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
                if name and name not in seen:
                    seen.add(name)
                    names.append(name)
    return names


class IwdIndex:
    """images/<name>.iwi -> (iwd path, member name), built once, lazily."""

    def __init__(self, folder):
        self.folder = folder
        self.index = None

    def _build(self):
        self.index = {}
        if not os.path.isdir(self.folder):
            return
        for f in sorted(os.listdir(self.folder)):
            if not f.lower().endswith('.iwd'):
                continue
            path = os.path.join(self.folder, f)
            try:
                with zipfile.ZipFile(path) as z:
                    for member in z.namelist():
                        low = member.lower()
                        if low.startswith('images/') and low.endswith('.iwi'):
                            self.index.setdefault(os.path.basename(low)[:-4], (path, member))
            except (zipfile.BadZipFile, OSError):
                continue

    def find(self, name):
        if self.index is None:
            self._build()
        return self.index.get(name.lower())


def candidates(name, waw_map):
    """The name, then the WaW spelling of a renamed map image, then the compass vote copy."""
    out = [name]
    if waw_map and 'mp_waw_' in name:
        out.append(name.replace('mp_waw_', 'mp_'))
    if name.endswith('_vote'):
        out.append(name[:-len('_vote')])
    seen, unique = set(), []
    for n in out:
        if n not in seen:
            seen.add(n)
            unique.append(n)
    return unique


def staged_names(images_dir):
    if not os.path.isdir(images_dir):
        return set()
    return {os.path.splitext(f)[0].lower() for f in os.listdir(images_dir)
            if f.lower().endswith(tuple(e.lower() for e in EXTENSIONS))}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dump', required=True, help='dump\\<map>')
    ap.add_argument('--port', help='zone name, default the dump folder name')
    ap.add_argument('--oat', help='the map zone OAT dump (has images/)')
    ap.add_argument('--common', action='append', default=[],
                    help='another OAT dump with images/ (WaW common zones), repeatable')
    ap.add_argument('--iwd', default=r'D:\Games\Call of Duty World at War\main',
                    help='WaW main folder with the .iwd files (read only)')
    ap.add_argument('--dry', action='store_true')
    args = ap.parse_args()

    dump = os.path.abspath(args.dump)
    port = args.port or os.path.basename(dump)
    waw_map = 'mp_' + port[len('mp_waw_'):] if port.startswith('mp_waw_') else None
    images_dir = os.path.join(dump, 'images')

    rows = image_rows(os.path.join(dump, port + '.csv'))
    in_csv = {r[0] for r in rows}
    extra = [n for n in material_images(dump) if n not in in_csv]
    for name in extra:
        rows.append((name, True))   # not built by the zone: an H1 name the material keeps

    dds_dirs = [os.path.join(args.oat, 'images')] if args.oat else []
    dds_dirs += [os.path.join(c, 'images') for c in args.common]
    dds_dirs = [d for d in dds_dirs if os.path.isdir(d)]
    iwds = IwdIndex(args.iwd)

    have = staged_names(images_dir)
    copied, extracted, referenced, missing = [], [], [], []
    for name, is_referenced in rows:
        clean = name.replace('*', '_')
        if clean.lower() in have:
            continue
        done = False
        for candidate in candidates(name, waw_map):
            if candidate.lower() in have:
                # already staged under its own name: the vote card is the compass image again
                source = os.path.join(images_dir, candidate)
                for ext in EXTENSIONS:
                    if os.path.isfile(source + ext):
                        if not args.dry:
                            shutil.copyfile(source + ext, os.path.join(images_dir, name + ext))
                        copied.append((name, source + ext))
                        done = True
                        break
            if done:
                break
            for folder in dds_dirs:
                source = os.path.join(folder, candidate + '.dds')
                if os.path.isfile(source):
                    target = os.path.join(images_dir, name + '.dds')
                    if not args.dry:
                        os.makedirs(images_dir, exist_ok=True)
                        shutil.copyfile(source, target)
                    copied.append((name, source))
                    done = True
                    break
            if done:
                break
            hit = iwds.find(candidate)
            if hit:
                target = os.path.join(images_dir, name + '.iwi')
                if not args.dry:
                    os.makedirs(images_dir, exist_ok=True)
                    with zipfile.ZipFile(hit[0]) as z:
                        data = z.read(hit[1])
                    open(target, 'wb').write(data)
                extracted.append((name, '%s:%s' % (os.path.basename(hit[0]), hit[1])))
                done = True
                break
        if done:
            have.add(clean.lower())
        elif is_referenced:
            referenced.append(name)
        else:
            missing.append(name)

    print('%s: %d images named, %d copied from OAT dumps, %d from the iwd files, '
          '%d referenced (H1 own), %d missing'
          % (port, len(rows), len(copied), len(extracted), len(referenced), len(missing)))
    for name, source in copied:
        print('  dds  %-45s %s' % (name, os.path.relpath(source, os.path.dirname(os.path.dirname(dump)))))
    for name, source in extracted:
        print('  iwi  %-45s %s' % (name, source))
    for name in missing:
        print('  MISS %s' % name)
    return 1 if missing else 0


if __name__ == '__main__':
    raise SystemExit(main())
