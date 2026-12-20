#!/usr/bin/env python3
"""Stage shared map fx/water/blood/impact and MW3 faction emblem/icon images that only sit in
unloaded HMW map zones (the faction ones: faction_128_delta/_ussr, headicon_*, objpoint_flag_*).

The ported maps carry materials (gfx_fire_patch_ember_bg, gfx_blood_*_atlas, gfx_spotlight_beam,
gfx_distortion_nuke, gfx_water_splash, mc/gfx_impact_black01/02, ...) whose images exist only in the
HMW usermap zones, which no match loads. The engine then draws its default texture on fx sprites,
flares, decals and water splashes (the red wall light on Carbon, red square flares, red/orange blob,
pink/black water and black blobs of CLEAN-FIX-2 image-6/11/12/13/14).

Each image is dumped from the first installed HMW map zone that ships it (x64zt dumpasset image) into
work\\dump\\stock_fx_images in the zonetool build layout plus a `stock_fx_images.csv` manifest, which
the repack.ps1 part `stock_fx_images` (mwx_gameplay) builds. Adding only.

    python tools\\zone\\stage-fx-images.py            # dry run
    python tools\\zone\\stage-fx-images.py --write    # write work\\dump\\stock_fx_images
"""
import argparse
import io
import os
import re
import shutil
import subprocess

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work"
OUT = os.path.join(WORK, "dump", "stock_fx_images")
TMP = os.path.join(WORK, "tmp", "stock-fx-images")
TOOL = os.path.join(GAME, "x64zt.exe")
LISTING = os.path.join(GAME, "asset_listing", "h1")

IMAGES = """
blood_burst_atlas blood_exit_wound_atlas blood_flying_squirt_atlas blood_front_atlas
blood_side_atlas_01 blood_side_atlas_02 blood_spatter01_col blood_spatter01_nml
bullethole1 bullethole2 car_light_round_red coins_atlas cottonpuff dirt_splash
distortion_shc_wave exp_fireball_atlas feathers_atlas fire_fuel fire_patch_ember_bg
fire_wispy_atlas fog_smog_afm foliage_gib3 foliage_stick fxt_debris_plume_water
fxt_smk_def_4 fxt_smk_flamethrower lightning lightning_atlas mist
policecar_metro_decal_destroy_col policecar_russia_decal_destroy_col
rockdebri_02 rockdebri_03 rockdebri_04 smoke_plume smoke_plume_blurry smoke_spurt
snow_flake spark_burst_atlas spark_field sparks_rndhit_atlas_ir spotlight_beam
water_drip_base_small water_splash watter_puddle_grow_col watter_puddle_grow_nml
wood_splinter_atlas ~blood_spatter01_cos-rgb&$white-l-67
~watter_puddle_grow_spc-rgb&$~8c8fee81
ash_fallout car_light_round_white decal_wires_ratnest01_col decal_wires_ratnest01_nml
dustmote2#0 falling_water02 fog_ground_atlas fog_wisp_afm furniture_waterbottle01_col
furniture_waterbottle01_nml fxt_env_dust_falling impact_mud_splash01 impact_mud_splash01_nml
impact_mud_splash02 impact_mud_splash02_nml smokpuff_atlased sparks_rndhit_atlas test01
~decal_wires_ratnest01_spc-rg~d3f3ac46 ~furniture_waterbottle01_spc-~a31f7271
~impact_mud_splash01_spc-r18g~ae8a1397 ~impact_mud_splash02_spc-r18g~cc4d62b9
faction_128_delta faction_128_delta_fade faction_128_ussr faction_128_ussr_fade
headicon_ussr objpoint_flag_ussr faction_128_ic_fade headicon_ic objpoint_flag_ic
faction_128_pmc faction_128_seals faction_128_seals_fade faction_128_sas_crate
faction_128_sas flare_particles_base_atlas flare_manhole01_glw water_bubble
waterline_emerge_01_iw waterline_plunge_01_iw distortion_water_splat_blurry distortion_wave_sml
h1_og_debris_concrete spotlight_lensflare_02 fx_smk_puff_c_2x1_a water_splash_02_col
water_splash_top_2_add_atlas_tip_dist rain_soft_atlas_cloudtype_col rain_soft_atlas_cloudtype_nml
~rain_soft_atlas_cloudtype_sp~5d1f46c2
us_army_glove_col us_army_glove_nml ~us_army_glove_spc-rgb&us_arm~ffb6930b
us_army_alpha_col us_army_alpha_nml ~us_army_alpha_spc-rgb&us_arm~8def6c18
us_army_sleeve_gps_col us_army_sleeve_gps_nml ~us_army_sleeve_gps_spc-rgb&u~71231169
sniper_head_nrml
""".split()


def zone_ff(zone):
    for p in (os.path.join(GAME, "zone", zone + ".ff"),
              os.path.join(GAME, "hmw-usermaps", zone, zone + ".ff")):
        if os.path.isfile(p):
            return p
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    # image name -> installed zone names that ship it (from the asset listings)
    candidates = {n: [] for n in IMAGES}
    pat = re.compile(r"^image,(.+)$")
    for fn in sorted(os.listdir(LISTING)):
        if not fn.endswith(".zone"):
            continue
        zone = fn[:-5]
        with io.open(os.path.join(LISTING, fn), encoding="utf-8", errors="replace") as f:
            for line in f:
                m = pat.match(line.strip())
                if m and m.group(1) in candidates:
                    candidates[m.group(1)].append(zone)

    staged = {}
    failed = []
    for name in IMAGES:
        sources = [z for z in candidates[name] if zone_ff(z)]
        if not sources:
            # the MW3 map material of the PMC emblem names `faction_128_pmc`; no installed zone
            # ships that image, the loaded MW3 body set has the same emblem as Faction_128_pmc_1.
            alt = os.path.join(WORK, "dump", "hmw_dlc_factions", "images", "Faction_128_pmc_1.h1Image")
            if name == "faction_128_pmc" and os.path.isfile(alt):
                if args.write:
                    os.makedirs(os.path.join(OUT, "images"), exist_ok=True)
                    shutil.copyfile(alt, os.path.join(OUT, "images", name + ".h1Image"))
                staged[name] = "hmw_dlc_factions(renamed)"
                continue
            failed.append((name, "no installed zone"))
            continue
        if not args.write:
            staged[name] = sources[0]
            continue
        why = "?"
        for src_zone in sources:
            shutil.rmtree(TMP, ignore_errors=True)
            os.makedirs(TMP, exist_ok=True)
            p = subprocess.run([TOOL, "-game", "h1", "-path", GAME, "-dump_streamed_image",
                                "dumpasset", "image", name, zone_ff(src_zone)],
                               cwd=TMP, capture_output=True, text=True)
            assets = os.path.join(TMP, "dump", "assets")
            plain = os.path.join(assets, "images", name + ".h1Image")
            streamed = os.path.join(assets, "streamed_images", name + ".h1Image")
            if os.path.isfile(streamed):
                os.makedirs(os.path.join(OUT, "streamed_images"), exist_ok=True)
                for fn in os.listdir(os.path.dirname(streamed)):
                    if fn == name + ".h1Image" or fn.startswith(name + "_stream"):
                        shutil.copyfile(os.path.join(os.path.dirname(streamed), fn),
                                        os.path.join(OUT, "streamed_images", fn))
                staged[name] = src_zone
                break
            if not os.path.isfile(plain):
                why = "dumpasset wrote no image (%s)" % ((p.stdout + p.stderr).strip().splitlines() or ["?"])[-1]
                continue
            # a bare header (123 bytes + name, no pixels) = the zone only references the image:
            # repack.ps1 would turn it into a reference row and the engine draws its default
            if os.path.getsize(plain) == 123 + len(name):
                why = "only bare headers (%s)" % ", ".join(sources)
                continue
            os.makedirs(os.path.join(OUT, "images"), exist_ok=True)
            shutil.copyfile(plain, os.path.join(OUT, "images", name + ".h1Image"))
            staged[name] = src_zone
            break
        else:
            failed.append((name, why))

    if args.write:
        rows = ["image," + n for n in IMAGES if n in staged]
        # The engine asks the soft twin of a table emblem; HMW's DLC set has no sas_soft.
        sas = os.path.join(WORK, "dump", "hmw_dlc_factions", "materials", "faction_128_sas.json")
        if os.path.isfile(sas):
            text = io.open(sas, encoding="utf-8-sig").read().replace(
                '"name": "faction_128_sas"', '"name": "faction_128_sas_soft"')
            os.makedirs(os.path.join(OUT, "materials"), exist_ok=True)
            io.open(os.path.join(OUT, "materials", "faction_128_sas_soft.json"), "w",
                    encoding="utf-8", newline="\n").write(text)
            rows.append("material,faction_128_sas_soft")
        with io.open(os.path.join(OUT, "stock_fx_images.csv"), "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(rows) + "\n")
        streamed_n = len([n for n in staged if os.path.isfile(os.path.join(OUT, "streamed_images", n + ".h1Image"))])
        print("staged %d image(s) into %s (%d streamed), %d failed" % (len(staged), OUT, streamed_n, len(failed)))
    else:
        print("would stage %d image(s), %d failed" % (len(staged), len(failed)))
    for n, why in failed:
        print("  failed %s: %s" % (n, why))


if __name__ == "__main__":
    main()
