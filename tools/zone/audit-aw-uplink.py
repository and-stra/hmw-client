"""Offline audit of a staged AW part (default: the Uplink part work\\p3\\stage\\mwx_modes).

Answers, without the game:
  * which of its rows resolve to a staged file, a loaded zone, or nothing;
  * which materials name an AW techset that no loaded zone has;
  * which images a material/fx names that nothing ships;
  * which models have no surfaces staged (AW models need xmodelsurfs rows + .xsb files).

The stage mixes formats: AW source files (.xmb model header, .xsb surface, .fxe effect,
.xab anim, .pp physpreset, techset state/constantbuffer) and H1 dumps (.h1Image, material
.json, sound/loaded_sound .json). A .xmb carries no geometry (see stage-aw-stock-gaps.py:
a 4 KB turret header next to 0.4-2 MB .xsb files), so a model row without an xmodelsurfs
row and an .xsb file renders with no surfaces - the crossbow bug of QUEUE-19 4c.

    python tools\\zone\\audit-aw-uplink.py [stage dir]
"""
import json
import os
import re
import sys

STAGE = r"F:\hmw-workspace\work\p3\stage\mwx_modes"
LISTING = r"F:\games\Call of Duty Modern Warfare Remastered\asset_listing\h1"

# zones loaded in a match (always-loaded set of our client; the map's own zones come on top)
LOADED = {
    "mwx_attachments", "mwx_factions", "mwx_gameplay", "mwx_mw2_rifles",
    "mwx_mw2_secondaries", "mwx_mw2_smg_lmg_sniper", "mwx_ui", "mwx_weapons",
    "common_mp", "common_core_mp", "techsets_common_mp", "techsets_common_core_mp",
    "ui_mp", "patch_common_mp", "patch_ui_mp", "patch_common_core_mp",
    "code_post_gfx_mp", "patch_code_post_gfx_mp",
    "hmw_pre_gfx", "hmw_files", "hmw_post_gfx", "eng_hmw_common",
    "hmw_patch_common_mp", "hmw_patch_ui_mp", "hmw_patch_code_post_gfx_mp",
}
FOLDER_TYPE = {
    "xmodel": "xmodel", "xsurface": "xmodelsurfs", "images": "image",
    "streamed_images": "image", "materials": "material", "techsets": "techset",
    "effects": "fx", "sounds": "sound", "loaded_sound": "loaded_sound",
    "weapons": "weapon", "attachments": "attachment", "xanim": "xanim",
    "physpreset": "physpreset",
}
EXT = {"xmodel": ".xmb", "xsurface": ".xsb", "images": (".h1Image", ".iwi"),
       "streamed_images": ".h1Image", "materials": ".json", "techsets": ".techset",
       "effects": (".fxe", ".json"), "sounds": ".json", "loaded_sound": ".json",
       "weapons": ".json", "attachments": ".json", "xanim": ".xab",
       "physpreset": ".pp"}


def build_listing():
    """(type, name) -> sorted zone names"""
    idx = {}
    for fn in os.listdir(LISTING):
        if not fn.endswith(".zone"):
            continue
        zone = fn[:-5]
        with open(os.path.join(LISTING, fn), "r", encoding="utf-8", errors="replace") as fh:
            for line in fh:
                line = line.strip()
                if "," not in line:
                    continue
                t, _, n = line.partition(",")
                idx.setdefault((t, n), []).append(zone)
    return idx


def staged_files():
    """(type, name) -> path"""
    out = {}
    for folder, t in FOLDER_TYPE.items():
        root = os.path.join(STAGE, folder)
        if not os.path.isdir(root):
            continue
        for dirpath, _, names in os.walk(root):
            for n in names:
                p = os.path.join(dirpath, n)
                rel = os.path.relpath(p, root).replace("\\", "/")
                exts = EXT[folder]
                if not rel.endswith(exts if isinstance(exts, tuple) else (exts,)):
                    continue
                name = re.sub(r"\.[^.]*$", "", rel)
                out[(t, name)] = p
    return out


def main():
    global STAGE
    if len(sys.argv) > 1:
        STAGE = sys.argv[1]
    listing = build_listing()
    staged = staged_files()
    rows = []
    for fn in ("rows-part.txt", "rows.txt"):
        path = os.path.join(STAGE, fn)
        if not os.path.exists(path):
            continue
        rows += [l.strip() for l in open(path, encoding="utf-8")
                 if l.strip() and not l.startswith("#")]
    seen, uniq = set(), []
    for r in rows:
        if r not in seen:
            seen.add(r)
            uniq.append(r)

    def where(t, n):
        if (t, n) in staged:
            return "stage"
        zs = [z for z in listing.get((t, n), []) if z in LOADED]
        if zs:
            return "zone:" + zs[0]
        return None

    missing, bytype = [], {}
    for r in uniq:
        t, _, n = r.partition(",")
        bytype[t] = bytype.get(t, 0) + 1
        w = where(t, n)
        if w is None:
            missing.append((t, n))

    print("rows: %d unique (%s)" % (len(uniq), ", ".join("%s=%d" % kv for kv in sorted(bytype.items()))))
    print("resolved by stage/loaded zone: %d, unresolved: %d" % (len(uniq) - len(missing), len(missing)))
    for t, n in missing:
        print("  UNRESOLVED %-12s %s" % (t, n))

    # materials: techset + images
    mdir = os.path.join(STAGE, "materials")
    techsets, images = {}, {}
    for dirpath, _, names in os.walk(mdir):
        for fn in names:
            if not fn.endswith(".json"):
                continue
            p = os.path.join(dirpath, fn)
            try:
                doc = json.load(open(p, encoding="utf-8-sig"))
            except Exception as exc:
                print("  bad json %s: %s" % (p, exc))
                continue
            name = doc.get("name") or fn[:-5]
            ts = doc.get("techniqueSet->name")
            if ts:
                techsets.setdefault(ts, []).append(name)
            for tex in (doc.get("textureTable") or []):
                img = tex.get("image")
                if img:
                    images.setdefault(img, []).append(name)

    print("\ntechsets named by the staged materials: %d" % len(techsets))
    for ts in sorted(techsets):
        w = where("techset", ts)
        if w is None:
            base = re.sub(r"_s1$", "", ts)
            twin = where("techset", base)
            print("  %-56s AW-only; twin %-56s -> %s (%d mats)"
                  % (ts, base, twin or "none", len(techsets[ts])))
    print("\nimages named by the staged materials: %d" % len(images))
    for img in sorted(images):
        if where("image", img) is None:
            print("  MISSING image %-48s <- %s" % (img, ", ".join(sorted(set(images[img]))[:3])))

    # fx files: the .fxe is binary and names its materials as plain strings (NIGHT3-MODES: the old
    # check read only `*.json` fx, which a stage does not have, so it always said 0). Every
    # material-like token must be a material we stage or a loaded zone has.
    fdir = os.path.join(STAGE, "effects")
    prefixes = ("fx_", "mtl_", "m_", "me_", "mc_", "ms_", "laser", "distort", "effect_", "reticle",
                "gfx_", "vfx_", "hud_", "2d")
    refs = set()
    bad = set()
    for dirpath, _, names in os.walk(fdir):
        for fn in names:
            if not fn.endswith(".fxe"):
                continue
            data = open(os.path.join(dirpath, fn), "rb").read()
            for tok in set(x.decode() for x in re.findall(rb"[a-z0-9_/]{5,}", data)):
                if not tok.startswith(prefixes) or tok.startswith(("fx/", "vfx/", "effects/")):
                    continue
                refs.add(tok)
                if where("material", tok) is None and where("image", tok) is None:
                    bad.add((fn, tok))
    print("\nfx material/image references: %d" % len(refs))
    for fn, tok in sorted(bad):
        print("  MISSING %-44s <- %s" % (tok, fn))

    # models: surfaces
    xm = [n for (t, n) in staged if t == "xmodel"]
    xs = [n for (t, n) in staged if t == "xmodelsurfs"]
    print("\nmodels staged: %d, surface files staged: %d" % (len(xm), len(xs)))
    for n in sorted(xm):
        p = staged[("xmodel", n)]
        print("  %-46s %7d bytes" % (n, os.path.getsize(p)))
    return 0


if __name__ == "__main__":
    sys.exit(main())

