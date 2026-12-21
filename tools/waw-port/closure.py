"""Static asset closure check for a ported map's H1 dump (WAW-PILOT-1).

Before a load test, every asset our zone references should exist either in the zone itself or in
H1's stock zones. The check reads the json dumps (materials -> images) and compares the references
with the names the dump itself carries plus the stock H1 names we have listings for
(`h1list/asset_listing/h1`, `work/waw/refh1/asset_listing/h1`).

    python work\\waw\\closure.py <dump dir> <h1 listing dir>...
"""
import io
import json
import os
import sys


def csv_names(dump_dir, map_name):
    present = {}
    csv = os.path.join(dump_dir, "%s.csv" % map_name)
    if not os.path.isfile(csv):
        return present
    for line in io.open(csv, encoding="utf-8", errors="replace"):
        parts = line.rstrip("\n").split(",")
        if len(parts) >= 3 and parts[0] != "type":
            present.setdefault(parts[0], set()).add(parts[2].lstrip(","))
        elif len(parts) == 2:
            present.setdefault(parts[0], set()).add(parts[1].lstrip(","))
    return present


def listing_names(dirs):
    names = {}
    for directory in dirs:
        if not os.path.isdir(directory):
            continue
        for name in os.listdir(directory):
            if not name.endswith(".zone"):
                continue
            for line in io.open(os.path.join(directory, name), encoding="utf-8", errors="replace"):
                parts = line.rstrip("\n").split(",")
                if len(parts) < 2:
                    continue
                kind = parts[0]
                value = parts[-1].lstrip(",")
                if value:
                    names.setdefault(kind, set()).add(value)
    return names


def main():
    dump_dir, *listing_dirs = sys.argv[1:]
    map_name = os.path.basename(os.path.normpath(dump_dir))
    present = csv_names(dump_dir, map_name)
    stock = listing_names(listing_dirs)

    refs = []
    materials_dir = os.path.join(dump_dir, "materials")
    for root, _dirs, files in os.walk(materials_dir):
        for name in files:
            if not name.endswith(".json"):
                continue
            try:
                data = json.load(io.open(os.path.join(root, name), encoding="utf-8", errors="replace"))
            except ValueError:
                continue
            mat = data.get("name") or name[:-5]
            for tex in data.get("textureTable") or []:
                image = tex.get("image")
                if image:
                    refs.append((mat, image.lstrip(","), "image"))

    missing = []
    for owner, ref, kind in refs:
        if ref in present.get(kind, set()) or ref in stock.get(kind, set()):
            continue
        missing.append((owner, ref, kind))

    total = len(refs)
    print("%s: %d material -> image references, %d missing" % (map_name, total, len(missing)))
    seen = set()
    for owner, ref, kind in missing:
        if (ref, kind) in seen:
            continue
        seen.add((ref, kind))
        print("  %s %s (e.g. %s)" % (kind, ref, owner))
    return 0 if not missing else 1


if __name__ == "__main__":
    sys.exit(main())
