#!/usr/bin/env python
"""era-check - the name gate of the combined zone set (COMBINE, offline).

The set that replaces GAME\\mwx\\zone is 11 zones plus the 73 army transient files.
For every era the client can load (src\\client\\component\\era_zones.cpp list_for) and for
the folder as a whole it asks:

  LOST       a (type,name) today's zone defines that nothing in the new set defines,
             that no stock zone and no approved removal list explains.
  LOST-ERA   ... defined by a new zone the era does not load (a move out of the era's set).
  DANGLING   a reference of today's zones that resolved before (era set or stock) and
             resolves nowhere in the new set.
  DUPLICATE  a (type,name) two zones of the set define - allowed only on
             tools\\zone\\dup-allow.txt or already a duplicate today.

Sources (read-only):
  GAME\\asset_listing\\h1\\<zone>.zone          today's lists (engine, written at load)
  work\\combine\\root-old\\asset_listing\\h1    today's lists x64zt wrote from the installed .ff
  work\\factions\\src\\asset_listing\\h1        the rebuilt mwx_factions / mwx_factions_waw
  work\\factions\\out\\assets\\*.zone           the 73 army transients
  work\\combine\\out\\listing\\                the rebuilt mwx_gameplay
  work\\stream\\out\\plan-<zone>.tsv           the dedupe (kind=drop) the stream build applied
  reports\\asset-index.tsv                    every listing, `zone <tab> type,name`

    python era-check.py
"""
import argparse
import collections
import io
import os

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work"
COMBINE = os.path.join(WORK, "combine")
OUT = os.path.join(COMBINE, "out")
STREAM = os.path.join(WORK, "stream", "out")
FACTIONS = os.path.join(WORK, "factions")
GUNS = os.path.join(WORK, "guns")
REPO = r"F:\hmw-client-era-mwr"
INDEX = r"F:\hmw-workspace\reports\asset-index.tsv"

SHARED = ["mwx_ui", "mwx_gameplay", "mwx_attachments", "mwx_factions"]
MW2 = ["mwx_mw2_rifles", "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_mw2_plus"]
MWR = ["mwx_weapons", "mwx_mwr"]
ERAS = {
    "hmw": SHARED + MW2[:-1] + MWR[:-1],
    "mw2": SHARED + MW2,
    "mwr": SHARED + MWR,
}
FOLDER = SHARED + MW2 + MWR + ["mwx_factions_waw"]
OLD_EXTRA = ["mwx_factions_waw_bodies"]
OURS = set(FOLDER + OLD_EXTRA)
STREAMED = ["mwx_attachments", "mwx_mw2_rifles", "mwx_mw2_secondaries",
            "mwx_mw2_smg_lmg_sniper", "mwx_weapons", "mwx_ui", "mwx_mwr"]


def parse_listing(path):
    defined, refs = set(), collections.defaultdict(set)
    if not path or not os.path.exists(path):
        return defined, refs
    for line in io.open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\r\n").split(",")
        if len(p) == 2 and p[0] and p[1]:
            defined.add((p[0], p[1]))
        elif len(p) == 3 and p[0] and not p[1] and p[2]:
            refs[(p[0], p[2])].add(os.path.basename(path)[:-5])
    return defined, refs


def today_path(zone):
    for root in (os.path.join(COMBINE, "root-old2", "asset_listing", "h1"),
                 os.path.join(COMBINE, "root-old", "asset_listing", "h1"),
                 os.path.join(GAME, "asset_listing", "h1"),
                 os.path.join(GUNS, "bshadow", "asset_listing", "h1")):
        p = os.path.join(root, zone + ".zone")
        if os.path.exists(p):
            return p
    return ""


def today(zone):
    return parse_listing(today_path(zone))


def drops(zone):
    out = set()
    p = os.path.join(STREAM, "plan-%s.tsv" % zone)
    if not os.path.exists(p):
        return out
    for line in io.open(p, encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 6 and f[0] == "drop":
            out.add((f[1], f[4]))
    return out


def new_listing_path(zone):
    if zone == "mwx_gameplay":
        return os.path.join(OUT, "listing", "mwx_gameplay-new.zone")
    if zone in ("mwx_factions", "mwx_factions_waw"):
        return os.path.join(FACTIONS, "src", "asset_listing", "h1", zone + ".zone")
    return ""


def new_set(zone):
    p = new_listing_path(zone)
    if p:
        return parse_listing(p)[0]
    if zone in STREAMED or zone in ("mwx_mwr", "mwx_mw2_plus"):
        d, _ = today(zone)
        return d - drops(zone)
    raise SystemExit("no new list for %s" % zone)


def transients():
    """the 73 army transient files: name -> defined (type,name)"""
    out = {}
    root = os.path.join(FACTIONS, "out", "assets")
    for f in sorted(os.listdir(root)):
        if f.startswith("mp_") and f.endswith(".zone"):
            out[f[:-5]] = parse_listing(os.path.join(root, f))[0]
    return out


def stock_names():
    out = set()
    for line in io.open(INDEX, encoding="utf-8", errors="replace"):
        p = line.rstrip("\n").split("\t")
        if len(p) != 2:
            continue
        zone = p[0].split("/", 1)[-1]          # h1/... and english/... are both stock
        if zone in OURS:
            continue
        q = p[1].split(",")
        if len(q) == 2 and q[1]:
            out.add((q[0], q[1]))
    return out


def approved_removals():
    out = set()
    for path in (os.path.join(REPO, "tools", "zone", "removals-approved.txt"),
                 os.path.join(REPO, "tools", "zone", "factions-removals.tsv"),
                 os.path.join(REPO, "tools", "zone", "factions-exclude.tsv")):
        if not os.path.exists(path):
            continue
        for line in io.open(path, encoding="utf-8", errors="replace"):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            # `type,name<tab>group` (factions) or `type/name  # reason` (zone-check)
            first = line.split("\t")[0].split("#")[0].strip()
            if "," in first:
                t, n = first.split(",", 1)
                out.add((t.strip(), n.strip()))
            elif "/" in first:
                t, n = first.split("/", 1)
                out.add((t.strip(), n.strip()))
    return out


def dup_allow():
    out = set()
    for line in io.open(os.path.join(REPO, "tools", "zone", "dup-allow.txt"),
                        encoding="utf-8-sig", errors="replace"):
        line = line.split("#")[0].strip()
        if "/" in line:
            t, n = line.split("/", 1)
            out.add((t, n))
    return out


def owners_of(zones, getter):
    owners = collections.defaultdict(set)
    for zone in zones:
        for k in getter(zone):
            owners[k].add(zone)
    return owners


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT)
    args = ap.parse_args()
    stock = stock_names()
    removed = approved_removals()
    allow = dup_allow()
    tr = transients()
    tr_all = set().union(*tr.values())

    today_def, today_refs = {}, collections.defaultdict(set)
    for zone in FOLDER + OLD_EXTRA:
        d, r = today(zone)
        today_def[zone] = d
        for k, v in r.items():
            today_refs[k] |= v
    new_def = {zone: new_set(zone) for zone in FOLDER}
    new_refs = collections.defaultdict(set)
    for zone in FOLDER:
        p = new_listing_path(zone)
        if p:
            for k, zs in parse_listing(p)[1].items():
                new_refs[k] |= zs

    lines, tsv = [], ["era\tclass\tzone\ttype\tname\tdetail"]
    dup_tsv = ["scope\tclass\ttype\tname\tzones"]

    def judge(scope, zones, extra_new=set()):
        t_all = set().union(*[today_def[z] for z in zones]) if zones else set()
        n_all = set().union(*[new_def[z] for z in zones]) | extra_new
        n_any = set().union(*new_def.values()) | tr_all
        lost = sorted(t_all - n_all)
        buckets = collections.Counter()
        for t, n in lost:
            if (t, n) in n_any:
                buckets["moved-out"] += 1
                tsv.append("%s\tLOST-ERA\t-\t%s\t%s\tdefined by a zone this set does not load"
                           % (scope, t, n))
            elif (t, n) in stock:
                buckets["stock"] += 1
                tsv.append("%s\tkept-by-stock\t-\t%s\t%s\t-" % (scope, t, n))
            elif (t, n) in removed:
                buckets["approved"] += 1
                tsv.append("%s\tapproved-removal\t-\t%s\t%s\t-" % (scope, t, n))
            else:
                buckets["LOST"] += 1
                tsv.append("%s\tLOST\t-\t%s\t%s\tno zone, no stock, no approval"
                           % (scope, t, n))
        before = {k for k in today_refs if k not in t_all and k not in stock}
        after = {k for k in today_refs if k not in n_all and k not in stock}
        for k, zs in new_refs.items():
            if k not in n_all and k not in stock:
                after = after | {k}
                for z in zs:
                    today_refs[k] = today_refs[k] | {z}
        dangling = sorted(after - before)
        for t, n in dangling:
            tsv.append("%s\tDANGLING\t%s\t%s\t%s\tresolved before, not now"
                       % (scope, ",".join(sorted(today_refs[(t, n)])), t, n))
        new_owners = owners_of(zones, lambda z: new_def[z])
        old_owners = owners_of(zones, lambda z: today_def[z])
        dups = {k: v for k, v in new_owners.items() if len(v) > 1}
        old_dups = {k: v for k, v in old_owners.items() if len(v) > 1}
        fresh = []
        for (t, n), zs in sorted(dups.items()):
            if (t, n) in old_dups or (t, n) in allow:
                dup_tsv.append("%s\tallowed\t%s\t%s\t%s" % (scope, t, n, ",".join(sorted(zs))))
            else:
                fresh.append(((t, n), zs))
                dup_tsv.append("%s\tDUPLICATE\t%s\t%s\t%s" % (scope, t, n, ",".join(sorted(zs))))
        lines.append(
            "%-6s zones %2d  today %5d  new %5d  lost %3d (stock %3d, approved %3d, "
            "moved-out %3d, LOST %d)  dangling %d  duplicates %d (new %d)"
            % (scope, len(zones), len(t_all), len(n_all), len(lost), buckets["stock"],
               buckets["approved"], buckets["moved-out"], buckets["LOST"], len(dangling),
               len(dups), len(fresh)))
        for row in [r for r in tsv[1:] if r.startswith(scope + "\tLOST\t")][:40]:
            lines.append("   LOST %-12s %s" % (row.split("\t")[3], row.split("\t")[4]))
        for t, n in dangling[:20]:
            lines.append("   DANGLING %-10s %s <- %s" % (
                t, n, ",".join(sorted(today_refs[(t, n)]))[:70]))
        for (t, n), zs in fresh[:20]:
            lines.append("   DUPLICATE %-10s %s  %s" % (t, n, ",".join(sorted(zs))))
        return fresh, dangling, buckets["LOST"]

    for era, zones in ERAS.items():
        judge(era, zones)
    # the whole folder, with the 73 transient files as part of the set
    judge("folder", FOLDER, tr_all)
    # the WaW pair the new waw zone replaces
    judge("waw", ["mwx_factions_waw"], set())

    io.open(os.path.join(args.out, "era-check.txt"), "w", encoding="utf-8",
            newline="\n").write("\n".join(lines) + "\n")
    io.open(os.path.join(args.out, "era-check.tsv"), "w", encoding="utf-8",
            newline="\n").write("\n".join(tsv) + "\n")
    io.open(os.path.join(args.out, "era-duplicates.tsv"), "w", encoding="utf-8",
            newline="\n").write("\n".join(dup_tsv) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
