"""Every texture/constant a material's H1 techset reads must be in the material's tables: the client walks
the table for the name hash without an end check and dies at 0x1406ADAF4 when it is not there.

  check-material-inputs.py --tree <dump or zonetool map tree> --paths <GAME>/zonetool_paths [--fix]

--fix adds the missing slots (normal maps -> $identitynormalmap, speculars -> $black, colours -> the
material's first colour map, constants -> the value stock materials use most) and sorts both tables.
"""
import argparse, collections, glob, json, os, sys

# texture semantics
NORMAL, COLOR, SPEC = 5, 2, 8
CACHE = r"F:\hmw-workspace\work\waw\stock-material-tables.json"

ENVBRDF_HASH = 3447584578
ENVBRDF = {"image": "~envbrdflut_ggx_16-rg", "semantic": 15, "samplerState": 226,
           "lastCharacter": 116, "firstCharacter": 101, "typeHash": ENVBRDF_HASH}
NORMAL_FALLBACK = {"image": "$identitynormalmap", "semantic": 5, "samplerState": 1,
                   "lastCharacter": 112, "firstCharacter": 110}
SPEC_FALLBACK = {"image": "$black", "semantic": 8, "samplerState": 19,
                 "lastCharacter": 107, "firstCharacter": 98}

_stock = None


def stock_tables(paths):
    """What stock materials put behind each name hash: ({texture hash: semantic}, {constant hash: (name, literal)}).

    A texture slot has one meaning everywhere (0x34ecccb3 is specular in all 59,342 stock materials that
    have it). The scan reads ~68,000 files, so it is cached; delete the cache after a new techset dump.
    """
    global _stock
    if _stock is not None:
        return _stock
    if os.path.isfile(CACHE):
        with open(CACHE, encoding="utf-8") as handle:
            data = json.load(handle)
        _stock = ({int(k): v for k, v in data["textures"].items()},
                  {int(k): tuple(v) for k, v in data["constants"].items()})
        return _stock
    textures, constants = {}, {}
    for folder in glob.glob(os.path.join(paths, "*", "materials")):
        for path in glob.glob(os.path.join(folder, "**", "*.json"), recursive=True):
            try:
                material = json.load(open(path, encoding="utf-8"))
            except (ValueError, OSError):
                continue
            for texture in material.get("textureTable") or []:
                textures.setdefault(texture["typeHash"], collections.Counter())[texture["semantic"]] += 1
            for constant in material.get("constantTable") or []:
                literal = tuple(round(float(v), 4) for v in constant.get("literal") or [])
                if len(literal) == 4:
                    constants.setdefault(constant["nameHash"], collections.Counter())[(constant.get("name"), literal)] += 1
    _stock = ({h: c.most_common(1)[0][0] for h, c in textures.items()},
              {h: c.most_common(1)[0][0] for h, c in constants.items()})
    with open(CACHE, "w", encoding="utf-8") as handle:
        json.dump({"textures": _stock[0], "constants": _stock[1]}, handle)
    return _stock


def fix_entry(h, material, paths):
    """(is constant, entry) for a missing input, or None when it cannot be filled.

    The kind comes from what stock materials have in that slot. Until 23 Dec 2026 the shader argument
    type was read as the texture semantic, so every missing slot got $identitynormalmap: a normal map as
    specular or colour, the magenta ground of courtyard and stalingrad.
    """
    if h == ENVBRDF_HASH:
        return False, dict(ENVBRDF)
    textures, constants = stock_tables(paths)
    kind = textures.get(h)
    if kind == NORMAL:
        return False, dict(NORMAL_FALLBACK, typeHash=h)
    if kind == SPEC:
        return False, dict(SPEC_FALLBACK, typeHash=h)
    if kind == COLOR:
        for texture in material.get("textureTable") or []:
            if texture.get("semantic") == COLOR:
                return False, dict(texture, typeHash=h)
    if h in constants:
        name, literal = constants[h]
        return True, {"name": name, "nameHash": h, "literal": list(literal)}
    return None


def sort_tables(material):
    """The client walks both tables forward, in hash order, next to the shader's sorted arguments: an
    entry out of order is never found. Every stock material is sorted."""
    changed = False
    for table, key in (("textureTable", "typeHash"), ("constantTable", "nameHash")):
        rows = material.get(table)
        if rows and rows != sorted(rows, key=lambda row: row[key]):
            rows.sort(key=lambda row: row[key])
            changed = True
    return changed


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
    added = reordered = unsorted = 0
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
                found = fix_entry(h, j, a.paths)
                if found is not None:
                    constant, entry = found
                    if constant:
                        j.setdefault("constantTable", []).append(entry)
                        con.add(h)
                    else:
                        j.setdefault("textureTable", []).append(entry)
                        tex.add(h)
                    changed = True
                    added += 1
                    continue
            miss[(ts, typ, h)].append((p, j["name"], len(techs)))
        if a.fix and sort_tables(j):
            changed = True
            reordered += 1
        elif not a.fix and sort_tables(j):
            unsorted += 1
        if changed:
            with open(p, "w", encoding="utf-8", newline="\n") as handle:
                json.dump(j, handle, indent=4)
    for (ts, typ, h), l in sorted(miss.items()):
        print(f"{ts} type {typ} hash {h}: {len(l)} materials, e.g. {l[0][1]} ({l[0][2]} techniques)")
        total += len(l)
    print(f"{len(mats)} materials, {added} inputs added, {reordered} tables sorted, {unsorted} unsorted, {total} missing inputs")
    return 1 if total or unsorted else 0


if __name__ == "__main__":
    sys.exit(main())
