#!/usr/bin/env python
"""gen-era-mwr-zone - build the source tree + CSV of the zone `mwx_era_mwr` (ZONES item 1).

Input: MWR's copy list `reports\\ERA\\mwr-originals.tsv` (type, name, needed_mwr, source_file)
plus the 5 melee weapon defs of `mwr-weapons.md`. Every copy is shipped under the name
`mwr/<original name>` (ERA-CONTRACT Round 2), in the layout x64-zt reads for its type.

Not shipped (and counted in the report): scriptfiles whose only source is the decompiled
`.gsc` of `h1_dump` (the tool needs a `.gscbin`: name + compressedLen/len/bytecodeLen + zlib
buffer + bytecode - the h1_dump file is the raw compiled script, not that container), the
176 `hud_icon_*` materials and 1 image that exist only in HMW's copy, the 4 menufiles, and
the 64 localized strings (a client flag, not a copy).

    python gen-era-mwr-zone.py --out F:\\hmw-workspace\\work\\era-zones\\era_mwr_src --csv <shadow>\\zone_source\\mwx_era_mwr.csv
"""
import argparse
import collections
import os
import shutil
import sys

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
REPORTS = r"F:\hmw-workspace\reports\ERA"

TYPE_DIR = {
    "attachment": "attachments", "weapon": "weapons", "material": "materials",
    "image": "images", "sound": "sounds", "loaded_sound": "loaded_sound",
    }
# name extension the tool expects in the zone source
TYPE_EXT = {
    "attachment": ".json", "weapon": ".json", "material": ".json", "sound": ".json",
}
MENU_EXT = (".txt", ".menu")
# zone dumps that can hold a missing original (checked in this order)
FALLBACK_ZONES = ["patch_common_mp", "techsets_ui_mp", "ui_mp", "patch_ui_mp", "common_mp",
                  "common_core_mp"]


def fallback_source(dumps, atype, name):
    """look for the original in a zone dump (no game start: `x64zt dumpzone <zone>`)"""
    sub = {"material": "materials", "image": "images", "attachment": "attachments",
           "weapon": "weapons", "sound": "sounds", "loaded_sound": "loaded_sound"}
    for dump in dumps:
        for zone in FALLBACK_ZONES:
            base = os.path.join(dump, zone)
            if not os.path.isdir(base):
                continue
            if atype == "scriptfile":
                p = os.path.join(base, name + ".gscbin")
            elif atype in ("menufile", "rawfile", "stringtable", "luafile"):
                p = os.path.join(base, name)
            elif atype == "image":
                p = os.path.join(base, "images", name + ".h1Image")
            else:
                p = os.path.join(base, sub.get(atype, atype), name + ".json")
            if os.path.isfile(p):
                return p
    return None


def read_tsv(path):
    with open(path, encoding="utf-8") as f:
        head = f.readline().rstrip("\n").split("\t")
        return [dict(zip(head, line.rstrip("\n").split("\t"))) for line in f if line.strip()]


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", default=os.path.join(REPORTS, "mwr-originals.tsv"))
    ap.add_argument("--out", required=True)
    ap.add_argument("--csv", required=True)
    ap.add_argument("--dump", action="append", default=[],
                    help="zone dump root(s) to fall back on, e.g. work\\era-zones\\game7\\dump")
    args = ap.parse_args(argv)

    rows = read_tsv(args.list)
    if os.path.isdir(args.out):
        shutil.rmtree(args.out)
    os.makedirs(args.out, exist_ok=True)

    csv_rows = []
    done = collections.Counter()
    missing = collections.Counter()
    reasons = collections.Counter()

    def put(src, rel):
        dst = os.path.join(args.out, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)

    for row in rows:
        atype, name, needed, src = row["type"], row["name"], row["needed_mwr"], row["source_file"]
        if needed not in ("yes",):
            continue
        if not src or not os.path.isfile(src):
            src = fallback_source(args.dump, atype, name)
        if not src or not os.path.isfile(src):
            missing[atype] += 1
            continue
        if atype == "scriptfile":
            # h1_dump ships the raw compiled script; the tool needs the gscbin container
            if not src.lower().endswith(".gscbin"):
                alt = fallback_source(args.dump, atype, name)
                if alt and alt.lower().endswith(".gscbin"):
                    src = alt
                else:
                    missing[atype] += 1
                    reasons["scriptfile: source is .gsc, not .gscbin"] += 1
                    continue
            put(src, os.path.join("mwr", name + ".gscbin"))
            csv_rows.append("scriptfile,mwr/" + name)
        elif atype == "luafile":
            base = os.path.basename(name)
            srcname = os.path.basename(src)
            if srcname.endswith(".dec.lua"):
                pass  # same bytes, the asset name is what counts
            put(src, os.path.join("mwr", name))
            csv_rows.append("luafile,mwr/" + name)
        elif atype in ("stringtable", "menufile"):
            put(src, os.path.join("mwr", name))
            csv_rows.append("%s,mwr/%s" % (atype, name))
        elif atype == "rawfile":
            put(src, os.path.join("mwr", name))
            csv_rows.append("rawfile,mwr/" + name)
        elif atype == "localizedstring":
            missing[atype] += 1
            reasons["localizedstring: client override flag, not a copy"] += 1
            continue
        elif atype in TYPE_DIR:
            ext = TYPE_EXT.get(atype, os.path.splitext(src)[1])
            if atype == "image":
                data = open(src, "rb").read(8)
                if os.path.getsize(src) < 200:
                    # streamed stub: the pixels live next to it (streamed_images/<name>_streamN.pixels)
                    sdir = os.path.join(os.path.dirname(os.path.dirname(src)), "streamed_images")
                    pixels = []
                    for i in range(4):
                        p = os.path.join(sdir, "%s_stream%d.pixels" % (name, i))
                        if os.path.exists(p):
                            pixels.append(p)
                    if not pixels:
                        missing[atype] += 1
                        reasons["image: streamed stub without _streamN.pixels"] += 1
                        continue
                    put(src, os.path.join("streamed_images", "mwr", name + ".h1Image"))
                    for p in pixels:
                        put(p, os.path.join("streamed_images", "mwr", os.path.basename(p)))
                else:
                    put(src, os.path.join("images", "mwr", name + ".h1Image"))
                csv_rows.append("image,mwr/" + name)
            else:
                put(src, os.path.join(TYPE_DIR[atype], "mwr", name + ext))
                csv_rows.append("%s,mwr/%s" % (atype, name))
        else:
            missing[atype] += 1
            reasons["%s: no layout rule" % atype] += 1
            continue
        done[atype] += 1

    # the 5 melee defs of mwr-weapons.md, stock copy from the stock dump (never HMW's)
    melee = ["h1_meleeapr3_mp", "h1_meleehatchet_mp", "h1_meleeicepick_mp",
             "h1_meleeshovel_mp", "h1_meleesickle_mp"]
    for ref in melee:
        src = None
        for zone in ("patch_common_mp", "common_mp"):
            p = os.path.join(GAME, "dump", zone, "weapons", ref + ".json")
            if os.path.exists(p):
                src = p
                break
        if not src:
            missing["weapon"] += 1
            reasons["weapon: stock def not dumped"] += 1
            continue
        put(src, os.path.join("weapons", "mwr", ref + ".json"))
        csv_rows.append("weapon,mwr/" + ref)
        done["weapon"] += 1

    os.makedirs(os.path.dirname(args.csv), exist_ok=True)
    with open(args.csv, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(csv_rows) + "\n")

    print("## shipped copies (%d)" % sum(done.values()))
    for atype, n in sorted(done.items()):
        print("  %-16s %d" % (atype, n))
    print("## not shipped (%d)" % sum(missing.values()))
    for atype, n in sorted(missing.items()):
        print("  %-16s %d" % (atype, n))
    for why, n in sorted(reasons.items()):
        print("  - %s : %d" % (why, n))
    print("csv: %s (%d rows)" % (args.csv, len(csv_rows)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))



