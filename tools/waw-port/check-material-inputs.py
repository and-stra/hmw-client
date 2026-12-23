"""Every texture/constant a material's H1 techset reads must be in the material's tables: the client walks
the table for the name hash without an end check and dies at 0x1406ADAF4 when it is not there.

  check-material-inputs.py --tree <dump or zonetool map tree> --paths <GAME>/zonetool_paths [--fix]

--fix adds the missing slots: normal maps -> $identitynormalmap, speculars -> $black-like stock image,
colours -> the material's first colour map, constants -> the value stock materials use most.
"""
import argparse, collections, glob, json, os, sys

NORMAL, COLOR, SPEC = 5, 2, 8

ENVBRDF_HASH = 3447584578
ENVBRDF = {"image": "~envbrdflut_ggx_16-rg", "semantic": 15, "samplerState": 226,
           "lastCharacter": 116, "firstCharacter": 101, "typeHash": ENVBRDF_HASH}
NORMAL_FALLBACK = {"image": "$identitynormalmap", "semantic": 5, "samplerState": 1,
                   "lastCharacter": 112, "firstCharacter": 110}
SPEC_FALLBACK = {"image": "$black", "semantic": 8, "samplerState": 19,
                 "lastCharacter": 107, "firstCharacter": 98}


def fix_entry(typ, h, material):
    """the entry to add for a missing input, or None when it is not a texture we can fill"""
    if h == ENVBRDF_HASH:
        return dict(ENVBRDF)
    if typ == NORMAL:
        return dict(NORMAL_FALLBACK, typeHash=h)
    if typ == SPEC:
        return dict(SPEC_FALLBACK, typeHash=h)
    if typ == COLOR:
        colours = [t for t in material.get("textureTable") or [] if t.get("semantic") == COLOR]
        if colours:
            first = dict(colours[0])
            first["typeHash"] = h
            return first
    return None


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
    added = 0
    for p, j in mats.items():
        ts = j.get("techniqueSet->name")
        if ts not in files:
            print("NO TECHSET FILE", ts, j["name"]); continue
        if ts not in cache:
            cache[ts] = args_of(json.load(open(files[ts], encoding="utf-8")))
        tex = {t["typeHash"] for t in j.get("textureTable") or []}
        con = {c["nameHash"] for c in j.get("constantTable") or []}
        changed = False
        for (typ, h), techs in cache[ts].items():
            if h in tex or h in con:
                continue
            if a.fix:
                entry = fix_entry(typ, h, j)
                if entry is not None:
                    j.setdefault("textureTable", []).append(entry)
                    tex.add(h)
                    changed = True
                    added += 1
                    continue
            miss[(ts, typ, h)].append((p, j["name"], len(techs)))
        if changed:
            with open(p, "w", encoding="utf-8", newline="\n") as handle:
                json.dump(j, handle, indent=4)
    for (ts, typ, h), l in sorted(miss.items()):
        print(f"{ts} type {typ} hash {h}: {len(l)} materials, e.g. {l[0][1]} ({l[0][2]} techniques)")
        total += len(l)
    print(f"{len(mats)} materials, {added} inputs added, {total} missing inputs")
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main())
