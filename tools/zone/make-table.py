#!/usr/bin/env python
"""make-table - the STREAM result table, the install list and the sha256 sums (STREAM).

Reads out\\<zone>.json (numbers of the build), out\\<zone>.diff.txt (the name diff) and
out\\images-<zone>.tsv (per-image state) and writes:
  out\\stream-table.md   one row per zone: resident before/after, .ff, .pak, streams, sha256,
                         name diff, images
  out\\SHA256SUMS.txt    sha256 of every .ff/.pak in out\\
  out\\install.txt       what to copy where, in order
"""
import glob
import hashlib
import json
import os
import sys

OUT = os.path.join(os.environ.get("MWX_STREAM_WORK") or r"F:\hmw-workspace\work\stream", "out")
ZONES = ["mwx_attachments", "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_mw2_rifles",
         "mwx_weapons", "mwx_gameplay", "mwx_ui", "mwx_mwr"]
GAME_ZONE = r"F:\games\Call of Duty Modern Warfare Remastered\mwx\zone"


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def diff_counts(zone):
    """moved / elsewhere / LOST from out\\name-check.txt (verify-all.py)"""
    path = os.path.join(OUT, "name-check.txt")
    if not os.path.exists(path):
        return (0, 0, 0)
    for line in open(path, encoding="utf-8"):
        p = line.split()
        if p and p[0] == zone and len(p) >= 6 and p[1].isdigit():
            return (int(p[3]), int(p[4]), int(p[5]))
    return (0, 0, 0)


def images(zone):
    path = os.path.join(OUT, "images-%s.json" % zone)
    if not os.path.exists(path):
        return "-"
    d = json.load(open(path, encoding="utf-8"))
    return "%d streamed (%.0f MB) / %d kept resident (%.0f MB) / %d stub" % (
        d["streamed"], d["streamed_mb"], d["kept"], d["kept_mb"], d["stubs"])


def main():
    rows = []
    sums = []
    tot = {"rb": 0, "ra": 0, "fb": 0, "fa": 0, "pb": 0, "pa": 0}
    for zone in ZONES:
        js = os.path.join(OUT, zone + ".json")
        if not os.path.exists(js):
            continue
        d = json.load(open(js, encoding="utf-8"))
        ff = os.path.join(OUT, zone + ".ff")
        pak = os.path.join(OUT, zone + ".pak")
        sff = sha256(ff)
        spak = sha256(pak) if os.path.exists(pak) else ""
        sums.append("%s  %s" % (sff, os.path.basename(ff)))
        if spak:
            sums.append("%s  %s" % (spak, os.path.basename(pak)))
        moved, kept, lost = diff_counts(zone)
        rows.append((zone, d, sff, spak, moved, kept, lost))
        tot["rb"] += d["resident_before"]
        tot["ra"] += d["resident_after"]
        tot["fb"] += d["ff_before"]
        tot["fa"] += d["ff_after"]
        tot["pb"] += d["pak_before"]
        tot["pa"] += d["pak_after"]
    lines = ["# STREAM - the eight zones, streamed and deduped offline (25 Dec 2026)", "",
             "resident = uncompressed zone data the game commits when the zone loads (ffhdr.py).",
             "`kept` = installed .pak next to the zone; the new .pak is the same folder.", "",
             "| zone | resident before | resident after | delta | .ff before | .ff after | "
             ".pak before | .pak after | streams | verify |",
             "|---|---|---|---|---|---|---|---|---|---|"]
    for zone, d, sff, spak, moved, kept, lost in rows:
        lines.append("| `%s` | %.1f MB | %.1f MB | %+.1f MB | %.1f MB | %.1f MB | %.1f MB | "
                     "%.1f MB | %d | %s |" % (
                         zone, d["resident_before"] / 1e6, d["resident_after"] / 1e6,
                         (d["resident_after"] - d["resident_before"]) / 1e6,
                         d["ff_before"] / 1e6, d["ff_after"] / 1e6,
                         d["pak_before"] / 1e6, d["pak_after"] / 1e6, d["streams"],
                         "pass" if d["verify"] else "FAIL"))
    lines.append("| **total** | **%.1f MB** | **%.1f MB** | **%+.1f MB** | %.1f MB | %.1f MB | "
                 "%.1f MB | %.1f MB | | |" % (
                     tot["rb"] / 1e6, tot["ra"] / 1e6, (tot["ra"] - tot["rb"]) / 1e6,
                     tot["fb"] / 1e6, tot["fa"] / 1e6, tot["pb"] / 1e6, tot["pa"] / 1e6))
    lines += ["", "## name diff (asset list of the installed zone vs the new zone)", "",
              "| zone | moved (dedupe, keeper has it) | elsewhere (stock/map/another zone) | "
              "LOST | images |", "|---|---|---|---|---|"]
    for zone, d, sff, spak, moved, kept, lost in rows:
        lines.append("| `%s` | %d | %d | %d | %s |" % (zone, moved, kept, lost,
                                                         images(zone)))
    lines += ["", "## sha256", "", "```"] + sums + ["```", "",
              "## the names that are not in the new zone", "",
              "- `mwx_attachments` 2: `scope_overlay_m14_night_512#0` / `_1024#0` - engine-side",
              "  variant names of an image whose material and images are in the zone.",
              "- `mwx_mw2_smg_lmg_sniper` / `_secondaries` / `_rifles` 1+1+4: techset pass strings",
              "  (`pp.fcc0.ft0t0...`), not asset names.",
              "- `mwx_gameplay` 6: `phy_weapon_container_plastic1-4`, `physics_weapon_container_default`",
              "  (defined by stock `common_mp`), `2d_s1` (a techset directory string).",
              "- `mwx_weapons` 353: 342 are still defined by another zone of ours; the other 11",
              "  (camo/fx/physics sound names) by stock `common`/`common_mp` and the map zones.",
              "  Nothing references them in the new build (the build log has no such warning), and",
              "  none of the eleven names occurs in the GSC archive on this PC (F:\\cod-gsc-source).",
              "- `mwx_mwr` 1: `Uw_QD1A`, a binary token of the old .ff (no asset list exists for",
              "  mwx_mwr; the fallback reads the old zone's strings).",
              "", "Per-zone detail: `plan-<zone>.tsv` (every move and why), `<zone>.diff.txt`",
              "(every moved/unexplained name), `images-<zone>.tsv` (every image, its state and",
              "the late-loading risk), `<zone>.json` (the numbers above).", ""]
    open(os.path.join(OUT, "stream-table.md"), "w", encoding="utf-8", newline="\n").write(
        "\n".join(lines))
    open(os.path.join(OUT, "SHA256SUMS.txt"), "w", encoding="utf-8", newline="\n").write(
        "\n".join(sums) + "\n")
    inst = ["STREAM install list (Claude: these are the only files to copy; nothing was",
            "installed and the game folder was not written by this task).", "",
            "1. back up what is replaced (or let the move to F:\\archive do it):",
            "   mwx_attachments.ff/.pak, mwx_mw2_smg_lmg_sniper.ff/.pak,",
            "   mwx_mw2_secondaries.ff/.pak, mwx_mw2_rifles.ff/.pak, mwx_weapons.ff/.pak,",
            "   mwx_gameplay.ff/.pak, mwx_ui.ff, mwx_mwr.ff/.pak",
            "2. copy out\\<zone>.ff and out\\<zone>.pak (8 zones, 16 files) into GAME\\mwx\\zone\\.",
            "   The .ff and the .pak of one zone must come from this set together (sha256 in",
            "   SHA256SUMS.txt). mwx_ui gains a .pak it did not have; the other seven replace",
            "   theirs. Do not leave an old .pak next to a new .ff: the stream table points",
            "   into the .pak by offset.",
            "3. the source trees must be converted too, or the next repack.ps1 rebuild makes the",
            "   zone resident again. For each zone:",
            "     python tools\\zone\\mk-streamed-image.py --zone <zone> --write GAME\\zonetool\\<zone>",
            "                       --move-resident GAME\\zonetool\\<zone>\\_resident",
            "   ui: source is work\\era-zones\\c5b\\src6 (+ its csv in game-content\\zone_source);",
            "   mwr: source is work\\guns\\bshadow\\zonetool\\mwx_mwr.",
            "4. the dedupe needs the zone csv rows gone as well (out\\plan-<zone>.tsv, kind=drop).",
            "   repack.ps1 regenerates GAME\\zone_source\\<zone>.csv from its part files, so the",
            "   rows have to leave the part files, not only the csv. Until then a repack brings",
            "   the moved assets back (bigger, not broken: the keeper keeps them anyway).",
            "5. gates still owed in the game (this task is offline only): load a private lobby in",
            "   each era, a class gun with attachment and camo, ADS through a scope, the CAC camo",
            "   list, a survival wave, and read the missing-asset log (it must stay as it is).",
            ""]
    open(os.path.join(OUT, "install.txt"), "w", encoding="utf-8", newline="\n").write(
        "\n".join(inst))
    print(open(os.path.join(OUT, "stream-table.md"), encoding="utf-8").read())
    return 0


if __name__ == "__main__":
    sys.exit(main())
