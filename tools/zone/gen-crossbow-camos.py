"""Elemental camos (Ice ... Toxic Waste) for the AW exo crossbow (PT-FIX-2, camos item).

`tools\\zone\\gen-elemental-camos.py` covers the MWR gun materials (`mtl_wpn_h1_*_camo`), not the AW
crossbow: its camo material is `m/mtl_crossbow_camo`, so the engine asks for
`m/mtl_crossbow_<element>` and HMW ships none - the game returned the DEFAULT material and the camo
showed the checkerboard.

The recipe is the same as the MWR gun ones: HMW's MW2 ACR element material
(`m/mtl_h2_acr_body_<element>`) is the shader (same flow/emissive techset, same constants), and the
gun's own textures (colour, normal, spec, occlusion, mask) replace the ACR's. The crossbow material
fills the same slots, so the swap is per slot. The techset state / constant buffer files are the
template's (one per material name).

    python tools\\zone\\gen-crossbow-camos.py            # dry run
    python tools\\zone\\gen-crossbow-camos.py --write    # write work\\dump\\mwx_crossbow_camos
"""
import argparse
import io
import json
import os
import shutil

DUMP = r"F:\hmw-workspace\work\dump"
SOURCE = os.path.join(DUMP, "hmw_aw_weapons", "materials", "m", "mtl_crossbow_camo.json")
TEMPLATE = os.path.join(DUMP, "hmw_ar1")
TEMPLATE_NAME = "m/mtl_h2_acr_body_%s"
OUT = os.path.join(DUMP, "mwx_crossbow_camos")
NAME = "m/mtl_crossbow_%s"

ELEMENTS = ["ice", "lava", "storm", "water", "fire", "gas", "doomsday", "toxic_waste"]
GUN_SLOTS = {
    2695565377,  # colour map
    1507003663,  # normal map
    887934131,   # specular map
    1610742065,  # occlusion
    3135443286,  # mask
    3447584578,  # env BRDF LUT
}


def load(path):
    return json.load(io.open(path, "r", encoding="utf-8"))


def element_material(source, template, name):
    out = dict(template)
    out["name"] = name
    for key in ("gameFlags", "sortKey", "surfaceTypeBits", "cameraRegion", "materialType"):
        out[key] = source[key]
    gun = {t["typeHash"]: t for t in source["textureTable"] if t["typeHash"] in GUN_SLOTS}
    out["textureTable"] = [dict(gun[t["typeHash"]]) if t["typeHash"] in gun else dict(t)
                           for t in template["textureTable"]]
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    source = load(SOURCE)
    templates = {e: load(os.path.join(TEMPLATE, "materials", TEMPLATE_NAME % e + ".json"))
                 for e in ELEMENTS}
    techset = templates["ice"]["techniqueSet->name"]
    if any(t["techniqueSet->name"] != techset for t in templates.values()):
        raise SystemExit("element templates use different techsets")

    materials = {}
    refs = set()
    for e in ELEMENTS:
        m = element_material(source, templates[e], NAME % e)
        materials[m["name"]] = m
        for t in m["textureTable"]:
            if t["typeHash"] not in GUN_SLOTS:
                refs.add(t["image"])

    print("crossbow camo material -> %d element materials (%s)" % (len(materials), ", ".join(ELEMENTS)))
    print("image references: %d" % len(refs))
    if not args.write:
        return

    if os.path.isdir(OUT):
        raise SystemExit("%s exists - move it to F:\\archive first" % OUT)
    for name, m in materials.items():
        path = os.path.join(OUT, "materials", name.replace("/", os.sep) + ".json")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with io.open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(m, f, indent=4)
            f.write("\n")
        element = name.rsplit("_", 1)[1] if not name.endswith("toxic_waste") else "toxic_waste"
        src_name = TEMPLATE_NAME % element
        for kind, exts in (("state", ("statebits", "statebitsmap", "stateinfo")),
                           ("constantbuffer", ("cbi", "cbt"))):
            for ext in exts:
                src = os.path.join(TEMPLATE, "techsets", kind, techset,
                                   src_name.replace("/", os.sep) + "." + ext)
                dst = os.path.join(OUT, "techsets", kind, techset,
                                   name.replace("/", os.sep) + "." + ext)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copyfile(src, dst)
    with io.open(os.path.join(OUT, "mwx_crossbow_camos.csv"), "w", encoding="utf-8",
                 newline="\r\n") as f:
        f.write("// elemental camos for the AW exo crossbow - tools\\zone\\gen-crossbow-camos.py\n")
        for image in sorted(refs):
            f.write("image,,%s\n" % image)
        for name in sorted(materials):
            f.write("material,%s\n" % name)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
