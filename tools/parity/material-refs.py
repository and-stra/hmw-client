"""Which materials of our zones are referenced by anything? (PT-FIX-3 step 2a)

Builds the set of every string that appears in the content that can reference a material - models
(.xmb/.xab/.fxe binaries), asset JSON (weapon defs, fx, vehicles, ...), GSC/Lua sources and the UI
tables - then reports the materials of our 8 zones that no string names. Those are the candidates to
drop (the material pool is the one that runs out; images/techsets have headroom).

    python tools\\parity\\material-refs.py --out F:\\hmw-workspace\\reports\\PTFIX3-materials.tsv

Output TSV: zone, material, referenced (0/1), found_in (first file that names it).
"""
import argparse
import io
import os
import re
import sys

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work\dump"
CLIENT = r"F:\hmw-client-pt"
ZONES = ["mwx_ui", "mwx_killstreaks", "mwx_attachments", "mwx_mw2_rifles",
         "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_weapons", "mwx_factions"]
CORPUS_ROOTS = [
    os.path.join(WORK, "hmw_ar1"), os.path.join(WORK, "hmw_attachments"),
    os.path.join(WORK, "hmw_aw_weapons"), os.path.join(WORK, "hmw_dlc_factions"),
    os.path.join(WORK, "hmw_dlc_killstreaks"), os.path.join(WORK, "hmw_killstreak"),
    os.path.join(WORK, "hmw_mwr_weapons"), os.path.join(WORK, "hmw_nightshade"),
    os.path.join(WORK, "hmw_rangers"), os.path.join(WORK, "hmw_shotgun"),
    os.path.join(WORK, "hmw_smg"), os.path.join(WORK, "mwr_stock_models"),
    os.path.join(WORK, "q20_mwx"), os.path.join(WORK, "q20_stock"),
    os.path.join(WORK, "weapon_models"), os.path.join(WORK, "transient_assets"),
    os.path.join(WORK, "crossbow_variants"), os.path.join(WORK, "mwx_camos"),
    os.path.join(WORK, "mwx_crossbow_camos"), os.path.join(WORK, "mwx_fixes"),
    os.path.join(WORK, "mwx_award_icons"), os.path.join(WORK, "mwx_gametype_icons"),
    os.path.join(WORK, "mwx_ui"),
    os.path.join(GAME, "dump", "assets"), os.path.join(GAME, "dump", "hmw_files"),
    os.path.join(GAME, "dump", "hmw_patch_common_mp"),
    os.path.join(GAME, "dump", "hmw_patch_code_post_gfx_mp"),
    os.path.join(GAME, "dump", "hmw_patch_ui_mp"),
    os.path.join(GAME, "dump", "hmw_nightshade"),
    os.path.join(CLIENT, "data", "mwx"),
    r"F:\cod-gsc-source\H1-GSC", r"F:\cod-gsc-source\HMW-GSC",
]
TOKEN = re.compile(rb"[A-Za-z0-9_./~&!#$%^()-]{4,}")
SKIP_DIRS = {"materials"}  # a material JSON only names images/techsets


def zone_materials(zone):
    out = []
    p = os.path.join(GAME, "zone_source", zone + ".csv")
    for line in io.open(p, encoding="utf-8", errors="replace"):
        line = line.strip()
        if line and not line.startswith("//") and "," in line:
            parts = line.split(",")
            if parts[0].strip().lower() == "material":
                out.append(parts[-1].strip())
    return out


def scan_file(path, found):
    try:
        data = io.open(path, "rb").read()
    except OSError:
        return
    for m in TOKEN.finditer(data):
        s = m.group(0).decode("latin-1").lower()
        found.setdefault(s, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    materials = {}
    for z in ZONES:
        for n in zone_materials(z):
            materials.setdefault(n.lower(), (z, n))
    print("candidate materials:", len(materials))

    found = {}
    files = 0
    for root in CORPUS_ROOTS:
        if not os.path.isdir(root):
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            if os.path.basename(dirpath) in SKIP_DIRS:
                dirnames[:] = []
                continue
            for fn in filenames:
                ext = os.path.splitext(fn)[1].lower()
                if ext in (".h1image", ".wav", ".flac", ".pixels", ".cbt", ".cbi", ".statebits",
                           ".statebitsmap", ".stateinfo", ".techset"):
                    continue
                scan_file(os.path.join(dirpath, fn), found)
                files += 1
        print("  scanned", root, "(%d files)" % files)

    ref = 0
    unref = []
    out = io.open(a.out, "w", encoding="utf-8", newline="\n")
    for low, (zone, name) in sorted(materials.items()):
        short = low[2:] if low.startswith("m/") else low
        hit = found.get(low) or found.get(short)
        if hit:
            ref += 1
            out.write("%s\t%s\t1\t%s\n" % (zone, name, os.path.relpath(hit, GAME)))
        else:
            unref.append((zone, name))
            out.write("%s\t%s\t0\t\n" % (zone, name))
    out.close()
    print("referenced %d, unreferenced %d" % (ref, len(unref)))
    by = {}
    for z, n in unref:
        by[z] = by.get(z, 0) + 1
    for z in sorted(by):
        print("  %-26s %5d unreferenced" % (z, by[z]))


if __name__ == "__main__":
    main()


