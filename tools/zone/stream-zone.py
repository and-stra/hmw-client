#!/usr/bin/env python
"""stream-zone - stream, dedupe and rebuild ONE of our zones, offline (STREAM, 25 Dec).

For a zone it does, in order, and stops at the first failure:

  1. source: hard-link the build source (GAME\\zonetool\\<zone> or a given tree) into
     work\\stream\\src\\<zone> - the game folder is never written; the dirs x64-zt or the
     padding step rewrite (weapons\\, attachments\\ JSON) are real copies.
  2. csv: copy the zone csv into the shadow and drop every row of plan-<zone>.tsv (kind
     `drop`): an asset that another, always-loaded-with-us zone keeps. Every dropped name
     is checked against that zone's asset listing - a name may move, never vanish.
  3. images: every resident image the streamer can take becomes
     streamed_images\\<name>.h1Image + _streamN.pixels (mk-streamed-image.py). What stays
     resident is listed with its reason (block > 4 MB, stub, no pixel data).
  4. build: x64zt buildzone in a shadow game folder (junctions to the real game).
  5. gates: fix-streams.py (drops the garbage stream-table entries), zone-verify.py
     (block table, stream table, D3D11 rules of every resident image), name diff against
     the installed zone.
  6. numbers: resident MB before/after, .ff, .pak, sha256, streams, per-image table.

    python stream-zone.py --zone mwx_attachments [--source DIR] [--csv FILE] [--no-dedupe]
"""
import argparse
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = HERE
REPO = os.path.dirname(os.path.dirname(HERE))
GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = os.environ.get("MWX_STREAM_WORK") or r"F:\hmw-workspace\work\stream"
OUT = os.path.join(WORK, "out")
SHADOW = os.path.join(WORK, "game")
PY = r"F:\hmw-workspace\tools\python\python.exe"
sys.path.insert(0, TOOLS)
import importlib.util


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, os.path.join(TOOLS, filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def log(msg):
    print("[%s] %s" % (time.strftime("%H:%M:%S"), msg), flush=True)


def ensure_shadow():
    os.makedirs(os.path.join(SHADOW, "zone"), exist_ok=True)
    os.makedirs(os.path.join(SHADOW, "dump"), exist_ok=True)
    os.makedirs(os.path.join(SHADOW, "zonetool"), exist_ok=True)
    os.makedirs(os.path.join(SHADOW, "zone_source"), exist_ok=True)
    skip = {"zone", "dump", "zonetool", "zone_source", "usermaps", "hmw-usermaps"}
    for name in os.listdir(GAME):
        src = os.path.join(GAME, name)
        dst = os.path.join(SHADOW, name)
        if os.path.exists(dst):
            continue
        if os.path.isdir(src):
            if name in skip:
                continue
            subprocess.run(["cmd", "/c", "mklink", "/J", dst, src], capture_output=True)
        else:
            subprocess.run(["cmd", "/c", "mklink", "/H", dst, src], capture_output=True)


def link_tree(src, dst):
    """hard-link copy: same bytes on disk, no copy time; a rename in the copy never
    touches the original (the original keeps its own directory entry)."""
    os.makedirs(dst, exist_ok=True)
    for name in os.listdir(src):
        s, d = os.path.join(src, name), os.path.join(dst, name)
        if os.path.isdir(s):
            link_tree(s, d)
            continue
        try:
            os.link(s, d)
        except OSError:
            shutil.copy2(s, d)


def real_copy(src, dst):
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst)


def break_links(root):
    """replace every hard link under root with a private copy (the build may rewrite it)"""
    for dirpath, _dirs, files in os.walk(root):
        for f in files:
            p = os.path.join(dirpath, f)
            tmp = p + ".unlink"
            shutil.copy2(p, tmp)
            os.replace(tmp, p)


# zonetool source layout -> asset type (same mapping as work\era-split\zonelib.py)
TYPE_DIRS = {
    "materials": "material", "techsets": "techset", "dumped_techsets": "techset",
    "images": "image", "streamed_images": "image",
    "xmodel": "xmodel", "xanim": "xanim", "xsurface": "xmodelsurfs",
    "weapons": "weapon", "attachments": "attachment", "effects": "fx",
    "physcollmap": "physcollmap", "physpreset": "physpreset",
    "localizedstrings": "localize", "sounds": "sound", "loaded_sound": "loaded_sound",
    "lpfcurve": "lpfcurve", "sndcurve": "sndcurve", "sndcontext": "sndcontext",
    "reverbsendcurve": "reverbsendcurve", "tracer": "tracer", "vehicles": "vehicle",
    "rumble": "rumble", "transient": "rawfile", "maps": "rawfile", "vision": "rawfile",
    "override": "rawfile", "_replaced": "rawfile",
}
EXT_SUFFIXES = (".h1Image", ".techset.json", ".techset", ".hlsl.cso", ".json", ".xsb",
                ".xmb", ".xab", ".wav", ".flac", ".fxe", ".txt", ".cast", ".pc", ".pp",
                ".asslist", ".vision", ".csv")
SKIP_DIRS = {"_resident"}


def asset_of(rel):
    parts = rel.replace("/", "\\").split("\\")
    if len(parts) < 2:
        return None
    atype = TYPE_DIRS.get(parts[0].lower())
    if not atype:
        return None
    name = "/".join(parts[1:])
    for suffix in EXT_SUFFIXES:
        if name.endswith(suffix):
            name = name[: -len(suffix)]
            break
    return atype, name


def remove_assets(src, dropped):
    """a dropped asset must leave the zone for real: x64-zt re-adds a referenced asset whose
    file is still in the source tree, so the file goes too (the copy only - the game folder
    keeps its own). It stays in the zone that keeps it (checked against that zone's list)."""
    wanted = {(t, n) for t, n, _keep in dropped}
    removed = 0
    for dirpath, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for f in files:
            rel = os.path.relpath(os.path.join(dirpath, f), src)
            a = asset_of(rel)
            if a and a in wanted:
                os.remove(os.path.join(dirpath, f))
                removed += 1
    return removed


def zone_rows(path):
    rows = []
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.rstrip("\r\n")
        if not line or line.startswith("//"):
            continue
        p = line.split(",")
        rows.append(p)
    return rows


def apply_drops(csv_in, csv_out, zone, plan_path):
    rows = zone_rows(csv_in)
    drop = {}
    if plan_path and os.path.exists(plan_path):
        for line in open(plan_path, encoding="utf-8"):
            p = line.rstrip("\n").split("\t")
            if len(p) >= 7 and p[0] == "drop":
                drop[p[4]] = p[2]
    kept, dropped = [], []
    for p in rows:
        name = p[1] if len(p) > 1 and p[1] else (p[2] if len(p) > 2 else "")
        if len(p) >= 2 and p[1] and name in drop:          # a defined row only
            dropped.append((p[0], name, drop[name]))
            continue
        kept.append(p)
    with open(csv_out, "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(",".join(p) for p in kept) + "\n")
    return len(kept), dropped


def listing(zone):
    path = os.path.join(GAME, "asset_listing", "h1", zone + ".zone")
    out = set()
    if not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\n").split(",")
        if len(p) == 2 and p[1]:
            out.add(p[1])
    return out


def strings_of(ff):
    """every NUL-terminated string of the zone data - the offline stand-in for a name index"""
    data = open(ff, "rb").read()
    ctype = data[0x0D]
    streams = struct.unpack_from("<I", data, 0x18)[0]
    blob = data[0x1C + streams * 24 + 16:]
    raw = zlib.decompress(blob) if ctype == 1 else blob
    return set(raw.split(b"\x00"))


def zone_names(zone):
    """the installed zone's own asset list (GAME\\asset_listing\\h1\\<zone>.zone)"""
    path = os.path.join(GAME, "asset_listing", "h1", zone + ".zone")
    out = set()
    if not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\n").split(",")
        if len(p) == 2 and p[1]:
            out.add(p[1])
    return out


NAME_LIKE = __import__("re").compile(rb"[A-Za-z0-9_$][A-Za-z0-9_$./~-]{4,}$")


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--zone", required=True)
    ap.add_argument("--source", default="")
    ap.add_argument("--csv", default="")
    ap.add_argument("--plan", default="")
    ap.add_argument("--no-dedupe", action="store_true")
    ap.add_argument("--keep-source", action="store_true")
    ap.add_argument("--skip-stream", action="store_true")
    args = ap.parse_args(argv)
    zone = args.zone
    source = args.source or os.path.join(GAME, "zonetool", zone)
    csv_in = args.csv or os.path.join(GAME, "zone_source", zone + ".csv")
    plan = "" if args.no_dedupe else (args.plan or os.path.join(OUT, "plan-%s.tsv" % zone))
    src = os.path.join(WORK, "src", zone)
    os.makedirs(OUT, exist_ok=True)
    ensure_shadow()

    log("%s: source %s" % (zone, source))
    if os.path.isdir(src):
        shutil.rmtree(src)
    link_tree(source, src)
    for d in ("weapons", "attachments", "override"):
        p = os.path.join(src, d)
        if os.path.isdir(p):
            break_links(p)
    subprocess.run([PY, os.path.join(TOOLS, "pad-notetrack.py"), src], capture_output=True)

    log("%s: csv" % zone)
    shadow_csv = os.path.join(SHADOW, "zone_source", zone + ".csv")
    kept, dropped = apply_drops(csv_in, shadow_csv, zone, plan)
    # every dropped name must still be defined by the zone that keeps it
    lost = []
    for atype, name, keeper in dropped:
        if name not in listing(keeper):
            lost.append((atype, name, keeper))
    log("%s: csv rows %d, dropped %d, keeper-check %s" % (
        zone, kept, len(dropped), "FAIL %d" % len(lost) if lost else "ok"))
    removed = remove_assets(src, dropped)
    log("%s: removed %d source files of the dropped assets" % (zone, removed))

    if not args.skip_stream:
        log("%s: stream images" % zone)
        res = subprocess.run([PY, os.path.join(TOOLS, "mk-streamed-image.py"), "--zone", zone,
                              "--source", src, "--write", src, "--move-resident",
                              os.path.join(src, "_resident")], capture_output=True, text=True)
        open(os.path.join(WORK, "logs", "%s-stream.txt" % zone), "w", encoding="utf-8",
             newline="\n").write(res.stdout + res.stderr)
        log("%s: %s" % (zone, res.stdout.strip().splitlines()[-1]))

    log("%s: build" % zone)
    for name in os.listdir(os.path.join(SHADOW, "zonetool")):
        subprocess.run(["cmd", "/c", "rmdir", os.path.join(SHADOW, "zonetool", name)],
                       capture_output=True)
    subprocess.run(["cmd", "/c", "mklink", "/J", os.path.join(SHADOW, "zonetool", zone), src],
                   capture_output=True)
    blog = os.path.join(WORK, "logs", "%s-build.log" % zone)
    with open(blog, "w", encoding="utf-8", errors="replace") as f:
        p = subprocess.run([os.path.join(SHADOW, "x64zt.exe"), "-game", "h1", "-path", SHADOW,
                            "buildzone", zone], cwd=SHADOW, stdout=f, stderr=subprocess.STDOUT)
    ff_new = os.path.join(SHADOW, "zone", zone + ".ff")
    if not os.path.exists(ff_new):
        log("%s: BUILD FAILED (see %s)" % (zone, blog))
        return 2
    errors = sum(1 for line in open(blog, encoding="utf-8", errors="replace")
                 if "error:" in line.lower() or "fatal" in line.lower())
    out_ff = os.path.join(OUT, zone + ".ff")
    out_pak = os.path.join(OUT, zone + ".pak")
    shutil.copy2(ff_new, out_ff)
    pak_new = os.path.join(SHADOW, "zone", zone + ".pak")
    if os.path.exists(out_pak):
        os.remove(out_pak)
    if os.path.exists(pak_new):
        shutil.copy2(pak_new, out_pak)

    log("%s: fix-streams" % zone)
    fixed = out_ff + ".fixed"
    res = subprocess.run([PY, os.path.join(TOOLS, "fix-streams.py"), "--ff", out_ff,
                          "--out", fixed], capture_output=True, text=True)
    log("%s: %s" % (zone, " / ".join(l.strip() for l in res.stdout.strip().splitlines())))
    if os.path.exists(fixed):
        os.replace(fixed, out_ff)
    for junk in (out_ff + ".orig-streams",):
        if os.path.exists(junk):
            os.remove(junk)
    log("%s: verify" % zone)
    res = subprocess.run([PY, os.path.join(TOOLS, "zone-verify.py"), "--ff", out_ff,
                          "--source", src, "--json", os.path.join(OUT, zone + ".verify.json")],
                         capture_output=True, text=True)
    verify = json.loads(res.stdout) if res.stdout.strip().startswith("{") else {}
    log("%s: verify %s" % (zone, "pass" if verify.get("pass") else verify.get("problems")))

    log("%s: diff" % zone)
    old_ff = os.path.join(GAME, "mwx", "zone", zone + ".ff")
    diff_lines = []
    added = []
    gone = []
    if os.path.exists(old_ff):
        res = subprocess.run([PY, os.path.join(HERE, "diff-names.py"), "--zone", zone,
                              "--ff", out_ff], capture_output=True, text=True)
        log("%s: %s" % (zone, res.stdout.strip()))
        if os.path.exists(os.path.join(OUT, zone + ".diff.txt")):
            diff_lines = open(os.path.join(OUT, zone + ".diff.txt"), encoding="utf-8").readlines()
        gone = [l for l in diff_lines if l.startswith("moved\t") or l.startswith("unexplained\t")]
        added = [l for l in diff_lines if l.startswith("added\t")]

    hdr = load("ffhdr", "ffhdr.py")
    before = hdr.resident(old_ff) if os.path.exists(old_ff) else 0
    after = hdr.resident(out_ff)
    pak_before = os.path.getsize(old_ff.replace(".ff", ".pak")) if os.path.exists(
        old_ff.replace(".ff", ".pak")) else 0
    row = {
        "zone": zone, "resident_before": before, "resident_after": after,
        "ff_before": os.path.getsize(old_ff) if os.path.exists(old_ff) else 0,
        "ff_after": os.path.getsize(out_ff),
        "pak_before": pak_before,
        "pak_after": os.path.getsize(out_pak) if os.path.exists(out_pak) else 0,
        "sha256_ff": sha256(out_ff),
        "sha256_pak": sha256(out_pak) if os.path.exists(out_pak) else "",
        "streams": hdr.header(out_ff)["streams"],
        "dropped": len(dropped), "dropped_lost": len(lost),
        "build_errors": errors, "verify": verify.get("pass"),
        "blocks": verify.get("blocks", {}).get("blocks"),
        "names_gone": len(gone), "names_new": len(added),
    }
    open(os.path.join(OUT, zone + ".json"), "w", encoding="utf-8", newline="\n").write(
        json.dumps(row, indent=1))
    with open(os.path.join(OUT, "results.tsv"), "a", encoding="utf-8", newline="\n") as f:
        if f.tell() == 0:
            f.write("zone\tresident_before\tresident_after\tff_before\tff_after\tpak_before\t"
                    "pak_after\tstreams\tsha256_ff\tsha256_pak\tdropped\tbuild_errors\tverify\n")
        f.write("%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%s\t%d\t%d\t%s\n" % (
            zone, before, after, row["ff_before"], row["ff_after"], row["pak_before"],
            row["pak_after"], row["streams"], row["sha256_ff"][:16],
            row["sha256_pak"][:16], len(dropped), errors, row["verify"]))
    log("%s: resident %.1f -> %.1f MB, .ff %.1f MB, .pak %.1f MB, streams %d" % (
        zone, before / 1e6, after / 1e6, row["ff_after"] / 1e6,
        row["pak_after"] / 1e6, row["streams"]))
    if not args.keep_source:
        shutil.rmtree(src, ignore_errors=True)
        for p in (ff_new, pak_new):
            if os.path.exists(p):
                os.remove(p)
    return 0 if (row["verify"] and not lost) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
