"""Stage the stock H1 under-barrel models as a build source (NIGHT2-SIDE-1) - NOT WIRED, see below.

NIGHT-SIDE item 4 concluded that the M203 (M16 GL), the masterkey shotgun and the M203
no-optics variant drew nothing because `attach_h1_launcher_m203_vm/_npc/_nooptics_vm` and
`viewmodel_shotgun` were "in no zone source" (`GAME\\zone_source\\*.csv` = 0 rows). That check
looked at OUR zone sources only, which never list stock content.

Verified 23 Dec (NIGHT2-SIDE item 1): the models are in the zones the client loads. The debug
RPC `model_bounds` on a running client answers `loaded: true` with real bounds for all five:
attach_h1_launcher_m203_vm, attach_h1_launcher_m203_npc, attach_h1_launcher_m203_nooptics_vm,
viewmodel_shotgun, weapon_shotgun. Sources: the stock `common_mp` (loaded after
`hmw_patch_common_mp`; its dump builds all five models and their surfaces) and
`hmw_patch_common_mp` (the vm/nooptics_vm variants). So nothing is missing and this part must
NOT be built: it would ship 13 same-name duplicates of stock/HMW assets that differ in content
(zone-check: 13 collisions against hmw_patch_common_mp and hmw_ar1) and change nothing on screen.
The under-barrel fault is in the draw path (WeaponAttachment->viewModels for type 1), not in the
zone content - see reports\\NIGHT2-SIDE.md.

The tool stays because it is the scripted closure walk for these models (models + surfaces +
streamed pixels from the stock dump, materials + techsets from the zone we replace), so the
content can be shipped under `mwx_` names with a repointed attachment if that ever becomes the
fix.

    python tools\\zone\\stage-underbarrel.py            # dry run (report only)
    python tools\\zone\\stage-underbarrel.py --write     # write WORK\\stage\\underbarrel
"""
import argparse
import io
import json
import os
import re
import shutil

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work"
MODEL_ZONE = os.path.join(GAME, "dump", "common_mp")
MAT_ZONE = os.path.join(WORK, "dump", "hmw_mwr_weapons")
TECHSET_ZONES = [
    os.path.join(GAME, "dump", "hmw_patch_common_mp", "techsets"),
    os.path.join(GAME, "dump", "patch_common_mp", "techsets"),
]
OUT = os.path.join(WORK, "stage", "underbarrel")

# the four attachment models + the masterkey's world model
MODELS = [
    "attach_h1_launcher_m203_vm",
    "attach_h1_launcher_m203_npc",
    "attach_h1_launcher_m203_nooptics_vm",
    "viewmodel_shotgun",
    "weapon_shotgun",
]
STRING = re.compile(rb"[ -~]{4,}")


def strings(path):
    return [s.decode("latin-1") for s in STRING.findall(io.open(path, "rb").read())]


def read_manifest(path):
    """(built, referenced) sets of 'type,name' from a zonetool dump CSV."""
    built, ref = set(), set()
    if not os.path.isfile(path):
        return built, ref
    for line in io.open(path, encoding="utf-8", errors="replace"):
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        p = line.split(",")
        if len(p) >= 3 and p[1] == "":
            ref.add((p[0], ",".join(p[2:])))
        elif len(p) >= 2 and p[1]:
            built.add((p[0], p[1]))
    return built, ref


def find(dirs, rel):
    for d in dirs:
        path = os.path.join(d, rel)
        if os.path.isfile(path):
            return path
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    h_built, h_ref = read_manifest(os.path.join(MAT_ZONE, "hmw_mwr_weapons.csv"))
    files = {}       # relative path below OUT -> source path
    rows = []        # manifest rows (order kept for rows.txt first lines)
    rowset = set()
    missing = []
    notes = []

    def row(line):
        if line not in rowset:
            rowset.add(line)
            rows.append(line)

    materials = []   # (name, json path, build?)
    for model in MODELS:
        xmb = find([os.path.join(MODEL_ZONE, "xmodel")], model + ".xmb")
        if not xmb:
            missing.append("xmodel/" + model)
            continue
        files[os.path.join("xmodel", model + ".xmb")] = xmb
        row("xmodel," + model)

        toks = strings(xmb)
        surfaces = sorted({t for t in toks if re.search(r"_lod\d", t) and not t.startswith("m/")})
        for surf in surfaces:
            xsb = find([os.path.join(MODEL_ZONE, "xsurface")], surf + ".xsb")
            if not xsb:
                missing.append("xsurface/" + surf)
                continue
            files[os.path.join("xsurface", surf + ".xsb")] = xsb
            row("xmodelsurfs," + surf)

        for mat in sorted({t for t in toks if t.startswith("m/")}):
            if any(mat == m[0] for m in materials):
                continue
            path = find([os.path.join(MAT_ZONE, "materials")], os.path.join("m", mat[2:] + ".json"))
            if not path:
                notes.append("material %s: no JSON in the hmw_mwr_weapons dump -> reference" % mat)
                row("material,," + mat)
                continue
            build = mat in {n for t, n in h_built if t == "material"} or not (
                mat in {n for t, n in h_ref if t == "material"})
            if (mat not in {n for t, n in h_built if t == "material"}
                    and mat not in {n for t, n in h_ref if t == "material"}):
                notes.append("material %s: not in HMW's manifest -> built here (check zone-check)" % mat)
            materials.append((mat, path, build))

    images = []      # (name, [file paths])
    techsets = []
    for mat, path, build in materials:
        name = mat[2:]
        if build:
            files[os.path.join("materials", "m", name + ".json")] = path
            row("material," + mat)
        else:
            row("material,," + mat)
            notes.append("material %s: HMW's zone only references it -> reference row" % mat)
        data = json.load(io.open(path, encoding="utf-8"))
        ts = data.get("techniqueSet->name") or ""
        if ts:
            techsets.append(ts)
        for tex in data.get("textureTable") or []:
            image = tex.get("image")
            if not image or any(image == n for n, _ in images):
                continue
            files_img = []
            for zone in (MODEL_ZONE, MAT_ZONE):
                sd = os.path.join(zone, "streamed_images")
                head = os.path.join(sd, image + ".h1Image")
                if os.path.isfile(head):
                    files_img.append(head)
                    for f in sorted(os.listdir(sd)):
                        if f.startswith(image + "_stream"):
                            files_img.append(os.path.join(sd, f))
                    break
            if not files_img:
                plain = find([os.path.join(MODEL_ZONE, "images")], image + ".h1Image")
                if plain:
                    files_img.append(plain)
            images.append((image, files_img))

    for image, paths in images:
        if not paths:
            row("image,," + image)
            notes.append("image %s: not in the dumps -> reference (shared/loaded zone)" % image)
            continue
        # a streamed image is a header + _streamN.pixels payload; the stage folder decides the
        # row (streamed_images -> image,<name>), the pixels are that image's data
        sub = "streamed_images" if any("_stream" in os.path.basename(p) for p in paths) else "images"
        for p in paths:
            files[os.path.join(sub, os.path.basename(p))] = p
        row("image," + image)

    for ts in sorted(set(techsets)):
        if ("techset", ts) in h_built:
            # HMW's hmw_mwr_weapons builds it (the zone our mwx_weapons replaces), so the
            # materials that name it would lose it: build it here with its state data
            src = os.path.join(MAT_ZONE, "techsets", ts + ".techset")
            files[os.path.join("techsets", ts + ".techset")] = src
            txt = src + ".txt"
            if os.path.isfile(txt):
                files[os.path.join("techsets", ts + ".techset.txt")] = txt
            for sub in ("state", "constantbuffer"):
                d = os.path.join(MAT_ZONE, "techsets", sub, ts)
                if os.path.isdir(d):
                    for root, _dirs, names in os.walk(d):
                        for n in names:
                            p = os.path.join(root, n)
                            files[os.path.join("techsets", sub, ts,
                                               os.path.relpath(p, d))] = p
            row("techset," + ts)
            continue
        have = None
        for zone in TECHSET_ZONES:
            if os.path.isfile(os.path.join(zone, ts + ".techset")):
                have = zone
                break
        if have:
            row("techset,," + ts)
        else:
            row("techset,," + ts)
            notes.append("techset %s: no .techset file anywhere -> reference row (check the build)" % ts)

    print("models %d, files %d, rows %d, missing %d" % (len(MODELS), len(files), len(rows), len(missing)))
    for m in missing:
        print("  MISSING", m)
    for n in notes:
        print("  note:", n)
    print("  materials: " + ", ".join("%s(%s)" % (m[0][2:], "built" if m[2] else "ref") for m in materials))
    print("  images: " + ", ".join("%s(%s)" % (n, len(p) if p else "ref") for n, p in images))

    if not args.write:
        return
    if os.path.isdir(OUT):
        raise SystemExit("%s exists - move it to F:\\archive first" % OUT)
    for rel, src in files.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
    io.open(os.path.join(OUT, "rows.txt"), "w", encoding="utf-8", newline="").write(
        "# rows without a file of their own (techset references) - stage-underbarrel.py\r\n"
        + "\r\n".join(rows) + "\r\n")
    print("wrote", OUT)


if __name__ == "__main__":
    main()
