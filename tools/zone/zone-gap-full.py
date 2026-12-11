# Zone-gap check (PT-FIX item 0): every asset name of the HMW content zones that mwx stopped
# loading must exist in one of the zones a match actually loads (startup zones + the transient
# gun-model zones), or be listed with proof that nothing uses it.
#
#   powershell -File bin\zone-gap.ps1                 # list missing listings + run this script
#   py tools\zone\zone-gap-full.py --game <GAME> --dump <dump root> --loaded <file> --hmw <file>
#
# Right side per zone: GAME\zone_source\<zone>.csv when it exists (our zones and the transient
# zones are built from exactly that list), else asset_listing\h1\<zone>.zone (x64zt listzone,
# also english\<zone>.zone). Exit code 1 when anything is missing.
import os, sys, glob, argparse, collections

ap = argparse.ArgumentParser()
ap.add_argument("--game", required=True, help="game folder")
ap.add_argument("--loaded", required=True, help="file: one loaded zone name per line")
ap.add_argument("--hmw", required=True, help="file: the HMW zones mwx stopped loading")
ap.add_argument("--out", default="zone-gap.tsv")
ap.add_argument("--allow", default="", help="file: type/name rows that are proven unused")
ap.add_argument("--table", action="append", default=[],
                help="extra table to check: <csv>|<type>=<column>,<type>=<column> (0-based, "
                     "e.g. splash popups: mp/splashtable.csv|image=3,material=9); report only")
ap.add_argument("--table-fail", action="store_true",
                help="also fail the exit code when a table references a missing asset")
a = ap.parse_args()

LIST = os.path.join(a.game, "asset_listing", "h1")
SRC = os.path.join(a.game, "zone_source")

def listing(z):
    for p in (os.path.join(LIST, z + ".zone"), os.path.join(LIST, "english", z + ".zone")):
        if os.path.exists(p):
            return p
    return None

def names_listing(z):
    p = listing(z)
    if not p:
        return None
    s = set()
    for l in open(p, encoding="utf-8", errors="replace"):
        l = l.strip()
        if not l or "," not in l:
            continue
        t, n = l.split(",", 1)
        s.add((t.strip().lower(), n.lower().lstrip(",")))
    return s

def names_csv(p):
    s = set()
    for l in open(p, encoding="utf-8", errors="replace"):
        l = l.strip()
        if not l or l.startswith("//") or "," not in l:
            continue
        parts = l.split(",")
        t = parts[0].strip().lower()
        n = parts[-1].strip().lower()
        if not n:
            continue
        s.add((t, n))
    return s

def names_zone(z):
    csv = os.path.join(SRC, z + ".csv")
    if os.path.exists(csv):
        return names_csv(csv), "csv"
    s = names_listing(z)
    if s is not None:
        return s, "listing"
    return None, None

loaded = [l.strip() for l in open(a.loaded, encoding="utf-8") if l.strip() and not l.startswith("#")]
hmw = [l.strip() for l in open(a.hmw, encoding="utf-8") if l.strip() and not l.startswith("#")]
allow = set()
if a.allow and os.path.exists(a.allow):
    for l in open(a.allow, encoding="utf-8"):
        l = l.split("#")[0].strip()
        if l:
            allow.add(l.lower())

skip_types = {"techset", "pixelshader", "vertexshader", "vertexdecl", "computeshader",
              "hullshader", "domainshader", "localize"}
R = set()
nolist = []
for z in loaded:
    s, how = names_zone(z)
    if s is None:
        nolist.append(z)
        continue
    R |= s
print("loaded zones: %d of %d listed (%d names)" % (len(loaded) - len(nolist), len(loaded), len(R)))
if nolist:
    print("  no listing (run bin\\zone-gap.ps1): " + " ".join(nolist))

tot = collections.Counter()
out = open(a.out, "w", encoding="utf-8")
missing_total = 0
allowed_total = 0
for z in hmw:
    s, how = names_zone(z)
    if s is None:
        print("%-22s NO LISTING" % z)
        continue
    miss = sorted(x for x in s - R if x[0] not in skip_types and not x[1].startswith("$"))
    allowed = [x for x in miss if (x[0] + "/" + x[1]) in allow]
    miss = [x for x in miss if (x[0] + "/" + x[1]) not in allow]
    c = collections.Counter(t for t, _ in miss)
    allowed_total += len(allowed)
    print("%-22s %6d assets, missing %5d  %s" % (z, len(s), len(miss), dict(c.most_common(8))))
    tot.update(collections.Counter(t for t, _ in miss))
    for t, n in miss:
        out.write("%s\t%s\t%s\n" % (z, t, n))
    missing_total += len(miss)
out.close()
print("missing total %d (%d allowed as unused) -> %s" % (missing_total, allowed_total, a.out))
print("by type:", dict(tot.most_common(20)))

# --- extra asset tables (UI popups): every name a loaded table references must exist in a loaded zone
table_missing = 0
for spec in a.table:
    path, _, cols = spec.partition("|")
    path = path if os.path.isabs(path) else os.path.join(a.game, path)
    want = []
    for c in cols.split(","):
        t, _, idx = c.partition("=")
        want.append((t.strip(), int(idx)))
    rows = 0
    for line in open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\n").split(",")
        rows += 1
        for t, idx in want:
            if idx < len(p):
                n = p[idx].strip()
                if not n or n in ("null", "0"):
                    continue
                low = n.lower()
                if t == "art":
                    found = ("material", low) in R or ("image", low) in R
                elif t == "sound":
                    found = ("sound", low) in R or ("loaded_sound", low) in R
                else:
                    found = (t, low) in R
                if not found:
                    print("TABLE %s row %s: %s %s not in any loaded zone" % (
                        os.path.basename(path), p[0], t, n))
                    table_missing += 1
    print("table %s: %d rows checked, %d missing reference(s) (HMW's stock art that this install "
          "does not ship; the LUI draws its own art for those rows)" % (
              os.path.basename(path), rows, table_missing))
sys.exit(1 if (missing_total or (a.table_fail and table_missing)) else 0)
