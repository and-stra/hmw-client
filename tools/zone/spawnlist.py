#!/usr/bin/env python3
r"""Write/fix a map's <map>.d3dbsp.ents.spawnList.json for H1 (SIDE-FIX-3, 22 Dec 2026).

x64zt's h1 map_ents::parse_spawn_list reads the spawn list from that json (or the legacy
`.ents.spawnList`), and the engine turns it into level.spawnPoints. The iw5_h1 converter builds
the file itself (make_spawn_list from the entity string, `targetname` key); a port that goes
through another converter (iw6_h1 for the AW maps) or a plain dump has no such file and got one
from an ad-hoc script instead (`unknown` key). Both key forms are fine for the parser.

What is NOT fine is a classname H1 does not use. H1's gametype scripts ask for a fixed set
(maps\mp\gametypes\*.gsc: mp_tdm_spawn, mp_dom_spawn_allies_start, ...); anything else - AW's
mp_cha_spawn_*, MW3's mp_war_spawn/mp_koth_spawn/..., Plutonium's mp_dom_spawn_flag_* - is dead
data at best. This tool keeps the H1 set, renames the modes H1 has under another name (MW3 war ->
H1's twar), and drops the rest with a report.

    python spawnlist.py --check <file|dir> ...     # report only, exit 1 when it would change a file
    python spawnlist.py <file|dir> ...             # rewrite each list in place (or <ents>.spawnList.json)

Inputs are either an existing `*.ents.spawnList.json` (filtered in place) or a `.d3dbsp.ents`
entity string (parsed like the converter does).
"""
import json
import re
import sys
from pathlib import Path

# Every spawn classname an H1 gametype script uses: the union of the classnames in H1's own 56
# stock map spawn lists plus the ones the scripts build by concatenation (dom/hp/sab "mp_*_spawn_"
# + team + "_start"). Keep in sync with F:\\cod-gsc-source\\H1-GSC\\maps\\mp\\gametypes\\*.gsc.
KNOWN = {
    "mp_ball_spawn", "mp_ball_spawn_allies_start", "mp_ball_spawn_axis_start",
    "mp_ctf_spawn", "mp_ctf_spawn_allies", "mp_ctf_spawn_allies_start",
    "mp_ctf_spawn_axis", "mp_ctf_spawn_axis_start",
    "mp_dd_spawn_attacker", "mp_dd_spawn_attacker_a", "mp_dd_spawn_attacker_b",
    "mp_dd_spawn_attacker_start", "mp_dd_spawn_defender", "mp_dd_spawn_defender_a",
    "mp_dd_spawn_defender_b", "mp_dd_spawn_defender_start",
    "mp_dm_spawn",
    "mp_dom_spawn", "mp_dom_spawn_allies_start", "mp_dom_spawn_axis_start",
    "mp_hp_spawn", "mp_hp_spawn_allies_start", "mp_hp_spawn_axis_start",
    "mp_sab_spawn", "mp_sab_spawn_allies", "mp_sab_spawn_allies_start",
    "mp_sab_spawn_axis", "mp_sab_spawn_axis_start",
    "mp_sd_spawn_attacker", "mp_sd_spawn_defender",
    "mp_tdm_spawn", "mp_tdm_spawn_allies_start", "mp_tdm_spawn_axis_start",
    "mp_twar_spawn", "mp_twar_spawn_allies_start", "mp_twar_spawn_axis_start",
}

# A source game's name for a mode H1 has under another name. Only where the mode really is the
# same one (mwx's war runs H1's twar scripts, koth runs H1's hardpoint scripts).
ALIAS = {
    "mp_war_spawn": "mp_twar_spawn",
    "mp_war_spawn_allies_start": "mp_twar_spawn_allies_start",
    "mp_war_spawn_axis_start": "mp_twar_spawn_axis_start",
    "mp_koth_spawn": "mp_hp_spawn",
}

BLOCK = re.compile(r"\{([^{}]*)\}")
PAIR = re.compile(r'"([^"]+)"\s+"([^"]*)"')


def floats(value):
    parts = value.split()
    return [float(p) for p in parts[:3]] if len(parts) >= 3 else [0.0, 0.0, 0.0]


def from_ents(path):
    text = path.read_text(encoding="utf-8", errors="replace")
    spawns = []
    for match in BLOCK.finditer(text):
        keys = dict(PAIR.findall(match.group(1)))
        classname = keys.get("classname", "")
        if "mp_" not in classname or "_spawn" not in classname:
            continue
        spawns.append({
            "name": classname,
            "target": keys.get("target", ""),
            "script_noteworthy": keys.get("script_noteworthy", ""),
            "targetname": keys.get("targetname", ""),
            "origin": floats(keys.get("origin", "")),
            "angles": floats(keys.get("angles", "")),
        })
    return spawns


def from_json(path):
    data = json.loads(path.read_text(encoding="utf-8", errors="replace"))
    if not isinstance(data, list):
        raise SystemExit(f"{path}: not a spawn list (json {type(data).__name__})")
    spawns = []
    for entry in data:
        spawns.append({
            "name": str(entry.get("name", "")),
            "target": str(entry.get("target", "")),
            "script_noteworthy": str(entry.get("script_noteworthy", "")),
            # the converter writes "targetname"; the ad-hoc script wrote "unknown"
            "targetname": str(entry.get("targetname", entry.get("unknown", "")) or ""),
            "origin": [float(v) for v in (entry.get("origin") or [0.0, 0.0, 0.0])[:3]],
            "angles": [float(v) for v in (entry.get("angles") or [0.0, 0.0, 0.0])[:3]],
        })
    return spawns


def clean(spawns):
    kept, dropped, aliased = [], {}, {}
    for spawn in spawns:
        name = spawn["name"]
        target = ALIAS.get(name, name)
        if target not in KNOWN:
            dropped[name] = dropped.get(name, 0) + 1
            continue
        if target != name:
            aliased[name] = aliased.get(name, 0) + 1
            spawn = dict(spawn, name=target)
        kept.append(spawn)
    return kept, dropped, aliased


def process(path, check):
    is_json = path.name.endswith(".spawnList.json")
    spawns = from_json(path) if is_json else from_ents(path)
    kept, dropped, aliased = clean(spawns)
    out = path if is_json else path.with_name(path.name + ".spawnList.json")
    changed = kept != spawns
    print(f"{path.name}: {len(spawns)} -> {len(kept)} spawns")
    for name, count in sorted(aliased.items()):
        print(f"   renamed {name} x{count} -> {ALIAS[name]}")
    for name, count in sorted(dropped.items()):
        print(f"   dropped {name} x{count} (H1 has no such mode)")
    if not changed:
        return False
    if check:
        return True
    out.write_text(json.dumps(kept, indent=4), encoding="utf-8")
    print(f"   written {out}")
    return True


def main(argv):
    check = False
    paths = []
    for arg in argv:
        if arg == "--check":
            check = True
        else:
            paths.append(Path(arg))
    if not paths:
        print(__doc__)
        return 2
    changed = 0
    for path in paths:
        files = sorted(path.rglob("*.spawnList.json")) if path.is_dir() else [path]
        for file in files:
            changed += 1 if process(file, check) else 0
    if check and changed:
        print(f"{changed} list(s) need the H1 classname set")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
