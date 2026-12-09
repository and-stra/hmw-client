#!/usr/bin/env python3
"""Find and fix the MW3 (IW5) techsets that the IW5->H1 dump could not map.

The zonetool IW5->H1 dumper maps most IW5 techsets itself and writes the original name into
"techniqueSet->og_name". A techset it cannot map falls back to "2d" (a flat 2D material) and logs
"Could not find mapped H1 techset for IW5 techset ...". Those materials render wrong and must be
fixed before the map is built.

This script does not guess: it reports the unmapped techsets with their material counts, and applies
a hand-written override table (one "iw5_name,h1_name" pair per line, '#' comments) to the material
JSON files. Pick the H1 name from GAME/asset_listing/h1/*.zone (a stock H1 material of the same kind
is the best reference, see docs/guides/mw3-maps.md section 6).

Usage:
    python fix-materials.py --self-test <dump>/<map>.csv --listing <GAME>/asset_listing/h1
    python fix-materials.py --tree <GAME>/zonetool/<map> --report
    python fix-materials.py --tree <GAME>/zonetool/<map> --apply techset-overrides.txt [--write]
"""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path


def load_catalog(listing: Path) -> set[str]:
    names = set()
    for zone in listing.glob("*.zone"):
        for line in zone.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("techset,"):
                parts = line.split(",")
                if len(parts) > 1 and parts[1]:
                    names.add(parts[1])
    return names


def load_overrides(path: Path) -> dict[str, str]:
    overrides = {}
    for number, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        line = line.split("#")[0].strip()
        if not line:
            continue
        parts = [part.strip() for part in line.split(",")]
        if len(parts) != 2 or not parts[0] or not parts[1]:
            raise SystemExit(f"{path}:{number}: expected iw5_name,h1_name")
        overrides[parts[0]] = parts[1]
    return overrides


def material_files(tree: Path):
    for folder in ("materials", "material"):
        path = tree / folder
        if path.is_dir():
            yield from sorted(path.glob("*.json"))


def read_materials(tree: Path):
    for file in material_files(tree):
        try:
            data = json.loads(file.read_text(encoding="utf-8", errors="replace"))
        except Exception as exc:  # noqa: BLE001 - report and continue
            print(f"skip {file.name}: {exc}")
            continue
        yield file, data


def report(tree: Path, catalog: set[str], out: Path | None) -> int:
    counts: Counter[str] = Counter()
    examples: dict[str, str] = {}
    for _file, data in read_materials(tree):
        current = data.get("techniqueSet->name")
        original = data.get("techniqueSet->og_name")
        if not original or current != "2d":
            continue
        counts[original] += 1
        examples.setdefault(original, str(data.get("name", "")))

    lines = []
    known = 0
    for name, count in counts.most_common():
        h1 = name in catalog
        known += 1 if h1 else 0
        lines.append(f"{'h1' if h1 else 'MISSING':7} {count:4} {name} (e.g. {examples[name]})")
    text = "\n".join(lines)
    print(text if lines else "no material fell back to 2d")
    if out:
        out.write_text(text + "\n", encoding="utf-8")
        print(f"written: {out}")
    print(f"unmapped techsets: {len(counts)} ({known} of them exist in the H1 listing under the same name)")
    return 0


def apply(tree: Path, overrides: dict[str, str], catalog: set[str], write: bool) -> int:
    missing = [target for target in overrides.values() if target not in catalog]
    if missing:
        print(f"warning: {len(missing)} override target(s) are not in the H1 listing: {', '.join(missing[:5])}")

    changed = 0
    skipped = 0
    for file, data in read_materials(tree):
        original = data.get("techniqueSet->og_name")
        if not original or data.get("techniqueSet->name") != "2d":
            continue
        target = overrides.get(original)
        if not target:
            skipped += 1
            continue
        print(f"{data.get('name', file.stem)}: {original} -> {target}")
        changed += 1
        if write:
            data["techniqueSet->name"] = target
            file.write_text(json.dumps(data, indent=4), encoding="utf-8")
    print(f"materials rewritten: {changed}, still unmapped: {skipped}, write={write}")
    return 0


def self_test(csv: Path, catalog: set[str], overrides: dict[str, str]) -> int:
    techsets = sorted(
        {
            line.split(",")[1].strip()
            for line in csv.read_text(encoding="utf-8", errors="replace").splitlines()
            if line.startswith("techset,")
        }
    )
    todo = [name for name in techsets if name not in catalog and name not in overrides]
    for name in todo:
        print(name)
    print(f"{len(techsets)} techsets in the zone: {len(todo)} need a remap by the dumper or an override "
          f"(run --report after the dump to see the ones it could not map)")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="report and fix unmapped IW5 techsets of a map dump")
    parser.add_argument("--listing", type=Path, required=True, help="GAME/asset_listing/h1")
    parser.add_argument("--tree", type=Path, help="GAME/zonetool/<map> of the staged dump")
    parser.add_argument("--self-test", type=Path, help="map CSV: list the techsets that need a mapping")
    parser.add_argument("--report", action="store_true", help="list materials whose techset fell back to 2d")
    parser.add_argument("--apply", type=Path, help="override file: iw5_name,h1_name per line")
    parser.add_argument("--write", action="store_true", help="write the material JSON files")
    parser.add_argument("--out", type=Path, help="write the report to this file")
    args = parser.parse_args()

    sys.stdout.reconfigure(encoding="utf-8")
    catalog = load_catalog(args.listing)
    print(f"H1 techsets in the listing: {len(catalog)}")

    overrides = load_overrides(args.apply) if args.apply else {}
    if args.self_test:
        return self_test(args.self_test, catalog, overrides)
    if not args.tree:
        parser.error("--tree is required with --report/--apply")
    if args.apply:
        return apply(args.tree, overrides, catalog, args.write)
    return report(args.tree, catalog, args.out)


if __name__ == "__main__":
    raise SystemExit(main())
