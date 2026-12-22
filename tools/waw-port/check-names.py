"""Name checks for a renamed port (WAW-PILOT-1-9).

(a) the WaW map's old name must not survive as a map/script/compass reference in the H1 dump, the
    generated scripts or the arena block (comments are ignored - they name the WaW source);
(b) the port's new name must not collide with an installed usermap, an H1 zone or a script set in
    mwx's data\\mwx\\maps\\mp.

    python tools\\waw-port\\check-names.py --old mp_dome --new mp_waw_dome --dump <dir> \\
        --scripts <dir> --arena <file> [--game <GAME>] [--client <repo>]
"""
import argparse
import io
import os
import sys

TEXT_EXTENSIONS = (".csv", ".json", ".ents", ".gsc", ".arena", ".txt", ".log")


def scan_text_files(root, needle):
    hits = []
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            if not name.lower().endswith(TEXT_EXTENSIONS):
                continue
            path = os.path.join(dirpath, name)
            try:
                text = io.open(path, encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            for number, line in enumerate(text.splitlines(), 1):
                if needle not in line:
                    continue
                stripped = line.strip()
                if stripped.startswith("//") or stripped.startswith(";"):
                    continue
                hits.append("%s:%d: %s" % (os.path.relpath(path, root), number, stripped[:160]))
    return hits


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--old", required=True)
    ap.add_argument("--new", required=True)
    ap.add_argument("--dump")
    ap.add_argument("--scripts")
    ap.add_argument("--arena")
    ap.add_argument("--game", default=r"F:\games\Call of Duty Modern Warfare Remastered")
    ap.add_argument("--client", default=r"F:\hmw-client-waw")
    args = ap.parse_args()

    problems = []

    for label, root in (("dump", args.dump), ("scripts", args.scripts)):
        if not root or not os.path.isdir(root):
            continue
        hits = scan_text_files(root, args.old)
        if hits:
            problems.append("%s still references %s:\n    %s" % (label, args.old, "\n    ".join(hits[:8])))

    if args.arena and os.path.isfile(args.arena):
        hits = scan_text_files(os.path.dirname(args.arena), args.old)
        arena_hits = [h for h in hits if os.path.basename(args.arena) in h]
        if arena_hits:
            problems.append("arena still references %s: %s" % (args.old, "; ".join(arena_hits[:4])))

    collisions = []
    usermaps = os.path.join(args.game, "hmw-usermaps", args.new)
    if os.path.isdir(usermaps):
        collisions.append("usermap %s" % usermaps)
    for zone_dir in (os.path.join(args.game, "zone"), os.path.join(args.game, "mwx")):
        for name in (args.new + ".ff", args.new + "_load.ff"):
            if os.path.isfile(os.path.join(zone_dir, name)):
                collisions.append(os.path.join(zone_dir, name))
    data_maps = os.path.join(args.client, "data", "mwx", "maps", "mp")
    if os.path.isdir(data_maps):
        for name in os.listdir(data_maps):
            if name.startswith(args.new) and (name.endswith(".gsc") or name.endswith(".arena")):
                collisions.append(os.path.join(data_maps, name))
    if collisions:
        problems.append("%s collides with: %s" % (args.new, ", ".join(collisions[:8])))

    if problems:
        for problem in problems:
            print("FAIL " + problem)
        return 2
    print("%s: no %s references left, no collision" % (args.new, args.old))
    return 0


if __name__ == "__main__":
    sys.exit(main())
