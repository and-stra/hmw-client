"""Stage the prop-hunt madprops models from the stock patch_common_mp dump (round 2, 10 Dec).

The seven models of HMW's madprops list (`maps\\mp\\gametypes\\_hodgepodge_ph.gsc`
populateproplist) are in the stock patch_common_mp zone, which HMW's rebuilt
hmw_patch_common_mp replaces, so prop hunt on any map asked for models no loaded zone had
(mwx-logs\\missing-assets.log: 7 xmodel rows).

For every model this walks the build-source closure: the .xmb names its surfaces
(`*_lod*`) and materials (`m/*`), each material JSON names its images. Everything is copied
into GAME\\dump\\stock_props in the zonetool build layout plus a `<zone>.csv` manifest, which
the repack.ps1 part `stock_props` (mwx_factions) builds.

    python tools\\zone\\stage-stock-props.py            # dry run
    python tools\\zone\\stage-stock-props.py --write    # write GAME\\dump\\stock_props
"""
import argparse
import io
import json
import os
import re
import shutil

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work"
SRC = os.path.join(GAME, "dump", "patch_common_mp")
OUT = os.path.join(WORK, "dump", "stock_props")
MODELS = [
    "com_cardboardbox06", "com_computer_case", "com_propane_tank", "com_trashbag",
    "com_trashbag2_white", "me_banana_box1", "fs_h1_mwr_com_tv1_cinematic",
]
STRING = re.compile(rb"[ -~]{4,}")


def strings(path):
    return [s.decode("latin-1") for s in STRING.findall(io.open(path, "rb").read())]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    files = {}      # relative build-source path -> source path
    rows = set()    # "type,name"
    missing = []

    for model in MODELS:
        xmb = os.path.join(SRC, "xmodel", model + ".xmb")
        if not os.path.isfile(xmb):
            missing.append("xmodel/" + model)
            continue
        files[os.path.join("xmodel", model + ".xmb")] = xmb
        rows.add("xmodel," + model)

        toks = strings(xmb)
        surfaces = sorted({t for t in toks if re.search(r"_lod\d", t) and not t.startswith("m/")})
        materials = sorted({t for t in toks if t.startswith("m/")})

        for surf in surfaces:
            xsb = os.path.join(SRC, "xsurface", surf + ".xsb")
            if not os.path.isfile(xsb):
                missing.append("xsurface/" + surf)
                continue
            files[os.path.join("xsurface", surf + ".xsb")] = xsb
            rows.add("xmodelsurfs," + surf)

        for mat in materials:
            name = mat[2:]
            path = os.path.join(SRC, "materials", "m", name + ".json")
            if not os.path.isfile(path):
                missing.append("material/" + mat)
                continue
            files[os.path.join("materials", "m", name + ".json")] = path
            rows.add("material," + mat)
            data = json.load(io.open(path, encoding="utf-8"))
            for tex in data.get("textureTable", []):
                image = tex.get("image")
                if not image:
                    continue
                img = os.path.join(SRC, "images", image + ".h1Image")
                if not os.path.isfile(img):
                    missing.append("image/" + image)
                    continue
                files[os.path.join("images", image + ".h1Image")] = img
                rows.add("image," + image)

    print("models %d, files %d, rows %d, missing %d" % (len(MODELS), len(files), len(rows), len(missing)))
    for m in missing:
        print("  missing", m)
    if not args.write:
        return
    if os.path.isdir(OUT):
        raise SystemExit("%s exists - move it to F:\\archive first" % OUT)
    for rel, src in files.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
    io.open(os.path.join(OUT, "stock_props.csv"), "w", encoding="utf-8", newline="").write(
        "// prop-hunt madprops models from the stock patch_common_mp - tools\\zone\\stage-stock-props.py\r\n"
        + "\r\n".join(sorted(rows)) + "\r\n")
    print("wrote", OUT)


if __name__ == "__main__":
    main()
