#!/usr/bin/env python
"""stage-era - build one era zone in work\\guns\\bshadow and stage its reference closure.

The zone source lives in bshadow\\zonetool\\<zone> (staged files) and bshadow\\zone_source\\<zone>.csv
(the rows). x64zt buildzone is run with cwd=bshadow, so it reads those and writes
bshadow\\zone\\<zone>.ff/.pak. Every build warning `X "name" not found` is checked against the zones
that are loaded in the target era: a name an always-loaded zone defines stays a reference; anything
else is copied from the dumps (first dump that has it) and the build is repeated until the list is
empty or nothing more can be staged.

    python stage-era.py --zone mwx_mwr --loaded loaded-mwr.txt --dump <dump> [--dump ...] \
        [--add attachment,barrettscope ...]

--loaded is a text file with one zone name per line (the era's always-loaded zones).
"""
import argparse
import collections
import glob
import os
import re
import shutil
import subprocess
import sys

WORK = r"F:\hmw-workspace\work\guns"
SHADOW = os.path.join(WORK, "bshadow")
LISTING = r"F:\hmw-workspace\work\era-zones\game-content\asset_listing\h1"
X64ZT = os.path.join(SHADOW, "x64zt.exe")

# zonetool type -> (dump subdir, file suffixes)
TYPE = {
    "xmodel": ("xmodel", (".xmb",)),
    "xmodelsurfs": ("xsurface", (".xsb",)),
    "material": ("materials", (".json",)),
    "image": ("images", (".h1Image",)),
    "techset": ("techsets", (".techset",)),
    "sound": ("sounds", (".json",)),
    "fx": ("effects", (".fxe",)),
    "xanim": ("xanim", (".xab", ".cast")),
    "physcollmap": ("physcollmap", (".pc",)),
    "physpreset": ("physpreset", (".json",)),
    "weapon": ("weapons", (".json",)),
    "attachment": ("attachments", (".json",)),
    "tracer": ("tracer", (".json",)),
    "vehicle": ("vehicles", (".json",)),
    "localize": ("localizedstrings", ("",)),
    "rawfile": ("maps", ("",)),
    "loaded_sound": ("loaded_sound", ("",)),
}
WARN = re.compile(r'WARNING.*\]: (\w+) "([^"]+)" not found')


def read_rows(path):
    rows, seen = [], set()
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            line = line.strip()
            if line and not line.startswith("#") and line not in seen:
                seen.add(line)
                rows.append(line)
    return rows


def write_rows(path, rows):
    with open(path, "w", encoding="ascii", newline="\n") as fh:
        fh.write("\n".join(rows) + "\n")


def loaded_index(zones):
    """name -> zones that DEFINE it, for the given zone names only"""
    idx = collections.defaultdict(set)
    for zone in zones:
        path = os.path.join(LISTING, zone + ".zone")
        if not os.path.exists(path):
            continue
        for line in open(path, encoding="utf-8", errors="replace"):
            p = line.rstrip("\n").split(",")
            if len(p) == 2:
                idx[p[1]].add(zone)
    return idx


def stage(zone, atype, name, dumps):
    """copy the files of one asset from the first dump that has them; -> True when staged"""
    if atype not in TYPE:
        return False
    subdir, exts = TYPE[atype]
    dst_dir = os.path.join(SHADOW, "zonetool", zone, subdir)
    for dump in dumps:
        src_dir = os.path.join(dump, subdir)
        if not os.path.isdir(src_dir):
            continue
        # direct hit
        found = []
        for ext in exts:
            p = os.path.join(src_dir, name + ext)
            if os.path.isfile(p):
                found.append(p)
        if not found and atype == "image":
            for d in (src_dir, os.path.join(dump, "streamed_images")):
                found += glob.glob(os.path.join(d, name + ".h1Image"))
                found += glob.glob(os.path.join(d, name + "_stream*"))
        if atype == "image":
            # a streamed image whose pixels were not dumped is a ~150 B stub: staging it makes the
            # zone hold a streamed image with no stream data (verifyzone: "no stream files"), so it
            # stays a reference like in the zone built from the same dump before
            found = [p for p in found if not p.endswith(".h1Image") or os.path.getsize(p) >= 500]
        if not found and atype in ("loaded_sound", "localize", "rawfile"):
            p = os.path.join(src_dir, name)
            if os.path.isdir(p):
                found.append(p)
            elif os.path.isfile(p):
                found.append(p)
            elif atype == "loaded_sound":
                found += glob.glob(p + ".*")     # the audio file keeps its .wav/.flac suffix
        if not found:
            continue
        for p in found:
            rel = os.path.relpath(p, src_dir)
            if atype == "image" and p.endswith(".pixels"):
                rel = os.path.basename(p)
                dst = os.path.join(SHADOW, "zonetool", zone, "streamed_images", rel)
            else:
                dst = os.path.join(dst_dir, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if os.path.isdir(p):
                if not os.path.isdir(dst):
                    shutil.copytree(p, dst)
            else:
                shutil.copy2(p, dst)
        return True
    return False


def build(zone, log):
    with open(log, "w", encoding="utf-8", errors="replace") as fh:
        p = subprocess.run([X64ZT, "buildzone", zone], cwd=SHADOW, stdout=fh,
                           stderr=subprocess.STDOUT)
    return p.returncode


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--zone", required=True)
    ap.add_argument("--loaded", required=True)
    ap.add_argument("--dump", action="append", default=[])
    ap.add_argument("--add", action="append", default=[])
    ap.add_argument("--max-iter", type=int, default=8)
    ap.add_argument("--shadow", default=os.path.join(WORK, "bshadow"),
                    help="the game shadow x64zt builds in (zone_source/<zone>.csv, zonetool/<zone>, zone/)")
    a = ap.parse_args(argv)
    global SHADOW, X64ZT
    SHADOW = a.shadow
    X64ZT = os.path.join(SHADOW, "x64zt.exe")

    csv_path = os.path.join(SHADOW, "zone_source", a.zone + ".csv")
    rows = read_rows(csv_path)
    have = set(rows)

    for spec in a.add:
        atype, name = spec.split(",", 1)
        if spec in have:
            continue
        if stage(a.zone, atype, name, a.dump):
            rows.append(spec)
            have.add(spec)
            print("staged %s" % spec)
        else:
            print("NOT STAGED (no dump has it) %s" % spec)

    zones = [l.strip() for l in open(a.loaded, encoding="utf-8") if l.strip() and not l.startswith("#")]
    idx = loaded_index(zones)
    print("loaded index: %d names from %d zones" % (len(idx), len(zones)))
    write_rows(csv_path, rows)

    unresolved = set()
    for it in range(a.max_iter):
        log = os.path.join(WORK, "b-%s-%d.log" % (a.zone, it))
        rc = build(a.zone, log)
        want = set()
        for line in open(log, encoding="utf-8", errors="replace"):
            m = WARN.search(line)
            if m:
                want.add((m.group(1).lower(), m.group(2)))
        todo = [(t, n) for t, n in sorted(want) if n not in idx]
        print("iter %d: rc=%d warnings=%d not-in-a-loaded-zone=%d rows=%d"
              % (it, rc, len(want), len(todo), len(rows)))
        staged = 0
        for atype, name in todo:
            if atype == "localize":
                continue        # a localize ref resolves from the zone's own strings or the base
            if "%s,%s" % (atype, name) in have:
                continue
            if stage(a.zone, atype, name, a.dump):
                rows.append("%s,%s" % (atype, name))
                have.add("%s,%s" % (atype, name))
                staged += 1
            else:
                unresolved.add((atype, name))
        write_rows(csv_path, rows)
        if not staged:
            break

    ff = os.path.join(SHADOW, "zone", a.zone + ".ff")
    pak = os.path.join(SHADOW, "zone", a.zone + ".pak")
    print("\nrows: %d" % len(rows))
    for p in (ff, pak):
        print("%s %s" % (os.path.basename(p), os.path.getsize(p) if os.path.exists(p) else "MISSING"))
    if unresolved:
        print("\nunresolved (no dump, not in a loaded zone):")
        for atype, name in sorted(unresolved):
            print("  %-12s %s" % (atype, name))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
