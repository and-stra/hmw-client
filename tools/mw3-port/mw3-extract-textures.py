#!/usr/bin/env python3
"""Extract MW3 (IW5) map textures from the game's .iwd archives into a zonetool map tree.

x64-zt's H1 image asset reads `images/<name>.h1Image` first and falls back to `images/<name>.iwi`
(`gfx_image::parse_custom` -> `iwi::parse`). MW3 keeps the map textures streamed in
`main\\iw_*.iwd`, so the IW5->H1 dumper writes only the world images; the material textures and the
compass/preview images have to come from the iwds.

Usage:
    python mw3-extract-textures.py --mw3 <MW3 folder> --tree <GAME>/zonetool/<map> --csv <dump>/<map>.csv
    python mw3-extract-textures.py ... --list compass_map_mp_hillside_ss preview_mp_hillside_ss

The CSV supplies the image names (`image,<name>` rows); every name that exists as
`images/<name>.iwi` in an iwd is written to `<tree>/images/<name>.iwi`, which the build then
converts. Names with `~...~hash` (composite/streamed variants) usually do not exist as one iwi and
are reported as missing.
"""
import argparse
import json
import sys
import zipfile
from pathlib import Path


def index_iwds(mw3: Path) -> dict[str, Path]:
    entries: dict[str, Path] = {}
    for iwd in sorted((mw3 / "main").glob("*.iwd")):
        try:
            with zipfile.ZipFile(iwd) as archive:
                for info in archive.infolist():
                    name = info.filename.replace("\\", "/")
                    if name.startswith("images/") and name.lower().endswith(".iwi"):
                        entries.setdefault(name[len("images/"): -len(".iwi")], iwd)
        except Exception as exc:  # noqa: BLE001 - report and continue
            print(f"skip {iwd.name}: {exc}")
    return entries


def csv_image_names(csv: Path) -> list[str]:
    names = []
    for line in csv.read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("image,"):
            parts = line.split(",")
            if len(parts) > 1 and parts[1]:
                names.append(parts[1].strip())
    return sorted(set(names))


def material_image_names(tree: Path) -> list[str]:
    """Every image a material in the tree samples - the real list, the CSV only names a few."""
    names = set()
    for folder in ("materials", "material"):
        path = tree / folder
        if not path.is_dir():
            continue
        for file in path.rglob("*.json"):
            try:
                data = json.loads(file.read_text(encoding="utf-8", errors="replace"))
            except Exception:  # noqa: BLE001 - a broken material is reported by the build
                continue
            for texture in data.get("textureTable") or []:
                name = texture.get("image")
                if name:
                    names.add(name)
    return sorted(names)


def extract(entry: str, iwd: Path, out_dir: Path) -> bool:
    target = out_dir / f"{entry}.iwi"
    if target.exists():
        return True
    try:
        with zipfile.ZipFile(iwd) as archive:
            data = archive.read(f"images/{entry}.iwi")
        target.write_bytes(data)
        return True
    except Exception as exc:  # noqa: BLE001 - report and continue
        print(f"  failed {entry}: {exc}")
        return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mw3", type=Path, required=True, help="MW3 game folder (has main/*.iwd)")
    parser.add_argument("--tree", type=Path, required=True, help="GAME/zonetool/<map>")
    parser.add_argument("--csv", type=Path, help="the dump's <map>.csv (image rows)")
    parser.add_argument("--list", nargs="*", default=[], help="extra image names to extract")
    args = parser.parse_args()

    sys.stdout.reconfigure(encoding="utf-8")
    entries = index_iwds(args.mw3)
    print(f"iwi entries indexed: {len(entries)}")

    names = list(args.list)
    if args.csv:
        names += csv_image_names(args.csv)
    names += material_image_names(args.tree)
    names = sorted(set(names))
    print(f"image names to look up: {len(names)}")

    out_dir = args.tree / "images"
    out_dir.mkdir(parents=True, exist_ok=True)

    found = 0
    missing = []
    for name in names:
        iwd = entries.get(name)
        if not iwd:
            missing.append(name)
            continue
        if extract(name, iwd, out_dir):
            found += 1

    print(f"extracted: {found}, not in any iwd: {len(missing)}")
    for name in missing[:20]:
        print(f"  missing {name}")
    if len(missing) > 20:
        print(f"  ... and {len(missing) - 20} more")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())


