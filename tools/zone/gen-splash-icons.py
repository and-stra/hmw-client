#!/usr/bin/env python3
"""PT-FIX item 3: give the kill-popup splashes their art.

`mp/splashtable.csv` (hmw_pre_gfx) names an IMAGE per splash row. A row whose image is not in any
loaded zone draws the engine's broken default instead of the art (the "kill checkerboard popup").
For every missing image whose same-named MATERIAL is in our zones, this copies the material's colour
map as an image of that name into a staged source (`dump\\splash_icons`) and writes the row list the
repack part `splash_icons` builds.

    python tools\\zone\\gen-splash-icons.py --dry-run
    python tools\\zone\\gen-splash-icons.py --write
"""
import argparse
import io
import json
import os
import shutil

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
DUMP = r"F:\hmw-workspace\work\dump"
STAGE = os.path.join(DUMP, "splash_icons")
PART = os.path.join(GAME, "zone_source", "mwx_killstreaks", "splash_icons.txt")
# kill-popup kinds only: the art of the "medal/streak/rank earned" splashes
WANTED_PREFIX = ("dpad_killstreak_", "compass_objpoint_", "medal_airstrike_earned",
                 "medal_helicopter_earned", "medal_radar_earned")


def find_material(name):
    rel = os.path.join("materials", name.replace("/", os.sep) + ".json")
    for entry in os.listdir(DUMP):
        path = os.path.join(DUMP, entry, rel)
        if os.path.exists(path):
            return path
    return None


def find_image(source_zone, image):
    for sub in ("streamed_images", "images"):
        base = os.path.join(DUMP, source_zone, sub, image.replace("/", os.sep))
        if os.path.exists(base + ".h1Image"):
            return sub, base
    return None, None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--missing", default=os.path.join(os.environ.get("TEMP", "."), "splash-missing-images.txt"),
                    help="one image name per line (the zone-gap table check output)")
    args = ap.parse_args()

    names = [l.strip() for l in io.open(args.missing, "r", encoding="utf-8") if l.strip()]
    names = [n for n in names if n.startswith(WANTED_PREFIX)]
    rows, skipped = [], []
    for name in names:
        mat_path = find_material(name)
        if not mat_path:
            skipped.append((name, "no same-named material"))
            continue
        try:
            doc = json.load(io.open(mat_path, "r", encoding="utf-8-sig", errors="replace"))
        except Exception as error:
            skipped.append((name, "material json: %s" % error))
            continue
        zone = os.path.basename(os.path.dirname(os.path.dirname(mat_path)) if os.path.dirname(mat_path).endswith("materials") is False else os.path.dirname(mat_path))
        # zone = the dump folder the material file lives in
        zone = os.path.relpath(mat_path, DUMP).split(os.sep)[0]
        images = [e.get("image") for e in (doc.get("textureTable") or []) if isinstance(e, dict) and e.get("image")]
        source = None
        for image in images:
            if image.startswith("~"):
                continue
            sub, base = find_image(zone, image)
            if sub:
                size = os.path.getsize(base + ".h1Image")
                if source is None or size > source[2]:
                    source = (sub, base, size, image)
        if source is None:
            skipped.append((name, "no plain colour image in %s" % os.path.basename(mat_path)))
            continue
        sub, base, _, image = source
        rows.append((name, zone, sub, base, image))
        if not args.write:
            print("%-34s <- %s %s/%s.h1Image (%s)" % (name, zone, sub, image, os.path.getsize(base + ".h1Image")))

    if args.write and rows:
        os.makedirs(os.path.join(STAGE, "images"), exist_ok=True)
        for name, zone, sub, base, image in rows:
            shutil.copyfile(base + ".h1Image", os.path.join(STAGE, "images", name + ".h1Image"))
            folder = os.path.dirname(base)
            for fn in os.listdir(folder):
                if fn.startswith(os.path.basename(image) + "_stream") and fn.endswith(".pixels"):
                    shutil.copyfile(os.path.join(folder, fn),
                                    os.path.join(STAGE, "images", name + fn[len(os.path.basename(image)):]))
        # the staged dump's own manifest: the part `splash_icons` (repack.ps1) builds exactly this list
        with io.open(os.path.join(STAGE, "splash_icons.csv"), "w", encoding="utf-8", newline="\r\n") as f:
            for row in rows:
                f.write("image,%s\n" % row[0])
        os.makedirs(os.path.dirname(PART), exist_ok=True)
        with io.open(PART, "w", encoding="utf-8", newline="\r\n") as f:
            f.write("// PT-FIX item 3: splash images whose art exists as a same-named material\n")
            for row in rows:
                f.write("image,%s\n" % row[0])
        print("wrote %d image(s) into %s (manifest splash_icons.csv)" % (len(rows), STAGE))
    elif not args.write:
        print("%d name(s) can get art, %d cannot" % (len(rows), len(skipped)))
    for name, why in skipped:
        print("  skip %-34s %s" % (name, why))


if __name__ == "__main__":
    main()