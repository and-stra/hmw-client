"""Stage the AW faction emblems for the mwx_ui part `aw_factions` (PARALLEL-1 P1, X19 tail).

Atlas and Sentinel copy HMW's delta/gign rows in `mp/factiontable.csv` (factions.cpp appends
them), so the score box and the AAR drew HMW's delta/gign art. AW ships its own 128px faction
emblems as `faction_128_atlas` / `faction_128_sentinel` (material + image) in the AW `ui_mp`
zone; H1's table uses the same material for the emblem (column 5) and the head icon (column 17),
so one material per faction covers both.

The dump goes to work\\p1\\aw-factions (never GAME\\dump), the closure walk and the techset
rules are `stage-aw-map-assets.py`'s Stager (the material is on AW's `2d_s1`, which is rewritten
to H1's `2d` and never staged - AW-FIX-2-2), the staged tree is work\\stage\\aw_factions, which
the `aw_factions` part of repack.ps1 builds into mwx_ui.

The AW spawn/victory stings need no staging: `at_spawn_music`/`at_victory_music`/
`se_spawn_music`/`se_victory_music` are already in H1's loaded `common_mp` zone (HMW copied
them) and their audio is in H1's `soundfile46.pak` (the aliases' fileIndex 46, offsets inside
the pak). The script checks that and prints it, so a rebuild that lost the zone is noticed.

    python tools\\zone\\stage-aw-factions.py            # dry run
    python tools\\zone\\stage-aw-factions.py --write
"""
import argparse
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys

AW = r"F:\games\Call of Duty Advanced Warfare"
H1 = r"F:\games\Call of Duty Modern Warfare Remastered"
P1 = r"F:\hmw-workspace\work\p1\aw-factions"
OUT = r"F:\hmw-workspace\work\stage\aw_factions"
SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "stage-aw-map-assets.py")
ZONE = "mwx_ui"          # the zone the part builds into (its source dir carries the 2d techset)
AW_ZONE = "ui_mp"        # AW zone that ships the faction emblems
H1_LISTING = os.path.join(H1, "asset_listing", "h1", "common_mp.zone")

EMBLEMS = ("faction_128_atlas", "faction_128_sentinel")
STINGS = ("at_spawn_music", "at_victory_music", "se_spawn_music", "se_victory_music")


def load_stager():
    spec = importlib.util.spec_from_file_location("stage_aw_map_assets", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def dump(kind, name, zone):
    """One AW (S1) dumpasset into P1\\dump\\<kind>\\<name>, dumped into P1 (never GAME\\dump)."""
    work = os.path.join(P1, "dump")
    os.makedirs(work, exist_ok=True)
    log = os.path.join(P1, "dump-%s-%s.log" % (kind, re.sub(r"[^A-Za-z0-9]+", "_", name)))
    args = [os.path.join(AW, "zonetool.exe"), "-game", "s1", "dumpasset", kind, name, zone,
            "--target", "h1"]
    with io.open(log, "wb") as out:
        done = subprocess.run(args, cwd=work, stdout=out, stderr=subprocess.STDOUT)
    assets = os.path.join(work, "dump", "assets")
    return done.returncode == 0 and os.path.isdir(assets), assets


def merge(assets, merged):
    for root, _, names in os.walk(assets):
        for n in names:
            src = os.path.join(root, n)
            rel = os.path.relpath(src, assets)
            dst = os.path.join(merged, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)


def stings_status():
    """The AW stings are not staged: they must already be in H1's loaded common_mp + soundfile46."""
    if not os.path.isfile(H1_LISTING):
        return ["cannot check: %s missing" % H1_LISTING]
    listed = io.open(H1_LISTING, encoding="latin-1").read().replace("\r\n", "\n") + "\n"
    lines = []
    for name in STINGS:
        found = ("sound," + name + "\n") in listed
        lines.append("%s %s in H1 common_mp" % (name, "found" if found else "MISSING"))
    pak = os.path.join(H1, "zone", "soundfile46.pak")
    size = os.path.getsize(pak) if os.path.isfile(pak) else 0
    lines.append("soundfile46.pak: %d bytes%s" % (size, "" if size > 143190661 else " (too small for at_spawn_music's 143190661 offset+length)"))
    return lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()

    module = load_stager()
    module.OUT = OUT
    merged = os.path.join(P1, "assets")
    shutil.rmtree(merged, ignore_errors=True)
    os.makedirs(merged, exist_ok=True)

    failed = []
    for name in EMBLEMS:
        ok, assets = dump("material", name, AW_ZONE)
        if not ok:
            failed.append("material," + name)
            continue
        merge(assets, merged)
        # the material's texture table names the image; dump each one (dumpasset material does not)
        data = json.load(io.open(os.path.join(merged, "materials", name + ".json"), encoding="utf-8-sig"))
        for tex in data.get("textureTable") or []:
            image = tex.get("image")
            if not image:
                continue
            ok, assets = dump("image", image, AW_ZONE)
            if not ok:
                failed.append("image," + image)
                continue
            merge(assets, merged)
    if failed:
        raise SystemExit("AW dump failed: " + ", ".join(failed))

    stager = module.Stager(merged, args.write)
    for name in EMBLEMS:
        stager.material(name)

    # The score box asks for the emblem's `_soft` variant: H1's own rows ship
    # `faction_128_delta_soft`/`_gign_soft` (work\dump\hmw_dlc_factions) and the first dam war run
    # logged `material,faction_128_atlas_soft`/`faction_128_sentinel_soft` as missing. AW ships no
    # `_soft` material (dumpasset fails in ui_mp and patch_ui_mp), so the base material under the
    # `_soft` name is the stand-in - same image, same `2d` techset, additions only (part
    # `baseline_assets` uses the same substitution rule).
    for name in EMBLEMS:
        stager.rows.add("material," + name + "_soft")

    print("rows: %d, files: %d, missing: %d" % (len(stager.rows), len(stager.files), len(set(stager.missing))))
    for m in sorted(set(stager.missing)):
        print("  missing %s" % m)
    for bad in stager.bad_techsets:
        print("  NOT STAGED techset %s" % bad)
    print("stings (no staging needed):")
    for line in stings_status():
        print("  " + line)

    if not args.write:
        print("dry run (--write to copy)")
        return 0

    shutil.rmtree(OUT, ignore_errors=True)
    for rel, src in stager.files.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
    for rel, (src, old, new) in stager.rewrites.items():
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        text = io.open(src, encoding="utf-8-sig").read()
        text = text.replace('"techniqueSet->name": "%s"' % old, '"techniqueSet->name": "%s"' % new)
        io.open(dst, "w", encoding="utf-8-sig", newline="").write(text)
        print("rewrote %s: %s -> %s" % (rel, old, new))
    with io.open(os.path.join(OUT, "rows.txt"), "w", encoding="utf-8", newline="\n") as handle:
        for row in sorted(stager.rows):
            handle.write(row + "\n")
    # the `_soft` stand-ins: the base material JSON under the `_soft` name (see above)
    for name in EMBLEMS:
        base = os.path.join(OUT, "materials", name + ".json")
        data = json.load(io.open(base, encoding="utf-8-sig"))
        data["name"] = name + "_soft"
        io.open(os.path.join(OUT, "materials", name + "_soft.json"), "w", encoding="utf-8-sig",
                newline="").write(json.dumps(data, indent=4) + "\n")
    print("staged %d files, %d rows into %s" % (len(stager.files), len(stager.rows), OUT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
