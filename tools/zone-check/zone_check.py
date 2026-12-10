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
    """{(type, name)} from a zonetool dump/build CSV (`type,name` per line).

    A material row can carry an empty middle column (`material,,m/mtl_x`); the name is then the
    third field. Missing that hid every such material from the index (and from the reference lint).
    """
    out = set()
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("//") or line.startswith("#"):
                continue
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 2 or not parts[0]:
                continue
            name = parts[1]
            if not name and len(parts) > 2:
                name = parts[2]
            if not name:
                continue
            asset_type = TYPE_ALIASES.get(parts[0].lower(), parts[0].lower())
            out.add((asset_type, normalize_name(name)))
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


# --- reference lint (W0) ----------------------------------------------------
#
# Every reference our content makes, checked against what the zones the client loads
# actually contain. No game and no dump of the loaded zones is needed: the load set is the
# per-zone asset listing the game ships (asset_listing\h1\<zone>.zone, `type,name` lines)
# plus the merged build CSVs of our own zones (zone_source\<zone>.csv).
#
#   python zone_check.py refs --load-set <zone>=<list> --localize <json|dir> \
#       [--content <dir>] [--weapons <dump dir>] [--maps <usermaps dir>] --out reports\lint.md
#
# Findings are ERROR (a name our content uses that no loaded zone defines, or a localized
# key nobody registers) or WARN (incomplete evidence, e.g. a material we could not open).

KEY_RE = re.compile(r"^[A-Z][A-Z0-9_.]{3,}$")
GSC_LOC_RE = re.compile(r'&\s*"([^"]+)"')
GSC_ISTRING_RE = re.compile(r'\biString\s*\(\s*"([^"]+)"\s*\)', re.I)
LUA_LOC_RE = re.compile(r'Engine\.Localize\s*\(\s*"([^"]+)"')
PRECACHE_RE = re.compile(
    r'\b(precachemodel|precacheshader|loadfx|precachelaser|precacherumble)\s*\(\s*"([^"]+)"\s*\)',
    re.I)
PRECACHE_TYPES = {
    "precachemodel": "xmodel", "precacheshader": "material", "loadfx": "fx",
    "precachelaser": "laser", "precacherumble": "rumble",
}
OVERRIDE_RE = re.compile(r'localized_strings::override\s*\(\s*"([^"]+)"')
TABLE_PAIR_RE = re.compile(r'\{\s*"([a-z][a-z0-9_]{1,30})"\s*,\s*"')
WEAPON_MATERIAL_FIELDS = (
    "hudIcon", "killIcon", "pickupIcon", "minimapIconFriendly", "minimapIconEnemy",
    "minimapIconNeutral", "ammoCounterIcon", "dpadIcon", "hudProximityWarningIcon",
)
WEAPON_XMODEL_FIELDS = (
    "gunModel", "worldModel", "viewModel", "handModel", "worldClipModel", "knifeModel",
    "worldKnifeModel", "rocketModel", "projectileModel", "lobWorldModelName",
    "stowOffsetModel", "persistentArmXModel", "reticleViewModels",
)
FRONTEND_ZONES = {
    "common", "code_pre_gfx", "code_pre_gfx_mp", "code_post_gfx", "code_post_gfx_mp",
    "pre_gfx", "post_gfx", "ui", "ui_mp", "patch_ui", "patch_ui_mp", "hmw_pre_gfx",
    "hmw_post_gfx", "hmw_patch_ui_mp", "hmw_patch_code_post_gfx_mp", "hmw_files", "mwx_ui",
}


def zone_phase(zone):
    low = zone.lower()
    if low.endswith("_tr") or "_tr." in low or re.search(r"mp_(vm|wm)_", low):
        return "transient"
    if low in FRONTEND_ZONES:
        return "frontend"
    return "match"


def load_asset_index(specs):
    """{zone: {(type, name)}} from `zone=path` (an asset listing, a CSV or a dump dir)."""
    zones = {}
    for spec in specs:
        if "=" not in spec:
            print("refs: ignore --load-set %r (wants zone=path)" % spec)
            continue
        zone, path = spec.split("=", 1)
        if os.path.isdir(path):
            assets = names_from_dir(path)
        else:
            assets = names_from_csv(path)
        zones[zone] = assets
    return zones


def flatten_index(zones):
    index = {}
    for zone, assets in zones.items():
        for key in assets:
            index.setdefault(key, []).append(zone)
    return index


def load_localize(specs):
    """{key: source} from localize JSON dumps and `localizedstrings` dump dirs."""
    keys = {}
    for spec in specs:
        if os.path.isdir(spec):
            for fn in os.listdir(spec):
                if os.path.isfile(os.path.join(spec, fn)):
                    keys[os.path.splitext(fn)[0]] = "dump"
            continue
        if spec.lower().endswith(".json") and os.path.isfile(spec):
            try:
                doc = json.load(open(spec, "r", encoding="utf-8", errors="replace"))
            except Exception as exc:  # noqa: BLE001 - a broken dump is reported, not fatal
                print("refs: localize %s: %s" % (spec, exc))
                continue
            if isinstance(doc, dict):
                for key in doc:
                    keys[str(key)] = "json"
    return keys


def load_override_keys(roots):
    """Keys the client registers in C++ (`localized_strings::override("KEY", ...)`)."""
    keys = {}
    for root in roots:
        for dirpath, _dirnames, filenames in os.walk(root):
            for fn in filenames:
                if not fn.endswith((".cpp", ".hpp", ".h")):
                    continue
                path = os.path.join(dirpath, fn)
                try:
                    text = open(path, "r", encoding="utf-8", errors="replace").read()
                except OSError:
                    continue
                for key in OVERRIDE_RE.findall(text):
                    keys[key] = path
                if fn == "gamemodes.cpp":
                    # objectives[]/stock_objectives[]: the client registers OBJECTIVES_<ref>
                    # (and _SCORE/_HINT) for every ref in the table, in both cases.
                    for ref in TABLE_PAIR_RE.findall(text):
                        for case in (ref, ref.upper()):
                            for suffix in ("", "_SCORE", "_HINT"):
                                keys["OBJECTIVES_%s%s" % (case, suffix)] = path
    return keys


def iter_source_files(roots, extensions):
    for root in roots:
        if os.path.isfile(root):
            yield root
            continue
        for dirpath, _dirnames, filenames in os.walk(root):
            for fn in filenames:
                if fn.lower().endswith(extensions):
                    yield os.path.join(dirpath, fn)


def add(findings, severity, kind, where, name, message):
    findings.append({"sev": severity, "kind": kind, "where": where, "name": name,
                     "msg": message})


def lint_strings(path, localize, overrides, hmw_keys, findings):
    """GSC `&"KEY"` / `iString("KEY")` and Lua `Engine.Localize("KEY")`.

    A compiled `&"KEY"` ref is resolved through the loaded zone's string table, so a C++
    `localized_strings::override` alone is not enough there (the AON hint bug); a Lua
    `Engine.Localize("KEY")` call goes through the override map, so it is.
    """
    try:
        lines = open(path, "r", encoding="utf-8", errors="replace").read().splitlines()
    except OSError:
        return
    low = path.lower()
    for number, raw in enumerate(lines, 1):
        line = raw.split("//", 1)[0]
        compiled = low.endswith(".gsc")
        if compiled:
            candidates = GSC_LOC_RE.findall(line) + GSC_ISTRING_RE.findall(line)
        elif low.endswith(".lua"):
            candidates = LUA_LOC_RE.findall(line)
        else:
            continue
        for key in candidates:
            key = key.lstrip("@")  # LUI's Engine.Localize("@KEY") convention
            if key in localize or key.endswith("_"):
                continue  # a trailing _ is a prefix the UI concatenates (MWX_MOD_DESC_ + ref)
            where = "%s:%d" % (path, number)
            if not KEY_RE.match(key):
                if " " not in key:
                    add(findings, "warn", "string", where, key,
                        "Engine.Localize of a value that is not a key")
                continue
            if key in hmw_keys:
                add(findings, "warn", "string", where, key,
                    "used by H1/HMW's own scripts but not in our localize index "
                    "(their localize assets are only partly dumped)")
            elif compiled and key in overrides:
                add(findings, "warn", "string", where, key,
                    "compiled &\"KEY\" ref registered only in C++: the Engine.Localize path is "
                    "covered, a HUD label resolved by string index stays raw (AON hint class)")
            elif compiled:
                add(findings, "error", "string", where, key,
                    "compiled &\"KEY\" ref and no registration at all (raw key in the UI)")
            elif key not in overrides:
                add(findings, "error", "string", where, key,
                    "localized key is not registered anywhere (raw key in the UI)")


def lint_precaches(path, index, hmw_assets, findings):
    try:
        text = open(path, "r", encoding="utf-8", errors="replace").read()
    except OSError:
        return
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.split("//", 1)[0]
        for function, name in PRECACHE_RE.findall(line):
            asset_type = PRECACHE_TYPES[function.lower()]
            if index.get((asset_type, name.lower())):
                continue
            where = "%s:%d" % (path, number)
            if name.lower() in hmw_assets:
                add(findings, "warn", "asset", where, name,
                    "%s(%s): H1/HMW's own scripts use it too; the asset is in a zone we do not index"
                    % (function, name))
            else:
                add(findings, "error", "asset", where, name,
                    "%s(%s): no loaded zone defines it" % (function, name))


def weapon_def_files(roots):
    """Every `<dump>/weapons/*.json` under the given dump roots."""
    for root in roots:
        direct = os.path.join(root, "weapons")
        folder = direct if os.path.isdir(direct) else root
        if not os.path.isdir(folder):
            continue
        for fn in os.listdir(folder):
            if fn.lower().endswith(".json"):
                yield os.path.join(folder, fn)


def weapon_names_from_lists(zones):
    return {name for assets in zones.values() for (asset_type, name) in assets
            if asset_type == "weapon"}


def collect_defs(roots, zones):
    """{weapon name: def path}, preferring the source of the zone that lists the weapon."""
    owners = {}
    for zone, assets in zones.items():
        for asset_type, name in assets:
            if asset_type == "weapon":
                owners.setdefault(name, set()).add(zone.lower())
    best = {}
    for root in roots:
        zone_name = os.path.basename(os.path.normpath(root)).lower()
        for path in weapon_def_files([root]):
            name = os.path.splitext(os.path.basename(path))[0].lower()
            score = 1 if zone_name in owners.get(name, set()) else 0
            if name not in best or score > best[name][0]:
                best[name] = (score, path)
    return {name: path for name, (_score, path) in best.items()}


def lint_weapon_defs(defs, shipped, index, localize, overrides, materials, findings,
                     transient_models=None):
    """Refs of every weapon def we ship: models, icons, display-name key."""
    checked = 0
    for name, path in sorted(defs.items()):
        if shipped and name not in shipped:
            continue
        try:
            doc = json.load(open(path, "r", encoding="utf-8", errors="replace"))
        except Exception as exc:  # noqa: BLE001
            add(findings, "warn", "weapon", path, name, "def is not readable: %s" % exc)
            continue
        if not isinstance(doc, dict):
            continue
        checked += 1
        for field in WEAPON_MATERIAL_FIELDS:
            value = doc.get(field)
            if not isinstance(value, str) or not value or value.startswith("$"):
                continue
            zones = index.get(("material", value.lower()))
            if not zones:
                add(findings, "error", "weapon", "%s (%s)" % (path, field), value,
                    "material not in any loaded zone")
            elif materials:
                lint_material_images(value, materials, index, findings, path)
        for field in WEAPON_XMODEL_FIELDS:
            value = doc.get(field)
            names = value if isinstance(value, list) else [value]
            for entry in names:
                if not isinstance(entry, str) or not entry or entry.startswith("$"):
                    continue
                if transient_models and entry.lower() in transient_models:
                    continue
                if not index.get(("xmodel", entry.lower())):
                    streamed = doc.get("hasTransientModels") is True
                    add(findings, "warn" if streamed else "error", "weapon",
                        "%s (%s)" % (path, field), entry,
                        "xmodel not in any loaded zone" + (
                            " (hasTransientModels: the stock MWR transient provides it, "
                            "not in our transient list)" if streamed else ""))
        display = doc.get("szDisplayName")
        if isinstance(display, str) and "_" in display and KEY_RE.match(display):
            if display not in localize and display not in overrides:
                add(findings, "error", "weapon", "%s (szDisplayName)" % path, display,
                    "display-name key is not localized (HUD shows the raw key)")
    return checked


def material_files(roots):
    """{material name: json path} from the dump roots (materials/*.json)."""
    found = {}
    for root in roots:
        folder = os.path.join(root, "materials")
        if not os.path.isdir(folder):
            continue
        for fn in os.listdir(folder):
            if fn.lower().endswith(".json"):
                found.setdefault(os.path.splitext(fn)[0].lower(), os.path.join(folder, fn))
    return found


def lint_material_images(name, materials, index, findings, where):
    """A material whose texture is in no loaded zone renders as a checkerboard."""
    path = materials.get(name.lower())
    if not path:
        return
    try:
        doc = json.load(open(path, "r", encoding="utf-8", errors="replace"))
    except Exception:  # noqa: BLE001 - unreadable dump, the image check is skipped
        return
    table = doc.get("textureTable") or []
    if not isinstance(table, list):
        return
    for entry in table:
        if not isinstance(entry, dict):
            continue
        image = entry.get("image")
        if not isinstance(image, str) or not image or image.startswith("$"):
            continue
        if not index.get(("image", image.lower())):
            add(findings, "error", "asset", "%s (%s)" % (where, name), image,
                "material image not in any loaded zone (checkerboard)")


def lint_maps(maps_dir, index, localize, lua_root, findings):
    """Installed usermaps: MAP SELECT entry, loadscreen, `_vote` preview material."""
    if not maps_dir or not os.path.isdir(maps_dir):
        return 0
    lua_entries = {}
    for path in iter_source_files(lua_root, (".lua",)):
        try:
            text = open(path, "r", encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        for load_name, name, image in re.findall(
                r'loadName\s*=\s*"([^"]+)"\s*,\s*name\s*=\s*"([^"]*)"\s*,\s*'
                r'description\s*=\s*"[^"]*"\s*,\s*image\s*=\s*"([^"]*)"', text):
            lua_entries[load_name] = (name, image, path)
    installed = sorted(d for d in os.listdir(maps_dir) if os.path.isdir(os.path.join(maps_dir, d)))
    for load_name in installed:
        if load_name not in lua_entries:
            # MWR/MW2/MW3 maps have their own HMW tab metadata; only the AW tab is ours here.
            continue
        name, image, path = lua_entries[load_name]
        if image and not index.get(("material", image.lower())) \
                and not index.get(("image", image.lower())):
            add(findings, "error", "map", path, image,
                "MAP SELECT preview material of %s is in no loaded zone (checkerboard)" % load_name)
        vote = "preview_%s_vote" % load_name
        if not index.get(("material", vote.lower())) and not index.get(("image", vote.lower())):
            add(findings, "warn", "map", path, vote,
                "no `_vote` preview material for %s (vote screen checkerboard)" % load_name)
    return len(installed)


def write_lint_report(path, findings, stats):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    errors = [f for f in findings if f["sev"] == "error"]
    warnings = [f for f in findings if f["sev"] == "warn"]
    known = [f for f in findings if f["sev"] == "known"]
    allowed = [f for f in findings if f["sev"] == "allowed"]
    lines = ["# Reference lint (W0)", "",
             "Static check of every reference our content makes. Generated by",
             "`tools\\zone-check\\zone_check.py refs`; no game, no dump of the loaded zones.",
             "",
             "Severity: an **error** is a name nothing loaded defines (or a localized key nobody",
             "registers). A **warning** is incomplete evidence: H1/HMW's own localize assets and",
             "map zones are only partly dumped, and a compiled `&\"KEY\"` ref registered only in",
             "C++ is the AON-hint class (the frontend is covered, a HUD label by string index is not).",
             ""]
    lines.append("- load set: %d zone lists, %d asset names" % (stats["zones"], stats["assets"]))
    lines.append("- localize: %d keys (%s)" % (stats["keys"], stats["key_sources"]))
    lines.append("- content: %d GSC/Lua files, %d weapon defs checked, %d installed maps"
                 % (stats["files"], stats["weapons"], stats["maps"]))
    lines.append("- **%d error(s), %d known (baseline), %d warning(s), %d allowlisted**"
                 % (len(errors), len(known), len(warnings), len(allowed)))
    lines.append("")
    for title, items in (("errors", errors), ("known (baseline, to fix)", known),
                         ("warnings", warnings), ("allowlisted", allowed)):
        lines.append("## %s (%d)" % (title, len(items)))
        lines.append("")
        if not items:
            lines.append("none")
            lines.append("")
            continue
        by_kind = {}
        for item in items:
            by_kind.setdefault(item["kind"], []).append(item)
        for kind in sorted(by_kind):
            lines.append("### %s (%d)" % (kind, len(by_kind[kind])))
            lines.append("")
            for item in sorted(by_kind[kind], key=lambda f: (f["name"], f["where"])):
                lines.append("- `%s` at %s - %s" % (item["name"], item["where"], item["msg"]))
            lines.append("")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
        f.write("\n")


def load_referenced_assets(roots):
    """Asset names H1/HMW's own scripts precache or set: they exist in zones we do not index."""
    names = set()
    model_re = re.compile(r'\bsetmodel\s*\(\s*"([^"]+)"\s*\)', re.I)
    for path in iter_source_files(roots, (".gsc",)):
        try:
            text = open(path, "r", encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        for function, name in PRECACHE_RE.findall(text):
            names.add(name.lower())
        for name in model_re.findall(text):
            names.add(name.lower())
    return names


def load_referenced_keys(roots):
    keys = set()
    for path in iter_source_files(roots, (".gsc", ".lua")):
        try:
            text = open(path, "r", encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        for line in text.splitlines():
            line = line.split("//", 1)[0]
            for key in GSC_LOC_RE.findall(line) + GSC_ISTRING_RE.findall(line) + LUA_LOC_RE.findall(line):
                keys.add(key)
    return keys


def load_ref_allowlist(path):
    """{`type/name` or `name`} from `tools/zone-check/refs-allow.txt`."""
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


def load_ref_baseline(path):
    """{`kind/name` or `name`} from `tools/zone-check/refs-baseline.txt` (known, to fix)."""
    return load_ref_allowlist(path)


def apply_baseline(findings, baseline):
    """Mark a known error as `known` (listed, does not fail the check)."""
    if not baseline:
        return findings
    for item in findings:
        if item["sev"] != "error":
            continue
        name = item["name"].lower()
        reason = baseline.get("%s/%s" % (item["kind"], name)) or baseline.get(name)
        if reason:
            item["sev"] = "known"
            item["msg"] += " (known: %s)" % reason
    return findings


def apply_allowlist(findings, allow):
    """Downgrade an allowlisted finding to `allowed` (listed, not an error)."""
    if not allow:
        return findings
    for item in findings:
        name = item["name"].lower()
        kind = item["kind"]
        reason = allow.get("%s/%s" % (kind, name)) or allow.get(name)
        if reason and item["sev"] == "error":
            item["sev"] = "allowed"
            item["msg"] += " (allowlisted: %s)" % reason
    return findings


def load_transients(path):
    """Rows of `tools/zone/transients.csv`: ref, def, zone, view model, world model, mode."""
    rows = []
    if not path or not os.path.exists(path):
        return rows
    for raw in open(path, "r", encoding="utf-8"):
        body = raw.split("#", 1)[0].strip()
        if not body:
            continue
        parts = [p.strip() for p in body.split(",")]
        if len(parts) < 6 or not parts[0]:
            continue
        rows.append({"ref": parts[0], "def": parts[1], "zone": parts[2], "vm": parts[3],
                     "wm": parts[4], "mode": parts[5]})
    return rows


def lint_transients(rows, defs, index, zones, findings):
    """A def must name the models its transient row lists, and a built zone must have them.

    This is the F1/F4/F6 class: a def that points at another gun's model, a transient zone
    that was built from the wrong dump, or `hasTransientModels` not set (the models are then
    loaded resident and the gun draws nothing).
    """
    for row in rows:
        ref, name = row["ref"], row["def"]
        path = defs.get(name.lower())
        if not path:
            in_zone = bool(index.get(("weapon", name.lower())))
            add(findings, "warn" if in_zone else "error", "transient",
                "tools/zone/transients.csv", name,
                "no def dump for this row (def lives in a zone we did not dump)" if in_zone else
                "transient row for a weapon that exists in no loaded zone (remove the row)")
            continue
        try:
            doc = json.load(open(path, "r", encoding="utf-8", errors="replace"))
        except Exception:  # noqa: BLE001
            continue
        if not isinstance(doc, dict):
            continue
        gun = doc.get("gunModel")
        gun = gun[0] if isinstance(gun, list) and gun else gun
        world = doc.get("worldModel")
        world0 = world[0] if isinstance(world, list) and world else world
        # a model field may list `body|extra` (transients.py): the def names the first one
        vm0 = row["vm"].split("|")[0].strip()
        wm0 = row["wm"].split("|")[0].strip()
        if vm0 and isinstance(gun, str) and gun.lower() != vm0.lower():
            add(findings, "error", "transient", "%s (gunModel)" % path, name,
                "def gunModel is %s, transients.csv says %s (the wrong model is drawn)"
                % (gun, vm0))
        if wm0 and world0 and str(world0).lower() != wm0.lower():
            add(findings, "error", "transient", "%s (worldModel)" % path, name,
                "def worldModel is %s, transients.csv says %s" % (world0, wm0))
        if doc.get("hasTransientModels") is not True:
            add(findings, "error", "transient", path, name,
                "hasTransientModels is not set: the streamed models are never loaded")
        if row["mode"] != "build":
            continue
        for kind, model in (("vm", row["vm"]), ("wm", row["wm"])):
            if not model:
                continue
            zone_name = "mp_%s_%s_base_tr" % (kind, ref)
            if zone_name not in zones:
                add(findings, "error", "transient", path, model,
                    "transient zone %s is not in the load set (build it with transients.py)"
                    % zone_name)
            else:
                for one in model.split("|"):
                    one = one.strip()
                    if one and not index.get(("xmodel", one.lower())):
                        add(findings, "error", "transient", path, one,
                            "model is not in %s (zone built from the wrong dump?)" % zone_name)


def cmd_refs(args):
    zones = load_asset_index(args.load_set)
    index = flatten_index(zones)
    localize = load_localize(args.localize)
    overrides = load_override_keys(args.overrides_src)
    hmw_keys = load_referenced_keys(args.hmw_src)
    hmw_assets = load_referenced_assets(args.hmw_src)

    findings = []
    files = 0
    for path in iter_source_files(args.content, (".gsc", ".lua")):
        files += 1
        lint_strings(path, localize, overrides, hmw_keys, findings)
        if path.lower().endswith(".gsc"):
            lint_precaches(path, index, hmw_assets, findings)

    shipped = weapon_names_from_lists(zones)
    materials = material_files(args.weapons)
    rows = load_transients(args.transients)
    transient_models = {r["vm"].lower() for r in rows if r["vm"]} | {r["wm"].lower() for r in rows if r["wm"]}
    defs = collect_defs(args.weapons, zones)
    weapons = lint_weapon_defs(defs, shipped, index, localize, overrides, materials,
                               findings, transient_models)
    lint_transients(rows, defs, index, zones, findings)
    maps = lint_maps(args.maps, index, localize, args.content, findings)
    apply_allowlist(findings, load_ref_allowlist(args.allow))
    apply_baseline(findings, load_ref_baseline(args.baseline))

    errors = sum(1 for f in findings if f["sev"] == "error")
    stats = {
        "zones": len(zones),
        "assets": len(index),
        "keys": len(localize) + len(overrides),
        "key_sources": "%d localize dump(s), %d C++ override key(s), %d keys used by H1/HMW"
                       % (len(args.localize), len(overrides), len(hmw_keys)),
        "files": files,
        "weapons": weapons,
        "maps": maps,
    }
    write_lint_report(args.out, findings, stats)
    print("refs: %d zone lists, %d assets, %d localize keys, %d weapon defs, %d maps"
          % (len(zones), len(index), stats["keys"], weapons, maps))
    print("refs: %d error(s), %d known, %d warning(s) -> %s"
          % (errors, sum(1 for f in findings if f["sev"] == "known"),
             sum(1 for f in findings if f["sev"] == "warn"), args.out))
    for item in ([] if args.quiet else sorted(findings, key=lambda f: (f["sev"] != "error", f["kind"], f["name"]))[:40]):
        print("  %-7s %-8s %-46s %s" % (item["sev"], item["kind"], item["name"], item["where"]))
    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({"stats": stats, "findings": findings}, f, indent=1)
        print("report: %s" % args.json)
    return 1 if errors else 0


def main():
    argv = sys.argv[1:]
    # the refs load set is thousands of arguments; refs.ps1 writes them to a file so the Windows
    # 32K command line limit cannot cut the launch ("filename or extension is too long")
    if len(argv) >= 2 and argv[0] == "--args-file":
        with open(argv[1], encoding="utf-8-sig") as f:
            argv = [line.rstrip("\r\n") for line in f if line.strip()]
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

    p_refs = sub.add_parser("refs", help="lint the references our content makes (W0)")
    p_refs.add_argument("--load-set", action="append", default=[],
                        help="zone=asset list (an asset_listing zone file, a merged build CSV, a dump dir)")
    p_refs.add_argument("--localize", action="append", default=[],
                        help="localize.json or a localizedstrings dump dir")
    p_refs.add_argument("--content", action="append", default=[],
                        help="root of our GSC/Lua content (default: data\\mwx and data\\mods)")
    p_refs.add_argument("--weapons", action="append", default=[],
                        help="dump root(s) with weapons/*.json (and materials/*.json)")
    p_refs.add_argument("--maps", default="", help="the installed usermaps directory")
    p_refs.add_argument("--transients", default="",
                        help="tools/zone/transients.csv (streamed model consistency)")
    p_refs.add_argument("--overrides-src", action="append", default=[],
                        help="client source root for localized_strings::override keys")
    p_refs.add_argument("--hmw-src", action="append", default=[],
                        help="H1/HMW GSC source root (keys they use are not reported as missing)")
    p_refs.add_argument("--out", default=os.path.join(REPO_ROOT, "..", "hmw-workspace", "reports", "lint.md"))
    p_refs.add_argument("--json", help="write the findings as JSON here")
    p_refs.add_argument("--allow", default=os.path.join(os.path.dirname(__file__), "refs-allow.txt"),
                        help="allowlist: one `type/name  # reason` per line")
    p_refs.add_argument("--baseline", default=os.path.join(os.path.dirname(__file__), "refs-baseline.txt"),
                        help="known errors to fix later: one `type/name  # F item` per line")
    p_refs.add_argument("--quiet", action="store_true", help="only the summary line")
    p_refs.set_defaults(func=cmd_refs)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())

