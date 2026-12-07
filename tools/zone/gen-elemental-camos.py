"""Elemental camos (Ice, Lava, Storm, Water, Fire, Gas, Doomsday, Toxic Waste) for the MWR guns (7 Dec 2026).

The camo table gives these camos a material suffix (column 10: `_ice`, ...). For a model material
`X_camo` the engine draws `X<suffix>` instead (HMW's 41 of 41 elemental materials in hmw_ar1 follow
`X_camo` -> `X_<element>`). HMW made them only for its MW2 guns, so on every MWR gun (stock and
DLC) these camos showed the bare gun (in-game camo sheets, reports\\camo-shots).

For every MWR camo material this writes one material per element: HMW's element material of the
MW2 ACR (`m/mtl_h2_acr_body_<element>`) is the recipe - same flow techset, constants and element
textures - with the gun's own textures (colour, normal, spec, occlusion, mask: the slots the ACR's
`_camo` material fills from its own gun) taken from the MWR material. Both camo materials share
the slot layout (the type hashes below), so the swap is per slot. The techset state and constant
buffer files are the ACR element material's (same techset, same constants).

Sources: stock base-gun camo materials (defined in techsets_common_mp; dump in
work\\common-mats\\dump\\techsets_common_mp, made with `x64zt dumpzone techsets_common_mp`) and the
MWR DLC guns' (work\\dump\\hmw_mwr_weapons, built into mwx_weapons). The stock images are written as
references (`image,,name`): techsets_common_mp loads before our zones.

    python tools\\zone\\gen-elemental-camos.py            # dry run
    python tools\\zone\\gen-elemental-camos.py --write    # write work\\dump\\mwx_camos
"""
import argparse
import io
import json
import os
import shutil

DUMP = r"F:\hmw-workspace\work\dump"
STOCK = r"F:\hmw-workspace\work\common-mats\dump\techsets_common_mp"
DLC = os.path.join(DUMP, "hmw_mwr_weapons")
TEMPLATE = os.path.join(DUMP, "hmw_ar1")
TEMPLATE_NAME = "m/mtl_h2_acr_body_%s"
OUT = os.path.join(DUMP, "mwx_camos")

ELEMENTS = ["ice", "lava", "storm", "water", "fire", "gas", "doomsday", "toxic_waste"]
# texture slots (typeHash) that belong to the gun: kept from the MWR material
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


def camo_materials(root):
    out = {}
    base = os.path.join(root, "materials", "m")
    for name in sorted(os.listdir(base)):
        if name.startswith("mtl_wpn_h1_") and name.endswith("_camo.json"):
            out["m/" + name[:-5]] = load(os.path.join(base, name))
    return out


def element_material(source, template, name):
    out = dict(template)
    out["name"] = name
    for key in ("gameFlags", "sortKey", "surfaceTypeBits", "cameraRegion", "materialType"):
        out[key] = source[key]
    gun = {t["typeHash"]: t for t in source["textureTable"] if t["typeHash"] in GUN_SLOTS}
    table = []
    for t in template["textureTable"]:
        table.append(dict(gun[t["typeHash"]]) if t["typeHash"] in gun else dict(t))
    out["textureTable"] = table
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    templates = {e: load(os.path.join(TEMPLATE, "materials", TEMPLATE_NAME % e + ".json")) for e in ELEMENTS}
    techset = templates["ice"]["techniqueSet->name"]
    if any(t["techniqueSet->name"] != techset for t in templates.values()):
        raise SystemExit("element templates use different techsets")

    dlc = camo_materials(DLC)
    stock = {k: v for k, v in camo_materials(STOCK).items() if k not in dlc}
    sources = dict(stock)
    sources.update(dlc)

    materials = {}
    refs = set()
    missing_slots = 0
    for name, source in sources.items():
        have = {t["typeHash"] for t in source["textureTable"]}
        if not GUN_SLOTS & have:
            continue
        missing_slots += len((GUN_SLOTS - {3135443286}) - have)
        base = name[:-len("_camo")]
        for e in ELEMENTS:
            m = element_material(source, templates[e], "%s_%s" % (base, e))
            materials[m["name"]] = m
            for t in m["textureTable"]:
                if name in stock or t["typeHash"] not in GUN_SLOTS:
                    refs.add(t["image"])

    print("sources: %d stock + %d DLC camo materials -> %d element materials (%s)"
          % (len(stock), len(dlc), len(materials), ", ".join(ELEMENTS)))
    print("image references: %d; gun slots the MWR materials lack: %d" % (len(refs), missing_slots))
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
        for kind, exts in (("state", ("statebits", "statebitsmap", "stateinfo")), ("constantbuffer", ("cbi", "cbt"))):
            for ext in exts:
                src = os.path.join(TEMPLATE, "techsets", kind, techset, src_name.replace("/", os.sep) + "." + ext)
                dst = os.path.join(OUT, "techsets", kind, techset, name.replace("/", os.sep) + "." + ext)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copyfile(src, dst)
    with io.open(os.path.join(OUT, "mwx_camos.csv"), "w", encoding="utf-8", newline="\r\n") as f:
        f.write("// elemental camos for the MWR guns - tools\\zone\\gen-elemental-camos.py\n")
        for image in sorted(refs):
            f.write("image,,%s\n" % image)
        for name in sorted(materials):
            f.write("material,%s\n" % name)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
