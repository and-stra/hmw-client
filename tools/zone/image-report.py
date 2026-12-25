#!/usr/bin/env python
"""image-report - the per-image table and the late-loading risk of one zone (STREAM).

Reads the inventory TSV of a zone (inventory.py, taken on the source before the streaming
pass) and writes out\\images-<zone>.tsv plus a summary: how much stays resident and why, and
which of the streamed images the user can see the moment they are needed - HUD/menu art,
scope overlays, first person weapon art. Those are the ones a late stream read can show up
on (one hitch, or a low mip for a frame), so they are listed per zone.

    python image-report.py [zone ...]      -> out\\images-<zone>.tsv, out\\image-summary.txt
"""
import collections
import os
import sys

WORK = os.environ.get("MWX_STREAM_WORK") or r"F:\hmw-workspace\work\stream"
OUT = os.path.join(WORK, "out")
ZONES = ["mwx_attachments", "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_mw2_rifles",
         "mwx_weapons", "mwx_gameplay", "mwx_ui", "mwx_mwr"]
sys.path.insert(0, WORK)
from inventory import risk_of          # noqa: E402  - one definition of the risk rules


def rows(zone):
    path = os.path.join(WORK, "inv-%s.tsv" % zone)
    if not os.path.exists(path):
        return []
    out = []
    for line in open(path, encoding="utf-8"):
        p = line.rstrip("\n").split("\t")
        if len(p) >= 11 and p[0] != "zone":
            out.append(p)
    return out


def main(argv):
    zones = argv or ZONES
    summary = ["%-26s %5s %9s | %5s %9s | %5s %9s | risk of a late stream read (MB streamed)"
               % ("zone", "img", "resident", "kept", "kept MB", "strm", "streamed MB")]
    detail = []
    for zone in zones:
        rs = rows(zone)
        if not rs:
            continue
        res = [r for r in rs if r[2] == "resident"]
        kept = [r for r in rs if r[2] == "resident-kept"]
        strm = [r for r in rs if r[2] == "streamed"]
        bad = [r for r in rs if r[2] == "not-streamable"]
        res_mb = sum(int(r[6]) for r in res) / 1e6
        kept_mb = sum(int(r[6]) for r in kept) / 1e6
        # every image that ends up streamed: the ones converted now + the ones already streamed
        streamed = res + strm
        strm_mb = sum(int(r[7]) for r in streamed) / 1e6
        risk = collections.Counter()
        risk_mb = collections.Counter()
        for r in streamed:
            for tag in risk_of(r[1]).split(","):
                if tag in ("-", ""):
                    continue
                risk[tag] += 1
                risk_mb[tag] += int(r[7]) / 1e6
        summary.append("%-26s %5d %8.1f | %5d %8.1f | %5d %8.1f | %s" % (
            zone, len(rs), res_mb, len(kept), kept_mb, len(streamed), strm_mb,
            ", ".join("%s %.0f" % (k, v) for k, v in risk_mb.most_common(4))))
        lines = ["# %s: %d images, %d streamed (%.1f MB of pixels in the .pak), %d kept resident "
                 "(%.1f MB), %d not streamable" % (zone, len(rs), len(streamed), strm_mb,
                                                   len(kept), kept_mb, len(bad))]
        lines.append("state\tname\tMB\tformat\twxh\trisk\treason")
        for r in kept:
            lines.append("kept\t%s\t%.2f\t%s\t%s\t%s\t%s" % (
                r[1], int(r[6]) / 1e6, r[3], r[4], r[9], r[10]))
        for r in bad:
            lines.append("not-streamable\t%s\t%.2f\t%s\t%s\t%s\t%s" % (
                r[1], int(r[6]) / 1e6, r[3], r[4], r[9], r[10]))
        for r in sorted(streamed, key=lambda x: -int(x[7]))[:40]:
            lines.append("streamed\t%s\t%.2f\t%s\t%s\t%s\t-" % (
                r[1], int(r[7]) / 1e6, r[3], r[4], r[9]))
        detail.extend(lines)
        open(os.path.join(OUT, "images-%s.tsv" % zone), "w", encoding="utf-8",
             newline="\n").write("\n".join(lines) + "\n")
        import json as _json
        open(os.path.join(OUT, "images-%s.json" % zone), "w", encoding="utf-8",
             newline="\n").write(_json.dumps({
                 "zone": zone, "images": len(rs), "streamed": len(streamed),
                 "streamed_mb": round(strm_mb, 1), "kept": len(kept),
                 "kept_mb": round(kept_mb, 1), "stubs": len(bad),
                 "risk_mb": {k: round(v, 1) for k, v in risk_mb.items()}}, indent=1))
    text = "\n".join(summary) + "\n\n" + "\n".join(detail) + "\n"
    open(os.path.join(OUT, "image-summary.txt"), "w", encoding="utf-8", newline="\n").write(text)
    print("\n".join(summary))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
