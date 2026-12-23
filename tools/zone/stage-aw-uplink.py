"""Assemble the AW Uplink presentation as a repack part (NIGHT2-MODES, 23 Dec 2026).

Source: the 13 Dec stage work\\p3\\stage\\mwx_modes (AW common_mp via the AW zonetool, mixed
formats: AW .xmb/.fxe/.xab/.pp + H1 .h1Image/material .json). Target: work\\stage\\aw_uplink, the
stage folder of the `aw_uplink` part of mwx_attachments (tools\\zone\\repack.ps1).

Three things this script does, and the reason it exists:

1. **No AW techsets.** The staged techsets carry only state/constantbuffer - no .technique,
   .vertexdecl or .cso - which is the AW-FINISH F2 crash class, and 18 of the 25 exist in no loaded
   zone. Every material's `techniqueSet->name` is rewritten to a loaded H1 techset of the same
   family (TECHSETS below). A target that no loaded zone has fails the run, so the zone cannot be
   built with an unresolved technique.
2. **No model without surfaces.** An AW model is a .xmb *header*; its geometry is separate .xsb
   surfaces. The 13 Dec stage has none, so the models would be invisible. NIGHT3-MODES (23 Dec
   2026) found the way: the AW zonetool dumps them with the zone-wide form and the H1 target -
   `dumpasset xmodelsurfs * common_mp --target h1` wrote all 545 surfaces of AW common_mp (54 MB)
   and `dumpasset xmodel * common_mp --target h1` the 935 headers. `dumpasset xmodel` alone never
   emits geometry, which is why the 13 Dec stage had none. A model's surface set needs no struct
   parsing: the .xmb names each lod's surface as a plain string, so it is "every dumped .xsb whose
   name occurs in the .xmb". Every such .xsb is staged and gets an `xmodelsurfs,<name>` row; a model
   without any surface is reported as a blocker.
3. **A row list the stager accepts.** rows.txt is the part's row list (rows-part.txt minus the
   `techset,` rows, plus the surfaces and anything staged that the file list missed).

    python tools\\zone\\stage-aw-uplink.py            # dry run: what would be written, what is missing
    python tools\\zone\\stage-aw-uplink.py --write    # write work\\stage\\aw_uplink
"""
import argparse
import json
import os
import shutil
import sys

SRC = r"F:\hmw-workspace\work\p3\stage\mwx_modes"
OUT = r"F:\hmw-workspace\work\stage\aw_uplink"
LISTING = r"F:\games\Call of Duty Modern Warfare Remastered\asset_listing\h1"

# zones loaded in a match (the startup set our client always has)
LOADED = {
    "mwx_attachments", "mwx_factions", "mwx_gameplay", "mwx_mw2_rifles",
    "mwx_mw2_secondaries", "mwx_mw2_smg_lmg_sniper", "mwx_ui", "mwx_weapons",
    "common_mp", "common_core_mp", "techsets_common_mp", "techsets_common_core_mp",
    "ui_mp", "patch_common_mp", "patch_ui_mp", "patch_common_core_mp",
    "code_post_gfx_mp", "patch_code_post_gfx_mp",
    "hmw_pre_gfx", "hmw_files", "hmw_post_gfx", "eng_hmw_common",
    "hmw_patch_common_mp", "hmw_patch_ui_mp", "hmw_patch_code_post_gfx_mp",
}

# AW techset -> the loaded H1 techset the material is rewritten to. Same family (lit / lit-no-cast /
# additive / blend / unlit-replace / distortion), and where the name has a twin without the `_s1`
# suffix the twin is used. Every value must be in LOADED (checked below).
TECHSETS = {
    "2d_s1": "2d",
    "distortion_scale_cs_zf_falloff_s1": "distortion_scale_cs_legacydst_zf_dat",
    "effect_add_ct_nofog_eo_ndw_s1": "effect_add_ct_nofog_ndw",
    "effect_add_ct_nofog_ndw_s1": "effect_add_ct_nofog_ndw",
    "effect_cso_hss_add_nofog_ndw_s1": "effect_cso_hss_add_nofog_ndw",
    "effect_zf_blend_ndw_s1": "effect_zf_blend_ndw",
    "effect_zf_blend_tab_ndw_s1": "effect_zf_blend_tab_ndw",
    "effect_zf_hss_add_nofog_ndw_s1": "effect_zf_hss_add_nofog_ndw",
    "effect_zf_trailfade_add_ndw_s1": "effect_zf_hss_add_nofog_ndw",
    "laser_hdr_uvscale_s1": "laser_hdr_uvscale",
    "m_l_sm_lmpb_ndw_b0c0n0sd0sr0_cltrans_misv_s1": "m_l_sm_ndw_b0c0n0sd0_cltrans",
    "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf_ctq_s1": "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf_ctq",
    "m_l_sm_lmpb_r0c0n0sd0sr0_nfwpf_ctq_misv_s1": "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf_ctq",
    "m_l_sm_lmpb_r0c0n0sd0sr0om0_nfwpf_misv_s1": "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf",
    "m_l_sm_lmpb_r0c0n0sd0sr0om0_nfwpf_nocast_s1": "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf",
    "m_l_sm_lmpb_r0c0n0sd0sr0om0_nfwpf_s1": "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf",
    "m_l_sm_r0c0_nfwpf_s1": "m_l_sm_r0c0_nfwpf",
    "m_l_sm_r0c0n0sd0p0_nfwpf_s1": "m_l_sm_r0c0n0sd0p0_nfwpf",
    "m_unlit_cso_hss_replace_slf_lin_nfwpf_s1": "m_unlit_replace_lin_nfwpf",
    "mc_l_sm_r0c0_nfwpf_s1": "mc_l_sm_r0c0_nfwpf",
    "me_effect_cso_hss_falloff_add_slf_ndw_uvd_wn_s1": "effect_cso_hss_add_nofog_ndw",
    "me_effect_falloff_add_ndw_s1": "effect_add_ct_nofog_ndw",
    "me_effect_zf_cso_hss_add_slf_ndw_ua_uvd_wn_s1": "effect_cso_hss_add_nofog_ndw",
    "me_unlit_cso_hss_falloff_blend_slf_lin_ndw_cltrans_s1": "me_unlit_blend_lin_ndw_cltrans",
    "ms_l_sm_lmpb_r0c0n0sd0sr0om0_nfwpf_s1": "m_l_sm_lmpb_r0c0n0sd0om0_nfwpf",
}

# rows that can never resolve: the audio behind them was not staged (the AW zonetool dumps the
# alias, not the MW3 file) and no loaded zone has it. The aliases themselves are stock H1
# (melee_swing_small, weap_c4detpack_*) and play from common_mp; the uplink-only melee/raise sounds
# stay silent until someone stages the MW3 files. Keeping the row would only log a missing asset.
DROP = (
    # a dump artifact of the 13 Dec stage: an asset named "null" (the zone CSV of mwx_attachments
    # carries the same junk row from its own dump - it builds and is ignored, we simply do not add one)
    "loaded_sound,null",
    "loaded_sound,mw3/weapons/c4_detpack/weap_detpack_trigger",
    "loaded_sound,mw3/weapons/melee/h2h_knife_stab1",
    "loaded_sound,mw3/weapons/melee/h2h_knife_stab2",
    "loaded_sound,mw3/weapons/melee/melee_swing01",
    "loaded_sound,mw3/weapons/melee/melee_swing03",
    # the same three aliases themselves: stock MWR, already in mwx_gameplay / mwx_mw2_* (checked
    # against asset_listing), and the staged copy is the AW dump whose only unique entries point at
    # the mw3/weapons/* audio above - shipping it would replace the working stock alias with one
    # that plays silence for those entries.
    "sound,melee_knife_stab",
    "sound,melee_swing_small",
    "sound,weap_c4detpack_trigger_plr",
)

# Stock H1 names the AW dump carries too (NIGHT3-MODES: zone-check flagged all five as collisions
# with another zone's copy). Every one of them is already in a zone loaded in every match
# (asset_listing\h1: mwx_gameplay / mwx_attachments / common_mp), so staging it would put one name
# in two loaded zones - an asset lives in exactly one. Dropped, not renamed: the referencing assets
# (the glow material's image, the ball weapon's phys preset, the two lambert1 materials that
# nothing references) resolve to the loaded copy.
STOCK_NAMES = (
    "image,grey",
    "image,light_glow_quadratic_falloff",
    "material,m/lambert1",
    "material,mc/lambert1",
    "physpreset,weapon_light",
)

# folders the repack stager understands (repack.ps1 Stage-Source)
FOLDERS = ("attachments", "effects", "images", "materials", "sounds", "loaded_sound",
           "streamed_images", "techsets", "weapons", "xanim", "physpreset", "xmodel", "xsurface")
EXT = {"xmodel": ".xmb", "xsurface": ".xsb", "images": (".h1Image", ".iwi"),
       "streamed_images": ".h1Image", "materials": ".json", "effects": ".fxe",
       "sounds": ".json", "loaded_sound": ".json", "weapons": ".json",
       "attachments": ".json", "xanim": ".xab", "physpreset": ".pp"}
TYPE = {"xmodel": "xmodel", "xsurface": "xmodelsurfs", "images": "image",
        "streamed_images": "image", "materials": "material", "effects": "fx",
        "sounds": "sound", "loaded_sound": "loaded_sound", "weapons": "weapon",
        "attachments": "attachment", "xanim": "xanim", "physpreset": "physpreset"}

# NIGHT3-MODES: the AW zonetool's dump of the H1 target (`-game s1 dumpasset ... --target h1`).# Models and surfaces come from here, not from the 13 Dec stage (which had headers only).
AW_ASSETS = r"F:\games\Call of Duty Advanced Warfare\dump\assets"

# DAY5-MODES (23 Dec 2026): the weapon def of the ball, converted from the full AW dump
# (work\dump\aw_uplink, 524 fields) into the H1 shape of a stock H1 weapon def. The old stage copy
# came from the 13 Dec view dump: 496 fields, 180 anim keys instead of 190, notetrackSoundMap null
# and adsSceneBlur a number, so the zone build stopped on the weapon ("type must be boolean", "60
# missing anim keys", "notetrackSoundMap"). The template is a weapon def x64-zt dumped from an H1
# zone, i.e. exactly the shape the H1 reader takes back.
AW_WEAPON_DUMP = r"F:\hmw-workspace\work\dump\aw_uplink\weapons"
WEAPON_TEMPLATE = r"F:\hmw-workspace\work\dump\assets\weapons\h1_febsmg_mwx_mp.json"

# Models the AW presentation names that every match already loads (H1 stock, checked against
# asset_listing\h1\*.zone of the LOADED set). Staging them would only duplicate an asset the game
# already has, so their rows are dropped and the loaded copy is used.
STOCK_MODELS = {
    "tag_origin",               # common, common_mp, mwx_gameplay, ...
    "tag_player",               # common_mp
    "viewmodel_base_viewhands", # common, common_mp, mwx_attachments, ...
    "viewmodel_knife",          # common, common_mp, mwx_weapons
    "weapon_parabolic_knife",   # common, common_mp, mwx_weapons
}


def loaded_assets():
    idx = {}
    for fn in os.listdir(LISTING):
        if not fn.endswith(".zone"):
            continue
        zone = fn[:-5]
        if zone not in LOADED:
            continue
        with open(os.path.join(LISTING, fn), encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if "," not in line:
                    continue
                t, _, n = line.strip().partition(",")
                idx.setdefault(t, set()).add(n)
    return idx


def stage_rows():
    """type/name of every asset file in the source stage."""
    rows = set()
    for folder in FOLDERS:
        root = os.path.join(SRC, folder)
        if not os.path.isdir(root):
            continue
        exts = EXT.get(folder)
        for dirpath, _, names in os.walk(root):
            for n in names:
                if folder == "techsets":
                    continue
                if exts and not n.endswith(exts if isinstance(exts, tuple) else (exts,)):
                    continue
                rel = os.path.relpath(os.path.join(dirpath, n), root).replace("\\", "/")
                name = rel[: -len(os.path.splitext(rel)[1])]
                rows.add("%s,%s" % (TYPE[folder], name))
    return rows


def convert_weapon(aw, template, name):
    """AW weapon JSON -> the H1 shape, from a stock H1 weapon as template (DAY5-MODES).

    The AW dump carries 524 fields and H1's reader wants 503 of them, but in H1's own shape: the
    models are one name (AW writes [name, tag]), `adsSceneBlur` is a bool (AW writes 0.0), the anim
    and notetrack maps need H1's keys, and 7 fields are floats where AW has ints. The template is a
    real H1 weapon def dumped from a zone, so it already has every key in the shape the reader
    expects. Rules:
      - scalar fields (str/int/float/bool) come from the AW def, cast to the template's type;
      - lists come from the AW def, dicts (the anim and notetrack maps) stay the template's, because
        AW's anim names do not exist in H1 and the template's are staged and loaded;
      - the name is ours, and the two model fields take the AW list's first entry.
    """
    out = json.loads(json.dumps(template))
    out["szInternalName"] = name

    for key, want in template.items():
        if key not in aw:
            continue
        have = aw[key]
        if isinstance(want, bool):
            if isinstance(have, bool):
                out[key] = have
        elif isinstance(want, str):
            if isinstance(have, str) and have:
                out[key] = have
        elif isinstance(want, (int, float)):
            if isinstance(have, (int, float)) and not isinstance(have, bool):
                out[key] = float(have) if isinstance(want, float) else int(have)
        elif isinstance(want, list):
            if isinstance(have, list):
                out[key] = have
        # dicts (szXAnims*, notetrack*Map*): the template's keys and values stay

    for key in ("gunModel", "worldModel", "knifeModel", "worldKnifeModel"):
        have = aw.get(key)
        if isinstance(have, list) and have and isinstance(have[0], str):
            out[key] = have[0]
        elif isinstance(have, str) and have:
            out[key] = have
    return out


def convert_weapons(out):
    """Rewrite every weapon JSON of the part from the full AW dump (DAY5-MODES)."""
    wdir = os.path.join(out, "weapons")
    if not os.path.isdir(wdir):
        return 0
    template = json.load(open(WEAPON_TEMPLATE, encoding="utf-8-sig"))
    done = 0
    for n in sorted(os.listdir(wdir)):
        if not n.endswith(".json"):
            continue
        src = os.path.join(AW_WEAPON_DUMP, n)
        if not os.path.exists(src):
            print("  weapon %s: no AW dump at %s, left as it is" % (n, src))
            continue
        aw = json.load(open(src, encoding="utf-8-sig"))
        doc = convert_weapon(aw, template, n[: -len(".json")])
        problems = weapon_shape_problems(doc, template)
        for problem in problems[:10]:
            print("  WEAPON SHAPE %s: %s" % (n, problem))
        with open(os.path.join(wdir, n), "w", encoding="utf-8", newline="\n") as fh:
            json.dump(doc, fh, indent=4)
            fh.write("\n")
        print("  weapon %-22s %d fields (template %d, AW %d), model %s%s"
              % (n, len(doc), len(template), len(aw), doc.get("gunModel"),
                 "" if not problems else ", %d SHAPE PROBLEM(S)" % len(problems)))
        done += 1
    return done


def weapon_shape_problems(doc, template):
    """The H1 reader takes back the shape of an H1 dump: same fields, same types, no null object."""
    problems = []
    missing = sorted(set(template) - set(doc))
    extra = sorted(set(doc) - set(template))
    if missing:
        problems.append("%d field(s) missing: %s" % (len(missing), " ".join(missing[:6])))
    if extra:
        problems.append("%d field(s) not in the template: %s" % (len(extra), " ".join(extra[:6])))
    for key, want in template.items():
        if key not in doc:
            continue
        have = doc[key]
        if isinstance(want, dict):
            if not isinstance(have, dict):
                problems.append("%s is %s, not an object" % (key, type(have).__name__))
            elif set(want) - set(have):
                problems.append("%s misses %d key(s)" % (key, len(set(want) - set(have))))
        elif isinstance(want, list):
            if not isinstance(have, list):
                problems.append("%s is %s, not an array" % (key, type(have).__name__))
        elif isinstance(want, bool):
            if not isinstance(have, bool):
                problems.append("%s is %r, not a bool" % (key, have))
        elif isinstance(want, (int, float)):
            if not isinstance(have, (int, float)) or isinstance(have, bool):
                problems.append("%s is %r, not a number" % (key, have))
        elif isinstance(want, str) and not isinstance(have, str):
            problems.append("%s is %r, not a string" % (key, have))
    return problems


def dumped_surfaces():
    """surface name -> path, from the AW dump (`dumpasset xmodelsurfs * common_mp --target h1`)."""
    root = os.path.join(AW_ASSETS, "xsurface")
    if not os.path.isdir(root):
        return {}
    out = {}
    for dirpath, _, names in os.walk(root):
        for n in names:
            if not n.endswith(".xsb"):
                continue
            rel = os.path.relpath(os.path.join(dirpath, n), root).replace("\\", "/")
            out[rel[: -len(".xsb")]] = os.path.join(dirpath, n)
    return out


def resolve_models(model_rows, surfaces, loaded):
    """model name -> (xmb path, [surface names]). A model's surfaces are the dumped .xsb whose name
    occurs in its .xmb (the header names every lod's surface as a string)."""
    report = []
    staged = {}
    for name in model_rows:
        xmb = os.path.join(AW_ASSETS, "xmodel", name + ".xmb")
        if not os.path.exists(xmb):
            report.append((name, None, [], "no %s" % xmb))
            continue
        with open(xmb, "rb") as fh:
            data = fh.read()
        used = sorted(s for s in surfaces if s.encode() in data)
        if not used:
            report.append((name, xmb, [], "no surface of the dump is named in the .xmb"))
            continue
        staged[name] = (xmb, used)
        report.append((name, xmb, used, None))
    return staged, report


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    loaded = loaded_assets()
    print("loaded techsets: %d" % len(loaded.get("techset", ())))

    # 1. every remap target must be a loaded techset
    bad = [(aw, h1) for aw, h1 in TECHSETS.items() if h1 not in loaded.get("techset", ())]
    for aw, h1 in bad:
        print("  TARGET NOT LOADED: %-52s -> %s" % (aw, h1))
    if bad:
        print("fix TECHSETS before writing (%d bad)" % len(bad))
        return 2

    # 2. materials: rewrite the technique set
    mdir = os.path.join(SRC, "materials")
    rewritten = unmapped = 0
    out_materials = {}
    for dirpath, _, names in os.walk(mdir):
        for n in names:
            if not n.endswith(".json"):
                continue
            path = os.path.join(dirpath, n)
            doc = json.load(open(path, encoding="utf-8-sig"))
            ts = doc.get("techniqueSet->name")
            if ts in TECHSETS:
                doc["techniqueSet->name"] = TECHSETS[ts]
                rewritten += 1
            else:
                unmapped += 1
                print("  material %s keeps %s (no remap entry)" % (doc.get("name", n), ts))
            out_materials[os.path.relpath(path, SRC)] = doc
    print("materials: %d rewritten, %d unmapped" % (rewritten, unmapped))

    # 3. rows: the part's list minus the techset rows, plus what the files give
    rows = []
    for fn in ("rows-part.txt", "rows.txt"):
        path = os.path.join(SRC, fn)
        if not os.path.exists(path):
            continue
        for line in open(path, encoding="utf-8"):
            line = line.strip()
            if (not line or line.startswith("#") or line.startswith("techset,")
                    or line in DROP or line in STOCK_NAMES):
                continue
            rows.append(line)
    have = set(rows)
    for row in sorted(stage_rows()):
        if row in DROP or row in STOCK_NAMES or row.startswith("techset,"):
            continue
        if row not in have:
            rows.append(row)
            have.add(row)
    rows = sorted(set(rows))

    # 3b. models: only the ones no loaded zone has, with the surfaces the dump holds for them
    model_rows = sorted(n for t, _, n in (r.partition(",") for r in rows)
                        if t == "xmodel" and n not in STOCK_MODELS)
    dropped = sorted(n for t, _, n in (r.partition(",") for r in rows)
                     if t == "xmodel" and n in STOCK_MODELS)
    surfaces = dumped_surfaces()
    models, model_report = resolve_models(model_rows, surfaces, loaded)
    model_surfaces = sorted({s for _, used in models.values() for s in used})
    rows = [r for r in rows if not r.startswith("xmodel,") and not r.startswith("xmodelsurfs,")]
    rows += ["xmodel,%s" % n for n in sorted(models)]
    rows += ["xmodelsurfs,%s" % s for s in model_surfaces]
    rows = sorted(set(rows))

    print("models: %d staged, %d stock (loaded, not staged: %s), %d surfaces"
          % (len(models), len(dropped), " ".join(dropped) or "-", len(model_surfaces)))
    for name, xmb, used, err in model_report:
        if err:
            print("  MODEL %-38s %s" % (name, err))
            continue
        print("  model %-38s %d surfaces: %s" % (name, len(used), " ".join(used)))
    print("rows: %d (%d models, %d surfaces)" % (len(rows), len(models), len(model_surfaces)))

    # 4. what still stops a build
    staged = stage_rows()
    blockers = []
    if not model_surfaces:
        blockers.append("no xmodelsurfs rows: the AW models have no geometry (dump the .xsb surfaces)")
    for name, xmb, used, err in model_report:
        if err:
            blockers.append("model %s: %s" % (name, err))
    for row in rows:
        t, _, n = row.partition(",")
        if t == "xmodelsurfs":
            if n not in surfaces:
                blockers.append("surface row not in the dump: %s" % row)
            continue
        if t == "xmodel":
            continue
        if row in staged:
            continue
        if n not in loaded.get(t, ()):
            blockers.append("row neither staged nor loaded: %s" % row)
    for b in blockers:
        print("  BLOCKER %s" % b)

    if not args.write:
        print("\ndry run; --write writes %s" % OUT)
        return 0

    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    for folder in FOLDERS:
        src = os.path.join(SRC, folder)
        if not os.path.isdir(src):
            continue
        shutil.copytree(src, os.path.join(OUT, folder))
    # no AW techsets: their techniques/vertexdecls/shaders are not staged
    tsdir = os.path.join(OUT, "techsets")
    if os.path.isdir(tsdir):
        shutil.rmtree(tsdir)
    # stock-named assets the dump carries too: the loaded copy is the one the game uses
    dropped_files = 0
    for folder in FOLDERS:
        root = os.path.join(OUT, folder)
        if not os.path.isdir(root):
            continue
        exts = EXT.get(folder)
        for dirpath, _, names_ in os.walk(root):
            for n in names_:
                if exts and not n.endswith(exts if isinstance(exts, tuple) else (exts,)):
                    continue
                rel = os.path.relpath(os.path.join(dirpath, n), root).replace("\\", "/")
                row = "%s,%s" % (TYPE[folder], rel[: -len(os.path.splitext(rel)[1])])
                if row in DROP or row in STOCK_NAMES:
                    os.remove(os.path.join(dirpath, n))
                    dropped_files += 1
    if dropped_files:
        print("pruned %d stock-named / dead files from the stage" % dropped_files)
    # models + surfaces from the AW dump replace the 13 Dec headers (which had no geometry)
    xm = os.path.join(OUT, "xmodel")
    xs = os.path.join(OUT, "xsurface")
    for d in (xm, xs):
        if os.path.isdir(d):
            shutil.rmtree(d)
        os.makedirs(d)
    for name, (xmb, used) in models.items():
        dst = os.path.join(xm, name + ".xmb")
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(xmb, dst)
        for s in used:
            dst = os.path.join(xs, s + ".xsb")
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(surfaces[s], dst)
    for rel, doc in out_materials.items():
        name = os.path.splitext(rel.replace("\\", "/"))[0]
        if name.startswith("materials/"):
            name = name[len("materials/"):]
        row = "material,%s" % name
        if row in DROP or row in STOCK_NAMES:
            continue
        dst = os.path.join(OUT, rel)
        with open(dst, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(doc, fh, indent=1)
    # the weapon defs: AW shape -> H1 shape (see convert_weapon)
    weapons = convert_weapons(OUT)
    if weapons:
        print("weapons: %d converted to the H1 shape" % weapons)
    with open(os.path.join(OUT, "rows.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(rows) + "\n")
    print("wrote %s (%d rows)" % (OUT, len(rows)))
    return 1 if blockers else 0


if __name__ == "__main__":
    sys.exit(main())
