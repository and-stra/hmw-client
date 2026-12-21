"""WaW techset -> H1 techset mapping for the ported maps (WAW-PILOT-1 items 2/4).

Inputs are the real names, not a hand list:

- the WaW side: every `techniqueSet` of every material in the 23 OAT dumps
  (`work\\waw\\pipeline\\<map>\\oat\\materials\\**\\*.json`) - that is the set we must map;
- the H1 side: every techset in H1's `common_mp`, `code_post_gfx_mp` and `common_core_mp`
  (282 names, `work\\waw\\h1-techsets-all.txt`).

WaW names look like `mc_l_sm_r0c0d0n0s0_clothcharr` (material prefix + feature tokens + material
suffix), H1 names like `mc_l_sm_lmpb_r0c0n0sd0_nfwpf` (prefix + features + variant flags). The
mapping normalises the `_hsm_` family to `_sm_` (same note as `tools\\mw3-port\\techset-overrides.txt`),
then scores the feature tokens; `MANUAL` covers the families the tokens cannot express.

    python tools\\waw-port\\techset_map.py [--pipeline <dir>] [--h1-list <file>] [--out-dir <dir>]
"""
import argparse
import io
import json
import os
import re

FEATURES = ("l", "hsm", "sm", "unlit", "r0", "r1", "c0", "c1", "d0", "dc1", "dn1", "ds1", "dg1",
            "n0", "n1", "s0", "sd0", "om0", "lmpb", "nfwpf", "ndw", "evc", "glow", "add", "fuv")

# Hand-picked: the families whose H1 counterpart cannot be derived from the tokens.
MANUAL = {
    "effect": "effect_blend_ndw",
    "effect_nofog": "effect_blend_nofog_ndw",
    "effect_zfeather": "effect_zf_blend_ndw",
    "effect_zfeather_nofog": "effect_zf_blend_ndw",
    "distortion_scale": "distortion_shade_legacydst_blurdst_mask_dat",
    "distortion_scale_zfeather": "distortion_shade_legacydst_blurdst_mask_dat",
    # alpha-tested foliage (the community Castle port uses an alpha foliage techset for its fronds)
    "mc_treecanopy": "mc_l_sm_t0c0n0sd0_nfwpf",
}

# No H1 stock techset exists (searched all 282): sky, water and the shadow-caster pass need a
# custom techset in our zone, like the community port's dumped_techsets.
NO_STOCK = {
    "wc_sky": "no H1 sky techset (the community Castle port builds wc_sky_cso_nfwpf)",
    "mc_sky_noncubemap": "no H1 sky techset",
    "wc_water": "no H1 water techset (the community Castle port builds wc_l_sm_lmpb_ndw_b0c0sd0_cltrans)",
    "wc_default": "no H1 default techset",
    "wc_shadowcaster": "no H1 shadow-caster techset (the community port builds wc_shadowcaster)",
}


def tokens(name):
    return [p for p in re.split(r"[_\s]+", name) if p]


def normalize(name):
    return name.replace("hsm", "sm")


def features(name):
    out = []
    for t in tokens(name):
        if t in FEATURES:
            out.append(t)
        else:
            out.extend(x for x in re.findall(r"[a-z]+\d*", t) if x in FEATURES)
    return out


def waw_techsets(pipeline):
    found = set()
    for map_name in os.listdir(pipeline):
        root = os.path.join(pipeline, map_name, "oat", "materials")
        for dirpath, _dirs, files in os.walk(root):
            for name in files:
                if not name.endswith(".json"):
                    continue
                try:
                    data = json.load(io.open(os.path.join(dirpath, name), encoding="utf-8", errors="replace"))
                except ValueError:
                    continue
                techset = data.get("techniqueSet")
                if isinstance(techset, str):
                    found.add(techset)
    return sorted(found)


def prefix(name):
    return tokens(name)[0] if tokens(name) else ""


def variant(name):
    for v in ("cltrans", "nfwpf", "add", "glow", "ndw"):
        if v in tokens(name):
            return v
    return ""


def score(desired, candidate):
    """Jaccard on the feature tokens, plus a bonus for the same material prefix and the same
    blend/variant family - without those, `wc_...` maps onto a `m_...` model techset."""
    cand = set(features(candidate))
    if not desired or not cand:
        return 0.0
    # coverage of what we need (a superset techset is fine), minus a small penalty per extra token
    return len(desired & cand) / float(len(desired)) - 0.02 * len(cand - desired)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pipeline", default=r"F:\hmw-workspace\work\waw\pipeline")
    ap.add_argument("--h1-list", default=r"F:\hmw-workspace\work\waw\h1-techsets-all.txt")
    ap.add_argument("--out-dir", default=r"F:\hmw-workspace\work\waw")
    args = ap.parse_args()

    waw = waw_techsets(args.pipeline)
    h1 = [l.strip() for l in io.open(args.h1_list, encoding="utf-8", errors="replace") if l.strip()]
    print("WaW techniquesets %d (from the material dumps), H1 techsets %d" % (len(waw), len(h1)))

    h1_feat = [(name, set(features(name))) for name in h1]
    rows = ["waw\tfeatures\th1\thow\tscore"]
    counts = {"exact": 0, "features": 0, "manual": 0, "none": 0}
    for name in waw:
        f = set(features(normalize(name)))
        exact = next((n for n in h1 if n == name), None)
        if exact:
            rows.append("%s\t%s\t%s\texact\t1.00" % (name, ",".join(sorted(f)), exact))
            counts["exact"] += 1
            continue
        if name in MANUAL:
            rows.append("%s\t%s\t%s\tmanual\t1.00" % (name, ",".join(sorted(f)), MANUAL[name]))
            counts["manual"] += 1
            continue
        best, score_value = "", 0.0
        want_prefix = prefix(normalize(name))
        want_variant = variant(name)
        for h1_name in h1:
            s = score(f, h1_name)
            if not s:
                continue
            if prefix(h1_name) == want_prefix:
                s += 0.15
            if want_variant and variant(h1_name) == want_variant:
                s += 0.10
            if s > score_value:
                best, score_value = h1_name, s
        if best:
            rows.append("%s\t%s\t%s\tfeatures\t%.2f" % (name, ",".join(sorted(f)), best, score_value))
            counts["features"] += 1
        else:
            rows.append("%s\t%s\t\t%s\t0.00" % (name, ",".join(sorted(f)), NO_STOCK.get(name, "no H1 match")))
            counts["none"] += 1

    tsv = os.path.join(args.out_dir, "techset-map.tsv")
    io.open(tsv, "w", encoding="utf-8", newline="\n").write("\n".join(rows) + "\n")

    over = ["# WaW techset -> H1 techset for the ported WaW maps (tools/waw-port/techset_map.py).",
            "# Format of tools/mw3-port/techset-overrides.txt: one pair per line, waw_name,h1_name.",
            "# H1 names checked against common_mp + code_post_gfx_mp + common_core_mp (282 techsets)."]
    over += ["%s,%s" % (r.split("\t")[0], r.split("\t")[2]) for r in rows[1:] if r.split("\t")[2]]
    over += ["", "# unmapped: no H1 techset of that kind exists"]
    over += ["# %s - %s" % (r.split("\t")[0], r.split("\t")[3]) for r in rows[1:] if not r.split("\t")[2]]
    path = os.path.join(args.out_dir, "techset-overrides.txt")
    io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(over) + "\n")

    print("exact %(exact)d, features %(features)d, manual %(manual)d, unmapped %(none)d" % counts)
    print("-> %s, %s" % (tsv, path))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
