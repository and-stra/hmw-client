"""Stage the WaW armies sound set: per-faction music, announcer lines and the voice table.

Source: the H1 dumps of the converted WaW localized zones (work\\waw-armies\\sound\\localized_mp_*):
every alias there carries its real parameters and, with the patched wawport, the streamed file name
of the audio in WaW's .iwd. The audio itself is extracted from D:'s .iwd files and converted to flac
44.1 kHz stereo (the format the MW3 faction stings already ship in).

Output (adds only, built by the `waw_armies_sound` part of tools\\zone\\repack.ps1):
  <out>\\sounds\\<alias>.json          H1 aliases (params from the H1 template alias of the same kind)
  <out>\\loaded_sound\\<rel>.flac      the audio
  <out>\\waw_armies_sound.csv         manifest (sound,<alias> / loaded_sound,<rel>)
  <out>\\voice-table.tsv              H1 event -> faction prefix alias -> WaW alias, per faction

Music alias names: waw_spawn_<ref>, waw_victory_<ref>, waw_defeat (the faction table's columns 8/9
name the first two; defeat is one shared alias in WaW).
Announcer alias names: <prefix>1mc_<event> with the faction prefix UW_/JW_/RW_/GW_ (H1 builds
`getteamvoiceprefix(team) + "1mc_" + game["dialog"][event]`, so only the table column changes).

    python tools\\zone\\stage-waw-armies-sound.py [--check]
"""
import io
import json
import os
import shutil
import subprocess
import sys
import zipfile

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
ROOT = r"F:\hmw-workspace\work\waw-armies"
DUMPS = [os.path.join(ROOT, "sound", "localized_mp_dome", "dump", "localized_mp_dome", "sounds"),
         os.path.join(ROOT, "sound", "localized_mp_makin", "dump", "localized_mp_makin", "sounds")]
WAW_MAIN = r"D:\Games\Call of Duty World at War\main"
OUT = r"F:\hmw-workspace\work\dump\waw_armies_sound"
TEMPLATES = os.path.join(GAME, "zonetool_paths", "common_mp", "sounds")
H1_LISTING = r"F:\hmw-workspace\work\waw\h1list\asset_listing\h1\common_mp.zone"

# ref (factionTable row) -> WaW voice prefix, WaW music suffix, H1 voice prefix, template prefix
FACTIONS = {
    "marines_waw": {"waw_voice": "US", "music": "usa", "prefix": "UW_", "template": "GL_"},
    "japanese": {"waw_voice": "JP", "music": "japanese", "prefix": "JW_", "template": "AB_"},
    "russian": {"waw_voice": "RU", "music": "soviet", "prefix": "RW_", "template": "RU_"},
    "german": {"waw_voice": "GE", "music": "german", "prefix": "GW_", "template": "AB_"},
}

MUSIC_TEMPLATE = {"spawn": "at_spawn_music.json", "victory": "at_victory_music.json",
                  "defeat": "mp_defeat.json"}
VOICE_TEMPLATE = "US_1mc_capture_obj.json"


def load_aliases():
    """alias -> (params json, [sound file names])."""
    aliases = {}
    for folder in DUMPS:
        if not os.path.isdir(folder):
            continue
        for fn in sorted(os.listdir(folder)):
            if not fn.endswith(".json"):
                continue
            try:
                data = json.load(io.open(os.path.join(folder, fn), encoding="utf-8-sig"))
            except ValueError:
                continue
            head = data.get("head") or []
            if not head:
                continue
            sounds = []
            for entry in head:
                sound = entry.get("soundfile") or {}
                name = sound.get("name")
                if sound.get("type") == 1 and sound.get("exists") and name:
                    sounds.append(name.replace("\\", "/"))
            aliases[data.get("aliasName") or fn[:-5]] = (data, sounds)
    return aliases


def iwd_index():
    """basename (lower case) -> (iwd path, entry name)."""
    index = {}
    for fn in sorted(os.listdir(WAW_MAIN)):
        if not fn.lower().endswith(".iwd"):
            continue
        path = os.path.join(WAW_MAIN, fn)
        try:
            with zipfile.ZipFile(path) as archive:
                for name in archive.namelist():
                    low = name.lower()
                    if low.endswith(".wav"):
                        index.setdefault(low, (path, name))
        except zipfile.BadZipFile:
            continue
    return index


def extract(index, sound):
    """sound is like 'voiceovers/mp/ge/GE_1mc_artillery_00' (no extension)."""
    entry = "sound/" + sound.lower() + ".wav"
    hit = index.get(entry)
    if not hit:
        return None
    path, name = hit
    tmp = os.path.join(ROOT, "tmp")
    os.makedirs(tmp, exist_ok=True)
    target = os.path.join(tmp, os.path.basename(name))
    with zipfile.ZipFile(path) as archive, archive.open(name) as src, open(target, "wb") as dst:
        shutil.copyfileobj(src, dst)
    return target


def convert(wav, rel, stats):
    flac = os.path.join(OUT, "loaded_sound", rel + ".flac")
    os.makedirs(os.path.dirname(flac), exist_ok=True)
    probe_src = subprocess.run(["ffprobe", "-v", "error", "-show_entries",
                                "stream=codec_name,sample_rate,channels,bits_per_raw_sample,duration",
                                "-of", "default=noprint_wrappers=1", wav],
                               capture_output=True, text=True)
    # keep WaW's own rate/channels (its ADPCM is 44.1 kHz stereo, some tracks 44091/44113 Hz):
    # a rate change would drift the length against the source (checked in audio-format.tsv)
    p = subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-c:a", "flac", flac],
                       capture_output=True, text=True)
    if p.returncode != 0 or not os.path.isfile(flac):
        return None
    probe = subprocess.run(["ffprobe", "-v", "error", "-show_entries",
                            "stream=sample_rate,channels,duration", "-of",
                            "default=noprint_wrappers=1", flac], capture_output=True, text=True)
    stats[rel] = "src[%s] -> flac[%s]" % (probe_src.stdout.replace("\n", " ").strip(),
                                          probe.stdout.replace("\n", " ").strip())
    return flac


def write_alias(name, template, sound_rel, manifest, stats, secondary=None, exists=True):
    data = json.loads(json.dumps(template))
    data["aliasName"] = name
    data["count"] = 1
    head = data["head"][0]
    head["aliasName"] = name
    head["secondaryAliasName"] = secondary
    head["chainAliasName"] = None
    head["soundfile"] = {"type": 1, "exists": exists, "name": sound_rel}
    data["head"] = [head]
    data["contextList"] = None
    path = os.path.join(OUT, "sounds", name + ".json")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    io.open(path, "w", encoding="utf-8", newline="").write(json.dumps(data, indent=4) + "\n")
    manifest.add("sound," + name)


def main():
    check_only = "--check" in sys.argv
    aliases = load_aliases()
    print("%d WaW aliases in the dumps" % len(aliases))
    index = iwd_index()
    print("%d .wav entries in the WaW .iwd files" % len(index))

    h1_events = []
    for line in io.open(H1_LISTING, encoding="utf-8", errors="replace"):
        if line.startswith("sound,US_1mc_"):
            h1_events.append(line.strip()[len("sound,US_1mc_"):])
    print("%d H1 announcer events" % len(h1_events))

    manifest = set()
    stats = {}
    table = ["event\tfaction\tH1 alias\tWaW alias\tstate"]
    problems = []
    missing_audio = []

    if not check_only:
        shutil.rmtree(OUT, ignore_errors=True)
        os.makedirs(os.path.join(OUT, "sounds"), exist_ok=True)

    def stage(name, template_file, waw_alias):
        """One H1 alias from a WaW alias: the template's params + the WaW audio."""
        source = aliases.get(waw_alias)
        if not source:
            return "no WaW alias"
        data, sounds = source
        if not sounds:
            return "no audio in the alias"
        if check_only:
            return "ok"
        template = json.load(io.open(os.path.join(TEMPLATES, template_file), encoding="utf-8-sig"))
        rel = sounds[0]
        if rel not in stats:
            wav = extract(index, rel)
            if not wav:
                missing_audio.append(rel)
                return "no audio file"
            if convert(wav, rel, stats) is None:
                missing_audio.append(rel)
                return "ffmpeg failed"
            manifest.add("loaded_sound," + rel)
        write_alias(name, template, rel, manifest, stats)
        return "ok"

    def stage_fallback(name, secondary):
        """An alias WaW has no line for: no own audio, plays the template faction's line as its
        secondary (an alias with a secondary and a null primary is the shape H1's own
        US_1mc_capture_obj.json has)."""
        if check_only:
            return
        template = json.load(io.open(os.path.join(TEMPLATES, VOICE_TEMPLATE), encoding="utf-8-sig"))
        write_alias(name, template, "null", manifest, stats, secondary=secondary, exists=False)

    # music: per faction spawn/victory, one shared defeat
    for ref, info in FACTIONS.items():
        for kind in ("spawn", "victory"):
            waw = "mp_%s_%s" % (kind, info["music"])
            state = stage("waw_%s_%s" % (kind, ref), MUSIC_TEMPLATE[kind], waw)
            table.append("%s\t%s\twaw_%s_%s\t%s\t%s" % (kind, ref, kind, ref, waw, state))
            if state != "ok":
                problems.append("music %s/%s: %s" % (ref, kind, state))
    state = stage("waw_defeat", MUSIC_TEMPLATE["defeat"], "mp_defeat")
    table.append("defeat\tall\twaw_defeat\tmp_defeat\t%s" % state)
    if state != "ok":
        problems.append("music defeat: %s" % state)

    # announcer: every H1 event, per faction, when WaW has the same event
    for event in h1_events:
        for ref, info in FACTIONS.items():
            waw = "%s_1mc_%s" % (info["waw_voice"], event)
            name = "%s1mc_%s" % (info["prefix"], event)
            if waw not in aliases:
                # WaW has no line for this H1 event: the alias exists and plays the template
                # faction's own line as its secondary (the reason is in the table)
                if not check_only:
                    stage_fallback(name, "%s1mc_%s" % (info["template"], event))
                table.append("%s\t%s\t%s\t-\tkeep the template's voice: secondary %s1mc_%s" %
                             (event, ref, name, info["template"], event))
                continue
            state = stage(name, VOICE_TEMPLATE, waw)
            table.append("%s\t%s\t%s\t%s\t%s" % (event, ref, name, waw, state))
            if state != "ok":
                problems.append("voice %s/%s: %s" % (ref, event, state))

    if not check_only:
        lines = ["// part \"waw_armies_sound\" - WaW armies: per-faction music + announcer lines",
                 "// staged by tools\\zone\\stage-waw-armies-sound.py"]
        lines += sorted(manifest)
        io.open(os.path.join(OUT, "waw_armies_sound.csv"), "w", encoding="utf-8",
                newline="").write("\r\n".join(lines) + "\r\n")
        io.open(os.path.join(OUT, "voice-table.tsv"), "w", encoding="utf-8",
                newline="").write("\n".join(table) + "\n")
        io.open(os.path.join(OUT, "audio-format.tsv"), "w", encoding="utf-8",
                newline="").write("sound\tflac probe\n" + "\n".join(
                    "%s\t%s" % (k, v) for k, v in sorted(stats.items())) + "\n")

    sounds = len([m for m in manifest if m.startswith("sound,")])
    audio = len([m for m in manifest if m.startswith("loaded_sound,")])
    kept = len([r for r in table if "keep the template" in r])
    print("staged %d aliases, %d audio files, %d events keep the template voice -> %s"
          % (sounds, audio, kept, OUT))
    if missing_audio:
        print("missing audio: %s" % ", ".join(sorted(set(missing_audio))[:8]))
    for problem in problems[:10]:
        print("  " + problem)
    return 0


if __name__ == "__main__":
    sys.exit(main())
