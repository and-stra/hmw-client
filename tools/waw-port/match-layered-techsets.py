"""Pick the stock H1 techset for every layered WaW world material (l_sm_<layer>_<layer>..): same number of
layers, same blend kind per layer (r replace / b blend / t test / a add / m multiply), and no texture or constant the
materials do not have (0x1406ADAF4). Prints techset-overrides rows; --all also lists runners-up.

  match-layered-techsets.py --tree <map tree> --paths <GAME>/zonetool_paths [--prefix l_sm]
"""
import argparse, collections, glob, json, os, re


def layers(name):
    # 'l_sm_lmpb_r0c0n0sld0_b1c1nl1sl1_nfwpf' -> [('r','cns'), ('b','cns')]
    out = {}
    for tok in name.split("_"):
        m = re.fullmatch(r"([rbtam])(\d)((?:[a-z]+\d)*)", tok)
        if m:
            out[int(m.group(2))] = (m.group(1), "".join(sorted({x[0] for x in re.findall(r"([a-z]+)\d", m.group(3))})))
    return [out[k] for k in sorted(out)]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tree", required=True, nargs="+")
    ap.add_argument("--paths", required=True)
    ap.add_argument("--prefix", default="l_sm")
    ap.add_argument("--all", action="store_true")
    a = ap.parse_args()
    files = {}
    for d in glob.glob(os.path.join(a.paths, "*", "dumped_techsets")):
        for f in os.scandir(d):
            n = f.name[:-13]
            if n.startswith(a.prefix + "_") and len(layers(n)) >= 2:
                files.setdefault(n, f.path)
    cand = {}
    for n, p in files.items():
        need = set()
        for t in json.load(open(p, encoding="utf-8"))["techniques"].values():
            for ps in (t or {}).get("passes") or []:
                for x in ps.get("args") or []:
                    if x.get("nameHash") is not None:
                        need.add(x["nameHash"])
        cand[n] = need
    groups = collections.defaultdict(list)
    for tree in a.tree:
        for p in glob.glob(os.path.join(tree, "materials", "**", "*.json"), recursive=True):
            j = json.load(open(p, encoding="utf-8"))
            og = j.get("techniqueSet->og_name") or ""
            if og.startswith(a.prefix + "_") and len(layers(og)) >= 2:
                has = {t["typeHash"] for t in j.get("textureTable") or []} | {c["nameHash"] for c in j.get("constantTable") or []}
                groups[og].append((j["name"], has))
    print(f"# {len(cand)} layered H1 techsets")
    for og, l in sorted(groups.items(), key=lambda x: -len(x[1])):
        want, common, scored = layers(og), set.intersection(*[h for _, h in l]), []
        for n, need in cand.items():
            got = layers(n)
            if len(got) != len(want):
                continue
            kinds = sum(g[0] != w[0] for g, w in zip(got, want))
            lost = sum(len(set(w[1]) - set(g[1])) for g, w in zip(got, want))
            extra = [t for t in n.split("_") if t not in ("l", "sm", "lmpb", "nfwpf") and not re.fullmatch(r"[rbtam]\d.*", t)]
            scored.append((len(need - common), kinds, len(extra), lost, "lmpb" not in n, n, sorted(need - common)))
        scored.sort()
        if scored and scored[0][0] or not scored:
            # no clean match: a techset with one layer less beats one that reads inputs we do not have
            for n, need in cand.items():
                got = layers(n)
                if len(got) == len(want) - 1 and not need - common:
                    kinds = sum(g[0] != w[0] for g, w in zip(got, want))
                    lost = 1 + sum(len(set(w[1]) - set(g[1])) for g, w in zip(got, want))
                    scored.append((0, kinds, 1, lost, "lmpb" not in n, n, []))
            scored.sort()
        for s in scored[: 4 if a.all else 1]:
            print(f"{og},{s[5]}  # {len(l)} mats, missing {s[0]} {s[6]}, kind changes {s[1]}, extras {s[2]}, lost {s[3]}")
        if not scored:
            print(f"{og},?  # {len(l)} mats: no H1 techset with {len(want)} layers")


if __name__ == "__main__":
    main()
