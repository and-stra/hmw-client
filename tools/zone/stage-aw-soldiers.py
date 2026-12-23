"""Stage the AW soldiers (Atlas + Sentinel) as the zone part `aw_soldiers` (DAY3-SIDE item 2).

Source: the AW zonetool dump `F:\\games\\Call of Duty Advanced Warfare\\dump\\assets` (H1 target:
xmodel .xmb, xsurface .xsb, material .json, streamed images .h1Image + _streamN.pixels). The models
and their materials are dumped with the zone-wide form the NIGHT3 work found:

    dumpasset xmodel <model> <zone> --target h1
    dumpasset xmodelsurfs <surface> <zone> --target h1
    dumpasset material <material> <zone> --target h1
    dumpasset image <image> <zone> --target h1

(zones: Atlas `atlas_pmc_*` + `head_m_gen_*_atlas_pmc` = seoul, Sentinel `sentinel_body_*` +
`sentinel_head_*` + `viewhands_player_sentinel` = sanfran; `viewmodel_base_viewhands` = common_mp.)

Content (adds only):
  * 5 bodies + 5 heads per faction (Atlas = `atlas_pmc_*`, Sentinel = `sentinel_body_*`), the 1P hands
    (`viewmodel_base_viewhands` = AW's Atlas viewhands, `viewhands_player_sentinel` = Sentinel's),
  * every surface (all 5 LODs) and every material of those models,
  * every image those materials sample (images that a loaded zone already ships are skipped: one name
    lives in one zone),
  * AW's techset names rewritten to loaded H1 character techsets (no AW techset ships: an AW techset
    has no .technique/.vertexdecl/.cso - the AW-FINISH F2 crash class).

    python tools\\zone\\stage-aw-soldiers.py            # dry run: rows, sizes, what is missing
    python tools\\zone\\stage-aw-soldiers.py --write    # write work\\stage\\aw_soldiers
"""
import argparse
import glob
import io
import json
import os
import shutil
import sys

ASSETS = r"F:\games\Call of Duty Advanced Warfare\dump\assets"
STAGE = r"F:\hmw-workspace\work\stage\aw_soldiers"
LISTING = r"F:\games\Call of Duty Modern Warfare Remastered\asset_listing\h1"

LOADED = [
    "mwx_attachments", "mwx_factions", "mwx_gameplay", "mwx_mw2_rifles", "mwx_mw2_secondaries",
    "mwx_mw2_smg_lmg_sniper", "mwx_ui", "mwx_weapons", "common_mp", "common_core_mp",
    "techsets_common_mp", "techsets_common_core_mp", "ui_mp", "patch_common_mp", "patch_ui_mp",
    "patch_common_core_mp", "code_post_gfx_mp", "patch_code_post_gfx_mp", "hmw_pre_gfx",
    "hmw_files", "hmw_post_gfx", "eng_hmw_common", "hmw_patch_common_mp", "hmw_patch_ui_mp",
    "hmw_patch_code_post_gfx_mp",
]

# (faction, class, body model, head model, zone of both)
FACTIONS = {
    "atlas": {
        "bodies": [("assault", "atlas_pmc_assault_gideon"), ("smg", "atlas_pmc_smg"),
                   ("lmg", "atlas_pmc_body"), ("sniper", "atlas_pmc_smg_asi"),
                   ("shotgun", "atlas_pmc_body")],
        "heads": [("assault", "head_m_gen_asi_kang_atlas_pmc"),
                  ("smg", "head_m_gen_cau_barton_atlas_pmc"),
                  ("lmg", "head_m_gen_cau_clark_atlas_pmc"),
                  ("sniper", "head_m_gen_cau_young_atlas_pmc"),
                  ("shotgun", "head_m_gen_asi_kang_atlas_pmc")],
        "hands": ["viewmodel_base_viewhands"],
        "zone": "seoul",
    },
    "sentinel": {
        "bodies": [("assault", "sentinel_body_a"), ("smg", "sentinel_body_b"),
                   ("lmg", "sentinel_body_c"), ("sniper", "sentinel_body_c"),
                   ("shotgun", "sentinel_body_b")],
        "heads": [("assault", "sentinel_head_a"), ("smg", "sentinel_head_b"),
                  ("lmg", "sentinel_head_c"), ("sniper", "sentinel_head_c"),
                  ("shotgun", "sentinel_head_b")],
        "hands": ["viewhands_player_sentinel"],
        "zone": "sanfran",
    },
}

HANDS_ZONE = {"viewmodel_base_viewhands": "common_mp", "viewhands_player_sentinel": "sanfran"}

# AW's Atlas viewhands model is called `viewmodel_base_viewhands`, a name H1 already ships (its own
# stock viewhands model, in common_mp) - a same-name asset never wins over the loaded stock copy
# (docs/subsystems/zones.md). Staged as an `mwx_` copy like the tag-fixed weapon models
# (tools\zone\gen-fix-models.py): only the header name at offset 688 is rewritten, the model's part
# name and its surfaces stay as they are.
RENAME = {"viewmodel_base_viewhands": "mwx_viewhands_atlas"}

# AW techset -> loaded H1 character techset (every target is in techsets_common_mp, checked below)
TECHSET_DEFAULT = "mc_l_sm_r0c0_nfwpf"
TECHSET_SPEC = "mc_l_sm_r0c0n0sd0_nfwpf"
TECHSET_DETAIL = "mc_l_sm_r0c0d0n0sd0p0_nfwpf"
TECHSET_BLEND = "mc_l_sm_ndw_b0c0n0_nfwpf_frt_im_aat"
TECHSET_ADD = "effect_add_nofog_ndw"
TECHSET_UNLIT = "m_unlit_replace_lin_nfwpf"


def map_techset(name):
    n = (name or "").lower()
    if "add" in n:
        return TECHSET_ADD
    if "unlit" in n or "replace" in n:
        return TECHSET_UNLIT
    if "_b0" in n:
        return TECHSET_BLEND
    if "_d0" in n:
        return TECHSET_DETAIL
    if "sd0" in n or "sr0" in n:
        return TECHSET_SPEC
    return TECHSET_DEFAULT


def listing(kind):
    names = set()
    for zone in LOADED:
        path = os.path.join(LISTING, zone + ".zone")
        if not os.path.exists(path):
            continue
        for line in io.open(path, encoding="utf-8", errors="replace"):
            line = line.strip()
            if line.startswith(kind + ","):
                names.add(line.split(",", 1)[1])
    return names


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--stage", default=STAGE)
    args = ap.parse_args()

    have = {
        "xmodel": listing("xmodel"),
        "xsurface": listing("xmodelsurfs"),
        "material": listing("material"),
        "image": listing("image"),
        "techset": listing("techset"),
    }
    for target in (TECHSET_DEFAULT, TECHSET_SPEC, TECHSET_DETAIL, TECHSET_BLEND, TECHSET_ADD,
                   TECHSET_UNLIT):
        if target not in have["techset"]:
            print("MISSING techset in the loaded zones: %s" % target)
            return 2

    # the model list
    models = []   # (model, zone)
    for faction, data in FACTIONS.items():
        for _, model in data["bodies"] + data["heads"]:
            models.append((model, data["zone"]))
        for model in data["hands"]:
            models.append((model, HANDS_ZONE[model]))
    models = sorted(set(models))

    stage = args.stage
    sizes = {"xmodel": 0, "xsurface": 0, "material": 0, "image": 0}
    counted = set()
    rows = []
    skipped = {"xmodel": [], "xsurface": [], "material": [], "image": []}
    rewritten = {}
    missing = []

    def put(src, rel, kind):
        if rel not in counted:
            counted.add(rel)
            sizes[kind] += os.path.getsize(src)
        if args.write:
            target = os.path.join(stage, rel)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(src, target)

    # ---- models + surfaces
    surfaces = {}
    for dirpath, _, files in os.walk(os.path.join(ASSETS, "xsurface")):
        for n in files:
            if n.endswith(".xsb"):
                surfaces[n[:-4]] = os.path.join(dirpath, n)

    for model, zone in models:
        path = os.path.join(ASSETS, "xmodel", model + ".xmb")
        if not os.path.exists(path):
            missing.append("xmodel " + model)
            continue
        staged_name = RENAME.get(model, model)
        if staged_name in have["xmodel"]:
            skipped["xmodel"].append(staged_name)
        else:
            data = io.open(path, "rb").read()
            if staged_name != model:
                needle = model.encode() + b"\x00"
                if data.find(needle) != 688:
                    print("RENAME: %s does not carry its name at offset 688, not renamed" % model)
                    return 2
                data = data[:688] + staged_name.encode() + b"\x00" + data[688 + len(needle):]
            rel = os.path.join("xmodel", staged_name + ".xmb")
            if rel not in counted:
                counted.add(rel)
                sizes["xmodel"] += len(data)
            if args.write:
                target = os.path.join(stage, rel)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                io.open(target, "wb").write(data)
            rows.append("xmodel,%s" % staged_name)

        text = io.open(path, "rb").read().decode("latin-1")
        import re
        found = set(re.findall(r"[a-z0-9_]+_lod\d+[a-z0-9_]*", text))
        if model == "viewmodel_base_viewhands":
            found.add("vm_atlas_military400")
        if model == "viewhands_player_sentinel":
            found.add("vm_sentinel_mitchel_prosthetic_lodvm400")
        if not found:
            missing.append("surfaces of " + model)
        for s in sorted(found):
            if s in have["xsurface"]:
                skipped["xsurface"].append(s)
                continue
            if s not in surfaces:
                missing.append("xsurface " + s)
                continue
            put(surfaces[s], os.path.join("xsurface", s + ".xsb"), "xsurface")
            rows.append("xmodelsurfs,%s" % s)

    # ---- materials (techset rewritten) + images
    materials = {}
    for path in glob.glob(os.path.join(ASSETS, "materials", "**", "*.json"), recursive=True):
        try:
            doc = json.load(io.open(path, encoding="utf-8-sig", errors="replace"))
        except ValueError:
            continue
        if doc.get("name"):
            materials[doc["name"]] = (path, doc)

    images = {}
    for sub in ("images", "streamed_images"):
        for dirpath, _, files in os.walk(os.path.join(ASSETS, sub)):
            for n in files:
                images.setdefault(n.split(".")[0] if n.endswith(".h1Image") else None, dirpath)

    for model, zone in models:
        path = os.path.join(ASSETS, "xmodel", model + ".xmb")
        if not os.path.exists(path):
            continue
        text = io.open(path, "rb").read().decode("latin-1")
        import re
        for name in sorted(set(re.findall(r"(?:^|[\x00-\x20])((?:mc|ms|m)/[a-z0-9_/]+)", text))):
            if name in have["material"]:
                skipped["material"].append(name)
                continue
            if name not in materials:
                missing.append("material " + name)
                continue
            src, doc = materials[name]
            target_techset = map_techset(doc.get("techniqueSet->name"))
            rewritten[doc.get("techniqueSet->name")] = target_techset
            out = dict(doc)
            out["techniqueSet->name"] = target_techset
            rel = os.path.join("materials", name.split("/")[0], name.split("/")[-1] + ".json")
            sizes["material"] += len(json.dumps(out, indent=4))
            if args.write:
                target = os.path.join(stage, rel)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                io.open(target, "w", encoding="utf-8", newline="\n").write(
                    json.dumps(out, indent=4) + "\n")
            rows.append("material,%s" % name)
            for slot in doc.get("textureTable") or []:
                img = slot.get("image")
                if not img or img in have["image"]:
                    if img:
                        skipped["image"].append(img)
                    continue
                if img not in images:
                    missing.append("image " + img)
                    continue
                head = glob.glob(os.path.join(images[img], img + ".h1Image"))
                pixels = glob.glob(os.path.join(images[img], img + "_stream*.pixels"))
                # an image whose dump carries no _streamN.pixels is not streamed: stage it as a
                # resident image (images\<name>.h1Image carries the data inline), else the build
                # stops with "streamed image <x> has no _streamN.pixels files"
                folder = "streamed_images" if pixels else "images"
                for path in head + pixels:
                    rel = os.path.join(folder, os.path.basename(path))
                    put(path, rel, "image")
                rows.append("image,%s" % img)

    rows = sorted(set(rows), key=lambda r: (r.split(",", 1)[0], r))
    csv = ("// part \"aw_soldiers\" - AW's Atlas and Sentinel soldiers: 5 bodies + 5 heads per faction\n"
           "// (atlas_pmc_* / sentinel_body_*), the 1P hands, their surfaces, materials (H1 character\n"
           "// techsets) and textures. Staged by tools\\zone\\stage-aw-soldiers.py from the AW zonetool\n"
           "// dump (--target h1).\n" + "\n".join(rows) + "\n")
    if args.write:
        os.makedirs(stage, exist_ok=True)
        io.open(os.path.join(stage, "aw_soldiers.csv"), "w", encoding="utf-8",
                newline="\n").write(csv)

    print("%d models, %d rows" % (len(models), len(rows)))
    for kind, size in sizes.items():
        print("  %-9s %8.2f MB" % (kind, size / 1048576.0))
    print("  %-9s %8.2f MB %s" % ("total", sum(sizes.values()) / 1048576.0,
                                  "written" if args.write else "dry run"))
    print("techsets: %s" % ", ".join("%s -> %s" % (k, v) for k, v in sorted(rewritten.items())))
    for kind, names in skipped.items():
        if names:
            print("skipped %s already in a loaded zone (%d): %s" % (
                kind, len(set(names)), ", ".join(sorted(set(names)))))
    if missing:
        print("MISSING (%d): %s" % (len(missing), ", ".join(sorted(set(missing)))))
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
