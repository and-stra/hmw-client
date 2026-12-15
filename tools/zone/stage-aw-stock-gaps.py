"""Stage the AW stock gaps (AW-LAST A4) into work\\stage\\aw_stock_gaps for the mwx_gameplay part
`aw_stock_gaps` (additions only).

The names come from work\\aw-rebuild\\stock-gaps.txt plus N40's no-zone list; only the ones that
exist in an AW zone are shipped (the rest stay accepted misses). The closure walk and the two
techset rules are `stage-aw-map-assets.py`'s (Stager), so a material on `2d_s1` is rewritten to
H1's `2d` and a techset whose techniques do not resolve is reported and not staged.

The dump is iterative: each round stages what is already dumped, then dumps whatever closure asset
the Stager still reports missing (materials, surfaces, images), looked up in the cached AW zone
listings (tmp\\aw-closure\\aw-listing\\*.zone).

    python tools\\zone\\stage-aw-stock-gaps.py --write
"""
import argparse
import json
import glob
import importlib.util
import io
import os
import re
import shutil
import subprocess
import sys

AW = r"F:\games\Call of Duty Advanced Warfare"
WORK = r"F:\hmw-workspace\work"
TMP = r"F:\hmw-workspace\tmp\aw-stock-gaps"
LISTINGS = r"F:\hmw-workspace\tmp\aw-closure\aw-listing"
OUT = os.path.join(WORK, "stage", "aw_stock_gaps")
SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "stage-aw-map-assets.py")

# name -> (type, AW zone) - the search result of work\aw-last\stock-gap-search.ps1
ASSETS = [
    ("vfx/sparks/impact_sparks_a", "fx", "common_mp"),
    ("vfx/sparks/impact_sparks_b", "fx", "common_mp"),
    ("vfx/sparks/impact_sparks_c", "fx", "common_mp"),
    ("vfx/explosion/spark_death", "fx", "common_mp"),
    ("prop_suitcase_bomb", "xmodel", "common_mp"),
    ("npc_sentry_energy_turret_base", "xmodel", "common_core_mp"),
]
# closure types we can dump from a zone; sound/loaded_sound are not part of this set
CLOSURE_TYPES = ("material", "xmodelsurfs", "image", "fx", "xmodel", "techset")

# AW-FINISH F2 (13 Dec): the H1 renderer crashes on AW renderer data - the sentry model with its 5
# surfaces ALONE and the 6 AW techsets ALONE each crash it (0xC0000005 at 0x1406AE7C5, ~48 s into
# the map load, before the first frame; bisect in handoff\DONE-EVENING-1-a4.md). The suitcase model,
# the images and the 4 fx load green. So this part ships the green subset only: the sentry model,
# its surfaces and every AW techset stay out until they are re-exported with H1 data (x64zt). The
# materials stay out too - each of them names an AW techset (m/mtl_bombcase_new ->
# m_l_sm_r0c0n0sd0p0_nfwpf_s1), so a material without its techset is not worth shipping.
# CLEAN-STATE C4 (15 Dec): the crash was the techniques' vertexDecls (pp.7_s1, ...) that no stage
# carried (vertex_decl::parse -> nullptr, R_UpdateVertexDecl deref). The stager now stages them
# (a4-vertexdecl 25a2ae2c, 7 decls, 0 missing), so the full set ships again.
GREEN_ONLY = False
DROP_MODELS = ("npc_sentry_energy_turret_base",)
DROP_TYPES = ("techset", "material")


def dropped(row):
    """True for a row/file that belongs to the AW renderer-data half (see GREEN_ONLY)."""
    if not GREEN_ONLY:
        return False
    kind, _, name = row.partition(",")
    if kind in DROP_TYPES:
        return True
    return any(name == model or name.startswith(model + "_") for model in DROP_MODELS)



def load_stager():
    spec = importlib.util.spec_from_file_location("stage_aw_map_assets", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def zone_index():
    """(type, name) -> AW zone, from the cached S1 zone listings."""
    index = {}
    for path in glob.glob(os.path.join(LISTINGS, "*.zone")):
        zone = os.path.splitext(os.path.basename(path))[0]
        for line in io.open(path, encoding="latin-1"):
            line = line.strip()
            if "," not in line:
                continue
            parts = line.split(",")
            kind, name = parts[0], parts[-1]
            if kind in CLOSURE_TYPES and name:
                index.setdefault((kind, name), []).append(zone)
    return index


def dump(name, kind, zone):
    """One S1 dumpasset into TMP\\dump\\<asset> (removed first, so the new files are easy to find)."""
    work = os.path.join(TMP, "dump", re.sub(r"[^A-Za-z0-9]+", "_", name))
    if os.path.isdir(work):
        shutil.rmtree(work)
    os.makedirs(work, exist_ok=True)
    log = os.path.join(TMP, "dump-%s.log" % re.sub(r"[^A-Za-z0-9]+", "_", name))
    tool = os.path.join(AW, "zonetool.exe")
    args = [tool, "-game", "s1", "dumpasset", kind, name, zone, "--target", "h1"]
    with io.open(log, "wb") as out:
        done = subprocess.run(args, cwd=work, stdout=out, stderr=subprocess.STDOUT)
    assets = os.path.join(work, "dump", "assets")
    files = []
    for root, _, names in os.walk(assets):
        for n in names:
            files.append(os.path.join(root, n))
    return (done.returncode == 0 and files), assets


def main():
    global OUT
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--out", default=OUT, help="stage folder (default work\\stage\\aw_stock_gaps)")
    # AW-FINISH F2 bisect: the green subset crashed on greenband war (0xC0000005 at 0x1406AE7C5, the
    # A4 address) when the model, the images and the fx shipped together, so the groups are tested
    # apart; --drop-fx leaves the 4 fx out (they are the ones drawn in combat, with materials that
    # name AW techsets and are therefore not shipped).
    parser.add_argument("--drop-fx", action="store_true")
    args = parser.parse_args()
    OUT = args.out
    global DROP_TYPES
    if args.drop_fx:
        DROP_TYPES = DROP_TYPES + ("fx",)
    module = load_stager()
    # the Stager resolves techniques from its own OUT constant; point it at this part's stage dir
    module.OUT = OUT
    os.makedirs(TMP, exist_ok=True)
    merged = os.path.join(TMP, "assets")
    if os.path.isdir(merged):
        shutil.rmtree(merged)
    os.makedirs(merged, exist_ok=True)
    index = zone_index()

    queue = list(ASSETS)
    queued = {(kind, name) for name, kind, _ in ASSETS}
    dumped = set()
    stager = None
    failed = []
    for round_no in range(6):
        for name, kind, zone in queue:
            if (kind, name) in dumped:
                continue
            dumped.add((kind, name))
            ok, assets = False, None
            candidates = [zone] + [z for z in index.get((kind, name), []) if z != zone]
            if kind == "techset":
                # a techset dump also writes the techniques it names, and which ones exist depends
                # on the zone: common_mp carries zprepass_s1 and friends, techsets_common_core_mp
                # does not - dump both and keep the union
                for extra in ("common_mp", "techsets_common_core_mp"):
                    if extra not in candidates:
                        candidates.append(extra)
                for candidate in candidates:
                    got, assets = dump(name, kind, candidate)
                    if got:
                        ok = True
                        for root, _, names in os.walk(assets):
                            for n in names:
                                src = os.path.join(root, n)
                                rel = os.path.relpath(src, assets)
                                dst = os.path.join(merged, rel)
                                os.makedirs(os.path.dirname(dst), exist_ok=True)
                                if not os.path.exists(dst):
                                    shutil.copy2(src, dst)
                if ok:
                    continue
            else:
                for candidate in candidates:
                    ok, assets = dump(name, kind, candidate)
                    if ok:
                        break
            if not ok:
                failed.append("%s,%s (%s)" % (kind, name, zone))
                continue
            for root, _, names in os.walk(assets):
                for n in names:
                    src = os.path.join(root, n)
                    rel = os.path.relpath(src, assets)
                    dst = os.path.join(merged, rel)
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copy2(src, dst)
                    # x64-zt prefixes S1 images with s1_; the H1 build wants the plain name
                    base = os.path.basename(dst)
                    if base.startswith("s1_") and base.endswith(".h1Image"):
                        plain = os.path.join(os.path.dirname(dst), base[3:])
                        if not os.path.exists(plain):
                            shutil.move(dst, plain)

        # the technique files the techsets name must resolve from the target zone source; put them
        # where the Stager's check looks (OUT\techsets) before staging
        os.makedirs(os.path.join(OUT, "techsets"), exist_ok=True)
        for path in glob.glob(os.path.join(merged, "techsets", "*.technique")):
            shutil.copy2(path, os.path.join(OUT, "techsets", os.path.basename(path)))
        stager = module.Stager(merged, args.write)
        for name, kind, zone in ASSETS:
            if kind == "xmodel":
                stager.xmodel(name)
            elif kind == "fx":
                stager.fx(name)
                path = stager.find(os.path.join("effects", name + ".fxe"))
                if path:
                    toks = module.strings(path)
                    for mat in sorted({t for t in toks if t.split("/")[0] in module.MATERIAL_DIRS and t.count("/") == 1}):
                        stager.material(mat)

        # dump the closure the stager still wants, if a zone has it
        wanted = []
        for row in sorted(set(stager.missing)):
            if "," in row:
                kind, _, name = row.partition(",")
            elif "/" in row:
                kind, _, name = row.partition("/")
            else:
                continue
            # the S1 dumper writes techsets with an _s1 suffix, so an _s1 name AW's zones do not
            # list is dumped under its plain name
            if kind == "techset" and name.endswith("_s1") and ("techset", name) not in index:
                plain = name[:-3]
                if ("techset", plain) in index and ("techset", plain) not in queued:
                    wanted.append((plain, "techset", index[("techset", plain)][0]))
                    queued.add(("techset", plain))
                continue
            if kind in CLOSURE_TYPES and (kind, name) in index and (kind, name) not in queued:
                wanted.append((name, kind, index[(kind, name)][0]))
                queued.add((kind, name))

        if not wanted:
            break
        print("round %d: dumping %d closure asset(s)" % (round_no + 1, len(wanted)))
        queue = wanted

    rows = stager.rows
    if GREEN_ONLY:
        # the green subset (see the top): drop the AW renderer-data rows and their files
        rows = {r for r in rows if not dropped(r)}
        for rel in list(stager.files):
            top = rel.replace("\\", "/").split("/")[0]
            name = os.path.splitext(os.path.basename(rel))[0]
            if top in ("techsets", "materials") or any(name == model or name.startswith(model + "_")
                                                        for model in DROP_MODELS):
                del stager.files[rel]
    print("rows: %d, files: %d, missing: %d" % (len(rows), len(stager.files), len(set(stager.missing))))
    for m in sorted(set(stager.missing)):
        print("  missing %s" % m)
    for bad in stager.bad_techsets:
        print("  NOT STAGED techset %s" % bad)
    if failed:
        print("dump failures: %s" % ", ".join(failed))
    if not args.write:
        print("dry run (--write to copy)")
        return 0

    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    if not GREEN_ONLY:
        # the techniques a staged techset names must sit next to it (the build resolves them from the
        # source folder), so the whole dump's technique set comes along
        tech_dir = os.path.join(OUT, "techsets")
        os.makedirs(tech_dir, exist_ok=True)
        for path in glob.glob(os.path.join(merged, "techsets", "*.technique")):
            shutil.copy2(path, os.path.join(tech_dir, os.path.basename(path)))
    for rel, src in stager.files.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
    for rel, (src, old, new) in stager.rewrites.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        text = io.open(src, encoding="utf-8").read()
        text = text.replace(old, new)
        io.open(dst, "w", encoding="utf-8", newline="\n").write(text)
        print("rewrote %s: %s -> %s" % (rel, old, new))
    # (the loose `common_bomb_gameobject.gsc` rawfile this script used to add for mp_lab2 is gone:
    # 9ee6b298 dropped it - lab2 is fixed in mp_lab2_fx, and a loose gametype script would shadow
    # HMW's for every mode)
    with io.open(os.path.join(OUT, "rows.txt"), "w", encoding="utf-8", newline="\n") as handle:
        for row in sorted(rows):
            handle.write(row + "\n")
    print("staged %d files, %d rows into %s" % (len(stager.files), len(rows), OUT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
