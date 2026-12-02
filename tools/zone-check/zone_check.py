#!/usr/bin/env python3
"""zone-check: name collisions between a zone we build and the zones loaded before it.

Rule (docs/guides/zones.md): our zones must not contain an asset whose name already
exists in a previously loaded zone, unless the content is identical (zonetool
linking always embeds identical copies) or the name is listed in overrides.txt.

  python zone_check.py index --zone <name> --dump <dump-dir> [--dump <dir> ...] --out index/prior.json
  python zone_check.py check --zone-source <zonetool dir> --index index/prior.json [--overrides overrides.txt]
  python zone_check.py list  --index index/prior.json

The dump layout is the zonetool one: <dump>/<type-dir>/<name>.<ext>
(materials/*.json, techsets/*.techset, images/*.h1Image, xmodel/*.xmb, ...).

"Identical" includes the assets a material/model references: the hash of a
material is folded with the hashes of the images/techsets it names, the hash of a
model with the materials it names. Without that, two materials that point at
different textures would compare equal.
"""

import argparse
import hashlib
import json
import os
import re
import sys
import time

# dump directory -> asset type (the zonetool layout)
TYPE_DIRS = {
    "materials": "material",
    "techsets": "techset",
    "images": "image",
    "streamed_images": "image",
    "xmodel": "xmodel",
    "xanim": "xanim",
    "xsurface": "xsurface",
    "weapons": "weapon",
    "attachments": "attachment",
    "effects": "fx",
    "physcollmap": "physcollmap",
    "physpreset": "physpreset",
    "localizedstrings": "localizedstring",
}

# sidecar files that belong to another asset and must not become names
SIDECARS = (".txt", ".technique", ".statebits", ".stateinfo", ".statebitsmap",
            ".cbi", ".cbt", ".cso", ".vertexdecl", ".pixels", ".json.lock")


def type_for_dir(name):
    """Type of an asset directory; zonetool also names some dirs `xanim.<set>`."""
    for prefix, asset_type in TYPE_DIRS.items():
        if name == prefix or name.startswith(prefix + "."):
            return asset_type
    return None


def primary_files(root):
    """(type, name, path) for every asset under a dump or zonetool source dir."""
    for entry in os.listdir(root):
        base = os.path.join(root, entry)
        if not os.path.isdir(base):
            continue
        asset_type = type_for_dir(entry)
        if asset_type is None:
            continue
        for dirpath, _dirnames, filenames in os.walk(base):
            for fn in filenames:
                low = fn.lower()
                if low.endswith(SIDECARS):
                    continue
                path = os.path.join(dirpath, fn)
                rel = os.path.relpath(path, base)
                name = os.path.splitext(rel)[0].replace("\\", "/")
                yield asset_type, name, path


def sha1_file(path):
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def image_stream_files(path):
    """The _streamN.pixels payloads that belong to an image header."""
    folder, fn = os.path.split(path)
    stem = os.path.splitext(fn)[0]
    out = []
    for other in os.listdir(folder):
        if other.startswith(stem + "_stream") and other.endswith(".pixels"):
            out.append(os.path.join(folder, other))
    return sorted(out)


def strings_of(path, min_len=4):
    """Printable ASCII strings in a binary asset (for the reference folding)."""
    try:
        data = open(path, "rb").read()
    except OSError:
        return []
    return [m.decode("ascii") for m in re.findall(rb"[ -~]{%d,}" % min_len, data)]


def referenced_names(asset_type, path):
    """Names of other assets a material/model refers to."""
    if asset_type == "material":
        try:
            doc = json.load(open(path, "r", encoding="utf-8", errors="ignore"))
        except Exception:
            return []
        names = []

        def walk(node):
            if isinstance(node, dict):
                for v in node.values():
                    walk(v)
            elif isinstance(node, list):
                for v in node:
                    walk(v)
            elif isinstance(node, str):
                names.append(node)

        walk(doc)
        return names
    if asset_type in ("xmodel", "xanim"):
        return strings_of(path)
    return []


def hash_zone(root):
    """{type: {name: hash}} with referenced assets folded in."""
    assets = {}
    by_name = {}
    for asset_type, name, path in primary_files(root):
        assets.setdefault(asset_type, {})[name] = path
        by_name.setdefault(name, (asset_type, path))

    # one read per file: the reference folding must not re-hash an image for every
    # material that names it (a zone has thousands of references)
    cache = {}

    # one directory listing per folder: an image folder can hold tens of thousands of
    # _streamN.pixels files, listing it per image is quadratic
    stream_map = {}

    def streams_for(path):
        folder, fn = os.path.split(path)
        stem = os.path.splitext(fn)[0]
        if folder not in stream_map:
            found = {}
            try:
                for other in os.listdir(folder):
                    if "_stream" in other and other.endswith(".pixels"):
                        found.setdefault(other.split("_stream", 1)[0], []).append(
                            os.path.join(folder, other))
            except OSError:
                pass
            for paths in found.values():
                paths.sort()
            stream_map[folder] = found
        return stream_map[folder].get(stem, [])

    def base_hash(path):
        hit = cache.get(path)
        if hit is not None:
            return hit
        h = hashlib.sha1(sha1_file(path).encode())
        if path.lower().endswith((".h1image", ".png", ".dds")):
            for stream in streams_for(path):
                h.update(sha1_file(stream).encode())
        cache[path] = h.hexdigest()
        return cache[path]

    result = {}
    for asset_type, entries in assets.items():
        out = result.setdefault(asset_type, {})
        for name, path in entries.items():
            h = hashlib.sha1(base_hash(path).encode())
            for ref in referenced_names(asset_type, path):
                ref = ref.strip()
                hit = by_name.get(ref)
                if hit and hit[1] != path:
                    h.update(base_hash(hit[1]).encode())
            out[name] = h.hexdigest()
    return result


def load_index(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def save_index(path, index):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(index, f, indent=1, sort_keys=True)
        f.write("\n")


def cmd_index(args):
    index = load_index(args.out) if os.path.exists(args.out) else {"zones": {}}
    for dump in args.dump:
        if not os.path.isdir(dump):
            print("skip (no such dir): %s" % dump)
            continue
        zone = args.zone or os.path.basename(os.path.normpath(dump))
        index["zones"][zone] = hash_zone(dump)
        counts = ", ".join("%s %d" % (t, len(v)) for t, v in sorted(index["zones"][zone].items()))
        print("%-28s %s" % (zone, counts))
    save_index(args.out, index)
    print("index: %s (%d zones)" % (args.out, len(index["zones"])))


def load_overrides(path):
    out = set()
    if path and os.path.exists(path):
        for line in open(path, "r", encoding="utf-8"):
            line = line.split("#", 1)[0].strip()
            if line:
                out.add(line)
    return out


def find_collisions(ours, index, overrides):
    collisions, identical = [], []
    for asset_type, entries in sorted(ours.items()):
        for name, digest in sorted(entries.items()):
            key = "%s/%s" % (asset_type, name)
            for zone, zones in index["zones"].items():
                other = zones.get(asset_type, {}).get(name)
                if other is None:
                    continue
                if other == digest:
                    identical.append((asset_type, name, zone))
                elif key not in overrides:
                    collisions.append((asset_type, name, zone))
                break
    return collisions, identical


def cmd_check(args):
    if not os.path.exists(args.index):
        print("error: index %s missing - run tools/zone-check/build-index.ps1" % args.index)
        return 2
    index = load_index(args.index)
    overrides = load_overrides(args.overrides)

    startup_failed = check_startup_list(
        args.patches or os.path.join(REPO_ROOT, "src", "client", "component", "patches.cpp"),
        args.limit) != 0

    if args.zone_list:
        # ZONE-5: the zone's own asset list (the merged build CSV) instead of the source
        # directory, which also holds files that are not in the zone. Names only, so an
        # overlap is a collision (the `dups` command is the duplicate gate).
        source = args.zone_list
        names = names_from_csv(source)
        ours = {}
        for asset_type, name in names:
            ours.setdefault(asset_type, {})[name] = None
    else:
        source = args.zone_source
        ours = hash_zone(source)
    collisions, identical = find_collisions(ours, index, overrides)

    print("zone-check %s: %d assets, %d identical duplicates, %d collisions"
          % (os.path.basename(os.path.normpath(source)),
             sum(len(v) for v in ours.values()), len(identical), len(collisions)))
    for asset_type, name, zone in identical:
        print("  identical  %-10s %-46s (also in %s)" % (asset_type, name, zone))
    for asset_type, name, zone in collisions:
        print("  COLLISION  %-10s %-46s (differs from %s)" % (asset_type, name, zone))
    if collisions:
        print("fix: rename the asset (e.g. _aw suffix) and repoint the referencing asset, "
              "or add the name to tools/zone-check/overrides.txt")
    if args.json:
        report = {
            "zone": os.path.basename(os.path.normpath(source)),
            "assets": sum(len(v) for v in ours.values()),
            "collisions": [{"type": t, "name": n, "zone": z} for t, n, z in collisions],
            "identical": [{"type": t, "name": n, "zone": z} for t, n, z in identical],
        }
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(report, f, indent=1)
        print("report: %s" % args.json)
    if collisions:
        return 1
    return 1 if startup_failed else 0


def cmd_list(args):
    index = load_index(args.index)
    for zone, zones in sorted(index["zones"].items()):
        print(zone)
        for asset_type, entries in sorted(zones.items()):
            print("  %-12s %d" % (asset_type, len(entries)))
    return 0


# --- startup zone list guard (ZL-4) ----------------------------------------
#
# Measured limit (ZL-1/ZL-3/ZL-5, docs/investigations/zone-load-stall.md): with a 10th
# loaded fastfile the next map's imagefile48 load never finishes, whatever the 10th
# zone contains (a 180-byte rawfile-only zone is enough). A map that does not stream
# imagefile48 loads with 10 (ZL-5, mp_rust), so this is a margin, not a table limit.
# The count below is the list plus the mod zone. Keep the total at or below this.
STARTUP_ZONE_LIMIT = 9

# Our own content zones. They share HMW's `hmw_` prefix, so they are named here instead of being
# told apart from HMW's zones by prefix (QUEUE-7 zone plan). hmw_aw_weapons is the parked AW zone
# (not a startup zone); hmw_mwr_weapons and hmw_nightshade are the zones REPACK-1 replaced.
OUR_ZONES = ("hmw_weapons", "hmw_gameplay", "hmw_nightshade", "hmw_mwr_weapons", "hmw_aw_weapons")

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
STARTUP_LIST_RE = re.compile(r"std::vector<std::string>\s+zones\s*\{(.*?)\};", re.S)


def startup_zones(patches_path):
    """The names in the startup zone list of patches.cpp (the literal, without the mod)."""
    with open(patches_path, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    match = STARTUP_LIST_RE.search(text)
    if not match:
        return None
    return re.findall(r'"([^"]+)"', match.group(1))


def check_startup_list(patches_path, limit=STARTUP_ZONE_LIMIT):
    """Print the startup list and return 0/1 (1 = over the measured limit).

    The mod zone is counted: `ui_init_stub` appends "mod" when a mod is loaded, so the fastfiles a
    map load sees are this list plus one (8 in the list = 9 loaded).
    """
    if not patches_path or not os.path.exists(patches_path):
        print("startup list: patches.cpp not found (%s), skipped" % patches_path)
        return 0
    names = startup_zones(patches_path)
    if names is None:
        print("startup list: no `std::vector<std::string> zones { ... }` in %s" % patches_path)
        return 1
    total = len(names) + 1  # + the mod zone
    print("startup list: %d zone(s) + the mod zone = %d loaded, limit %d" % (len(names), total, limit))
    for name in names:
        print("  %s" % name)
    if total > limit:
        print("STARTUP LIST OVER THE LIMIT: %d > %d - a map load stalls at imagefile (see "
              "docs/investigations/zone-load-stall.md)" % (total, limit))
        return 1
    return 0


def cmd_startup(args):
    patches = args.patches or os.path.join(REPO_ROOT, "src", "client", "component", "patches.cpp")
    return check_startup_list(patches, args.limit)


# --- duplicate check across every loaded zone (ZCHECK-1) --------------------
#
# Rule (ZONE-5): an asset lives in exactly one loaded zone. Any name defined by two
# zones of the startup list (or the mod zone) is a duplicate - identical or not,
# every asset type including images and streamed images. The lists come from the
# zones themselves: a zonetool dump CSV (`type,name` per line, e.g.
# `GAME\dump\<zone>\<zone>.csv`), a merged build CSV (`GAME\zone_source\<zone>.csv`,
# written by repack.ps1 - not a hand-edited part file), or a dump/source directory.

TYPE_ALIASES = {
    "xmodelsurfs": "xsurface", "xmodelsurf": "xsurface", "xsurfaces": "xsurface",
    "streamedimage": "image", "streamed_image": "image", "streamed_images": "image",
    "images": "image", "materials": "material", "techsets": "techset",
    "weapons": "weapon", "attachments": "attachment", "effects": "fx",
    "localizedstrings": "localizedstring", "physpresets": "physpreset",
    "physcollmaps": "physcollmap", "xanims": "xanim", "anims": "xanim",
    "vertexdecls": "vertexdecl", "rawfiles": "rawfile", "sounds": "sound",
    "loaded_sounds": "sound",
}


def normalize_name(name):
    """Asset name for comparison.

    zonetool's dumpcsv marks a streamed image with a leading `~` and appends the
    content hash (`~weapon_acog_iw6_spc-rgb&weap~de073c2f`); the hash differs per
    build even for the same asset, so it is not part of the name.
    """
    low = name.strip().lower()
    if low.startswith("~") and "~" in low[1:]:
        head, tail = low.rsplit("~", 1)
        if tail and all(c in "0123456789abcdef" for c in tail):
            return head
    return low


def names_from_csv(path):
    """{(type, name)} from a zonetool dump/build CSV (`type,name` per line)."""
    out = set()
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("//") or line.startswith("#"):
                continue
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 2 or not parts[0] or not parts[1]:
                continue
            asset_type = TYPE_ALIASES.get(parts[0].lower(), parts[0].lower())
            out.add((asset_type, normalize_name(parts[1])))
    return out


def names_from_dir(root):
    """{(type, name)} from a dump or zone source directory (names only, no hashing)."""
    return {(asset_type, name.lower()) for asset_type, name, _path in primary_files(root)}


def zone_assets(path):
    if os.path.isfile(path) and path.lower().endswith(".csv"):
        return names_from_csv(path)
    if os.path.isdir(path):
        return names_from_dir(path)
    return None


def load_dup_allowlist(path):
    """{`type/name`} from `tools/zone/dup-allow.txt`; one `type/name  # reason` per line."""
    allow = {}
    if path and os.path.exists(path):
        for raw in open(path, "r", encoding="utf-8"):
            body = raw.split("#", 1)[0].strip()
            if not body:
                continue
            key = body.split()[0].lower()
            reason = raw.split("#", 1)[1].strip() if "#" in raw else ""
            allow[key] = reason
    return allow


def cmd_dups(args):
    """Every name defined by more than one loaded zone: FAIL unless allowlisted."""
    allow = load_dup_allowlist(args.allow)
    ours = {z.strip() for z in (args.ours or ",".join(OUR_ZONES)).split(",") if z.strip()}
    zones, skipped = [], []
    for spec in args.zone_list:
        if "=" not in spec:
            print("error: --zone-list wants name=path, got %r" % spec)
            return 2
        name, path = spec.split("=", 1)
        assets = zone_assets(path)
        if assets is None:
            skipped.append((name, path))
            continue
        zones.append((name, assets))

    seen = {}
    for name, assets in zones:
        for key in assets:
            seen.setdefault(key, []).append(name)

    dupes = sorted((t, n, zs) for (t, n), zs in seen.items() if len(zs) > 1)
    # Our zones may not redefine anything (ZONE-5 gate). HMW's own zones overlap each
    # other (shaders, sounds, ...): listed for information, not fixed here.
    failed, hmw_internal = [], []
    for asset_type, name, zs in dupes:
        key = "%s/%s" % (asset_type, name)
        if key in allow:
            continue
        if ours & set(zs):
            failed.append((asset_type, name, zs))
        else:
            hmw_internal.append((asset_type, name, zs))
    allowed = [(t, n, zs) for (t, n, zs) in dupes if "%s/%s" % (t, n) in allow]

    print("dups: %d loaded zone(s), %d asset name(s) in more than one zone "
          "(%d FAIL involving our zones, %d allowlisted, %d HMW-internal)"
          % (len(zones), len(dupes), len(failed), len(allowed), len(hmw_internal)))
    for name, assets in zones:
        print("  zone %-24s %6d names  (%s)" % (name, len(assets), "list"))
    for name, path in skipped:
        print("  SKIP %-24s no asset list (%s)" % (name, path))
    for asset_type, name, zs in failed:
        print("  DUPLICATE %-12s %-46s in %s" % (asset_type, name, ",".join(zs)))
    for asset_type, name, zs in allowed:
        print("  allowed   %-12s %-46s in %s" % (asset_type, name, ",".join(zs)))
    if hmw_internal:
        print("  (HMW-internal overlaps: %d, listed in the report only)" % len(hmw_internal))

    if args.json:
        report = {
            "zones": {name: len(assets) for name, assets in zones},
            "skipped": [{"zone": n, "path": p} for n, p in skipped],
            "duplicates": [{"type": t, "name": n, "zones": zs} for t, n, zs in failed],
            "allowed": [{"type": t, "name": n, "zones": zs} for t, n, zs in allowed],
            "hmw_internal": [{"type": t, "name": n, "zones": zs} for t, n, zs in hmw_internal],
        }
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(report, f, indent=1, sort_keys=True)
        print("report: %s" % args.json)
    return 1 if failed else 0


def cmd_duplicates(args):
    """Asset names that appear in more than one of our zones, or in ours and HMW's."""
    index = load_index(args.index)
    sources = []
    zone_sources = args.zone_source
    if not zone_sources:
        game = os.environ.get("HMW_GAME_DIR", "")
        if not game:
            print("duplicates: pass --zone-source (or set HMW_GAME_DIR to use OUR_ZONES)")
            return 1
        zone_sources = [os.path.join(game, "zonetool", z) for z in OUR_ZONES]
        print("duplicates: our zones %s" % ", ".join(OUR_ZONES))
    for src in zone_sources:
        sources.append((os.path.basename(os.path.normpath(src)), hash_zone(src)))

    seen = {}
    for zone, assets in sources:
        for asset_type, entries in assets.items():
            for name in entries:
                seen.setdefault((asset_type, name), []).append(zone)

    ours_dupes = sorted((t, n, z) for (t, n), z in seen.items() if len(z) > 1)
    hmw_dupes = []
    for (asset_type, name), zones in sorted(seen.items()):
        for hmw_zone, hmw_assets in index["zones"].items():
            if name in hmw_assets.get(asset_type, {}):
                hmw_dupes.append((asset_type, name, ",".join(zones), hmw_zone))
                break

    print("duplicates: %d name(s) in more than one of our zones, %d also in an HMW zone"
          % (len(ours_dupes), len(hmw_dupes)))
    for asset_type, name, zones in ours_dupes:
        print("  ours   %-10s %-46s in %s" % (asset_type, name, ",".join(zones)))
    for asset_type, name, zones, hmw_zone in hmw_dupes:
        print("  vs hmw %-10s %-46s ours %s / %s" % (asset_type, name, zones, hmw_zone))
    return 0


def cmd_fix(args):
    index = load_index(args.index)
    overrides = load_overrides(args.overrides)

    paths = {}
    for asset_type, name, path in primary_files(args.zone_source):
        paths.setdefault((asset_type, name), path)

    ours = hash_zone(args.zone_source)
    collisions, _identical = find_collisions(ours, index, overrides)
    if not collisions:
        print("no collisions")
        return 0

    stamp = args.stamp or time.strftime("%Y%m%d-%H%M%S")
    backup = os.path.join(args.backup, stamp)
    moved = []
    for asset_type, name, zone in collisions:
        if args.types and asset_type not in args.types.split(","):
            continue
        path = paths.get((asset_type, name))
        if not path:
            print("skip (file not found): %s/%s" % (asset_type, name))
            continue
        rel = os.path.relpath(path, args.zone_source)
        dest = os.path.join(backup, rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        os.replace(path, dest)
        moved.append((asset_type, name, zone, rel))
        if asset_type == "image":
            folder, fn = os.path.split(path)
            stem = os.path.splitext(fn)[0]
            for other in os.listdir(folder):
                if other.startswith(stem + "_stream") and other.endswith(".pixels"):
                    src_stream = os.path.join(folder, other)
                    srel = os.path.relpath(src_stream, args.zone_source)
                    sdest = os.path.join(backup, srel)
                    os.makedirs(os.path.dirname(sdest), exist_ok=True)
                    os.replace(src_stream, sdest)

    for asset_type, name, zone, rel in moved:
        print("moved %-10s %-46s (was in %s) -> %s" % (asset_type, name, zone, rel))
    print("%d file(s) moved to %s" % (len(moved), backup))

    left, _ = find_collisions(hash_zone(args.zone_source), index, overrides)
    left = [c for c in left if not args.types or c[0] in args.types.split(",")]
    if left:
        print("%d collision(s) left:" % len(left))
        for asset_type, name, zone in left:
            print("  %-10s %-46s (%s)" % (asset_type, name, zone))
        return 1
    print("no collisions left")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p_index = sub.add_parser("index", help="add a dump to the prior-zone index")
    p_index.add_argument("--zone", help="zone name (default: dump folder name)")
    p_index.add_argument("--dump", action="append", required=True)
    p_index.add_argument("--out", required=True)
    p_index.set_defaults(func=cmd_index)

    p_check = sub.add_parser("check", help="check a zone source against the index")
    p_check.add_argument("--zone-source", default="")
    p_check.add_argument("--zone-list", default="",
                         help="the zone's merged build CSV (names only) instead of a source dir")
    p_check.add_argument("--index", required=True)
    p_check.add_argument("--overrides", default=os.path.join(os.path.dirname(__file__), "overrides.txt"))
    p_check.add_argument("--json", help="write the full report (collisions/identical per zone) here")
    p_check.add_argument("--patches", default="", help="patches.cpp with the startup zone list")
    p_check.add_argument("--limit", type=int, default=STARTUP_ZONE_LIMIT,
                         help="startup zone limit (default: the measured %d)" % STARTUP_ZONE_LIMIT)
    p_check.set_defaults(func=cmd_check)

    p_startup = sub.add_parser("startup", help="check the startup zone list in patches.cpp against the limit")
    p_startup.add_argument("--patches", default="")
    p_startup.add_argument("--limit", type=int, default=STARTUP_ZONE_LIMIT)
    p_startup.set_defaults(func=cmd_startup)

    p_dups = sub.add_parser("dups", help="names defined by more than one loaded zone (any type, FAIL)")
    p_dups.add_argument("--zone-list", action="append", required=True,
                        help="name=asset list (a dump CSV, a merged build CSV, or a dump/source dir)")
    p_dups.add_argument("--allow", default="",
                        help="allowlist file: one `type/name  # reason` per line")
    p_dups.add_argument("--ours", default="",
                        help="comma list of our zones (default: %s); only duplicates that "
                             "involve one of them FAIL" % ",".join(OUR_ZONES))
    p_dups.add_argument("--json", help="write the report here")
    p_dups.set_defaults(func=cmd_dups)

    p_dupes = sub.add_parser("duplicates", help="asset names shared between our zones / an HMW zone")
    p_dupes.add_argument("--zone-source", action="append",
                         help="zone source folder (default: OUR_ZONES under $HMW_GAME_DIR\\zonetool)")
    p_dupes.add_argument("--index", required=True)
    p_dupes.set_defaults(func=cmd_duplicates)

    p_list = sub.add_parser("list", help="show an index")
    p_list.add_argument("--index", required=True)
    p_list.set_defaults(func=cmd_list)

    p_fix = sub.add_parser("fix", help="move colliding assets out of a zone source (backup first)")
    p_fix.add_argument("--zone-source", required=True)
    p_fix.add_argument("--index", required=True)
    p_fix.add_argument("--backup", required=True)
    p_fix.add_argument("--types", default="", help="only these types (e.g. image,material)")
    p_fix.add_argument("--stamp", default="")
    p_fix.add_argument("--overrides", default=os.path.join(os.path.dirname(__file__), "overrides.txt"))
    p_fix.set_defaults(func=cmd_fix)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
