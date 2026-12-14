"""Stage the HMW faction spawn/victory stings from MW3's localized_common_mp.

HMW's `mp/factiontable.csv` names `mp_spawn_<faction>` / `mp_victory_<faction>` for every
faction, but HMW never shipped the aliases (only the stock MWR ones exist). MW3 has them in
`localized_common_mp.ff` as `<prefix>_spawn_music` / `<prefix>_victory_music` with the audio
in `main\\iw_*.iwd` (`sound/music/bt_mp_spawn_XX.mp3`, `bt_mp_winning_XX.mp3`). The IW5
zonetool (AlterWare 0.0.1 DLL) dumps that zone; the prefix -> file mapping is read from the
dump. This script extracts the mp3s, converts them to flac and writes H1-format aliases named
like the faction table (mp_spawn_tf141 ...), into `<zones.dump>\\faction_stings`, which the
`faction_stings` part of repack.ps1 builds into mwx_gameplay.

Faction -> MW3 prefix (assumed, MW3's own factions): tf141 uk, rangers us, seals ns,
russian ru, opfor ab, militia ab, africa af, pmcmw3 pc, ic ic, delta us, gign fr.

    python tools\\zone\\stage-faction-stings.py
"""
import io
import json
import os
import shutil
import subprocess
import zipfile

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
_REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
_PATHS = os.path.join(os.path.dirname(_REPO), "hmw-workspace", "paths.json")


def _mw3_game():
    """paths.json games.mw3Game: the F: run root (its zone/main are junctions to the read-only
    source install). Nothing is ever written there by this script."""
    try:
        with io.open(_PATHS, encoding="utf-8-sig") as handle:
            game = (json.load(handle).get("games") or {}).get("mw3Game")
        if game:
            return game
    except (IOError, ValueError):
        pass
    return r"F:\games\mw3-run"


MW3 = _mw3_game()
DUMP = r"F:\hmw-workspace\work\dump"
OUT = os.path.join(DUMP, "faction_stings")
TMP = os.path.join(DUMP, "faction-stings-tmp")
TEMPLATE = os.path.join(GAME, "zonetool_paths", "common_mp", "sounds", "at_spawn_music.json")
ALIASES = os.path.join(MW3, "dump", "localized_common_mp", "sounds")

FACTIONS = {
    "tf141": "uk", "rangers": "us", "seals": "ns", "russian": "ru", "opfor": "ab",
    "militia": "ab", "africa": "af", "pmcmw3": "pc", "ic": "ic", "delta": "us", "gign": "fr",
}


def mw3_alias_map():
    """<prefix>_<spawn|victory>_music -> the sound file name from the IW5 dump."""
    result = {}
    if not os.path.isdir(ALIASES):
        return result
    for fn in os.listdir(ALIASES):
        if not fn.endswith("_music"):
            continue
        try:
            data = json.load(io.open(os.path.join(ALIASES, fn), encoding="utf-8-sig"))
        except ValueError:
            continue
        head = (data.get("head") or [{}])[0]
        sound = head.get("soundfile")
        if sound:
            result[fn] = sound
    return result


def extract_mp3(name):
    """name is like 'music/bt_mp_spawn_01.mp3' (the alias's soundfile)."""
    rel = "sound/" + name
    os.makedirs(TMP, exist_ok=True)
    target = os.path.join(TMP, os.path.basename(name))
    for iwd in sorted(os.listdir(os.path.join(MW3, "main"))):
        if not iwd.endswith(".iwd"):
            continue
        try:
            with zipfile.ZipFile(os.path.join(MW3, "main", iwd)) as archive:
                if rel in archive.namelist():
                    with archive.open(rel) as src, open(target, "wb") as dst:
                        shutil.copyfileobj(src, dst)
                    return target
        except zipfile.BadZipFile:
            continue
    return None


def main():
    aliases = mw3_alias_map()
    if not aliases:
        print("no IW5 alias dump (run: zonetool_iw5 dumpzone localized_common_mp)")
        return
    template = json.load(io.open(TEMPLATE, encoding="utf-8-sig"))
    head_template = template["head"][0]

    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(os.path.join(OUT, "sounds"), exist_ok=True)
    os.makedirs(os.path.join(OUT, "loaded_sound", "music"), exist_ok=True)
    manifest = set()
    converted = {}

    for faction, prefix in sorted(FACTIONS.items()):
        for kind, alias_kind in (("spawn", "spawn"), ("victory", "victory")):
            source = "%s_%s_music" % (prefix, alias_kind)
            if source not in aliases:
                print("skip (no MW3 alias):", source)
                continue
            sound = aliases[source]  # 'music/bt_mp_spawn_01.mp3'
            if sound not in converted:
                mp3 = extract_mp3(sound)
                if not mp3:
                    print("skip (no audio):", sound)
                    converted[sound] = None
                    continue
                flac = os.path.join(OUT, "loaded_sound", sound.replace(".mp3", ".flac"))
                os.makedirs(os.path.dirname(flac), exist_ok=True)
                p = subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", mp3,
                                    "-ar", "44100", "-ac", "2", "-c:a", "flac", flac],
                                   capture_output=True, text=True)
                if p.returncode != 0 or not os.path.isfile(flac):
                    print("ffmpeg failed:", sound, p.stderr.strip()[:120])
                    converted[sound] = None
                    continue
                converted[sound] = os.path.splitext(sound)[0]
                manifest.add("loaded_sound," + converted[sound])
            if not converted[sound]:
                continue

            alias_name = "mp_%s_%s" % (kind, faction)
            data = {
                "aliasName": alias_name,
                "count": 1,
                "head": [dict(head_template)],
                "contextList": None,
            }
            entry = data["head"][0]
            entry["aliasName"] = alias_name
            entry["soundfile"] = {"type": 1, "exists": True, "name": converted[sound]}
            io.open(os.path.join(OUT, "sounds", alias_name + ".json"), "w", encoding="utf-8",
                    newline="").write(json.dumps(data, indent=4) + "\n")
            manifest.add("sound," + alias_name)

    lines = ["// part \"faction_stings\" - HMW faction spawn/victory stings from MW3's localized_common_mp",
             "// staged by tools\\zone\\stage-faction-stings.py"]
    lines += sorted(manifest)
    io.open(os.path.join(OUT, "faction_stings.csv"), "w", encoding="utf-8", newline="").write(
        "\r\n".join(lines) + "\r\n")
    print("staged %d alias(es), %d audio file(s) into %s" %
          (len([m for m in manifest if m.startswith("sound,")]),
           len([m for m in manifest if m.startswith("loaded_sound,")]), OUT))


if __name__ == "__main__":
    main()
