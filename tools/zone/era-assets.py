#!/usr/bin/env python
"""era-assets - which era owns which asset (ZONES item 1).

Inputs (read-only):
  GAME\\asset_listing\\h1\\<zone>.zone   `type,name` = defined here, `type,,name` = referenced
  GAME\\zonetool\\<zone>\\<dir>\\<name>  our build inputs (bytes per asset)
  F:\\refs\\dumps, F:\\hmw-workspace\\work\\dump  dumps of HMW/stock zones (bytes)

Owner eras: base (shared/engine/UI), mwr, mw2, other (parked: MW3/Ghosts/AW/WaW content).
The era lists are the MWR/HMW weapon tables (src\\client\\component\\stock_weapons_data.hpp,
docs\\subsystems\\weapons\\hmw-reference.md) until `data\\mwx\\eras\\mwr.json` / `mw2.json` exist;
`--eras <json dir>` reads them instead when MAIN/SIDE have written them.

  python era-assets.py --out F:\\hmw-workspace\\reports\\ERA\\assets.tsv
  python era-assets.py --out ... --refs F:\\hmw-workspace\\reports\\ERA\\era-refs.tsv
"""
import argparse
import collections
import json
import os
import re
import sys

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
OUR_ZONES = ["mwx_gameplay", "mwx_weapons", "mwx_attachments", "mwx_factions", "mwx_ui",
             "mwx_mw2_rifles", "mwx_mw2_secondaries", "mwx_mw2_smg_lmg_sniper"]
HMW_ZONES = ["hmw_pre_gfx", "hmw_files", "hmw_post_gfx", "eng_hmw_common",
             "hmw_patch_common_mp", "hmw_patch_ui_mp", "hmw_patch_code_post_gfx_mp"]
DUMP_ROOTS = [r"F:\refs\dumps", r"F:\hmw-workspace\work\dump"]

TYPE_DIRS = {
    "materials": "material", "techsets": "techset", "dumped_techsets": "techset",
    "images": "image", "streamed_images": "image", "xmodel": "xmodel", "xanim": "xanim",
    "xsurface": "xmodelsurfs", "weapons": "weapon", "attachments": "attachment",
    "effects": "fx", "physcollmap": "physcollmap", "physpreset": "physpreset",
    "localizedstrings": "localize", "sounds": "sound", "loaded_sound": "loaded_sound",
    "lpfcurve": "lpfcurve", "sndcurve": "sndcurve", "sndcontext": "sndcontext",
    "reverbsendcurve": "reverbsendcurve", "tracer": "tracer", "menus": "menu",
    "transient": "rawfile", "mp": "rawfile", "ui": "rawfile", "ui_mp": "rawfile",
    "maps": "rawfile", "vision": "rawfile", "aim_assist": "rawfile",
    "animtrees": "rawfile", "info": "rawfile", "netconststrings": "rawfile",
    "skeletonscript": "skeletonscript", "scriptparsetree": "scriptfile",
}

# --- era keys --------------------------------------------------------------
# MW2 (IW4) weapons in HMW's h2_ namespace; everything else h2_* is parked
# (MW3/Ghosts/AW). Sources: docs\subsystems\weapons\hmw-reference.md 1.2, ERAS-PLAN
# "Every gun of HMW that is not MW2 ... = MW3".
MW2_GUNS = """
h2_m4 h2_famas h2_scar h2_tavor h2_fal h2_m16 h2_masada h2_fn2000 h2_ak47
h2_mp5k h2_ump45 h2_kriss h2_p90 h2_uzi h2_ak74u
h2_sa80 h2_rpd h2_mg4 h2_aug h2_m240
h2_cheytac h2_barrett h2_wa2000 h2_m21
h2_spas12 h2_aa12 h2_striker h2_m1014 h2_model1887 h2_ranger
h2_usp h2_m9 h2_colt45 h2_deserteagle h2_coltanaconda
h2_pp2000 h2_glock h2_beretta393 h2_tmp
h2_m79 h2_rpg h2_m320
h2_semtex
""".split()
# MWR-only DLC and stock guns (h1_ namespace is MWR by definition, listed for the
# attachment/camo key matching below)
MWR_GUNS = """
h1_ak47 h1_g3 h1_g36c h1_m14 h1_m16 h1_m4 h1_mp44 h1_xmlar h1_aprast h1_augast
h1_ak74u h1_mp5 h1_p90 h1_skorpion h1_uzi h1_febsmg h1_aprsmg h1_augsmg
h1_m60e4 h1_rpd h1_saw h1_feblmg h1_junlmg
h1_barrett h1_dragunov h1_m21 h1_m40a3 h1_remington700 h1_febsnp h1_junsnp
h1_m1014 h1_winchester1200 h1_kam12 h1_junsho
h1_beretta h1_colt45 h1_deserteagle h1_usp h1_deserteagle55 h1_janpst h1_aprpst h1_augpst
h1_rpg
h1_fraggrenade h1_fraggrenadeshort h1_flashgrenade h1_concussiongrenade h1_smokegrenade
h1_c4 h1_claymore
""".split()

MWR_ATTACH = """
acogmwr holosightmwr reflexmwr reflexvarmwr thermalmwr gripmwr glmwr masterkeymwr
heartbeat glpremwr longbarrelmwr masterkeypremwr silencermwr xmagmwr akimbomwr
tacknifemwr varzoommwr fmj
""".split()

# parked (other era) guns inside HMW: MW3/Ghosts/AW content the era split does not offer
# (ERAS-PLAN: "Every gun of HMW that is not MW2 (Honey Badger = Ghosts, KSG, MSR, AS50,
# CM901, ACR 6.8, PM9, FMG9, MP412, MP7 = MW3 ...)"). Everything else `h2_` is the HMW
# layer, which is the MW2 era's content (UI, cards, emblems, medals, streaks, sounds).
PARKED_GUNS = """
mp7 cm901 msr as50 d25s l118a usr pm9 fmg9 mp412 ksg iw5acr p226 honeybadger
aac pkm acr6 iw5m4 iw5mp5 iw5uzi iw5fmg iw5p90 iw5msr iw5ksg iw5cm9
""".split()

# parked name prefixes: MW3/Ghosts/AW/WaW/CoD Online content in HMW
PARKED_PREFIXES = ("iw5_", "iw6_", "iw7_", "iw9_", "aw_", "waw_", "codol_", "ghosts_",
                   "mwr_", "bo2_", "bo3_", "t7_", "h2m_aw", "h2m_codol")


def load_era_json(path):
    """data\\mwx\\eras\\<era>.json -> gun/attachment/camo ref lists (when it exists)"""
    keys = {"mwr": set(), "mw2": set()}
    if not path or not os.path.isdir(path):
        return None
    found = False
    for era in ("mwr", "mw2"):
        p = os.path.join(path, era + ".json")
        if not os.path.exists(p):
            continue
        found = True
        try:
            data = json.load(open(p, encoding="utf-8"))
        except ValueError:
            continue
        def walk(node):
            if isinstance(node, dict):
                for k, v in node.items():
                    if k in ("ref", "refs", "gun", "model", "name") and isinstance(v, str):
                        keys[era].add(v)
                    walk(v)
            elif isinstance(node, list):
                for v in node:
                    walk(v)
            elif isinstance(node, str):
                if node.startswith(("h1_", "h2_")):
                    keys[era].add(node)
        walk(data)
    return keys if found else None


class Era:
    def __init__(self, json_keys=None):
        self.mwr = set(MWR_GUNS) | set(MWR_ATTACH)
        self.mw2 = set(MW2_GUNS)
        if json_keys:
            self.mwr |= json_keys["mwr"]
            self.mw2 |= json_keys["mw2"]
        # longest key first so `h2_m1014` wins over `h2_m10`, `h1_ak74u` over `h1_ak`
        self.keys = sorted([(k, "mwr") for k in self.mwr] + [(k, "mw2") for k in self.mw2],
                           key=lambda kv: -len(kv[0]))

    def owner(self, name):
        low = name.lower()
        for prefix in PARKED_PREFIXES:
            if low.startswith(prefix):
                return "other", prefix
        if low.startswith("h1_"):
            return "mwr", "h1_"
        for key, era in self.keys:
            if key in low:
                return era, key
        for gun in PARKED_GUNS:
            if gun in low:
                return "other", "parked:" + gun
        if low.startswith("h2_"):
            # HMW's own layer (UI, cards, emblems, medals, streaks, sounds): MW2 era
            return "mw2", "h2_ (HMW layer)"
        return "base", ""


def parse_listing(zone):
    """-> (defined dict type->set(names), referenced dict type->set(names))"""
    path = os.path.join(GAME, "asset_listing", "h1", zone + ".zone")
    defined = collections.defaultdict(set)
    referenced = collections.defaultdict(set)
    if not os.path.exists(path):
        return defined, referenced
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if not line:
                continue
            parts = line.split(",")
            if len(parts) == 2:
                defined[parts[0]].add(parts[1])
            elif len(parts) >= 3:
                referenced[parts[0]].add(parts[-1])
    return defined, referenced


EXT_SUFFIXES = (".h1Image", ".techset.txt", ".hlsl.cso", ".json", ".xsb", ".xmb",
                ".wav", ".fxe", ".techset", ".txt", ".cast", ".flac")

SHADER_TYPES = {"pixel": "pixelshader", "vertex": "vertexshader",
                "compute": "computeshader", "hull": "hullshader",
                "domain": "domainshader"}


def asset_of(rel):
    """relative file path inside a zone source/dump -> (type, name) or None"""
    parts = rel.replace("/", "\\").split("\\")
    typedir = parts[0]
    rest = "\\".join(parts[1:])
    atype = TYPE_DIRS.get(typedir)
    if not atype:
        return None
    name = rest
    for suffix in EXT_SUFFIXES:
        if name.endswith(suffix):
            name = name[:-len(suffix)]
            break
    if "_stream" in name and typedir == "streamed_images":
        name = name.split("_stream")[0]
    if atype == "techset":
        head = name.split("\\")[-1]
        for prefix, shader in SHADER_TYPES.items():
            if head.startswith(prefix + "_") or head == prefix:
                atype = shader
                break
    return atype, name


def index_tree(root):
    """(type,name) -> bytes for a zone source or dump tree"""
    sizes = collections.defaultdict(int)
    for dirpath, _dirs, files in os.walk(root):
        for f in files:
            full = os.path.join(dirpath, f)
            rel = os.path.relpath(full, root)
            key = asset_of(rel)
            if key:
                sizes[key] += os.path.getsize(full)
    return sizes


def index_zone_source(zone):
    """(type,name) -> bytes for our zone build inputs"""
    root = os.path.join(GAME, "zonetool", zone)
    return index_tree(root) if os.path.isdir(root) else collections.defaultdict(int)


def index_dump(zone):
    """(type,name) -> bytes from a dump of an HMW/stock zone"""
    for root in DUMP_ROOTS:
        base = os.path.join(root, zone)
        if os.path.isdir(base):
            return index_tree(base)
    return collections.defaultdict(int)


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(r"F:\hmw-workspace\reports\ERA", "assets.tsv"))
    ap.add_argument("--refs", default=os.path.join(r"F:\hmw-workspace\reports\ERA", "era-refs.tsv"))
    ap.add_argument("--eras", default=r"F:\hmw-client\data\mwx\eras")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args(argv)

    json_keys = load_era_json(args.eras)
    era = Era(json_keys)
    print("# era lists: %s" % ("data\\mwx\\eras\\{mwr,mw2}.json" if json_keys
                               else "built-in tables (eras json not written yet)"))

    rows = []
    ref_rows = []
    for zone in OUR_ZONES + HMW_ZONES:
        defined, referenced = parse_listing(zone)
        sizes = index_zone_source(zone) if zone in OUR_ZONES else index_dump(zone)
        if not any(defined.values()):
            print("# %s: no asset listing" % zone)
            continue
        for atype, names in defined.items():
            for name in sorted(names):
                owner, why = era.owner(name)
                rows.append((owner, atype, name, zone, sizes.get((atype, name), -1), why))
        for atype, names in referenced.items():
            for name in sorted(names):
                if name in defined.get(atype, ()):
                    continue
                owner, why = era.owner(name)
                if owner == "base":
                    continue
                ref_rows.append((owner, atype, name, zone, why))

    # --- table
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("era\ttype\tname\tzone\tbytes\twhy\n")
        for r in sorted(rows):
            f.write("%s\t%s\t%s\t%s\t%d\t%s\n" % r)

    # --- references from a zone to an era-owned asset it does not define
    with open(args.refs, "w", encoding="utf-8", newline="\n") as f:
        f.write("era\ttype\tname\tneeded_by\twhy\n")
        for r in sorted(ref_rows):
            f.write("%s\t%s\t%s\t%s\t%s\n" % r)

    # --- summary
    total = collections.Counter()
    per_type = collections.defaultdict(collections.Counter)
    unknown = collections.Counter()
    for owner, atype, name, zone, size, why in rows:
        if size < 0:
            unknown[owner] += 1
            continue
        total[owner] += size
        per_type[owner][atype] += size
    print("# assets: %d rows, %d cross-era references" % (len(rows), len(ref_rows)))
    print("era\tMB\tassets\tunmeasured")
    counts = collections.Counter(r[0] for r in rows)
    for owner in ("base", "mwr", "mw2", "other"):
        print("%s\t%.0f\t%d\t%d" % (owner, total[owner] / 1048576.0, counts[owner], unknown[owner]))
    print("# per type (MB): " + ", ".join(
        "%s: %s" % (o, " ".join("%s=%.0f" % (t, b / 1048576.0)
                               for t, b in per_type[o].most_common(6)))
        for o in ("base", "mwr", "mw2", "other")))
    refc = collections.Counter(r[0] for r in ref_rows)
    print("# cross-era refs: " + ", ".join("%s=%d" % (o, refc[o]) for o in ("mwr", "mw2", "other")))
    if args.verbose:
        for r in ref_rows[:40]:
            print("  ref %s %s %s (%s)" % r)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
