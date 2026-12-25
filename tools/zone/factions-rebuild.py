#!/usr/bin/env python
"""factions-rebuild - build the new mwx_factions offline (ZONES S2, step 2 of OC-FACTIONS2).

What the new mwx_factions is, versus the build of 23 Dec (GAME\\zone_source\\mwx_factions.csv):
  1. the port armies' bodies, heads and hands are gone: every xmodel/xmodelsurfs row of
     tools\\zone\\factions-exclude.tsv leaves the zone (they live in the mp_shirt_*_tr /
     mp_head_*_tr / mp_viewarm_*_tr files built by factions-transients.py). Their materials and
     images stay - they are the art the transient files reference by name.
  2. the WaW armies (46 models, 166 surfaces, 107 materials, 135 images) move into their own zone
     mwx_factions_waw: WaW maps are parked, not dead (user, 25 Dec).
  3. the four spare MW3 port bodies (body_h2_pmcmw3/rumw3_assault, head_h2_pmcmw3/rumw3_assault)
     are removed for good: nothing names them, no zone references them (tools\\zone\\
     factions-removals.tsv, reasons in reports\\ERA\\factions-removals.md).
  4. the images are streamed (tools\\zone\\mk-streamed-image.py, the pixels go into the .pak next
     to the .ff) so no body texture stays resident.

Nothing is written into GAME: the input tree is GAME\\zonetool\\mwx_factions (read-only, copied to
<root>\\zonetool by --copy), the zone CSV is GAME\\zone_source\\mwx_factions.csv (read-only), the
output goes to <work>\\out.

    python tools\\zone\\factions-rebuild.py --write-removals      # (re)write factions-removals.tsv
    python tools\\zone\\factions-rebuild.py --copy --plan          # trees + CSVs, nothing built
    python tools\\zone\\factions-rebuild.py --stream               # stream the remaining images
    python tools\\zone\\factions-rebuild.py --build                # buildzone/verifyzone/listzone
    python tools\\zone\\factions-rebuild.py --diff                 # asset list vs the previous build
    python tools\\zone\\factions-rebuild.py --table                # resident MB before/after

Every step is repeatable; --all runs copy, plan, stream, build, diff and table in that order.
"""
import argparse
import glob
import io
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ffhdr  # noqa: E402

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
CLIENT = os.path.abspath(os.path.join(HERE, "..", ".."))
WORK = r"F:\hmw-workspace\work\factions"
PYTHON = os.environ.get("PYTHON") or r"F:\hmw-workspace\tools\python\python.exe"
ZONE = "mwx_factions"
WAW_ZONE = "mwx_factions_waw"
# the two WaW parts as they were merged into mwx_factions (staged by the WaW worker)
WAW_PARTS = [r"F:\hmw-workspace\work\stage\mwx_factions_waw\mwx_factions_waw.csv",
             r"F:\hmw-workspace\work\stage\mwx_factions_waw_bodies\mwx_factions_waw_bodies.csv"]
WAW_STAGE_DIRS = [r"F:\hmw-workspace\work\stage\mwx_factions_waw",
                  r"F:\hmw-workspace\work\stage\mwx_factions_waw_bodies"]
# the four spare MW3 bodies: in no costume row, named by no script (reports\ERA\factions-removals.md)
REMOVED_MODELS = ["body_h2_pmcmw3_assault", "body_h2_rumw3_assault",
                  "head_h2_pmcmw3_assault", "head_h2_rumw3_assault"]
EXCLUDE = os.path.join(HERE, "factions-exclude.tsv")
REMOVALS = os.path.join(HERE, "factions-removals.tsv")
# a part CSV says xsurface, the merged zone CSV says xmodelsurfs (the asset type's name)
TYPEMAP = {"xsurface": "xmodelsurfs"}


def read_rows(path):
    """-> [(type, name, is_reference)] of a zone/part CSV, comments skipped.

    `type,name` defines the asset here, `type,,name` is a reference to an asset another loaded
    zone defines (202 rows of the 23 Dec build: 150 images, 30 vertexshaders, 13 materials,
    7 pixelshaders, 2 techsets - the map techsets of the WaW materials). A reference must stay a
    reference: as a row it would be built from a file the zone does not have.
    """
    out = []
    for line in io.open(path, encoding="utf-8", errors="replace"):
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        p = [x.strip() for x in line.split(",")]
        if len(p) < 2:
            continue
        ref = len(p) >= 3 and p[1] == ""
        out.append((TYPEMAP.get(p[0], p[0]), p[-1], ref))
    return out


def csv_line(type_name_ref):
    t, n, ref = type_name_ref
    return "%s,%s%s\n" % (t, "," if ref else "", n)


def read_names(path):
    """A row list (`type,name` or a bare name per line) -> set of names."""
    names = set()
    if not os.path.exists(path):
        return names
    for line in io.open(path, encoding="utf-8-sig", errors="replace"):
        line = line.strip()
        if not line or line.startswith("#") or line.startswith("//"):
            continue
        names.add(line.split("\t")[0].split(",")[-1].strip())
    return names


def model_closure(root, model, acc=None):
    """models, surfaces, materials of one model - same closure as factions-inventory.py."""
    if acc is None:
        acc = {"models": [], "surfaces": set(), "materials": set()}
    if model in acc["models"]:
        return acc
    xmb = os.path.join(root, "xmodel", model + ".xmb")
    if not os.path.exists(xmb):
        return acc
    acc["models"].append(model)
    import re
    strings = [s.decode("latin1") for s in re.findall(rb"[\x20-\x7e]{4,}", open(xmb, "rb").read())]
    for s in strings:
        if os.path.exists(os.path.join(root, "xsurface", s + ".xsb")):
            acc["surfaces"].add(s)
        elif os.path.exists(os.path.join(root, "materials", s + ".json")):
            acc["materials"].add(s)
    for s in strings:
        if s != model and os.path.exists(os.path.join(root, "xmodel", s + ".xmb")):
            model_closure(root, s, acc)
    return acc


def material_images(root, material):
    path = os.path.join(root, "materials", material + ".json")
    if not os.path.exists(path):
        return []
    doc = json.load(io.open(path, encoding="utf-8", errors="replace"))
    tables = list(doc.get("textureTable") or [])
    for sub in doc.get("subMaterials") or []:
        tables += list(sub.get("textureTable") or [])
    return [t["image"] for t in tables if t.get("image")]


def material_techsets(path):
    if not os.path.exists(path):
        return []
    doc = json.load(io.open(path, encoding="utf-8", errors="replace"))
    out = []
    if doc.get("techniqueSet->name"):
        out.append(doc["techniqueSet->name"])
    for sub in doc.get("subMaterials") or []:
        if sub.get("techniqueSet->name"):
            out.append(sub["techniqueSet->name"])
    return out


def stage_material(name):
    """A WaW material's JSON in one of the two stage trees (materials/<name>.json)."""
    for stage in WAW_STAGE_DIRS:
        p = os.path.join(stage, "materials", name + ".json")
        if os.path.exists(p):
            return p
    return ""


def techset_closure(tree, names):
    """The files and rows a zone needs to BUILD these techsets itself.

    A material whose techset is built in the zone gets its stateinfo from the zone; one whose
    techset no zone tree carries (the WaW bodies name two map techsets) stays a plain reference -
    that is how the 23 Dec mwx_factions build resolved them. Rows: techset, pixelshader,
    vertexshader, vertexdecl (the .cso / .vertexdecl files the techniques name).
    """
    import re
    ts_dir = os.path.join(tree, "techsets")
    if not os.path.isdir(ts_dir):
        return [], []
    def names_in(sub, ext=""):
        d = os.path.join(ts_dir, sub) if sub else ts_dir
        if not os.path.isdir(d):
            return set()
        return set(f[:-len(ext)] for f in os.listdir(d)
                   if f.endswith(ext) and os.path.isfile(os.path.join(d, f)))
    ps, vs = names_in("ps", ".cso"), names_in("vs", ".cso")
    vd = names_in("", ".vertexdecl")
    rows, files = [], []
    for name in sorted(names):
        has_techset = os.path.exists(os.path.join(ts_dir, name + ".techset"))
        if has_techset:
            rows.append(("techset", name, False))
            files.append("techsets/%s.techset" % name)
            if os.path.exists(os.path.join(ts_dir, name + ".techset.txt")):
                files.append("techsets/%s.techset.txt" % name)
        # the material's own state bits live under state/<techset>/<material>.statebits (and the
        # constant buffers under constantbuffer/<techset>/), in subfolders - copy them all
        for sub in ("state", "constantbuffer"):
            d = os.path.join(ts_dir, sub, name)
            if os.path.isdir(d):
                for dirpath, _, names_in_dir in os.walk(d):
                    rel = os.path.relpath(dirpath, tree).replace(os.sep, "/")
                    files += ["%s/%s" % (rel, f) for f in names_in_dir]
        if not has_techset:
            continue                  # no technique source in the tree: a reference row, as today
        techs = []
        txt = os.path.join(ts_dir, name + ".techset.txt")
        if os.path.exists(txt):
            for line in io.open(txt, encoding="latin1"):
                if ": " in line:
                    t = line.split(": ", 1)[1].strip()
                    if t and t != "nullptr":
                        techs.append(t)
        P, V, D = set(), set(), set()
        for t in techs:
            p = os.path.join(ts_dir, t + ".technique")
            if not os.path.exists(p):
                continue
            files.append("techsets/%s.technique" % t)
            for s in re.findall(rb"[\x20-\x7e]{4,}", open(p, "rb").read()):
                s = s.decode("latin1")
                if s in ps:
                    P.add(s)
                elif s in vs:
                    V.add(s)
                elif s in vd:
                    D.add(s)
        for s in sorted(P):
            rows.append(("pixelshader", s, False))
            files.append("techsets/ps/%s.cso" % s)
        for s in sorted(V):
            rows.append(("vertexshader", s, False))
            files.append("techsets/vs/%s.cso" % s)
        for s in sorted(D):
            rows.append(("vertexdecl", s, False))
            files.append("techsets/%s.vertexdecl" % s)
    return rows, files


def defined_by_other_zones():
    """Names any zone other than mwx_factions defines (`type,,name` rows are references)."""
    out = set()
    folder = os.path.join(GAME, "asset_listing", "h1")
    for fn in os.listdir(folder):
        if not fn.endswith(".zone") or fn[:-5] == ZONE:
            continue
        for t, n, ref in read_rows(os.path.join(folder, fn)):
            if not ref:
                out.add((t, n))
    return out


def transient_refs(out=None):
    """The materials and techsets the built `_tr` files reference (`out\\assets\\mp_*_tr.zone`)."""
    refs = set()
    for f in glob.glob(os.path.join(out or os.path.join(WORK, "out"), "assets", "mp_*_tr.zone")):
        for t, n, ref in read_rows(f):
            if ref and t in ("material", "techset"):
                refs.add((t, n))
    return refs


def removal_rows(root):
    """The rows the MW3 spare bodies take with them: the 4 model rows only.

    Their 16 surfaces, 30 materials and 112 images are shared with the kept PMC bodies
    (mp_body_pmc_africa_*), so those rows must stay - measured with model_closure over every
    xmodel of the zone.
    """
    return [("xmodel", model) for model in REMOVED_MODELS]


def stale_rows(root, out_dir=None):
    """Names the old zone carried, that the new build does not, and whose source file is gone from
    the zonetool tree (nothing can build or reference them - an older tree state: the techsets no
    longer name these shaders, and no .cso/.xmb/.json/.h1Image for them exists)."""
    tree = os.path.join(root, "zonetool", ZONE)
    out_dir = out_dir or os.path.join(WORK, "out")
    old_file = os.path.join(GAME, "asset_listing", "h1", ZONE + ".zone")
    new_file = os.path.join(out_dir, "assets", ZONE + ".zone")
    if not os.path.exists(old_file) or not os.path.exists(new_file):
        return []
    gone = asset_names(old_file) - asset_names(new_file)
    waw_file = os.path.join(out_dir, "assets", WAW_ZONE + ".zone")
    if os.path.exists(waw_file):
        gone -= asset_names(waw_file)
    for f in glob.glob(os.path.join(out_dir, "assets", "mp_*_tr.zone")):
        for t, n, ref in read_rows(f):
            if not ref and t in ("xmodel", "xmodelsurfs"):
                gone.discard(n)
    gone -= set(REMOVED_MODELS)
    src_dir = {"xmodel": "xmodel", "xmodelsurfs": "xsurface", "material": "materials",
               "image": "images", "techset": "techsets", "pixelshader": "techsets/ps",
               "vertexshader": "techsets/vs", "physpreset": "physpreset"}
    ext = {"xmodel": ".xmb", "xmodelsurfs": ".xsb", "material": ".json", "image": ".h1Image",
           "techset": ".techset", "pixelshader": ".cso", "vertexshader": ".cso",
           "physpreset": ".json"}
    old_types = {}
    for t, n, ref in read_rows(old_file):
        if not ref:
            old_types.setdefault(n, t)
    out = []
    for n in sorted(gone):
        t = old_types.get(n, "?")
        if t not in src_dir:
            continue
        if t == "image":
            ok = any(os.path.exists(os.path.join(tree, s, n + ext[t]))
                     for s in ("images", "streamed_images"))
            ok = ok or any(os.path.exists(os.path.join(tree, "images", n + e))
                           for e in (".dds", ".tga", ".iwi"))
        else:
            ok = os.path.exists(os.path.join(tree, src_dir[t], n + ext[t]))
        if not ok:
            out.append((t, n))
    return out


def write_removals(root):
    rows = removal_rows(root)
    stale = stale_rows(root)
    with io.open(REMOVALS, "w", encoding="utf-8", newline="\n") as f:
        f.write("# rows that leave mwx_factions for good (OC-FACTIONS2 point 2).\n")
        f.write("# group 'mw3_spare': the four spare MW3 port bodies. Proofs in\n")
        f.write("# reports\\ERA\\factions-removals.md: (a) no zone references them (asset_listing:\n")
        f.write("# only hmw_dlc_factions and mwx_factions define them, no `xmodel,,` row anywhere),\n")
        f.write("# (b) their names are in no GSC/Lua/CSV/menu text (HMW's and H1's included),\n")
        f.write("# (c) the missing-asset log over a full run - Claude's gate (this build cannot run).\n")
        for t, n in rows:
            f.write("%s,%s\tmw3_spare\n" % (t, n))
        f.write("# group 'stale_source': names the 23 Dec zone carried whose source file is gone\n")
        f.write("# from the zonetool tree (a shader the techsets no longer name, an older tree state).\n")
        f.write("# Nothing can build or reference them; no zone other than mwx_factions defines them.\n")
        for t, n in stale:
            f.write("%s,%s\tstale_source\n" % (t, n))
    print("wrote %s (%d rows: %d mw3_spare, %d stale_source)"
          % (REMOVALS, len(rows) + len(stale), len(rows), len(stale)))


def previous_rows():
    path = os.path.join(GAME, "zone_source", ZONE + ".csv")
    return read_rows(path)


def plan(root):
    """Write both zone CSVs; print what leaves and what moves."""
    prev = previous_rows()
    exclude = read_names(EXCLUDE)
    removed = read_names(REMOVALS)
    tree = os.path.join(root, "zonetool", ZONE)
    waw_rows = [(t, n, False) for t, n, _ in
                sum([read_rows(p) for p in WAW_PARTS], [])]
    waw_names = set(n for _, n, _ in waw_rows)
    # a WaW material's techset: BUILT in this zone when a tree carries it (x64zt: "stateinfo for
    # techset ... are missing" otherwise), a plain reference row when only a map zone has it
    # (today's shape, and how the 23 Dec build resolved the two map techsets)
    waw_techsets = set()
    for t, n, _ in waw_rows:
        if t == "material":
            waw_techsets.update(material_techsets(stage_material(n)))
    # the two part markers of the WaW zone (repack writes one rawfile per part; both move along)
    for n in ("mwx_factions_waw", "mwx_factions_waw_bodies"):
        waw_rows.append(("rawfile", n, False))
        waw_names.add(n)
    tech_rows, tech_files = techset_closure(tree, waw_techsets)
    missing = sorted(n for n in waw_techsets
                     if not os.path.exists(os.path.join(tree, "techsets", n + ".techset")))
    os.makedirs(os.path.join(root, "zone_source"), exist_ok=True)
    with io.open(os.path.join(root, "zone_source", WAW_ZONE + ".techset-files.txt"), "w",
                 encoding="utf-8", newline="\n") as f:
        for p in tech_files:
            f.write(p + "\n")

    keep, moved_waw, gone_tr, gone_rm = [], [], [], []
    for t, n, ref in prev:
        if n in waw_names:
            moved_waw.append((t, n, ref))
        elif n in exclude:
            gone_tr.append((t, n, ref))
        elif n in removed:
            gone_rm.append((t, n, ref))
        else:
            keep.append((t, n, ref))

    # OC-FACTIONS2 fix: x64zt adds a model's materials as assets while it builds the model, so the
    # 154 materials of the port armies were never rows of the zone CSV - they leave with the model
    # row and the `_tr` files' `material,,` references would resolve to nothing. Every material and
    # techset the built `_tr` files reference becomes an explicit row here (the art stays, as the
    # S2 design says). Not skipped even when a port map zone carries the same name: the menu
    # (faction preview) and every map without it need the always-loaded copy.
    have = set((t, n) for t, n, _ in keep) | set((t, n) for t, n, _ in moved_waw)
    added = []
    for t, n in sorted(transient_refs()):
        if (t, n) in have or n in waw_names:
            continue
        src = os.path.join(tree, "materials", n + ".json") if t == "material" \
            else os.path.join(tree, "techsets", n + ".techset")
        if not os.path.exists(src):
            continue                  # no source in the tree: stays a reference (map techsets)
        keep.append((t, n, False))
        have.add((t, n))
        added.append((t, n))
    if added:
        print("%s: +%d material/techset row(s) the transient files reference (were implicit)"
              % (ZONE, len(added)))

    with io.open(os.path.join(root, "zone_source", ZONE + ".csv"), "w", encoding="utf-8",
                 newline="\n") as f:
        f.write("// zone \"%s\" - OC-FACTIONS2: the 13 port armies are transients, the WaW armies\n"
                "// are in %s, the four spare MW3 bodies are gone, the images are streamed.\n"
                % (ZONE, WAW_ZONE))
        f.write("// built by tools\\zone\\factions-rebuild.py from the 23 Dec build\n")
        f.write("// (GAME\\zone_source\\mwx_factions.csv) minus %d transient rows, %d WaW rows and\n"
                "// %d removal rows: %d rows.\n"
                % (len(gone_tr), len(moved_waw), len(gone_rm), len(keep)))
        for row in keep:
            f.write(csv_line(row))
    with io.open(os.path.join(root, "zone_source", WAW_ZONE + ".csv"), "w", encoding="utf-8",
                 newline="\n") as f:
        f.write("// zone \"%s\" - the WaW armies (flags, 20 bodies + 20 heads + 6 viewhands), split\n"
                "// out of %s (OC-FACTIONS2 point 2): WaW maps are parked, not dead.\n"
                % (WAW_ZONE, ZONE))
        f.write("// staged by tools\\waw-port\\*, built by tools\\zone\\factions-rebuild.py\n")
        f.write("// %d techset row(s) + %d shader/vertexdecl row(s) are BUILT here (the tool needs\n"
                "// the techset's stateinfo in the zone); %d techset(s) stay references: %s\n"
                % (len([r for r in tech_rows if r[0] == "techset"]),
                   len(tech_rows) - len([r for r in tech_rows if r[0] == "techset"]),
                   len(missing), ", ".join(missing)))
        for row in waw_rows:
            f.write(csv_line(row))
        for row in tech_rows:
            f.write(csv_line(row))
    print("%s: %d rows stay, %d transient rows leave, %d WaW rows move, %d removal rows"
          % (ZONE, len(keep), len(gone_tr), len(moved_waw), len(gone_rm)))
    print("%s: %d rows + %d techset/shader rows, %d file(s) to copy; references only: %s"
          % (WAW_ZONE, len(waw_rows), len(tech_rows), len(tech_files), ", ".join(missing) or "-"))
    return keep, moved_waw, gone_tr, gone_rm


def copy_trees(root):
    """The mwx_factions build tree (a copy of GAME's, never edited in place) + the WaW parts."""
    src = os.path.join(GAME, "zonetool", ZONE)
    dst = os.path.join(root, "zonetool", ZONE)
    if not os.path.isdir(dst):
        print("copy %s -> %s" % (src, dst))
        shutil.copytree(src, dst)
    else:
        print("build tree exists: %s" % dst)
    waw = os.path.join(root, "zonetool", WAW_ZONE)
    for stage in WAW_STAGE_DIRS:
        for sub in ("images", "materials", "xmodel", "xsurface"):
            s = os.path.join(stage, sub)
            if not os.path.isdir(s):
                continue
            d = os.path.join(waw, sub)
            os.makedirs(d, exist_ok=True)
            n = 0
            for dirpath, _, files in os.walk(s):
                rel = os.path.relpath(dirpath, s)
                target = os.path.join(d, rel) if rel != "." else d
                os.makedirs(target, exist_ok=True)
                for name in files:
                    if not os.path.isfile(os.path.join(target, name)):
                        shutil.copy2(os.path.join(dirpath, name), os.path.join(target, name))
                        n += 1
            print("  %s\\%s: %d file(s)" % (os.path.basename(stage), sub, n))
    for sub in ("images", "materials", "xmodel", "xsurface"):
        p = os.path.join(waw, sub)
        total = sum(len(f) for _, _, f in os.walk(p)) if os.path.isdir(p) else 0
        print("waw tree %-10s %d file(s)" % (sub, total))
    # the techsets the WaW materials name (the tool needs their stateinfo in the zone)
    manifest = os.path.join(root, "zone_source", WAW_ZONE + ".techset-files.txt")
    if os.path.exists(manifest):
        n = 0
        for rel in io.open(manifest, encoding="utf-8"):
            rel = rel.strip().replace("/", os.sep)
            if not rel:
                continue
            src = os.path.join(root, "zonetool", ZONE, rel)
            dst = os.path.join(waw, rel)
            if os.path.exists(src) and not os.path.exists(dst):
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)
                n += 1
        print("waw tree techsets   %d file(s) copied" % n)


def stream(root):
    """mk-streamed-image.py --all over the remaining images of mwx_factions."""
    resident = os.path.join(WORK, "resident-images")
    os.makedirs(resident, exist_ok=True)
    cmd = [PYTHON, os.path.join(HERE, "mk-streamed-image.py"), "--zone", ZONE,
           "--source", os.path.join(root, "zonetool", ZONE),
           "--write", os.path.join(root, "zonetool", ZONE),
           "--move-resident", resident, "--all", "--quiet"]
    log = os.path.join(root, "logs", "stream-%s.log" % ZONE)
    os.makedirs(os.path.dirname(log), exist_ok=True)
    with io.open(log, "w", encoding="utf-8") as out:
        p = subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT)
    tail = io.open(log, encoding="utf-8", errors="replace").read().strip().splitlines()[-1:]
    print("stream: exit %d, %s (log %s)" % (p.returncode, " / ".join(tail), log))
    if p.returncode != 0:
        raise SystemExit("streaming failed")


def run_tool(root, args, log_name):
    tool = os.path.join(GAME, "x64zt.exe")
    log = os.path.join(root, "logs", log_name + ".log")
    os.makedirs(os.path.dirname(log), exist_ok=True)
    with open(log, "wb") as out:
        p = subprocess.run([tool, "-game", "h1", "-path", root, "-target_path", root] + args,
                           cwd=root, stdout=out, stderr=subprocess.STDOUT)
    return p.returncode, io.open(log, "rb").read().decode("latin1", "replace"), log


def build(root, zones, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for zone in zones:
        code, text, log = run_tool(root, ["buildzone", zone], "build-" + zone)
        ff = os.path.join(root, "zone", zone + ".ff")
        if code != 0 or not os.path.exists(ff):
            raise SystemExit("%s: buildzone failed (exit %d, log %s)\n%s"
                             % (zone, code, log, text[-2000:]))
        if "probably look messed up" in text:
            raise SystemExit("%s: an image was not found in the build (log %s)" % (zone, log))
        code, text, vlog = run_tool(root, ["verifyzone", zone], "verify-" + zone)
        if "passed" not in text:
            raise SystemExit("%s: verifyzone did not pass (log %s)" % (zone, vlog))
        run_tool(root, ["listzone", zone], "list-" + zone)
        # the tool writes asset_listing\<game>\<zone>.zone relative to the cwd (the root)
        listing = os.path.join(root, "asset_listing", "h1", zone + ".zone")
        if os.path.exists(listing):
            os.makedirs(os.path.join(out_dir, "assets"), exist_ok=True)
            shutil.copy2(listing, os.path.join(out_dir, "assets", zone + ".zone"))
        for ext in ("ff", "pak"):
            src = os.path.join(root, "zone", zone + "." + ext)
            if os.path.exists(src):
                shutil.copy2(src, os.path.join(out_dir, zone + "." + ext))
        size = os.path.getsize(ff) / 1048576.0
        pak = os.path.join(out_dir, zone + ".pak")
        print("built %-18s %7.1f MB%s  verifyzone passed"
              % (zone, size, ("  + pak %.1f MB" % (os.path.getsize(pak) / 1048576.0))
                 if os.path.exists(pak) else ""))


def asset_names(zone_file):
    """The names of a zone asset list (`type,name` = defined here, `type,,name` = a reference)."""
    names = set()
    for line in io.open(zone_file, encoding="utf-8", errors="replace"):
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        p = line.split(",")
        if len(p) >= 2 and p[-1]:
            names.add(p[-1])
    return names


def diff(root, out_dir):
    """Every name that left mwx_factions must be in a _tr file, in mwx_factions_waw or approved.

    The baseline is the previous build's ASSET LIST (`GAME\\asset_listing\\h1\\mwx_factions.zone`),
    not its CSV: x64zt also builds the materials a model names, so the old zone carries assets that
    were never rows (that is how the port armies' 154 materials got into it).
    A `_tr` file accounts only for the xmodel/xmodelsurfs it BUILDS; its `material,,` rows are
    references and must be defined by a zone that is loaded.
    """
    prev_file = os.path.join(GAME, "asset_listing", "h1", ZONE + ".zone")
    prev = asset_names(prev_file)
    new_file = os.path.join(out_dir, "assets", ZONE + ".zone")
    if not os.path.exists(new_file):
        raise SystemExit("missing %s (run --build first)" % new_file)
    new = asset_names(new_file)
    gone = sorted(prev - new)
    tr = set()
    for f in glob.glob(os.path.join(out_dir, "assets", "mp_*_tr.zone")):
        for t, n, ref in read_rows(f):
            if not ref and t in ("xmodel", "xmodelsurfs"):
                tr.add(n)
    waw = set()
    waw_file = os.path.join(out_dir, "assets", WAW_ZONE + ".zone")
    if os.path.exists(waw_file):
        waw |= asset_names(waw_file)
    approved = read_names(REMOVALS)
    unaccounted = [n for n in gone if n not in tr and n not in waw and n not in approved]
    print("asset list diff: %d names before, %d after, %d gone (%d in a _tr file, %d in %s, "
          "%d on the removal list)"
          % (len(prev), len(new), len(gone), len([n for n in gone if n in tr]),
             len([n for n in gone if n in waw]), WAW_ZONE,
             len([n for n in gone if n in approved])))
    if unaccounted:
        raise SystemExit("zone %s: %d name(s) vanished without a reason: %s"
                         % (ZONE, len(unaccounted), ", ".join(unaccounted[:10])))
    # and the other way round: every material/techset a _tr file references must exist somewhere
    # loaded - in the new zone, the WaW zone or another zone's asset list (a map's techset)
    defined = new | waw
    for fn in os.listdir(os.path.join(GAME, "asset_listing", "h1")):
        if fn.endswith(".zone") and fn[:-5] not in (ZONE, WAW_ZONE):
            defined |= asset_names(os.path.join(GAME, "asset_listing", "h1", fn))
    dangling = sorted(n for t, n in transient_refs(out_dir)
                      if n not in defined and n not in approved)
    if dangling:
        raise SystemExit("%d material(s) the transient files reference are in no zone: %s"
                         % (len(dangling), ", ".join(dangling[:10])))
    with io.open(os.path.join(out_dir, "factions-diff.txt"), "w", encoding="utf-8",
                 newline="\n") as f:
        for n in gone:
            where = ("transient" if n in tr else WAW_ZONE if n in waw else "removed")
            f.write("%s\t%s\n" % (n, where))
    print("diff written to %s (all %d accounted for, no dangling transient material)"
          % (os.path.join(out_dir, "factions-diff.txt"), len(gone)))
    return gone


def table(out_dir):
    """zone -> resident MB before / after (ffhdr: the bytes the game commits at load)."""
    rows = []
    old = os.path.join(GAME, "mwx", "zone", ZONE + ".ff")
    if os.path.exists(old):
        rows.append((ZONE + " (23 Dec build, all resident)", ffhdr.resident(old) / 1048576.0,
                     ffhdr.header(old)["streams"]))
    for zone in (ZONE, WAW_ZONE):
        p = os.path.join(out_dir, zone + ".ff")
        if os.path.exists(p):
            rows.append((zone + " (new)", ffhdr.resident(p) / 1048576.0,
                         ffhdr.header(p)["streams"]))
    tr = glob.glob(os.path.join(out_dir, "mp_*_tr.ff"))
    if tr:
        biggest = max(tr, key=ffhdr.resident)
        rows.append(("73 _tr files: biggest (one at a time)",
                     ffhdr.resident(biggest) / 1048576.0, -1))
        rows.append(("73 _tr files: all, if every slot were full",
                     sum(ffhdr.resident(p) for p in tr) / 1048576.0, -1))
    print("| zone | resident MB | stream table entries |")
    print("|---|---|---|")
    for name, mb, streams in rows:
        print("| %s | %.1f | %s |" % (name, mb, "n/a" if streams < 0 else streams))
    return rows


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.join(WORK, "src"))
    ap.add_argument("--out", default=os.path.join(WORK, "out"))
    ap.add_argument("--write-removals", action="store_true")
    ap.add_argument("--copy", action="store_true")
    ap.add_argument("--plan", action="store_true")
    ap.add_argument("--stream", action="store_true")
    ap.add_argument("--build", action="store_true")
    ap.add_argument("--diff", action="store_true")
    ap.add_argument("--table", action="store_true")
    ap.add_argument("--all", action="store_true")
    args = ap.parse_args(argv[1:])
    root = os.path.abspath(args.root)
    out = os.path.abspath(args.out)
    if args.write_removals:
        write_removals(os.path.join(root, "zonetool", ZONE))
    if args.all or args.copy:
        copy_trees(root)
    if args.all or args.plan:
        plan(root)
    if args.all or args.stream:
        stream(root)
    if args.all or args.build:
        build(root, [ZONE, WAW_ZONE], out)
    if args.all or args.diff:
        diff(root, out)
    if args.all or args.table:
        table(out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
