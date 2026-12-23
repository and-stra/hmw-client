"""Build the workbench view of the AW Uplink part (NIGHT3-MODES, 23 Dec 2026).

The asset workbench (F:\\hmw-workbench) renders a zonetool dump: xmodel/, xsurface/, materials/ and
streamed_images/ under one root of its `assetRoots` (F:\\hmw-workspace\\work\\dump\\*). This script
copies the staged part (work\\stage\\aw_uplink) into such a root, taking only the files the seven
models need: their surfaces, their materials and the images those materials sample.

    python tools\\zone\\workbench-aw-uplink.py            # dry run
    python tools\\zone\\workbench-aw-uplink.py --write    # write work\\dump\\aw_uplink
"""
import argparse
import json
import os
import shutil

STAGE = r"F:\hmw-workspace\work\stage\aw_uplink"
OUT = r"F:\hmw-workspace\work\dump\aw_uplink_view"
LISTING = r"F:\games\Call of Duty Modern Warfare Remastered\asset_listing\h1"


def names(folder, ext):
    root = os.path.join(STAGE, folder)
    out = {}
    for dirpath, _, files in os.walk(root):
        for n in files:
            if not n.endswith(ext):
                continue
            rel = os.path.relpath(os.path.join(dirpath, n), root).replace("\\", "/")
            out[rel[: -len(ext)]] = os.path.join(dirpath, n)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    models = names("xmodel", ".xmb")
    surfaces = names("xsurface", ".xsb")
    materials = names("materials", ".json")
    images = {}
    for folder, ext in (("images", ".h1Image"), ("streamed_images", ".h1Image")):
        images.update(names(folder, ext))

    # a model's surfaces: the staged .xsb whose name occurs in its .xmb
    used_models = {}
    for name, path in sorted(models.items()):
        data = open(path, "rb").read()
        used = sorted(s for s in surfaces if s.encode() in data)
        used_models[name] = used

    # their materials, then the images those sample
    used_materials = {}
    for name, used in used_models.items():
        data = open(models[name], "rb").read()
        for m in materials:
            if m.encode() in data:
                used_materials[m] = materials[m]
    used_images = set()
    for m, path in used_materials.items():
        doc = json.load(open(path, encoding="utf-8-sig"))
        for slot in doc.get("textureTable") or []:
            img = slot.get("image")
            if img:
                used_images.add(img)

    have_images = sorted(i for i in used_images if i in images)
    miss_images = sorted(i for i in used_images if i not in images)
    have_mats = sorted(used_materials)
    print("models %d, surfaces %d, materials %d, images %d (+%d not staged)"
          % (len(used_models), sum(len(v) for v in used_models.values()),
             len(have_mats), len(have_images), len(miss_images)))
    for m, used in sorted(used_models.items()):
        print("  %-46s %d surfaces" % (m, len(used)))
    for i in miss_images:
        print("  image not in the stage: %s" % i)

    if not args.write:
        print("\ndry run; --write writes %s" % OUT)
        return 0

    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    for sub in ("xmodel", "xsurface", "materials", "streamed_images"):
        os.makedirs(os.path.join(OUT, sub))
    def put(src, sub, rel):
        dst = os.path.join(OUT, sub, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)

    for name, used in used_models.items():
        put(models[name], "xmodel", name + ".xmb")
        for s in used:
            put(surfaces[s], "xsurface", s + ".xsb")
    for m in have_mats:
        put(used_materials[m], "materials", m + ".json")
    for i in have_images:
        put(images[i], "streamed_images", i + ".h1Image")
    # the carry weapon and the anims it plays: small, and the workbench renders the weapon too
    for folder, ext in (("weapons", ".json"), ("xanim", ".xab")):
        for name, path in names(folder, ext).items():
            dst = os.path.join(OUT, folder, name + ext)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(path, dst)
    print("wrote %s" % OUT)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
