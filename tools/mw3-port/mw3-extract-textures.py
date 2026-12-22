#!/usr/bin/env python3
"""Extract MW3 (IW5) map textures from .iwd archives into a zonetool map tree.

x64-zt's H1 image asset reads `images/<name>.h1Image` first and falls back to
`images/<name>.iwi` (`gfx_image::parse_custom` -> `iwi::parse`). MW3 keeps the map
textures streamed in `main\\iw_*.iwd`, so the IW5->H1 dumper writes only the world
images; the material textures and the compass/preview images have to come from the
iwds.

A Plutonium map ships its own textures in `<map>.iwd` next to the retail iwds
(`--iwd`, repeatable, indexed before `main\\iw_*.iwd`).

Usage:
    python mw3-extract-textures.py --mw3 <MW3 folder> --tree <GAME>/zonetool/<map> --csv <dump>/<map>.csv
    python mw3-extract-textures.py ... --iwd <map>.iwd --list compass_map_mp_hillside_ss preview_mp_hillside_ss

The CSV supplies the image names (`image,<name>` rows) and every material in the tree
supplies its texture table; every name that exists as `images/<name>.iwi` in an iwd is
written to `<tree>/images/<name>.iwi`, which the build then converts.

A plain name (`foo_c`, no `~...~hash` composite suffix) that no iwd has is a failure:
the surface would draw red. `--allowlist` (default: iwd-missing-allow.txt next to this
script) holds the names that are allowed to stay missing, one `name<TAB>reason` per line.
Composite/streamed variants are reported but never fail the run.
"""
import argparse
import json
import sys
import zipfile
from pathlib import Path


def index_iwds(mw3: Path, extra: list[Path]) -> dict[str, Path]:
    entries: dict[str, Path] = {}
    for iwd in [*extra, *sorted((mw3 / "main").glob("*.iwd"))]:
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


def allow_list(path: Path | None) -> dict[str, str]:
    allowed: dict[str, str] = {}
    if not path or not path.is_file():
        return allowed
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split(None, 1)
        allowed[parts[0]] = parts[1] if len(parts) > 1 else ""
    return allowed


def is_plain(name: str) -> bool:
    return "~" not in name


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
    parser.add_argument("--iwd", type=Path, action="append", default=[],
                        help="extra .iwd to index first (a Plutonium map's own textures)")
    parser.add_argument("--allowlist", type=Path, help="names allowed to stay missing (default: iwd-missing-allow.txt)")
    parser.add_argument("--list", nargs="*", default=[], help="extra image names to extract")
    args = parser.parse_args()

    sys.stdout.reconfigure(encoding="utf-8")
    for iwd in args.iwd:
        if not iwd.is_file():
            print(f"missing iwd: {iwd}")
            return 2
    entries = index_iwds(args.mw3, args.iwd)
    print(f"iwi entries indexed: {len(entries)} ({len(args.iwd)} extra iwd)")

    names = list(args.list)
    if args.csv:
        names += csv_image_names(args.csv)
    names += material_image_names(args.tree)
    names = sorted(set(names))
    print(f"image names to look up: {len(names)}")

    allowed = allow_list(args.allowlist or Path(__file__).with_name("iwd-missing-allow.txt"))
    out_dir = args.tree / "images"
    out_dir.mkdir(parents=True, exist_ok=True)

    found = 0
    missing_plain = []
    missing_variant = []
    for name in names:
        iwd = entries.get(name)
        if not iwd:
            (missing_plain if is_plain(name) else missing_variant).append(name)
            continue
        if extract(name, iwd, out_dir):
            found += 1

    allowed_missing = [n for n in missing_plain if n in allowed]
    failed = [n for n in missing_plain if n not in allowed]
    print(f"extracted: {found}, plain missing: {len(missing_plain)} "
          f"({len(allowed_missing)} allowed), variant missing: {len(missing_variant)}")
    for name in allowed_missing:
        print(f"  allowed {name}: {allowed[name]}")
    for name in failed[:40]:
        print(f"  MISSING {name}")
    if len(failed) > 40:
        print(f"  ... and {len(failed) - 40} more")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
