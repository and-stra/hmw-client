"""Stage the assets an AW map port asks for but no loaded zone has (PT-FIX item E).

The AW map zones are ported with a hand-written row list (tools\\aw-port\\port-map.ps1,
generatecsv + the map GSC), so a model/fx/material that only the map's own script or an
entity references never reached our built map fastfile. This script reads the missing list
(the exact format of mwx-logs\\missing-assets.log: "type,name" per line), finds every asset in
the AW map dump (`zonetool.exe -game s1 dumpmap <map> --target h1`) and copies it plus its
build closure into work\\dump\\aw_map_assets, one shared source for every AW map, which the
repack.ps1 part `aw_map_assets` (mwx_gameplay) builds.

    python tools\\zone\\stage-aw-map-assets.py --map mp_dam --names work\\aw-missing-mp_dam.txt
    python tools\\zone\\stage-aw-map-assets.py --map mp_dam --names ... --write

The closure walk is the same one stage-stock-props.py uses: the .xmb names its surfaces
(`*_lod*`) and materials (`m/`, `me/`, `mc/`, `ms/`, `wc/`), each material JSON names its
images (textureTable). Images are looked up in images\\ first, then streamed_images\\.
"""
import argparse
import glob
import io
import json
import os
import re
import shutil

AW = r"F:\games\Call of Duty Advanced Warfare"
WORK = r"F:\hmw-workspace\work"
OUT = os.path.join(WORK, "dump", "aw_map_assets")
MATERIAL_DIRS = ("m", "me", "mc", "ms", "wc")
STRING = re.compile(rb"[ -~]{4,}")


def strings(path):
    return [s.decode("latin-1") for s in STRING.findall(io.open(path, "rb").read())]


class Stager:
    def __init__(self, src, write, extra_sources=None):
        self.src = src
        self.roots = [src] + [r for r in (extra_sources or []) if os.path.isdir(r)]
        self.write = write
        self.files = {}     # relative build-source path -> source path
        self.rows = set()
        self.missing = []
        self.techsets_done = set()

    def find(self, rel):
        for root in self.roots:
            path = os.path.join(root, rel)
            if os.path.isfile(path):
                return path
        return None

    def add(self, rel, row):
        path = self.find(rel)
        if path is None:
            self.missing.append(row)
            return False
        self.files[rel] = path
        self.rows.add(row)
        return True

    def image(self, name):
        for sub in ("images", "streamed_images"):
            rel = os.path.join(sub, name + ".h1Image")
            found = self.find(rel)
            if found is not None:
                self.add(rel, "image," + name)
                if sub == "streamed_images":
                    # a streamed image needs its _streamN.pixels next to the header, or the build
                    # fails ("has no _streamN.pixels files - the dump is incomplete")
                    base = os.path.basename(found)[:-len(".h1Image")]
                    folder = os.path.dirname(found)
                    for pixels in sorted(glob.glob(os.path.join(folder, base + "_stream*.pixels"))):
                        self.files[os.path.join("streamed_images", os.path.basename(pixels))] = pixels
                return True
        self.missing.append("image/" + name)
        return False

    def material(self, name):
        """name is the asset name as referenced: "m/mtl_x", "ms/mtl_x" or plain "mtl_x"."""
        parts = name.split("/", 1)
        if len(parts) == 2 and parts[0] in MATERIAL_DIRS:
            rel = os.path.join("materials", parts[0], parts[1] + ".json")
        else:
            rel = os.path.join("materials", name + ".json")
        if not self.add(rel, "material," + name):
            return False
        try:
            data = json.load(io.open(self.find(rel), encoding="utf-8"))
        except Exception as error:  # a broken material JSON is worth a line, not a crash
            self.missing.append("material-json/" + name + " (" + str(error) + ")")
            return False
        for tex in data.get("textureTable", []) or []:
            image = tex.get("image")
            if image:
                self.image(image)
        self.techset(data.get("techniqueSet->name"))
        return True

    def techset(self, name):
        """The AW material's techset (2d_s1, m_l_sm_..._s1): the H1 build needs the techset asset and
        its state/constantbuffer files next to the material, or it fails with "stateinfo ... missing"."""
        if not name or name in self.techsets_done:
            return
        self.techsets_done.add(name)
        root = None
        for candidate in self.roots:
            if os.path.isfile(os.path.join(candidate, "techsets", name + ".techset")):
                root = candidate
                break
        if root is None:
            self.missing.append("techset/" + name)
            return
        for rel in (os.path.join("techsets", name + ".techset"),
                    os.path.join("techsets", name + ".techset.txt")):
            if os.path.isfile(os.path.join(root, rel)):
                self.files[rel] = os.path.join(root, rel)
        self.rows.add("techset," + name)
        for sub in ("state", "constantbuffer"):
            folder = os.path.join(root, "techsets", sub, name)
            for path in glob.glob(os.path.join(folder, "**", "*"), recursive=True):
                if os.path.isfile(path):
                    rel = os.path.relpath(path, root)
                    self.files[rel] = path

    def xmodel(self, name):
        if not self.add(os.path.join("xmodel", name + ".xmb"), "xmodel," + name):
            return False
        toks = strings(self.find(os.path.join("xmodel", name + ".xmb")))
        for surf in sorted({t for t in toks if re.search(r"_lod\d", t) and not re.search(r"/", t)}):
            self.add(os.path.join("xsurface", surf + ".xsb"), "xmodelsurfs," + surf)
        for mat in sorted({t for t in toks if t.split("/")[0] in MATERIAL_DIRS and t.count("/") == 1}):
            self.material(mat)
        return True

    def fx(self, name):
        self.add(os.path.join("effects", name + ".fxe"), "fx," + name)

    def sound(self, name):
        self.add(os.path.join("sounds", name + ".json"), "sound," + name)

    def loaded_sound(self, name):
        self.add(os.path.join("loaded_sound", name + ".json"), "loaded_sound," + name)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", required=True)
    ap.add_argument("--names", required=True)
    ap.add_argument("--any", action="store_true",
                    help="also look in every other dumped AW map (assets are often shared)")
    ap.add_argument("--skip", default="",
                    help="regex of asset names to leave out (e.g. an AW weapon or untextured model)")
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    src = os.path.join(AW, "dump", args.map)
    if not os.path.isdir(src):
        raise SystemExit("%s is not dumped yet (%s)" % (args.map, src))

    extra = []
    if args.any:
        extra = [os.path.join(AW, "dump", d) for d in sorted(os.listdir(os.path.join(AW, "dump")))
                 if os.path.isdir(os.path.join(AW, "dump", d))]
    stager = Stager(src, args.write, extra)
    handlers = {
        "xmodel": stager.xmodel,
        "material": stager.material,
        "image": stager.image,
        "fx": stager.fx,
        "sound": stager.sound,
        "loaded_sound": stager.loaded_sound,
    }

    unknown = []
    skip = re.compile(args.skip) if args.skip else None
    for line in io.open(args.names, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        kind, _, name = line.partition(",")
        if skip is not None and skip.search(name):
            continue
        handler = handlers.get(kind)
        if handler is None:
            unknown.append(line)
            continue
        handler(name)

    print("%s: files %d, rows %d, missing %d, unknown %d"
          % (args.map, len(stager.files), len(stager.rows), len(stager.missing), len(unknown)))
    for m in stager.missing:
        print("  missing", m)
    for u in unknown:
        print("  unknown", u)

    if not args.write:
        return
    os.makedirs(OUT, exist_ok=True)
    for rel, path in stager.files.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if not os.path.isfile(dst):
            shutil.copyfile(path, dst)
    manifest = os.path.join(OUT, "aw_map_assets.csv")
    existing = set()
    if os.path.isfile(manifest):
        existing = {l.strip() for l in io.open(manifest, encoding="utf-8") if l.strip().startswith(("xmodel,", "xmodelsurfs,", "material,", "image,", "fx,", "sound,", "loaded_sound,", "techset,"))}
    rows = existing | stager.rows
    with io.open(manifest, "w", encoding="utf-8", newline="") as f:
        f.write("// AW map assets no loaded zone has (PT-FIX item E) - tools\\zone\\stage-aw-map-assets.py\r\n")
        f.write("\r\n".join(sorted(rows)) + "\r\n")
    print("wrote %s (%d rows)" % (manifest, len(rows)))


if __name__ == "__main__":
    main()
