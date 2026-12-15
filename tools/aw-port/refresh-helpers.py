"""Refresh the inlined helpers in the AW port map scripts (CLEAN-STATE B5, 15 Dec 2026).

aw-port\\port-map.ps1 writes each AW map script as: the map's own code, then data\\mwx\\scripts\\heli_path.gsc
and data\\mwx\\scripts\\mode_tags.gsc appended whole, then `// MWX: stub for ...` functions. A later fix to a
helper never reached the maps already ported: on 15 Dec 29 of 30 AW scripts (and every MW3 script but
mp_radar, see tools\\mw3-port\\gen-map-scripts.py) lacked L21's hp spawn selector, so every hp respawn went to
mp_global_intermission. The loose copy (data\\mwx\\maps\\mp\\<map>.gsc, mirrored to GAME\\mwx) wins over the zone
rawfile at load time, so refreshing it is enough; the zone copy refreshes with the next port-map build.

    python -I tools\\aw-port\\refresh-helpers.py            # dry run
    python -I tools\\aw-port\\refresh-helpers.py --write
"""
import argparse
import os

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LOOSE = os.path.join(REPO, "data", "mwx", "maps", "mp")
HELPERS = os.path.join(REPO, "data", "mwx", "scripts")
HELI = "// MWX: the H1 heli node set for AW maps"
TAGS = "// MWX: retag the AW mode entities"
STUB = "// MWX: stub for the AW fx/art scripts"


def helper(name):
    with open(os.path.join(HELPERS, name), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n").rstrip("\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    heli, tags = helper("heli_path.gsc"), helper("mode_tags.gsc")
    assert heli.startswith(HELI) and tags.startswith(TAGS), "helper headers changed - update the markers"
    changed = 0
    for name in sorted(os.listdir(LOOSE)):
        path = os.path.join(LOOSE, name)
        if not name.endswith(".gsc"):
            continue
        raw = open(path, "rb").read().decode("utf-8")
        crlf = "\r\n" in raw
        text = raw.replace("\r\n", "\n")
        if TAGS not in text:
            continue
        h, t = text.find(HELI), text.find(TAGS)
        if text.count(TAGS) != 1 or (h >= 0 and not h < t):
            raise SystemExit(f"{name}: unexpected layout (heli {h}, tags {t})")
        s = text.find("\n" + STUB, t)
        end = s + 1 if s >= 0 else len(text)
        tail = text[end:]
        # mp_spark carries mode_tags only (no heli block): refresh just that one
        head = text[:h] + heli + "\n\n" if h >= 0 else text[:t]
        new = head + tags + "\n" + ("\n" + tail if tail else "")
        if new != text:
            changed += 1
            print(("wrote " if args.write else "would update ") + name)
            if args.write:
                out = new.replace("\n", "\r\n") if crlf else new
                with open(path, "wb") as f:
                    f.write(out.encode("utf-8"))
    print(f"{changed} AW map script(s) {'updated' if args.write else 'to update'}")


if __name__ == "__main__":
    main()
