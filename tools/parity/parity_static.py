"""Static half of the HMW parity check (PT-FIX-2 Part A).

For every inventory row (tools\\parity\\parity_inventory.py) this asks: does a zone that a match
loads contain the asset the row names? The name set is built exactly like bin\\zone-gap.ps1 does it:
our zones and the transient gun-model zones from GAME\\zone_source\\<zone>.csv (the build list), the
stock/HMW zones from GAME\\asset_listing\\h1\\<zone>.zone (x64zt listzone). `localize` rows are
skipped (the listings carry the hash, not the token; the runtime half checks those in the game).

Check kinds: `art` passes when the name exists as a material OR an image (the tables' art columns
name materials); `mapfile` is a zone file under GAME\\zone; everything else is the exact type.

    python tools\\parity\\parity_static.py --game <GAME> --inventory <json> --loaded <file>
                                          --out <tsv> [--summary <json>]

The TSV has one row per item:
    kind, id, display, static(ok|missing), missing checks, table
"""
import argparse
import io
import json
import os

ap = argparse.ArgumentParser()
ap.add_argument("--game", required=True)
ap.add_argument("--inventory", required=True)
ap.add_argument("--loaded", required=True, help="file: one loaded zone per line")
ap.add_argument("--out", required=True)
ap.add_argument("--summary", default="")
ap.add_argument("--allow", default="", help="file: kind/id rows that are handled (one per line, # reason)")
a = ap.parse_args()

LIST = os.path.join(a.game, "asset_listing", "h1")
SRC = os.path.join(a.game, "zone_source")
ZONES = os.path.join(a.game, "zone")


def listing_names(z):
    for p in (os.path.join(LIST, z + ".zone"), os.path.join(LIST, "english", z + ".zone")):
        if os.path.exists(p):
            s = set()
            for l in io.open(p, encoding="utf-8", errors="replace"):
                l = l.strip()
                if not l or "," not in l:
                    continue
                t, n = l.split(",", 1)
                s.add((t.strip().lower(), n.lower().lstrip(",")))
            return s
    return None


def csv_names(p):
    s = set()
    for l in io.open(p, encoding="utf-8", errors="replace"):
        l = l.strip()
        if not l or l.startswith("//") or "," not in l:
            continue
        parts = l.split(",")
        t = parts[0].strip().lower()
        n = parts[-1].strip().lower()
        if n:
            s.add((t, n))
    return s


loaded = [l.strip() for l in io.open(a.loaded, encoding="utf-8") if l.strip() and not l.startswith("#")]
R = set()
nolist = []
for z in loaded:
    p = os.path.join(SRC, z + ".csv")
    s = csv_names(p) if os.path.exists(p) else listing_names(z)
    if s is None:
        nolist.append(z)
        continue
    R |= s
print("loaded zones: %d of %d listed (%d names)" % (len(loaded) - len(nolist), len(loaded), len(R)))
if nolist:
    print("  no listing: " + " ".join(nolist))


def present(t, n):
    n = n.lower()
    if t == "art":
        return ("material", n) in R or ("image", n) in R
    if t == "mapfile":
        cands = [os.path.join(ZONES, n + ".ff"), os.path.join(ZONES, n + ".pak"),
                 os.path.join(a.game, "hmw-usermaps", n, n + ".ff"),
                 os.path.join(a.game, "usermaps", n, n + ".ff")]
        return any(os.path.exists(p) for p in cands)
    return (t, n) in R


items = json.load(io.open(a.inventory, encoding="utf-8"))
allow = {}
if a.allow and os.path.exists(a.allow):
    for line in io.open(a.allow, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if line:
            allow[line.lower()] = True
out = io.open(a.out, "w", encoding="utf-8", newline="\n")
summary = {}
missing_total = 0
for it in items:
    miss = []
    for t, n in it["checks"]:
        if t == "localize":
            continue
        if not present(t, n):
            miss.append("%s:%s" % (t, n))
    key = ("%s/%s" % (it["kind"], it["id"])).lower()
    if miss and (key in allow or ("%s/*" % it["kind"]).lower() in allow):
        miss = []
    st = "ok" if not miss else "missing"
    out.write("%s\t%s\t%s\t%s\t%s\t%s\n" % (it["kind"], it["id"], it["display"], st,
                                            ";".join(miss), it["table"]))
    k = summary.setdefault(it["kind"], {"items": 0, "missing": 0, "names": 0, "missing_names": 0})
    k["items"] += 1
    k["names"] += len([c for c in it["checks"] if c[0] != "localize"])
    if miss:
        k["missing"] += 1
        k["missing_names"] += len(miss)
        missing_total += 1
out.close()
if a.summary:
    with io.open(a.summary, "w", encoding="utf-8", newline="\n") as f:
        json.dump(summary, f, indent=1)
print("items with a missing asset: %d of %d" % (missing_total, len(items)))
for k in sorted(summary):
    s = summary[k]
    if s["missing"]:
        print("  %-16s %4d items, %3d missing (%d names)" % (k, s["items"], s["missing"], s["missing_names"]))
