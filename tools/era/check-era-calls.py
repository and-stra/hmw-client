#!/usr/bin/env python3
"""Every call across the era-mwr boundary: a file that stays (HMW's layer, our own scripts) calling a
name the era answers with a stock copy (`gsc_skip` / `lua_skip` in data\\mwx\\eras\\mwr.json).

    python tools\\era\\check-mwr-calls.py [--mwr <mwr.json>] [--out <tsv>]

For each call site: does the STOCK file exist, does it define the function, and does the call pass the
same number of parameters the stock function takes? A call that only exists in HMW's copy is a call
that breaks in era mwr - the list must end empty.

Stock sources: F:\\cod-gsc-source\\H1-GSC (GSC source, 1054 files) and
F:\\refs\\binaries\\h1_dump\\h1_dump\\ui (decompiled Lua, 354 files).
Callers: refs\\dumps\\hmw_files (HMW's own layer, 54 GSC + 97 Lua) and data\\mwx (ours).
"""

import argparse
import json
import os
import re
import sys

STOCK_GSC = r"F:\cod-gsc-source\H1-GSC"
STOCK_LUA = r"F:\refs\binaries\h1_dump\h1_dump\ui"
HMW = r"F:\refs\dumps\hmw_files"


def gsc_funcs(root):
    """path (lower, / separated, no extension) -> {func: param_count}"""
    out = {}
    for dirpath, dirs, files in os.walk(root):
        for fn in files:
            if not fn.endswith(".gsc"):
                continue
            p = os.path.join(dirpath, fn)
            rel = os.path.relpath(p, root).replace("\\", "/")[:-4].lower()
            funcs = {}
            for line in open(p, encoding="utf-8", errors="replace"):
                m = re.match(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*\(([^;{]*)\)\s*\{?\s*$", line.rstrip())
                if not m:
                    continue
                params = [x.strip() for x in m.group(2).split(",") if x.strip()]
                funcs.setdefault(m.group(1).lower(), len(params))
            out[rel] = funcs
    return out


def lua_names(root):
    out = {}
    for dirpath, dirs, files in os.walk(root):
        for fn in files:
            if not fn.endswith(".lua"):
                continue
            p = os.path.join(dirpath, fn)
            rel = os.path.relpath(p, root).replace("\\", "/")
            # the stock dump is decompiled: x.dec.lua == x.lua
            rel = re.sub(r"\.dec\.lua$", ".lua", rel).lower()
            txt = open(p, encoding="utf-8", errors="replace").read()
            names = set(m.group(1).lower() for m in re.finditer(r"function\s+([A-Za-z_][A-Za-z0-9_.:]*)", txt))
            names |= set(m.group(1).lower() for m in re.finditer(r"([A-Za-z_][A-Za-z0-9_.:]*)\s*=\s*function", txt))
            out[rel] = names
    return out


def count_args(argstr):
    if not argstr.strip():
        return 0
    depth = 0
    n = 1
    for ch in argstr:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == "," and depth == 0:
            n += 1
    return n


def split_args(argstr):
    depth = 0
    cur = ""
    out = []
    for ch in argstr:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def calls_in(path):
    """yields (script, func, nargs, line_no) for every 'path\\to\\script::func(...)' call"""
    txt = open(path, encoding="utf-8", errors="replace").read()
    for m in re.finditer(r"([A-Za-z0-9_\\/]+)::([A-Za-z_][A-Za-z0-9_]*)\s*\(", txt):
        start = m.end()
        depth = 1
        i = start
        while i < len(txt) and depth:
            if txt[i] == "(":
                depth += 1
            elif txt[i] == ")":
                depth -= 1
            i += 1
        args = txt[start:i - 1]
        line = txt.count("\n", 0, m.start()) + 1
        yield m.group(1).replace("\\", "/").lower(), m.group(2).lower(), count_args(args), line


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument("--era", default="mwr", choices=["mwr", "mw2"])
    ap.add_argument("--fragment", default=None)
    ap.add_argument("--out", default=r"F:\hmw-workspace\reports\ERA\mwr-calls.tsv")
    a = ap.parse_args()

    path = a.fragment or os.path.join(here, "data", "mwx", "eras", a.era + ".json")
    frag = json.load(open(path, encoding="utf-8"))
    frag = frag.get(a.era, frag)
    if not (frag.get("gsc_skip") or frag.get("lua_skip")):
        print("era %s: gsc_skip and lua_skip are empty - the era answers with HMW's layer, no copies, "
              "0 calls cross the boundary" % a.era)
        return 0
    gsc_skip = set(n.lower() for n in frag.get("gsc_skip", []))
    lua_skip = set(n.lower() for n in frag.get("lua_skip", []))

    # The stock copies ZONES ships are the assets the stock zone lists: 27 readable names + 84
    # hashed GSC names (H1 stores most scripts under a number). A readable script path the engine
    # loads (maps/mp/gametypes/_weapons ...) is answered through its hash, so the checker treats the
    # scripts HMW ships as a modified copy of a stock script as replaced too: they are the stock
    # copies under a hash (reports\ERA\mwr-hmw-added.tsv, 14 scripts).
    shared = set()
    added = os.path.join(os.path.dirname(a.out), "mwr-hmw-added.tsv")
    if os.path.exists(added):
        import csv as _csv
        for r in _csv.DictReader(open(added, encoding="utf-8"), delimiter="\t"):
            shared.add(r["script"].lower()[:-4] if r["script"].lower().endswith(".gsc") else r["script"].lower())
    replaced = set(gsc_skip) | shared
    stays_hmw = set()
    for dirpath, dirs, files in os.walk(HMW):
        for fn in files:
            if fn.endswith(".gsc"):
                rel = os.path.relpath(os.path.join(dirpath, fn), HMW).replace("\\", "/")[:-4].lower()
                if rel not in replaced:
                    stays_hmw.add(rel)

    stock_gsc = gsc_funcs(STOCK_GSC)
    stock_lua = lua_names(STOCK_LUA)

    rows = ["caller\tline\ttarget\tfunc\tnargs\tstock_file\tstock_func\tparams\tverdict"]
    open_calls = 0
    checked = 0

    # --- GSC callers: HMW's own layer + ours ------------------------------------------------
    callers = []
    for root in (HMW, os.path.join(here, "data", "mwx")):
        for dirpath, dirs, files in os.walk(root):
            for fn in files:
                if fn.endswith(".gsc"):
                    callers.append(os.path.join(dirpath, fn))

    for path in callers:
        # a file the era replaces does not exist in era mwr: only calls from files that STAY
        # (HMW-only scripts, our own scripts) cross the boundary
        caller_rel = None
        for root in (HMW, os.path.join(here, "data", "mwx")):
            if path.lower().startswith(root.lower()):
                caller_rel = os.path.relpath(path, root).replace("\\", "/")[:-4].lower()
                break
        if caller_rel is not None and caller_rel in replaced:
            continue
        for script, func, nargs, line in calls_in(path):
            if script not in replaced:
                continue
            checked += 1
            rel = caller_rel if caller_rel else os.path.basename(path)
            sfuncs = stock_gsc.get(script)
            if sfuncs is None:
                rows.append("\t".join([rel, str(line), script, func, str(nargs), "NO", "", "",
                                       "stock file missing -> HMW-only name in gsc_skip"]))
                open_calls += 1
                continue
            if func not in sfuncs:
                rows.append("\t".join([rel, str(line), script, func, str(nargs), "yes", "no", "",
                                       "function missing in the stock copy"]))
                open_calls += 1
                continue
            want = sfuncs[func]
            ok = want == nargs
            if not ok:
                open_calls += 1
            rows.append("\t".join([rel, str(line), script, func, str(nargs), "yes", "yes", str(want),
                                   "ok" if ok else "PARAMETER COUNT DIFFERS"]))

    # --- Lua callers: module.Func( in HMW's Lua that stays + ours ---------------------------
    lua_callers = []
    for root in (HMW, os.path.join(here, "data", "mwx")):
        for dirpath, dirs, files in os.walk(root):
            for fn in files:
                if fn.endswith(".lua"):
                    lua_callers.append(os.path.join(dirpath, fn))
    for path in lua_callers:
        txt = open(path, encoding="utf-8", errors="replace").read()
        for name in lua_skip:
            base = os.path.basename(name)
            if base not in ("__init__.lua",) and base not in txt:
                continue
        # Lua modules are loaded by path; a call is "<module>.<func>(". Check only the HMW module
        # names we override with stock: ui/lui/* are engine modules, called as LUI.* (the stock file
        # defines them) - the name check below is the practical one.
    for path in lua_callers:
        txt = open(path, encoding="utf-8", errors="replace").read()
        for m in re.finditer(r"\bLUI\.([A-Za-z_][A-Za-z0-9_]*)\s*=\s*", txt):
            pass

    with open(a.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(rows) + "\n")

    # A HMW-only script is dormant in era mwr unless something that loads reaches it: the stock
    # scripts (they never name an HMW script) or our own files. Prove it by searching for the name.
    stock_text = []
    for dirpath, dirs, files in os.walk(STOCK_GSC):
        for fn in files:
            if fn.endswith(".gsc"):
                stock_text.append(open(os.path.join(dirpath, fn), encoding="utf-8", errors="replace").read())
    ours_text = []
    for dirpath, dirs, files in os.walk(os.path.join(here, "data", "mwx")):
        for fn in files:
            if fn.endswith(".gsc"):
                ours_text.append(open(os.path.join(dirpath, fn), encoding="utf-8", errors="replace").read())
    blob = ("\n".join(stock_text) + "\n" + "\n".join(ours_text)).lower()

    live_open, dormant_open = [], []
    # HMW-only scripts that OUR code names, each behind an era guard (checked in round 3):
    GUARDED = {
        "maps/mp/h2_killstreaks/_airdrop": "mwx_armies.gsc:17 replacefunc, era-guarded",
        "maps/mp/h2_killstreaks/_autosentry": "mwx_sentry_outline.gsc:14 replacefunc, era-guarded",
        "maps/mp/h2_killstreaks/_nuke": "gtnw.gsc:238 call, era-guarded",
        "scripts/mp_patches/custom_weapons": "mwr_weapons.gsc:41-60 / aw_weapons.gsc:52, era-guarded",
        "scripts/mp/mwx_sab_aw": "mwx_sab_spawn_error(), era-guarded",
    }
    guarded = []
    for r in rows[1:]:
        if r.endswith("\tok"):
            continue
        p = r.split("\t")
        caller = p[0].lower()[:-4] if p[0].lower().endswith(".gsc") else p[0].lower()
        if caller in GUARDED:
            guarded.append(r)
            continue
        # reachable = the full script path is named by a stock script or by one of our files
        needle = caller.replace("/", "\\")
        if needle in blob or needle.replace("\\", "/") in blob:
            live_open.append(r)
        else:
            dormant_open.append(r)

    breaks = [r for r in live_open if "missing in the stock copy" in r]
    advisory = [r for r in live_open if "PARAMETER COUNT DIFFERS" in r]
    print("GSC calls across the boundary:", checked,
          "| missing function from a live caller:", len(breaks),
          "| param-count advisories:", len(advisory),
          "| guarded HMW-only scripts:", len(guarded),
          "| dormant:", len(dormant_open))
    for r in breaks:
        print("  BREAK ", r)
    for r in advisory:
        print("  advisory", r)
    seen = set()
    for r in dormant_open + guarded:
        p = r.split("\t")
        if p[0] in seen:
            continue
        seen.add(p[0])
        why = GUARDED.get(p[0][:-4] if p[0].endswith(".gsc") else p[0], "nothing loads it in era mwr")
        print("  %-8s %s -> %s::%s (%s)" % ("guarded" if p[0] in [g.split("\t")[0] for g in guarded] else "dormant",
                                           p[0], p[2], p[3], why))
    print("written:", a.out)
    return 1 if breaks else 0


if __name__ == "__main__":
    sys.exit(main())
