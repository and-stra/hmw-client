#!/usr/bin/env python3
"""Give the ported map's materials the H1 techset our mapping says (WAW-PILOT-1 items 4 + 8).

The x64-zt iw3 -> h1 dump keeps a material's techset only when it can map the name itself; for the
rest it falls back to `2d` (a UI techset) and logs "Could not find mapped H1 techset". On our
mp_castle dump that hit 66 of 140 materials that a community H1 port of the same map texturs with a
real world techset.

This rewrites `"techniqueSet->name"` in every dumped material json:

    WaW material (name -> techniqueSet from the T4 dump)
      -> techset-overrides.txt (WaW techset -> H1 techset, tools/waw-port)
      -> or a reference port's choice (--ref-tsv from ref_join.py, column `ref`)
      -> written into <dump>/materials/**/*.json

    python tools\\waw-port\\fix-waw-materials.py --t4-materials <oat materials dir> \\
        --dump <h1 dump dir> --overrides tools/waw-port/techset-overrides.txt \\
        [--ref-tsv work/waw/techset-castle-ref.tsv] [--apply]
"""
import argparse
import io
import json
import os
import sys


def load_t4_techsets(materials_dir):
    """material name -> WaW techset name (the T4 dump names the json after the material)."""
    out = {}
    for root, _dirs, files in os.walk(materials_dir):
        for name in files:
            if not name.endswith(".json"):
                continue
            path = os.path.join(root, name)
            try:
                data = json.load(io.open(path, encoding="utf-8", errors="replace"))
            except ValueError:
                continue
            techset = data.get("techniqueSet")
            if isinstance(techset, str):
                rel = os.path.relpath(path, materials_dir)[:-5].replace(os.sep, "/")
                out[rel] = techset
    return out


def load_overrides(path):
    out = {}
    for line in io.open(path, encoding="utf-8", errors="replace"):
        line = line.strip()
        if not line or line.startswith("#") or "," not in line:
            continue
        waw, h1 = [p.strip() for p in line.split(",", 1)]
        if h1:
            out[waw] = h1
    return out


def load_ref(path):
    out = {}
    if not path:
        return out
    for line in io.open(path, encoding="utf-8", errors="replace"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 3 and parts[0] != "material" and parts[2] != "-":
            out[parts[0]] = parts[2]
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--t4-materials", required=True)
    ap.add_argument("--dump", required=True)
    ap.add_argument("--overrides", required=True)
    ap.add_argument("--ref-tsv")
    ap.add_argument("--waw-map", help="wawport's <zone>.materials.tsv (material -> WaW techset); "
                                     "needed for materials that came from an extra zone and are "
                                     "therefore not in the map's OAT dump")
    ap.add_argument("--require-techset", action="store_true",
                    help="fail (exit 2) when any dumped material has no techniqueSet->name")
    ap.add_argument("--h1-list", default=r"F:\hmw-workspace\work\waw\h1-techsets-all.txt")
    ap.add_argument("--only-fallbacks", action="store_true",
                    help="keep a material's techset when it is already a real H1 techset "
                         "(only repair the 2d / unknown fallbacks)")
    ap.add_argument("--apply", action="store_true")
    args = ap.parse_args()

    h1_names = set(l.strip() for l in io.open(args.h1_list, encoding="utf-8", errors="replace") if l.strip())

    t4 = load_t4_techsets(args.t4_materials)
    if args.waw_map:
        for line in io.open(args.waw_map, encoding="utf-8", errors="replace"):
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 2 and parts[0] and parts[1]:
                t4.setdefault(parts[0], parts[1])
    overrides = load_overrides(args.overrides)
    ref = load_ref(args.ref_tsv)

    changed = same = unknown = unmapped = no_t4 = kept = invalid = 0
    unmapped_names = set()
    files = []
    for root, _dirs, names in os.walk(os.path.join(args.dump, "materials")):
        for name in names:
            if name.endswith(".json"):
                files.append(os.path.join(root, name))

    for path in files:
        try:
            data = json.load(io.open(path, encoding="utf-8", errors="replace"))
        except ValueError:
            continue
        mat = data.get("name")
        current = data.get("techniqueSet->name")
        if not mat:
            continue
        if args.only_fallbacks and current in h1_names and current != "2d":
            kept += 1
            continue
        waw = t4.get(mat)
        if waw is None:
            no_t4 += 1
            continue
        target = ref.get(mat) or overrides.get(waw)
        if target and target not in h1_names and mat in ref:
            # a reference port's own techset: fall back to our mapping, which is stock-only
            target = overrides.get(waw)
        if not target:
            unmapped += 1
            unmapped_names.add(waw)
            continue
        if target not in h1_names:
            # a reference port's own techset (it built it in its zone): not stock, needs building
            invalid += 1
            unmapped_names.add(target)
            continue
        if target == current:
            same += 1
            continue
        changed += 1
        if args.apply:
            data["techniqueSet->name"] = target
            io.open(path, "w", encoding="utf-8", newline="\n").write(
                json.dumps(data, indent=4, ensure_ascii=False) + "\n")

    print("materials %d: changed %d, already right %d, kept (real H1 techset) %d, "
          "no T4 counterpart %d, unmapped techset %d, non-stock target %d"
          % (len(files), changed, same, kept, no_t4, unmapped, invalid))
    if unmapped_names:
        print("unmapped/non-stock: %s" % ", ".join(sorted(unmapped_names)))
    print("applied" if args.apply else "dry run (pass --apply)")

    if args.require_techset:
        missing = []
        for path in files:
            try:
                data = json.load(io.open(path, encoding="utf-8", errors="replace"))
            except ValueError:
                continue
            name = data.get("name") or os.path.basename(path)[:-5]
            techset = data.get("techniqueSet->name")
            if not techset:
                missing.append(name)
        if missing:
            print("FAIL %d material(s) without a techniqueSet: %s"
                  % (len(missing), ", ".join(sorted(missing)[:12])))
            return 2
        print("all %d materials have a techniqueSet" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
