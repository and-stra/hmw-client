#!/usr/bin/env python3
"""Find and fix the MW3 (IW5) techsets that the IW5->H1 dump could not map.

The zonetool IW5->H1 dumper maps most IW5 techsets itself and writes the original name into
"techniqueSet->og_name". A techset it cannot map falls back to "2d" (a flat 2D material) and logs
"Could not find mapped H1 techset for IW5 techset ...". Those materials render wrong and must be
fixed before the map is built.

This script does not guess: it reports the unmapped techsets with their material counts, and applies
a hand-written override table (one "iw5_name,h1_name" pair per line, '#' comments) to the material
JSON files. Pick the H1 name from GAME/asset_listing/h1/*.zone (a stock H1 material of the same kind
is the best reference, see docs/subsystems/ports/mw3-maps.md section 6).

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


def load_catalog(listing: Path, paths: Path | None = None) -> set[str]:
    names = set()
    if paths is not None:
        for techset in paths.glob("*\\techsets\\*.techset"):
            names.add(techset.name[: -len(".techset")])
        if names:
            return names
    for zone in listing.glob("*.zone"):
        for line in zone.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("techset,"):
                parts = line.split(",")
                if len(parts) > 1 and parts[1]:
                    names.add(parts[1])
    return names


def load_overrides(path: Path) -> dict[str, str]:
    overrides = {}
    for number, line in enumerate(path.read_text(encoding="utf-8-sig", errors="replace").splitlines(), 1):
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
            yield from sorted(path.rglob("*.json"))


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
        techset = data.get("techniqueSet->name")
        original = data.get("techniqueSet->og_name")
        if not techset or techset in catalog:
            continue
        counts[techset] += 1
        examples.setdefault(techset, f"{data.get('name', '')} (iw5: {original})")

    lines = []
    for name, count in counts.most_common():
        lines.append(f"{count:4} {name} (e.g. {examples[name]})")
    text = "\n".join(lines)
    print(text if lines else "every material techset is provided by zonetool_paths")
    if out:
        out.write_text(text + "\n", encoding="utf-8")
        print(f"written: {out}")
    print(f"materials with a techset that zonetool_paths does not provide: {sum(counts.values())} "
          f"in {len(counts)} techsets")
    return 0


def apply(tree: Path, overrides: dict[str, str], catalog: set[str], write: bool, force: bool = False) -> int:
    missing = [target for target in overrides.values() if target not in catalog]
    if missing:
        print(f"warning: {len(missing)} override target(s) are not provided either: {', '.join(missing[:5])}")

    changed = 0
    skipped = 0
    for file, data in read_materials(tree):
        techset = data.get("techniqueSet->name")
        original = data.get("techniqueSet->og_name", "")
        target = overrides.get(techset) or overrides.get(original)
        if not target:
            if techset and techset not in catalog:
                skipped += 1
                print(f"unmapped {data.get('name', file.stem)}: {techset}")
            continue
        if not force and techset in catalog and techset not in overrides:
            continue
        print(f"{data.get('name', file.stem)}: {techset} -> {target}")
        changed += 1
        if write:
            data["techniqueSet->name"] = target
            file.write_text(json.dumps(data, indent=4), encoding="utf-8")
    print(f"materials rewritten: {changed}, still missing: {skipped}, write={write}")
    return 0


# CLEAN-FIX-1 F3 (16 Dec 2026): a material with an "lmpb" lighting techset needs the environment-BRDF
# lookup texture (typeHash 3447584578, image ~envbrdflut_ggx_16-rg). mp_crosswalk_ss's flashing
# marquee material (m_l_sm_lmpb_scroll_...) was dumped without it, so the renderer scanned past the
# end of its texture table and crashed on every client load (0xC0000005 @0x1406ADAF4). The slot is
# inserted (kept sorted by typeHash, the order the renderer expects) on any lmpb material that lacks
# it - but only when another material in the same zone already carries the image, so a missing image
# is never introduced. Across the 23 MW3 trees exactly one material (the marquee) is affected.
ENVBRDF_TYPEHASH = 3447584578
ENVBRDF_SLOT = {
    "image": "~envbrdflut_ggx_16-rg",
    "semantic": 15,
    "samplerState": 226,
    "lastCharacter": 116,
    "firstCharacter": 101,
    "typeHash": ENVBRDF_TYPEHASH,
}


def fix_texture_slots(tree: Path, write: bool) -> int:
    mats = list(read_materials(tree))
    have_image = any(
        isinstance(d.get("textureTable"), list)
        and any(t.get("typeHash") == ENVBRDF_TYPEHASH for t in d["textureTable"])
        for _file, d in mats
    )
    changed = 0
    for file, data in mats:
        techset = data.get("techniqueSet->name", "") or ""
        table = data.get("textureTable")
        if "lmpb" not in techset or not isinstance(table, list):
            continue
        if any(t.get("typeHash") == ENVBRDF_TYPEHASH for t in table):
            continue
        if not have_image:
            print(f"skip {data.get('name', file.stem)} ({techset}): ~envbrdflut_ggx_16-rg not in this zone")
            continue
        table.append(dict(ENVBRDF_SLOT))
        table.sort(key=lambda t: t.get("typeHash", 0))
        data["textureTable"] = table
        changed += 1
        print(f"texture slot: {data.get('name', file.stem)} ({techset}) += ~envbrdflut_ggx_16-rg")
        if write:
            file.write_text(json.dumps(data, indent=4), encoding="utf-8")
    print(f"materials given the envbrdf slot: {changed}, write={write}")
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
    parser.add_argument("--available", type=Path, help="GAME/zonetool_paths (techset sources)")
    parser.add_argument("--tree", type=Path, help="GAME/zonetool/<map> of the staged dump")
    parser.add_argument("--self-test", type=Path, help="map CSV: list the techsets that need a mapping")
    parser.add_argument("--report", action="store_true", help="list materials whose techset fell back to 2d")
    parser.add_argument("--apply", type=Path, help="override file: iw5_name,h1_name per line")
    parser.add_argument("--write", action="store_true", help="write the material JSON files")
    parser.add_argument("--force", action="store_true", help="apply the override even if a techset of that name exists")
    parser.add_argument("--fix-texture-slots", action="store_true",
                        help="F3: add the envbrdf LUT slot to lmpb materials that lack it (crosswalk marquee crash)")
    parser.add_argument("--out", type=Path, help="write the report to this file")
    args = parser.parse_args()

    sys.stdout.reconfigure(encoding="utf-8")
    catalog = load_catalog(args.listing, args.available)
    print(f"H1 techsets in the listing: {len(catalog)}")

    overrides = load_overrides(args.apply) if args.apply else {}
    if args.self_test:
        return self_test(args.self_test, catalog, overrides)
    if not args.tree:
        parser.error("--tree is required with --report/--apply/--fix-texture-slots")
    if args.fix_texture_slots:
        return fix_texture_slots(args.tree, args.write)
    if args.apply:
        return apply(args.tree, overrides, catalog, args.write, args.force)
    return report(args.tree, catalog, args.out)


if __name__ == "__main__":
    raise SystemExit(main())




