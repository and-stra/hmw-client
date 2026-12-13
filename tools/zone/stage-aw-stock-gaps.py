"""Stage the AW stock gaps (AW-LAST A4) into work\\dump\\aw_stock_gaps for the mwx_gameplay part
`aw_stock_gaps` (additions only).

The names come from work\\aw-rebuild\\stock-gaps.txt plus N40's no-zone list; only the ones that
exist in an AW zone are shipped (the rest stay accepted misses). The closure walk and the two
techset rules are `stage-aw-map-assets.py`'s (Stager), so a material on `2d_s1` is rewritten to
H1's `2d` and a techset whose techniques do not resolve is reported and not staged.

    python tools\\zone\\stage-aw-stock-gaps.py --write

Dumps each asset from its AW zone with the S1 dumper into tmp\\aw-stock-gaps\\dump, then writes the
build tree (materials/images/effects/xmodel/xsurface/techsets) and rows.txt.
"""
import argparse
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
MATERIAL_DIRS = ("m", "me", "mc", "ms", "wc")


def load_stager():
    spec = importlib.util.spec_from_file_location("stage_aw_map_assets", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def dump(name, kind, zone):
    """One S1 dumpasset into TMP\\dump\\assets (removed first, so the new files are easy to find)."""
    work = os.path.join(TMP, "dump")
    if os.path.isdir(work):
        shutil.rmtree(work)
    log = os.path.join(TMP, "dump-%s.log" % re.sub(r"[^A-Za-z0-9]+", "_", name))
    tool = os.path.join(AW, "zonetool.exe")
    args = [tool, "-game", "s1", "dumpasset", kind, name, zone, "--target", "h1"]
    with io.open(log, "wb") as out:
        done = subprocess.run(args, cwd=TMP, stdout=out, stderr=subprocess.STDOUT)
    files = []
    for root, _, names in os.walk(os.path.join(work, "assets")):
        for n in names:
            files.append(os.path.join(root, n))
    ok = done.returncode == 0 and files
    return ok, work, log


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    module = load_stager()
    os.makedirs(TMP, exist_ok=True)
    merged = os.path.join(TMP, "dump", "assets")
    staged_roots = []
    missing = []
    for name, kind, zone in ASSETS:
        ok, work, log = dump(name, kind, zone)
        if not ok:
            missing.append("%s,%s (not in %s: %s)" % (kind, name, zone, log))
            continue
        # merge into one dump root so the Stager's closure walk sees every dump
        for root, _, names in os.walk(os.path.join(work, "assets")):
            for n in names:
                src = os.path.join(root, n)
                rel = os.path.relpath(src, os.path.join(work, "assets"))
                dst = os.path.join(merged, rel)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)
        staged_roots.append(merged)
    if not os.path.isdir(merged):
        print("nothing dumped")
        return 1

    stager = module.Stager(merged, args.write)
    rows = set()
    for name, kind, zone in ASSETS:
        if kind == "xmodel":
            stager.xmodel(name)
        elif kind == "fx":
            stager.fx(name)
            # an fx names its materials in the .fxe strings; walk them like an xmodel's
            path = stager.find(os.path.join("effects", name + ".fxe"))
            if path:
                toks = module.strings(path)
                for mat in sorted({t for t in toks if t.split("/")[0] in MATERIAL_DIRS and t.count("/") == 1}):
                    stager.material(mat)
                for img in sorted({t for t in toks if re.match(r"^[a-z0-9_~$&]+$", t) and len(t) > 6 and t not in ("nullptr",)}):
                    pass  # images come from the materials
    rows |= stager.rows
    print("rows: %d, missing: %d" % (len(rows), len(stager.missing)))
    for m in sorted(set(stager.missing)):
        print("  missing %s" % m)
    for bad in stager.bad_techsets:
        print("  NOT STAGED techset %s" % bad)
    if not args.write:
        print("dry run (--write to copy)")
        return 0

    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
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
    with io.open(os.path.join(OUT, "rows.txt"), "w", encoding="utf-8", newline="\n") as handle:
        for row in sorted(rows):
            handle.write(row + "\n")
    print("staged %d files, %d rows into %s" % (len(stager.files), len(rows), OUT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
