"""Stage the stock gameplay assets HMW's rebuilt patch zones drop (round 2, 10 Dec).

The remaining missing-asset rows are melee sounds and a few fx that live in the stock
patch_common_mp zone, which HMW's hmw_patch_common_mp replaces. `dumpasset` walks each one's
closure (an alias -> its sound files, an fx -> its materials/images), so this script dumps the
list and copies everything into work\\dump\\stock_gameplay in the zonetool build layout plus a
`stock_gameplay.csv` manifest, which the repack.ps1 part `stock_gameplay` (mwx_gameplay) builds.

    python tools\\zone\\stage-stock-gameplay.py            # dry run
    python tools\\zone\\stage-stock-gameplay.py --write    # write work\\dump\\stock_gameplay
"""
import argparse
import io
import json
import os
import shutil
import subprocess

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work"
OUT = os.path.join(WORK, "dump", "stock_gameplay")
TMP = os.path.join(WORK, "stock-gameplay-dump")
TOOL = os.path.join(GAME, "x64zt.exe")
LIST = os.path.join(GAME, "zone_source", "stock-gameplay.txt")

# folder -> asset type (the build source layout); the manifest row is "<type>,<name without ext>"
TYPES = {
    "sounds": "sound", "loaded_sound": "loaded_sound", "effects": "fx", "materials": "material",
    "images": "image", "xmodel": "xmodel", "xsurface": "xmodelsurfs", "techsets": "techset",
    "weapons": "weapon", "attachments": "attachment",
}
DATA_EXT = {".h1Image", ".pixels", ".cbi", ".cbt", ".statebits", ".statebitsmap", ".stateinfo",
            ".flac", ".wav", ".techset"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    rows = []
    for line in io.open(LIST, encoding='utf-8-sig', errors='replace'):
        line = line.strip()
        if line and not line.startswith("#"):
            rows.append(line)

    assets = os.path.join(TMP, "dump", "assets")
    failed = []
    for row in rows:
        # optional third field: the source zone (default patch_common_mp; e.g. `common` = H1 SP common)
        parts = [x.strip() for x in row.split(",")]
        typ, name = parts[0], parts[1]
        zone = parts[2] if len(parts) > 2 and parts[2] else "patch_common_mp"
        shutil.rmtree(TMP, ignore_errors=True)
        os.makedirs(TMP, exist_ok=True)
        p = subprocess.run([TOOL, "-game", "h1", "dumpasset", typ, name, zone],
                           cwd=TMP, capture_output=True, text=True)
        if "dumped to" not in (p.stdout + p.stderr):
            failed.append(row)
            continue
        if not args.write:
            continue
        for dirpath, _, files in os.walk(assets):
            for fn in files:
                src = os.path.join(dirpath, fn)
                rel = os.path.relpath(src, assets)
                dst = os.path.join(OUT, rel)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copyfile(src, dst)

    if not args.write:
        print("list %d, failed %d (dry run)" % (len(rows), len(failed)))
        for f in failed:
            print("  failed", f)
        return

    # the manifest: one row per asset file, data files (pixels/statebits/audio) are not assets
    manifest = set()
    for folder, typ in TYPES.items():
        base = os.path.join(OUT, folder)
        if not os.path.isdir(base):
            continue
        for dirpath, _, files in os.walk(base):
            for fn in files:
                ext = os.path.splitext(fn)[1].lower()
                if ext in (".json", ".fxe", ".xmb", ".xsb", ".techset", ".h1Image") or folder == "loaded_sound":
                    rel = os.path.relpath(os.path.join(dirpath, fn), base)
                    name = os.path.splitext(rel.replace(os.sep, "/"))[0]
                    manifest.add("%s,%s" % (typ, name))

    # a sound alias does not pull its audio: read `soundfile.name` from each alias and copy the
    # file from the stock dump (loaded_sound\<name>.flac|.wav) as a loaded_sound asset
    src_loaded = os.path.join(GAME, "dump", "patch_common_mp", "loaded_sound")
    audio = 0
    for row in sorted(manifest):
        if not row.startswith("sound,"):
            continue
        alias = row.split(",", 1)[1]
        path = os.path.join(OUT, "sounds", alias + ".json")
        if not os.path.isfile(path):
            continue
        try:
            data = json.load(io.open(path, encoding='utf-8-sig'))
        except ValueError:
            continue
        for head in data.get("head", []):
            name = (head.get("soundfile") or {}).get("name")
            if not name:
                continue
            for ext in (".flac", ".wav"):
                src = os.path.join(src_loaded, name.replace("/", os.sep) + ext)
                if os.path.isfile(src):
                    dst = os.path.join(OUT, "loaded_sound", name.replace("/", os.sep) + ext)
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copyfile(src, dst)
                    manifest.add("loaded_sound," + name)
                    audio += 1
                    break
    print("audio files: %d" % audio)
    io.open(os.path.join(OUT, "stock_gameplay.csv"), "w", encoding="utf-8", newline="").write(
        "// stock melee sounds + fx from patch_common_mp - tools\\zone\\stage-stock-gameplay.py\n"
        + "\n".join(sorted(manifest)) + "\n")
    print("wrote %s: %d rows, %d failed" % (OUT, len(manifest), len(failed)))
    for f in failed:
        print("  failed", f)


if __name__ == "__main__":
    main()
