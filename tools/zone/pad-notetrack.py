"""Pad the notetrack maps of a dumped weapon JSON to the length x64-zt reads.

`weapondef.cpp` reads these arrays unconditionally with a fixed count, so a dump that wrote a
short list (a weapon without that map, e.g. `gamemode_ball`) makes the build die with
"type must be string, but is null". Empty entries mean the same as no map. Work copy only.

    notetrackSoundMap 36 x {Key, Value}
    notetrackRumbleMap 16 x {Key, Value}
    notetrackFXMap 16 x {Key, Tag, Value}
    notetrackHideTag 16 x {Key, Tag, Value}
    notetrackOverrides[i].notetrackSoundMap 36 x {Key, Value}

    python pad-notetrack.py <zone source dir>
"""
import glob
import json
import os
import sys

FIELDS = {
    "notetrackSoundMap": (36, {"Key": "", "Value": ""}),
    "notetrackRumbleMap": (16, {"Key": "", "Value": ""}),
    "notetrackFXMap": (16, {"Key": "", "Tag": "", "Value": ""}),
    "notetrackHideTag": (16, {"Key": "", "Tag": "", "Value": False}),
}


def pad(entries, count, fields):
    entries = entries if isinstance(entries, list) else []
    changed = False
    if len(entries) < count:
        entries = entries + [dict(fields) for _ in range(count - len(entries))]
        changed = True
    # repair entries whose fields have the wrong type (a previous padding pass wrote strings)
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        for key, value in fields.items():
            if key not in entry:
                entry[key] = value
                changed = True
            elif isinstance(value, bool) and not isinstance(entry[key], bool):
                entry[key] = value
                changed = True
            elif isinstance(value, str) and not isinstance(entry[key], str):
                entry[key] = value
                changed = True
    return entries, changed


def main(root):
    changed = 0
    for path in glob.glob(os.path.join(root, "weapons", "*.json")):
        try:
            data = json.load(open(path, encoding="utf-8"))
        except (ValueError, OSError):
            continue
        touched = False
        for key, (count, fields) in FIELDS.items():
            if key in data:
                data[key], hit = pad(data[key], count, fields)
                touched |= hit
        for override in data.get("notetrackOverrides") or []:
            if "notetrackSoundMap" in override:
                override["notetrackSoundMap"], hit = pad(override["notetrackSoundMap"], 36, FIELDS["notetrackSoundMap"][1])
                touched |= hit
        if touched:
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                json.dump(data, f, indent=1)
            changed += 1
            print("padded " + os.path.basename(path))
    print("padded %d weapon json(s) in %s" % (changed, root))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))

