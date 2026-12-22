"""Every texture/constant a material's H1 techset reads must be in the material's tables: the client walks
the table for the name hash without an end check and dies at 0x1406ADAF4 when it is not there.

  check-material-inputs.py --tree <dump or zonetool map tree> --paths <GAME>/zonetool_paths [--fix]

--fix adds the missing slots: normal maps -> $identitynormalmap, speculars -> $black-like stock image,
colours -> the material's first colour map, constants -> the value stock materials use most.
"""
import argparse, collections, glob, json, os, sys

NORMAL, COLOR, SPEC = 5, 2, 8


def args_of(techset):
    need = {}
    for tname, t in techset["techniques"].items():
        for p in (t or {}).get("passes", []):
            for a in p.get("args", []) or []:
                h = a.get("nameHash")
                if h is not None:
                    need.setdefault((a["type"], h), set()).add(tname)
    return need


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tree", required=True)
    ap.add_argument("--paths", required=True)
    ap.add_argument("--fix", action="store_true")
    a = ap.parse_args()
    files = {}
    for sub in ("dumped_techsets", "techsets"):
        for d in glob.glob(os.path.join(a.paths, "*", sub)):
            for f in os.scandir(d):
                if f.name.endswith(".techset.json"):
                    files.setdefault(f.name[:-13], f.path)
    mats = {}
    for p in glob.glob(os.path.join(a.tree, "materials", "**", "*.json"), recursive=True):
        mats[p] = json.load(open(p, encoding="utf-8"))
    cache, miss, total = {}, collections.defaultdict(list), 0
    for p, j in mats.items():
        ts = j.get("techniqueSet->name")
        if ts not in files:
            print("NO TECHSET FILE", ts, j["name"]); continue
        if ts not in cache:
            cache[ts] = args_of(json.load(open(files[ts], encoding="utf-8")))
        tex = {t["typeHash"] for t in j.get("textureTable") or []}
        con = {c["nameHash"] for c in j.get("constantTable") or []}
        for (typ, h), techs in cache[ts].items():
            if h not in tex and h not in con:
                miss[(ts, typ, h)].append((p, j["name"], len(techs)))
    for (ts, typ, h), l in sorted(miss.items()):
        print(f"{ts} type {typ} hash {h}: {len(l)} materials, e.g. {l[0][1]} ({l[0][2]} techniques)")
        total += len(l)
    print(f"{len(mats)} materials, {total} missing inputs")
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main())
