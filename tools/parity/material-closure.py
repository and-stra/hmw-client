"""Reachability closure for our zones' materials (PT-FIX-3 step 2a, stricter than material-refs.py).

The one-step check ("is the name mentioned anywhere") keeps a material that only a dead asset names.
This builds the asset graph: each scanned file is the asset named by its path; its tokens are its
edges; the roots are the names the UI tables and the GSC/Lua scripts use; the reachable set is the
closure. Materials of our zones outside it are the drop candidates.

    python tools\\parity\\material-closure.py --out F:\\hmw-workspace\\reports\\PTFIX3-closure.tsv
"""
import argparse
import collections
import io
import os
import re

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work\dump"
CLIENT = r"F:\hmw-client-pt"
ZONES = ["mwx_ui", "mwx_killstreaks", "mwx_attachments", "mwx_mw2_rifles",
         "mwx_mw2_smg_lmg_sniper", "mwx_mw2_secondaries", "mwx_weapons", "mwx_factions"]
CORPUS_ROOTS = [
    os.path.join(WORK, "hmw_ar1"), os.path.join(WORK, "hmw_attachments"),
    os.path.join(WORK, "hmw_aw_weapons"), os.path.join(WORK, "hmw_dlc_factions"),
    os.path.join(WORK, "hmw_dlc_killstreaks"), os.path.join(WORK, "hmw_killstreak"),
    os.path.join(WORK, "hmw_mwr_weapons"), os.path.join(WORK, "hmw_nightshade"),
    os.path.join(WORK, "hmw_rangers"), os.path.join(WORK, "hmw_shotgun"),
    os.path.join(WORK, "hmw_smg"), os.path.join(WORK, "mwr_stock_models"),
    os.path.join(WORK, "q20_mwx"), os.path.join(WORK, "q20_stock"),
    os.path.join(WORK, "weapon_models"), os.path.join(WORK, "transient_assets"),
    os.path.join(WORK, "crossbow_variants"), os.path.join(WORK, "mwx_camos"),
    os.path.join(WORK, "mwx_crossbow_camos"), os.path.join(WORK, "mwx_fixes"),
    os.path.join(WORK, "mwx_award_icons"), os.path.join(WORK, "mwx_gametype_icons"),
    os.path.join(WORK, "mwx_ui"),
    os.path.join(GAME, "dump", "assets"), os.path.join(GAME, "dump", "hmw_files"),
    os.path.join(GAME, "dump", "hmw_patch_common_mp"),
    os.path.join(GAME, "dump", "hmw_patch_code_post_gfx_mp"),
    os.path.join(GAME, "dump", "hmw_patch_ui_mp"),
    os.path.join(GAME, "dump", "hmw_nightshade"),
    os.path.join(CLIENT, "data", "mwx"), os.path.join(CLIENT, "src", "client"),
    r"F:\cod-gsc-source\H1-GSC", r"F:\cod-gsc-source\HMW-GSC",
]
TOKEN = re.compile(rb"[A-Za-z0-9_./~&!#$%^()-]{4,}")
SKIP_DIRS = {"materials"}
TABLE_DIRS = (os.path.join(GAME, "dump", "assets"), os.path.join(GAME, "dump", "hmw_files"))
SCRIPT_DIRS = (os.path.join(CLIENT, "data", "mwx"), os.path.join(CLIENT, "src", "client"),
               r"F:\cod-gsc-source\H1-GSC", r"F:\cod-gsc-source\HMW-GSC")


def zone_materials(zone):
    out = []
    for line in io.open(os.path.join(GAME, "zone_source", zone + ".csv"), encoding="utf-8",
                        errors="replace"):
        line = line.strip()
        if line and not line.startswith("//") and "," in line:
            p = line.split(",")
            if p[0].strip().lower() == "material":
                out.append(p[-1].strip())
    return out


def norm(n):
    n = n.lower()
    for p in ("m/", "me/", "ms/", "mc/", "mce/"):
        if n.startswith(p):
            n = n[len(p):]
            break
    if n.endswith("_mp"):
        n = n[:-3]
    return n


def asset_name(path):
    """the asset a dumped file belongs to, as it is referenced by others"""
    parts = path.replace("\\", "/").split("/")
    base = os.path.splitext(parts[-1])[0]
    ext = os.path.splitext(parts[-1])[1].lower()
    folder = parts[-2].lower() if len(parts) > 1 else ""
    if folder == "materials":
        return ("material", parts[-1][:-5].lower())
    if folder in ("xmodel", "xmodels"):
        return ("xmodel", base.lower())
    if folder in ("weapons",):
        return ("weapon", base.lower())
    if folder in ("attachments",):
        return ("attachment", base.lower())
    if folder in ("sounds", "soundsubmix"):
        return ("sound", base.lower())
    return (None, base.lower())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--trace", default="")
    # a removed name that the closure reaches is still referenced: proof (a) of the removal
    ap.add_argument("--removed", default="",
                    help="file of removed names (first column, tab separated) to check against the closure")
    a = ap.parse_args()

    mats = {}
    for z in ZONES:
        for n in zone_materials(z):
            mats.setdefault(n.lower(), (z, n))
    print("candidate materials:", len(mats))

    # known asset names (for edge matching): our zones + the corpus file names
    known = set(mats)
    for low in list(mats):
        known.add(low[2:] if low.startswith("m/") else low)

    edges = collections.defaultdict(set)   # (type,name) -> names it references
    roots = set()
    files = 0
    for root in CORPUS_ROOTS:
        if not os.path.isdir(root):
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            base_dir = os.path.basename(dirpath).lower()
            if base_dir in SKIP_DIRS:
                dirnames[:] = []
                continue
            is_table = any(dirpath.startswith(t) for t in TABLE_DIRS) and base_dir == "mp"
            is_script = any(dirpath.startswith(t) for t in SCRIPT_DIRS)
            for fn in filenames:
                ext = os.path.splitext(fn)[1].lower()
                if ext in (".h1image", ".wav", ".flac", ".pixels", ".cbt", ".cbi", ".statebits",
                           ".statebitsmap", ".stateinfo", ".techset"):
                    continue
                path = os.path.join(dirpath, fn)
                try:
                    data = io.open(path, "rb").read()
                except OSError:
                    continue
                toks = {m.group(0).decode("latin-1").lower() for m in TOKEN.finditer(data)}
                files += 1
                if is_table or is_script:
                    roots |= toks
                    continue
                t, n = asset_name(path)
                if t is not None:
                    edges[(t, n)] |= toks
        print("  scanned", root, "(%d files)" % files)

    # the transient gun-model zones are part of what a match loads: every name they list is used
    for tr in __import__("glob").glob(os.path.join(GAME, "zone_source", "mp_*_tr.csv")):
        for line in io.open(tr, encoding="utf-8", errors="replace"):
            line = line.strip()
            if line and not line.startswith("//") and "," in line:
                roots.add(norm(line.split(",")[-1]))
    print("roots:", len(roots))

    # closure from the roots: a name enters the asset of that name; the asset adds its tokens
    reach = {norm(r) for r in roots}
    queue = collections.deque(reach)
    by_name = collections.defaultdict(list)
    for key in edges:
        by_name[norm(key[1])].append(key)
    entered = set()
    while queue:
        name = queue.popleft()
        for key in by_name.get(norm(name), ()):
            if key in entered:
                continue
            entered.add(key)
            for tok in edges[key]:
                t = norm(tok)
                if t not in reach:
                    reach.add(t)
                    queue.append(t)

    if a.trace:
        t = a.trace.lower()
        print("TRACE", t, "in reach:", norm(t) in reach, "roots:", norm(t) in {norm(r) for r in roots})
        for key in by_name.get(norm(t), ()):
            print("  key", key, "entered:", key in entered, "tokens:", sorted(edges[key])[:8])
        for n in sorted(reach):
            if n.startswith(t):
                print("  reach", n)
    out = io.open(a.out, "w", encoding="utf-8", newline="\n")
    unreferenced = []
    for low, (zone, name) in sorted(mats.items()):
        short = low[2:] if low.startswith("m/") else low
        ui = any(low.startswith(p) for p in ("hud_icon", "hud_", "em_", "menu_", "loadscreen_", "medal_", "award_", "challenge_", "ui_", "compass_", "headicon_", "preview_", "rank_", "callingcard_", "faction_", "objpoint_", "s1_", "mp_"))
        ok = norm(low) in reach or ui
        if not ok:
            unreferenced.append((zone, name))
        out.write("%s\t%s\t%d\n" % (zone, name, 1 if ok else 0))
    out.close()
    print("reachable %d, unreachable %d" % (len(mats) - len(unreferenced), len(unreferenced)))
    by = collections.Counter(z for z, _ in unreferenced)
    for z, c in by.most_common():
        print("  %-26s %5d unreachable" % (z, c))

    if a.removed:
        bad = []
        total = 0
        for line in io.open(a.removed, encoding="utf-8", errors="replace"):
            name = line.strip().split("\t")[0].strip()
            if not name or name.startswith("//"):
                continue
            total += 1
            if norm(name) in reach:
                bad.append(name)
        print("removed names checked: %d, still referenced: %d" % (total, len(bad)))
        for name in bad:
            print("  STILL REFERENCED", name)
        if bad:
            raise SystemExit(1)


if __name__ == "__main__":
    main()






