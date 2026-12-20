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

Two rules since AW-FIX-2-2 (a staged techset crashed every AW map at match start, 0x1406DC397):
- a material on a techset the usermaps also ship (`TECHSET_OVERRIDES`, today `2d_s1` -> H1's `2d`)
  is written with the replacement name and the AW techset is not staged (no row, no files);
- every technique a staged .techset.txt names must exist in the staged tree or in
  zonetool\\<zone>\\techsets, else the run fails with the techset and technique names.
"""
import argparse
import glob
import io
import json
import os
import re
import shutil
import struct

AW = r"F:\games\Call of Duty Advanced Warfare"
WORK = r"F:\hmw-workspace\work"
OUT = os.path.join(WORK, "dump", "aw_map_assets")
GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
ZONE = "mwx_gameplay"
MATERIAL_DIRS = ("m", "me", "mc", "ms", "wc")
STRING = re.compile(rb"[ -~]{4,}")
# A techset the usermaps ship must never be built into our zone: mwx_gameplay loads before them, so
# our copy wins. AW-FIX-2-2 (11 Dec): the AW maps' 2d UI materials came in on `2d_s1`; the staged
# .techset named `unlit_2d_s1`, but the staging script copies no techniques, so the built zone had a
# 2d_s1 with a null technique and every AW map crashed at match start (0x1406DC397). 2d_s1 and H1's
# `2d` (already in mwx_gameplay, technique present) are the same apart from the name, so the material
# is written with `2d` and the techset is not staged at all (no row, no files).
TECHSET_OVERRIDES = {"2d_s1": "2d"}


def strings(path):
    return [s.decode("latin-1") for s in STRING.findall(io.open(path, "rb").read())]


def dump_marker(buf, pos):
    """One marker of the v1 dump format (src/core/io/assetmanager.hpp): type, existing, payload."""
    kind = buf[pos]
    pos += 1
    if kind == 9:  # a shared asset/string: index + array index, no existing byte
        return None, pos + 8
    if buf[pos] == 0:
        return None, pos + 1
    pos += 1
    if kind == 8:  # array: element count, the raw data follows
        return ("array", struct.unpack_from("<I", buf, pos)[0]), pos + 4
    if kind in (6, 7):  # string / asset name
        end = buf.index(b"\0", pos)
        return buf[pos:end].decode("latin-1"), end + 1
    raise ValueError("dump marker type %d" % kind)


def technique_vertexdecls(path):
    """The vertexDecl names a dumped .technique names, in pass order (techset::dump_technique).

    Layout: the 0x10 header, the pass array (0x48 each), the technique name, then per pass the
    vertexShader/vertexDecl/hull/domain/pixel assets that are set and the argument array.
    """
    buf = io.open(path, "rb").read()
    pos = 0
    _, pos = dump_marker(buf, pos)  # MaterialTechniqueHeader, one element
    pos += 0x10
    marker, pos = dump_marker(buf, pos)  # MaterialPass array
    count = marker[1] if marker else 0
    passes = pos
    pos += 0x48 * count
    _, pos = dump_marker(buf, pos)  # the technique name
    decls = []
    for index in range(count):
        base = passes + index * 0x48
        pointers = struct.unpack_from("<5Q", buf, base)
        for field in range(5):
            if not pointers[field]:
                continue
            value, pos = dump_marker(buf, pos)
            if field == 1 and value:
                decls.append(value)
        if struct.unpack_from("<Q", buf, base + 0x40)[0]:
            marker, pos = dump_marker(buf, pos)  # MaterialShaderArgument array
            arguments = marker[1] if marker else 0
            data = pos
            pos += arguments * 0x10
            for argument in range(arguments):
                if buf[data + argument * 0x10] == 4:  # type 4 carries a float literal array
                    marker, pos = dump_marker(buf, pos)
                    pos += (marker[1] if marker else 0) * 4
    return sorted(set(decls))


class Stager:
    def __init__(self, src, write, extra_sources=None):
        self.src = src
        self.roots = [src] + [r for r in (extra_sources or []) if os.path.isdir(r)]
        self.write = write
        self.files = {}     # relative build-source path -> source path
        self.rows = set()
        self.missing = []
        self.techsets_done = set()
        self.rewrites = {}  # material rel path -> (source path, old techset, new techset)
        self.bad_techsets = []  # "techset/name: technique X" - a staged techset with no technique
        self.bad_vertexdecls = []  # "techset/name: technique X -> decl" - a pass the build would null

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
        techset = data.get("techniqueSet->name")
        if techset in TECHSET_OVERRIDES:
            # write the material JSON with the replacement techset (TECHSET_OVERRIDES); the AW
            # techset itself is not staged
            self.rewrites[rel] = (self.find(rel), techset, TECHSET_OVERRIDES[techset])
        else:
            self.techset(techset)
        return True

    def techset(self, name):
        """The AW material's techset (2d_s1, m_l_sm_..._s1): the H1 build needs the techset asset and
        its state/constantbuffer files next to the material, or it fails with "stateinfo ... missing".

        Every technique the .techset.txt names must exist where the build resolves it (the staged
        tree and the target zone's techsets): a techset built with a null technique crashes the
        renderer when a material uses it (AW-FIX-2-2, 0x1406DC397)."""
        if not name or name in self.techsets_done:
            return
        self.techsets_done.add(name)
        if name in TECHSET_OVERRIDES:
            return  # never staged (see TECHSET_OVERRIDES); the material is rewritten instead
        root = None
        for candidate in self.roots:
            if os.path.isfile(os.path.join(candidate, "techsets", name + ".techset")):
                root = candidate
                break
        if root is None:
            self.missing.append("techset/" + name)
            return
        txt = os.path.join(root, "techsets", name + ".techset.txt")
        bad = []
        if os.path.isfile(txt):
            bad = [t for t in self.techniques(txt) if not self.technique_path(t)]
            for technique in bad:
                self.bad_techsets.append("%s: %s" % (name, technique))
        if bad:
            return  # do not stage a techset the build cannot complete
        # AW-LAST A4 (13 Dec, 0x1406AE7C5): a pass whose vertexDecl the build cannot resolve keeps a
        # null pointer, and R_UpdateVertexDecl dereferences it before the engine's own null check.
        # Every decl a staged technique names must sit in techsets\ next to it.
        for technique in self.techniques(txt):
            for decl in technique_vertexdecls(self.technique_path(technique)):
                rel = os.path.join("techsets", decl + ".vertexdecl")
                found = self.find(rel)
                if found is not None:
                    self.files[rel] = found
                elif not os.path.isfile(os.path.join(GAME, "zonetool", ZONE, rel)):
                    self.bad_vertexdecls.append("%s: %s -> %s" % (name, technique, decl))
        if self.bad_vertexdecls:
            raise SystemExit("%d staged technique(s) name a vertexdecl that no source has (the build "
                             "would write a null vertexDecl and the renderer crashes at 0x1406AE7C5):\n  %s"
                             % (len(self.bad_vertexdecls), "\n  ".join(self.bad_vertexdecls)))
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

    @staticmethod
    def techniques(txt):
        """The technique names a dumped .techset.txt lists ("<slot>: <name>", `nullptr` = empty)."""
        names = set()
        for line in io.open(txt, encoding="utf-8", errors="replace"):
            slot, _, name = line.partition(":")
            name = name.strip()
            if name and name != "nullptr":
                names.add(name)
        return sorted(names)

    @staticmethod
    def technique_path(name):
        """Where the build resolves a technique: the staged tree first, then the zone's own
        techsets (techniques are not rows, so the build takes them from the source folder)."""
        for folder in (os.path.join(OUT, "techsets"), os.path.join(GAME, "zonetool", ZONE, "techsets")):
            path = os.path.join(folder, name + ".technique")
            if os.path.isfile(path):
                return path
        return None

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
    if stager.bad_techsets:
        # a techset whose technique no loaded source has: the build would store a null technique
        # and the renderer crashes on the first material that uses it (AW-FIX-2-2)
        for b in stager.bad_techsets:
            print("  FAIL techset with a missing technique:", b)
        raise SystemExit("%d techset(s) name a technique that is neither staged nor in %s"
                         % (len(stager.bad_techsets), os.path.join("zonetool", ZONE, "techsets")))

    if not args.write:
        return
    os.makedirs(OUT, exist_ok=True)
    for rel, path in stager.files.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if rel in stager.rewrites:
            # always written: an older staged copy still carries the AW techset name
            source, old, new = stager.rewrites[rel]
            text = io.open(source, encoding="utf-8-sig").read()
            text = text.replace('"techniqueSet->name": "%s"' % old, '"techniqueSet->name": "%s"' % new)
            io.open(dst, "w", encoding="utf-8-sig", newline="").write(text)
        elif not os.path.isfile(dst):
            shutil.copyfile(path, dst)
    manifest = os.path.join(OUT, "aw_map_assets.csv")
    existing = set()
    if os.path.isfile(manifest):
        existing = {l.strip() for l in io.open(manifest, encoding="utf-8") if l.strip().startswith(("xmodel,", "xmodelsurfs,", "material,", "image,", "fx,", "sound,", "loaded_sound,", "techset,"))}
    # a techset that is never staged (TECHSET_OVERRIDES) must not linger as a row of an earlier run
    existing -= {"techset," + name for name in TECHSET_OVERRIDES}
    rows = existing | stager.rows
    with io.open(manifest, "w", encoding="utf-8", newline="") as f:
        f.write("// AW map assets no loaded zone has (PT-FIX item E) - tools\\zone\\stage-aw-map-assets.py\r\n")
        f.write("\r\n".join(sorted(rows)) + "\r\n")
    print("wrote %s (%d rows)" % (manifest, len(rows)))


if __name__ == "__main__":
    main()
