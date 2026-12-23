"""Bind H1's neutral specular image where a WaW `_s` specular map would land (WAW 4).

WaW's `_s` image is a specular colour with the cosine power in alpha; H1's s slot wants its own
packed specular map. A material that keeps a WaW `_s` image in an s slot burns out white (the
layered world techsets of 23 Dec), so every such image becomes `$black` - the same image
check-material-inputs.py uses for a missing specular. The blend maps (`~<name>~<hash>`) are not
touched: only the `_s~` form is a WaW specular.

  fix-layered-slots.py --tree <dump or zonetool map tree> [--write]
"""
import argparse
import glob
import json
import os
import re

SPEC = re.compile(r"^~.*_s(?:-[a-z0-9]+)*~[0-9a-f]+$", re.IGNORECASE)
BLACK = {"image": "$black", "semantic": 8, "samplerState": 19, "lastCharacter": 107,
         "firstCharacter": 98}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--tree", required=True)
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    changed = 0
    files = 0
    for path in glob.glob(os.path.join(args.tree, "materials", "**", "*.json"), recursive=True):
        try:
            material = json.load(open(path, encoding="utf-8"))
        except (ValueError, OSError):
            continue
        files += 1
        dirty = False
        for texture in material.get("textureTable") or []:
            image = texture.get("image") or ""
            if not SPEC.match(image):
                continue
            name_hash = texture.get("typeHash")
            texture.update(BLACK)
            texture["typeHash"] = name_hash
            dirty = True
            changed += 1
        if dirty and args.write:
            with open(path, "w", encoding="utf-8", newline="\n") as handle:
                json.dump(material, handle, indent=4)
    print("%d materials, %d WaW specular maps -> $black%s"
          % (files, changed, "" if args.write else " (dry run)"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
