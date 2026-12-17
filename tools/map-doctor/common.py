"""Shared helpers for the static map analyzers (tools\\map-doctor).

Everything here is read-only: it reads the game folder's `asset_listing`, the zonetool
dumps and the client log, never the game process, never a build. The point is to answer
"does every asset this map names exist in a zone that is loaded with it" from files.

Zone listings (`<game>\\asset_listing\\h1\\<zone>.zone`, or `zone_source\\<zone>.csv` for
zones we build) have one asset per line: `type,,name` (x64zt) or `type,name` (zone source).
The name is always the last comma field.
"""
import json
import os
import re
import sys

DEFAULT_GAME = r"F:\games\Call of Duty Modern Warfare Remastered"

# Zones the client loads with every map, as a fallback when the log cannot be read
# (src\client\component\patches.cpp + the engine's own startup list).
DEFAULT_ZONES = [
    "ui", "ui_mp", "techsets_ui_mp", "hmw_patch_ui_mp",
    "common", "common_mp", "techsets_common_mp", "hmw_patch_common_mp",
    "common_core_mp", "techsets_common_core_mp", "patch_common_core_mp",
    "common_bots_mp", "patch_common_bots_mp", "common_wet_mp", "patch_common_wet_mp",
    "code_post_gfx_mp", "hmw_patch_code_post_gfx_mp",
    "hmw_pre_gfx", "hmw_files", "hmw_post_gfx",
    "mwx_ui", "mwx_gameplay", "mwx_attachments", "mwx_mw2_rifles",
    "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_weapons", "mwx_factions",
]

# Per-run / per-map zones: not part of the startup set (the map's own zone is added
# per map by the caller).
_TRANSIENT = re.compile(
    r"^(imagefile\d+|eng_.*|mp_vm_.*|mp_wm_.*|mp_head_.*|mp_shirt_.*|.*_load|"
    r"mp_vlobby_room.*|transient_.*)$")

_LINE = re.compile(r"^\s*(\d+)\s+ms\s+(start|done)\s+(\S+)\s*$")


def game_dir(value=None):
    game = value or os.environ.get("HMW_GAME_DIR") or DEFAULT_GAME
    if not os.path.isdir(game):
        sys.exit("game folder not found: %s (pass --game)" % game)
    return game


def listing_path(game, zone):
    """Path of the asset list of `zone`, or None."""
    for path in (os.path.join(game, "asset_listing", "h1", zone + ".zone"),
                 os.path.join(game, "asset_listing", "h1", "english", zone + ".zone"),
                 os.path.join(game, "zone_source", zone + ".csv")):
        if os.path.isfile(path):
            return path
    return None


def read_listing(path):
    """[(type, name)] of an asset list; comments and blank lines skipped."""
    out = []
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            line = line.strip()
            if not line or line.startswith("//") or line.startswith("#"):
                continue
            parts = line.split(",")
            if len(parts) < 2:
                continue
            name = parts[-1].strip()
            kind = parts[0].strip()
            if name:
                out.append((kind, name))
    return out


def loaded_zones(game, zones_file=None):
    """The zones a match loads: --zones file, else the client log, else DEFAULT_ZONES."""
    if zones_file:
        with open(zones_file, encoding="utf-8", errors="replace") as handle:
            zones = [l.strip() for l in handle if l.strip() and not l.startswith("#")]
        return zones

    log = os.path.join(game, "mwx-logs", "load_times.log")
    maps = set()
    root = os.path.join(game, "hmw-usermaps")
    if os.path.isdir(root):
        maps = {d.lower() for d in os.listdir(root) if os.path.isdir(os.path.join(root, d))}
    found = []
    if os.path.isfile(log):
        with open(log, "rb") as handle:
            handle.seek(0, os.SEEK_END)
            size = handle.tell()
            handle.seek(max(0, size - (4 << 20)))
            text = handle.read().decode("utf-8", "replace")
        for line in text.splitlines()[-20000:]:
            match = _LINE.match(line)
            if match and match.group(2) == "start":
                zone = match.group(3)
                # a map zone of the last session is not part of the set every map loads
                if _TRANSIENT.match(zone) or zone.lower() in maps or zone in found:
                    continue
                found.append(zone)

    zones = found or list(DEFAULT_ZONES)
    for zone in DEFAULT_ZONES:
        if zone not in zones:
            zones.append(zone)
    return zones


def asset_sets(game, zones):
    """{type: set(names)} over the listings of `zones` (zones without a listing skipped).

    Names are stored lower case: the engine's asset lookups are case-insensitive, so a
    case-only difference is not a missing asset.
    """
    sets = {}
    for zone in zones:
        path = listing_path(game, zone)
        if not path:
            continue
        for kind, name in read_listing(path):
            sets.setdefault(kind, set()).add(name.lower())
    return sets


def add_zone(sets, game, zone):
    path = listing_path(game, zone)
    if not path:
        return None
    for kind, name in read_listing(path):
        sets.setdefault(kind, set()).add(name.lower())
    return path


def has(sets, kind, name):
    return name.lower() in sets.get(kind, ())


def has_any(sets, kinds, name):
    """True when `name` is an asset of any of `kinds` (tables name a column by its use,
    not by the asset type: gametypestable's `image` column holds material names)."""
    return any(has(sets, kind, name) for kind in kinds)


def global_names(game):
    """Every asset name in every zone listing of the install (for "does this exist at all").

    Built once per process; the 6-8k listings take a few seconds.
    """
    global _GLOBAL
    if _GLOBAL is not None:
        return _GLOBAL
    names = set()
    root = os.path.join(game, "asset_listing", "h1")
    if os.path.isdir(root):
        for entry in os.scandir(root):
            if not entry.name.endswith(".zone") or not entry.is_file():
                continue
            with open(entry.path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    line = line.strip()
                    if not line or line.startswith("//"):
                        continue
                    parts = line.split(",")
                    if len(parts) >= 2 and parts[-1].strip():
                        names.add(parts[-1].strip().lower())
    _GLOBAL = names
    return names


_GLOBAL = None



def usermaps(game):
    """Installed usermap folder names (the maps a match can actually load)."""
    root = os.path.join(game, "hmw-usermaps")
    if not os.path.isdir(root):
        return []
    return sorted(d for d in os.listdir(root) if os.path.isdir(os.path.join(root, d)))


def materials_dir(game, name):
    """Where this map's material JSONs are, if we have them."""
    for path in (os.path.join(game, "zonetool", name, "materials"),
                 os.path.join(game, "dump", name, "materials"),
                 os.path.join(game, "work", "dump", name, "materials")):
        if os.path.isdir(path):
            return path
    return None


def iter_materials(directory):
    for root, _dirs, files in os.walk(directory):
        for name in files:
            if name.lower().endswith(".json"):
                yield os.path.join(root, name)


def load_json(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


def ents_path(game, name):
    for path in (os.path.join(game, "dump", "assets", "maps", "mp", name + ".d3dbsp.ents"),
                 os.path.join(game, "zonetool", name, "maps", "mp", name + ".d3dbsp.ents"),
                 os.path.join(game, "dump", name, "maps", "mp", name + ".d3dbsp.ents")):
        if os.path.isfile(path):
            return path
    return None


_ENTITY = re.compile(r"\{([^{}]*)\}", re.S)
_KV = re.compile(r'"([^"]+)"\s+"([^"]*)"')


def read_ents(path):
    """[{key: value}] of an IW/H1 entity lump (plain text)."""
    with open(path, encoding="latin-1", errors="replace") as handle:
        text = handle.read()
    return [dict(_KV.findall(block)) for block in _ENTITY.findall(text)]


def write_tsv(path, rows, header):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\t".join(header) + "\n")
        for row in rows:
            handle.write("\t".join(str(c) for c in row) + "\n")
