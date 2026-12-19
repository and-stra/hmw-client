#!/usr/bin/env python3
"""N39: prop-hunt prop lists for the ported AW maps.

`maps/mp/gametypes/_hodgepodge_ph.gsc::populateproplist()` reads `mp/ph_props_<map>.csv`
(model, size class, packid); the client serves that table from `data\\mwx\\ph_props\\<map>.csv`
(src/client/component/ph_props.cpp). No AW map has one, so prop hunt on an AW map had no props.

The proper generator (tools\\ph-props\\generate.ps1) reads the XModel bounds of a *running* map
and needs refs\\maps\\<map>\\xmodels.txt. For the AW ports that dump does not exist, so this
builds the list from the models the map zone really ships (`asset_listing\\h1\\<map>.zone`) with
the same name filters, and a size class from the name (propsize only weights the prop, it is not
the hitbox). Re-run generate.ps1 later to refine the sizes from live bounds.

    python tools\\aw-port\\gen-aw-ph-props.py --write
    python tools\\aw-port\\gen-aw-ph-props.py          # dry run: the picks per map
"""
import argparse
import io
import os
import re

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(REPO, "data", "mwx", "ph_props")
MAPS = ("mp_bigben2 mp_blackbox mp_climate_3 mp_clowntown3 mp_comeback mp_dam mp_detroit mp_fracture "
        "mp_greenband mp_highrise2 mp_instinct mp_kremlin mp_lab2 mp_lair mp_laser2 mp_levity mp_liberty "
        "mp_lost mp_perplex_1 mp_prison mp_recovery mp_refraction mp_sector17 mp_seoul2 mp_solar mp_spark "
        "mp_terrace mp_torqued mp_urban mp_venus").split()

# the same "never a prop" classes as tools\ph-props\generate.ps1, plus AW's map trim
# `mv/` and `ml/` names are static-model variants (vertex-lit / lightmapped materials): drawn as an
# entity they end the match with "Vertex type 1 doesn't have the information used by shader ..."
# (CLEAN-FIX-5, 19 Dec). tools\\ph-props\\check-materials.py finds the ones the name does not show.
BAD = re.compile(
    r"(^m[vl]/|wpn_|weapon|viewmodel|viewhands|attach_|reticle|killicon|hud|ui_|icon|tag_|ncs_|netconststrings|"
    r"character|soldier|body_|head_|zombie|dog_|agent|vehicle|veh_|heli|plane|tank|turret|wreck|"
    r"destroyed|_dmg|_dam\b|_damaged|broken|_broken|debris|ruin|fx\b|_fx|vfx|particle|smoke|blood|"
    r"splash|impact|tracer|muzzle|flash|glow|light|sky|cloud|sun_|moon|lensflare|flare|decal|foliage|"
    r"tree|bush|grass|shrub|plant|_leaf|ivy|vine|objective|bomb_|flag_|camera|_cam\b|_vm\b|_npc\b|"
    r"_mp_camo|_cinematic|_lod[0-9]|_shadow|_collision|_editor|_dest|destp|_holog|hologram|building|"
    r"_bldg|house_|roof|wall|window|door|_floor|_ceiling|_corner|_whole|crater|vista|nuclear|generator|"
    r"walkway|bunker_piece|_tile|powerpole|_antenna|scissor_lift|helideck|_speaker|_cone|_beam|"
    r"_panel|_plate|_frame|_pole|_post|_cable|_wires?$|_grp|_proxy|_dm|_mp_|_shard|_clip|"
    r"brkn|dyndst|_slab|platform|^fx_|fx_paper|_body$|_cushion|_dyn$|_base$|_parts?$|_half$)", re.I)
LIKED = re.compile(
    r"(barrel|crate|box|case|chair|canister|laptop|tire|pump|boulder|rock|trashbag|cardboard|banana|"
    r"computer|tv|console|fan|basket|bucket|tool|table|sofa|couch|bench|cabinet|shelf|locker|mattress|"
    r"monitor|phone|radio|backpack|bag|cylinder|bottle|can_|jerry|ammo|sandbag|chess|book|cup|plier|"
    r"screwdriver|paintcan|paper|folder|lamp|cart|shoe|wine|extinguisher|register|picnic)", re.I)
TRIM = re.compile(r"(pipe|gate|fence|railing|stairs|sign|board|beam|bar_|column|brick|vent|duct|shelf_|"
                  r"ladder|cart_|_small_|_long_|_big_)", re.I)
SMALL = re.compile(r"(laptop|phone|bottle|can_|book|cup|chess|plier|screwdriver|paintcan|paper|folder|"
                   r"briefcase|shoe|extinguisher|register|picnic|radio|bag|tool|pot|vase)", re.I)


def candidates(map_name):
    listing = os.path.join(GAME, "asset_listing", "h1", map_name + ".zone")
    names, seen = [], set()
    with io.open(listing, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            if not line.startswith("xmodel,"):
                continue
            name = line.strip().split(",", 1)[1]
            if not name or name.startswith(",") or name in seen:
                continue
            seen.add(name)
            if BAD.search(name):
                continue
            names.append(name)
    # liked props first (deterministic), map trim last
    names.sort(key=lambda n: (0 if LIKED.search(n) else (2 if TRIM.search(n) else 1), n))
    return names[:26]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    # MW3-MAPS: the MW3 ports use the same table format; pass their zone names with --maps
    ap.add_argument("--maps", default="", help="space separated map names (default: the 30 AW ports)")
    args = ap.parse_args()
    maps = args.maps.split() if args.maps else MAPS
    total = 0
    for map_name in maps:
        chosen = candidates(map_name)
        if len(chosen) < 6:
            print("%-16s only %d usable model(s): %s" % (map_name, len(chosen), ", ".join(chosen)))
        if args.write and chosen:
            path = os.path.join(OUT, "ph_props_%s.csv" % map_name)
            with io.open(path, "w", encoding="utf-8", newline="\r\n") as f:
                for name in chosen:
                    f.write("%s,%s,0\n" % (name, "small" if SMALL.search(name) else "medium"))
            total += 1
        elif not args.write:
            print("%-16s %2d: %s" % (map_name, len(chosen), ", ".join(chosen[:10])))
    if args.write:
        print("wrote %d table(s) into %s" % (total, OUT))


if __name__ == "__main__":
    main()
