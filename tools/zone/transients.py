"""transients.py - build the per-gun transient model zones and the engine's transient list.

    py -3 tools/zone/transients.py --list tools/zone/transients.csv [--dry-run]

For each row of the list (`ref, def, source dump zone, view model, world model, mode`; `ref` names
the transient zones `mp_vm_<ref>_base_tr` / `mp_wm_<ref>_base_tr`, `def` is the weapon def that gets
`hasTransientModels: true`, the model names have no extension, `mode` = build (default) or stock =
the stock MWR transient provides the models) it builds the zones into the game's `mwx\\zone` folder:

    xmodel     the model (.xmb from the source dump)
    xmodelsurfs its surfaces (.xsb, the names read from the .xmb strings)
    material   reference rows for the materials the model names (they stay in the startup zones)
    techset    reference rows for the two stock H1 model techsets the pilot shipped
    rawfile    an empty rawfile named after the zone (as in the stock transient zones)

It then writes the engine list `transient/common_core_mp.asslist` (one entry per file: the asset hash
of the xmodel name, XAssetType 7 - see asslist.py) into the zonetool tree of our earliest zone
(`mwx_killstreaks`), and a manifest for repack.ps1 (`-Transients`): the startup rows to drop and the
weapon defs that need `hasTransientModels: true`.

The engine reads only transient/{common_mp, common_wet_mp, common_core_mp, <map>}.asslist and the
patch_ variants (REPLY-Z4-3), so `common_core_mp` is our free slot. The engine maps an asset hash to
the file that provides it and loads that file into the pool named in the list; the file NAME is free
(the pilot proved `mp_vm_h2_m4_base_tr` loads for h2_m4_mp).

Pool sizes (CL_TransientMem_RegisterPool): the slot is the 64 KB-aligned maximum over all loaded
lists, so our values never shrink the stock pool; a file larger than the stock slot raises it. The
per-file size is the uncompressed asset size (xmb + surfaces, 4 KB-aligned), not the .ff size.
"""
import argparse
import json
import os
import re
import shutil
import struct
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asslist  # noqa: E402  (same folder)

TYPE_XMODEL = 7
POOLS = ["mp_char_head", "mp_char_shirt", "mp_viewarm", "mp_viewweap", "mp_worldweap"]
# the stock pool slots (patch_common_mp.asslist); the engine takes the max over the loaded lists
STOCK_SLOTS = {"mp_char_head": 4960256, "mp_char_shirt": 8613888, "mp_viewarm": 2404352,
               "mp_viewweap": 6615040, "mp_worldweap": 8744960}
# the stock H1 model techset the pilot's working build shipped as a reference row
DEFAULT_TECHSETS = ["m_l_sm_lmpb_dc1dn1ds1dg1dna1_r0c0n0sd0om0_nfwpf"]
STRING = re.compile(rb"[\x20-\x7e]{4,}")
POOL_OF_KIND = {"vm": "mp_viewweap", "wm": "mp_worldweap"}


def read_list(path):
    rows = []
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        p = [x.strip() for x in line.split(",")]
        if len(p) < 6:
            raise SystemExit("bad row (ref, def, zone, vm, wm, mode): " + line)
        rows.append({"ref": p[0], "def": p[1], "zone": p[2], "vm": p[3], "wm": p[4],
                     "mode": p[5] or "build"})
    return rows


def model_strings(xmb):
    return [s.decode("latin1") for s in STRING.findall(open(xmb, "rb").read())]


def model_closure(dump_zone, model, acc=None):
    """Everything one xmodel needs to draw: its composite sub-models, surfaces and materials.

    The names are the asset references the .xmb stores as strings; a string is a surface, material
    or sub-model when the dump holds the asset file under that name (hashed surface names exist
    too). A composite model (e.g. h2_viewmodel_at4) holds no surfaces of its own - its geometry is
    in the sub-model it names, so the transient must carry both.
    """
    if acc is None:
        acc = {"models": [], "surfaces": set(), "materials": set()}
    xmb = os.path.join(dump_zone, "xmodel", model + ".xmb")
    if not os.path.exists(xmb):
        raise SystemExit("missing xmodel file: " + xmb)
    if model in acc["models"]:
        return acc
    acc["models"].append(model)
    strings = model_strings(xmb)
    for s in strings:
        if os.path.exists(os.path.join(dump_zone, "xsurface", s + ".xsb")):
            acc["surfaces"].add(s)
        elif os.path.exists(os.path.join(dump_zone, "materials", s + ".json")):
            acc["materials"].add(s)
    for s in strings:
        if s != model and os.path.exists(os.path.join(dump_zone, "xmodel", s + ".xmb")):
            model_closure(dump_zone, s, acc)
    return acc


def closure_size(dump_zone, closure):
    total = sum(os.path.getsize(os.path.join(dump_zone, "xmodel", m + ".xmb"))
                for m in closure["models"])
    total += sum(os.path.getsize(os.path.join(dump_zone, "xsurface", s + ".xsb"))
                 for s in closure["surfaces"])
    return (total + 0xFFF) & ~0xFFF


def stage_zone(game, zone_name, closure, dump_zone):
    stage = os.path.join(game, "zonetool", zone_name)
    if os.path.isdir(stage):
        shutil.rmtree(stage)
    os.makedirs(os.path.join(stage, "xmodel"))
    os.makedirs(os.path.join(stage, "xsurface"))
    for m in closure["models"]:
        shutil.copy2(os.path.join(dump_zone, "xmodel", m + ".xmb"),
                     os.path.join(stage, "xmodel", m + ".xmb"))
    for s in sorted(closure["surfaces"]):
        shutil.copy2(os.path.join(dump_zone, "xsurface", s + ".xsb"),
                     os.path.join(stage, "xsurface", s + ".xsb"))
    open(os.path.join(stage, zone_name), "w").close()
    rows = ["techset,,%s" % t for t in DEFAULT_TECHSETS]
    rows += ["material,,%s" % m for m in sorted(closure["materials"])]
    rows += ["xmodelsurfs,%s" % s for s in sorted(closure["surfaces"])]
    rows += ["xmodel,%s" % m for m in closure["models"]]
    rows += ["rawfile,%s" % zone_name]
    os.makedirs(os.path.join(game, "zone_source"), exist_ok=True)
    with open(os.path.join(game, "zone_source", zone_name + ".csv"), "w", encoding="utf-8") as f:
        f.write("\n".join(rows) + "\n")
    return stage


def build_zone(game, tool, zone_name, log_dir):
    log = os.path.join(log_dir, "transient-%s.log" % zone_name)
    with open(log, "wb") as out:
        p = subprocess.run([tool, "buildzone", zone_name], cwd=game, stdout=out, stderr=subprocess.STDOUT)
    built = os.path.join(game, "zone", zone_name + ".ff")
    if not os.path.exists(built):
        text = open(log, "rb").read().decode("latin1", "replace")[-2000:]
        raise SystemExit("x64zt did not build %s (exit %d, log %s):\n%s"
                         % (zone_name, p.returncode, log, text))
    return built


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", required=True)
    ap.add_argument("--game", default=r"F:\games\Call of Duty Modern Warfare Remastered")
    ap.add_argument("--dump", default=r"F:\hmw-workspace\work\dump")
    ap.add_argument("--out", default="")
    ap.add_argument("--list-out", default="")
    ap.add_argument("--manifest", default="")
    ap.add_argument("--log-dir", default="")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args(argv[1:])
    game = args.game
    out_dir = args.out or os.path.join(game, "mwx", "zone")
    list_out = args.list_out or os.path.join(game, "zonetool", "mwx_killstreaks", "transient",
                                             "common_core_mp.asslist")
    manifest_path = args.manifest or os.path.join(game, "zonetool", "transients.manifest.json")
    log_dir = args.log_dir or os.path.join(os.environ.get("TEMP", "."), "mwx-transients")
    tool = os.path.join(game, "x64zt.exe")
    if not os.path.exists(tool):
        raise SystemExit("missing " + tool)
    os.makedirs(log_dir, exist_ok=True)

    rows = read_list(args.list)
    pools = {name: {"name": name, "slot": STOCK_SLOTS[name], "sizes": [], "files": []}
             for name in POOLS}
    exclude = []
    defs = {}
    materials = {}
    built = 0
    stock_only = 0
    for row in rows:
        defs.setdefault(row["zone"], set()).add(row["def"])
        for kind, model in (("vm", row["vm"]), ("wm", row["wm"])):
            if not model:
                continue
            dump_zone = os.path.join(args.dump, row["zone"])
            # 6 Dec: a field may name several models (`body|scope`): the S-TAC's transient also
            # carries its scope attachment model (the attachment references it by name)
            closure = None
            for one in model.split("|"):
                closure = model_closure(dump_zone, one.strip(), closure)
            zone_name = "mp_%s_%s_base_tr" % (kind, row["ref"])
            size = closure_size(dump_zone, closure)
            exclude += [["xmodel", m] for m in closure["models"]]
            exclude += [["xmodelsurfs", s] for s in sorted(closure["surfaces"])]
            if row["mode"] == "stock":
                stock_only += 1
                print("  %-28s <- %s/%s  stock transient, resident copy dropped"
                      % (zone_name, row["zone"], model))
                continue
            # the transient references the materials; they must stay resident in a startup zone
            # (x64zt pulled them in as model dependencies before the model moved)
            materials.setdefault(row["def"], set()).update(closure["materials"])
            print("  %-28s <- %s/%s  %d model(s), %d surfaces, %d materials, %d bytes"
                  % (zone_name, row["zone"], model, len(closure["models"]),
                     len(closure["surfaces"]), len(closure["materials"]), size))
            pools[POOL_OF_KIND[kind]]["sizes"].append(size)
            pools[POOL_OF_KIND[kind]]["files"].append(
                {"name": zone_name,
                 "entries": [asslist.hash_asset(TYPE_XMODEL, m) for m in closure["models"]]})
            if args.dry_run:
                continue
            stage_zone(game, zone_name, closure, dump_zone)
            built_ff = build_zone(game, tool, zone_name, log_dir)
            os.makedirs(out_dir, exist_ok=True)
            shutil.move(built_ff, os.path.join(out_dir, zone_name + ".ff"))
            built += 1

    for pool in pools.values():
        if not pool["files"]:
            continue
        order = sorted(range(len(pool["files"])), key=lambda i: -pool["sizes"][i])
        pool["files"] = [pool["files"][i] for i in order]
        pool["sizes"] = [pool["sizes"][i] for i in order]
        need = (max(pool["sizes"]) + 0xFFFF) & ~0xFFFF
        pool["slot"] = max(pool["slot"], need)
    doc = {"version": 0xFE, "tail": [0xFF], "pools": [pools[n] for n in POOLS]}
    nvm = len(pools["mp_viewweap"]["files"])
    nwm = len(pools["mp_worldweap"]["files"])
    print("list: %d vm + %d wm files (%d built this run, %d model(s) from stock transients)"
          % (nvm, nwm, built, stock_only))
    manifest = {
        "list": list_out,
        "exclude": exclude,
        "defs": {zone: sorted(names) for zone, names in defs.items()},
        "materials": {def_name: sorted(names) for def_name, names in materials.items()},
        "files": {"vm": [f["name"] for f in pools["mp_viewweap"]["files"]],
                  "wm": [f["name"] for f in pools["mp_worldweap"]["files"]]},
    }
    if args.dry_run:
        print("dry run: no zone, list or manifest written")
        return 0
    os.makedirs(os.path.dirname(list_out), exist_ok=True)
    asslist.write(doc, list_out)
    print("wrote " + list_out)
    os.makedirs(os.path.dirname(manifest_path), exist_ok=True)
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=1, sort_keys=True)
        f.write("\n")
    print("wrote " + manifest_path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
