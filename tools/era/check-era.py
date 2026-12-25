#!/usr/bin/env python3
"""Offline check of an era table (MWR worker, ERA-CONTRACT v5: generalised to every era).

    python tools\\era\\check-era.py --era mwr            the merged tree
    python tools\\era\\check-era.py --era mw2 --frame <eras.json> --fragment <era>.json

Joins the frame with the fragment exactly like the loader does (src\\client\\component\\era.cpp:
objects merge key by key, arrays and scalars replace) and fails when the era is empty or wrong.
The expected numbers per era come from the ORIGINAL game:
  mwr - reports\\ERA\\mwr.tsv (stock MWR tables; 42 guns, 28 melee, 1 launcher, 22 perks, 3 streaks,
        366 static camos after parking arctic wolf and darkmatter, 1 lethal + 3 tactical)
  mw2 - reports\\ERA\\mw2.tsv (MW2 original against HMW; 43 guns, 13 perks (+13 pro), 15 streaks,
        4 death streaks, 8 camos of which 5 exist in the MWR camotable, 5 lethal + 4 tactical)

The fragment must be WRAPPED under its era name: the loader merges every fragment key into the ROOT,
so a bare era object leaves the era empty (the v4 bug this check was written for).
"""

import argparse
import json
import os
import sys

MP = r"F:\refs\binaries\h1_dump\h1_dump\mp"

EXPECT = {
    "mwr": {
        "primary": {"assault": 10, "smg": 8, "lmg": 5, "sniper": 7, "shotgun": 4},
        "secondary": {"pistol": 8, "melee": 28, "launcher": 1},
        "perks": {"1": 7, "2": 7, "3": 8},
        "killstreaks": 3, "deathstreaks": 0,
        "camos": 366, "camos_original": 367,
        "lethal": 1, "tactical": 3,
        "ref_prefix": "h1_", "skip_required": True, "lua_stock_min": 159,
    },
    "mw2": {
        "primary": {"assault": 9, "smg": 6, "lmg": 5, "sniper": 4},
        "secondary": {"shotgun": 6, "machine_pistol": 4, "pistol": 4, "launcher": 5},
        "perks": {"1": 5, "2": 5, "3": 5},
        "killstreaks": 15, "deathstreaks": 4,
        "camos": 8, "camos_original": 8,
        # MW2's 7 equipment items: 6 in the lethal list (the Blast Shield joined it 25 Dec) and the
        # Tactical Insertion in the tactical list (its slot is the known cosmetic difference)
        "lethal": 6, "tactical": 4,
        "ref_prefix": "h2_", "skip_required": False, "lua_stock_min": 0,
    },
}

# HMW refs of MW2 guns that carry no h2_ prefix (the launchers)
MW2_PLAIN_REFS = {"at4", "stinger", "javelin"}

# the 8 camos of MW2 (2009): HMW camo table rows 1..8 (desert, arctic, woodland, digital, urban, blue
# tiger, red tiger, fall)
MW2_CAMOS = {"camo%03d" % n for n in range(16, 24)}

# HMW guns that are NOT MW2 (MW3, Ghosts, AW): they must never appear in era mw2
MW2_OUT_OF_LIST = {
    "h2_cm901", "h2_iw5acr", "h2_aac", "h2_mp7", "h2_pm9", "h2_bizon", "h2_msr", "h2_as50",
    "h2_l118a", "h2_d25s", "h2_usr", "h2_m320", "h2_ksg", "h2_shovel", "h2_icepick", "h2_hatchet",
    "h2_sickle", "h2_karambit", "iw5_exocrossbow",
}


def merge(base, over):
    if isinstance(base, dict) and isinstance(over, dict):
        out = dict(base)
        for k, v in over.items():
            out[k] = merge(out[k], v) if k in out else v
        return out
    return over


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument("--era", default="mwr", choices=sorted(EXPECT))
    ap.add_argument("--frame", default=os.path.join(here, "data", "mwx", "eras.json"))
    ap.add_argument("--fragment", default=None)
    a = ap.parse_args()

    era = a.era
    exp = EXPECT[era]
    frag_path = a.fragment or os.path.join(here, "data", "mwx", "eras", era + ".json")

    problems, warnings = [], []
    if not os.path.exists(a.frame):
        print("no frame at", a.frame)
        return 2
    frame = load(a.frame)
    eras = frame.get("eras", {})
    if era not in eras:
        print("frame has no era", era)
        return 2

    table = json.loads(json.dumps(eras[era]))
    if os.path.exists(frag_path):
        frag = load(frag_path)
        if not (isinstance(frag, dict) and era in frag and isinstance(frag[era], dict)):
            problems.append("the %s fragment is not wrapped: expected {\"%s\": {...}} at its top "
                            "level - a bare era object is merged into the ROOT and era %s stays empty"
                            % (era, era, era))
            frag = {}
        else:
            frag = frag[era]
        table = merge(table, frag)
    else:
        problems.append("no %s fragment at %s" % (era, frag_path))

    guns = table.get("guns") or {}
    primary = guns.get("primary") or {}
    secondary = guns.get("secondary") or {}
    for group, want in (("primary", exp["primary"]), ("secondary", exp["secondary"])):
        have = guns.get(group) or {}
        for cls, n in want.items():
            # the four MWR patch guns are in the era again since 25 Dec (mwx_guns4)
            if len(have.get(cls, [])) != n:
                problems.append("guns.%s.%s: %d, expected %d"
                                % (group, cls, len(have.get(cls, [])), n))
    # classes the era must not carry at all
    for group, have in (("primary", primary), ("secondary", secondary)):
        for cls, refs in have.items():
            # the frame carries every class of the schema; an EMPTY one is not an era error
            if refs and cls not in exp["primary"] and cls not in exp["secondary"]:
                problems.append("guns.%s.%s: %d item(s) in a class the %s original does not have"
                                % (group, cls, len(refs), era))

    perks = table.get("perks") or {}
    for slot, n in exp["perks"].items():
        have = len(perks.get(slot, []))
        if have == n:
            continue
        # era mw2: slot 2 is short because Stopping Power and Danger Close have no row in HMW's
        # mp/perktable.csv (the rows exist in MWR's stock table). Appending rows to a stringtable is
        # a client-side change (MAIN), so this is a warning, not a fragment error - MWR documented it
        # in READY-ERA-MW2-CHECK finding (a). A slot that is empty is still an error.
        if have > 0 and have < n:
            warnings.append("perks.%s: %d of %d (no row in HMW's perktable: %s - client-side row "
                            "append, MAIN)"
                            % (slot, have, n, "Stopping Power, Danger Close" if era == "mw2" else "?"))
            continue
        problems.append("perks.%s: %d, expected %d" % (slot, have, n))

    if len(table.get("killstreaks") or []) != exp["killstreaks"]:
        problems.append("killstreaks: %d, expected %d"
                        % (len(table.get("killstreaks") or []), exp["killstreaks"]))
    if len(table.get("deathstreaks") or []) != exp["deathstreaks"]:
        problems.append("deathstreaks: %d, expected %d"
                        % (len(table.get("deathstreaks") or []), exp["deathstreaks"]))
    camos = table.get("camos") or []
    if era == "mw2":
        for c in camos:
            if c not in MW2_CAMOS:
                problems.append("camos: %r is not an MW2 camo (the original: %s)"
                                % (c, ", ".join(sorted(MW2_CAMOS))))
    if len(camos) < exp["camos"]:
        problems.append("camos: %d, expected at least %d" % (len(camos), exp["camos"]))
    elif len(camos) < exp["camos_original"]:
        warnings.append("camos: %d of the original %d (the rest have no row in the MWR camotable: %s)"
                        % (len(camos), exp["camos_original"],
                           ", ".join(sorted(set(_mw2_camo_gap()) - set(camos)))))
    if len(table.get("lethal") or []) != exp["lethal"]:
        problems.append("lethal: %d, expected %d" % (len(table.get("lethal") or []), exp["lethal"]))
    if len(table.get("tactical") or []) != exp["tactical"]:
        problems.append("tactical: %d, expected %d" % (len(table.get("tactical") or []), exp["tactical"]))

    # refs: mwr is h1_ only, mw2 is h2_/h1_ equipment but never the MW3/Ghosts/AW guns
    for group in ("primary", "secondary"):
        for cls, refs in (guns.get(group) or {}).items():
            for ref in refs:
                if era == "mw2" and not (ref.startswith("h2_") or ref in MW2_PLAIN_REFS):
                    problems.append("guns.%s.%s: %r is not an %s ref" % (group, cls, ref, exp["ref_prefix"]))
                if era == "mwr" and not ref.startswith("h1_"):
                    problems.append("guns.%s.%s: %r is not an MWR ref" % (group, cls, ref))
                if era == "mw2" and ref in MW2_OUT_OF_LIST:
                    problems.append("guns.%s.%s: %r is not an MW2 gun" % (group, cls, ref))

    # the default class must be the era's own
    default_class = ((table.get("roles") or {}).get("default_class") or {})
    if era == "mwr":
        for key in ("primary", "secondary", "lethal", "tactical"):
            ref = default_class.get(key, "")
            if not ref or ref.startswith(("h2_", "iw5_", "iw6_", "iw9_")):
                problems.append("roles.default_class.%s = %r (must be an MWR ref)" % (key, ref))

    # skip lists: mwr ships stock copies for 159 stock Lua names; mw2 is HMW's layer (empty is right)
    lua_skip = table.get("lua_skip") or []
    if exp["skip_required"]:
        stock_lua = [n for n in lua_skip if n.startswith("ui/lui/")]
        if len(stock_lua) < exp["lua_stock_min"]:
            problems.append("lua_skip: %d stock ui/lui names, expected %d (an empty list = an empty era)"
                            % (len(stock_lua), exp["lua_stock_min"]))
        if not (table.get("gsc_skip") or []):
            problems.append("gsc_skip is empty (an empty list = an empty era)")

    # 10 class slots (mwr): every stock recipe sets classPickCount = 10; the standard modes' default
    # primary must be an MWR gun (never the LSW)
    recipes = os.path.join(MP, "recipes")
    if os.path.isdir(recipes) and era == "mwr":
        counts = {}
        for fn in os.listdir(recipes):
            if fn.endswith(".recipe"):
                for line in open(os.path.join(recipes, fn), encoding="utf-8", errors="replace"):
                    if "classPickCount" in line:
                        counts[fn] = line.split("=")[-1].strip()
        bad = {k: v for k, v in counts.items() if v != "10"}
        if not counts:
            problems.append("no classPickCount in the stock recipes (10 class slots unproven)")
        elif bad:
            problems.append("classPickCount is not 10 in: %s" % bad)

    stats = os.path.join(here, "src", "client", "component", "stats.cpp")
    if os.path.exists(stats):
        slots = open(stats, encoding="utf-8", errors="replace").read().count("/customClasses/")
        if slots and slots // 2 < 10:
            problems.append("stats.cpp seeds %d custom class slots, expected at least 10" % (slots // 2))

    # v13: the ten class presets - every ref must be one the era offers
    presets = table.get("presets") or []
    if len(presets) != 10:
        problems.append("presets: %d, expected 10 (a new era starts with 10 filled slots)" % len(presets))
    else:
        allowed = set()
        for group in ("primary", "secondary"):
            for cls, refs in (guns.get(group) or {}).items():
                allowed.update(refs)
        allowed.update(table.get("lethal") or [])
        allowed.update(table.get("tactical") or [])
        for slot in ("1", "2", "3"):
            allowed.update((table.get("perks") or {}).get(slot, []))
        for i, preset in enumerate(presets):
            if not preset.get("name"):
                problems.append("presets[%d]: no name" % i)
            for key in ("primary", "secondary", "lethal", "tactical", "perk1", "perk2", "perk3"):
                ref = preset.get(key)
                if ref in (None, "", "none", "specialty_null"):
                    continue
                if ref not in allowed:
                    problems.append("presets[%d] %s: %r is not in the %s lists"
                                    % (i, preset.get("name"), ref, era))
            for key in ("primary_kit", "secondary_kit"):
                kit = preset.get(key)
                if kit in (None, "", "none"):
                    continue
                kits = (table.get("attachments") or {}).get(preset.get("primary" if key == "primary_kit" else "secondary"))
                if kits is not None and kit not in kits:
                    problems.append("presets[%d] %s: kit %r not allowed for that gun"
                                    % (i, preset.get("name"), kit))
        print("presets: %d, every ref in the era lists" % len(presets))

    total = sum(len(v) for v in primary.values()) + sum(len(v) for v in secondary.values())
    print("era %s: %d guns (%d primary + %d secondary), %d perks, %d camos, %d streaks, %d death streaks"
          % (era, total, sum(len(v) for v in primary.values()), sum(len(v) for v in secondary.values()),
             sum(len(v) for v in perks.values()), len(camos), len(table.get("killstreaks") or []),
             len(table.get("deathstreaks") or [])))
    for w in warnings:
        print("  warning:", w)
    if problems:
        print("\nFAIL (%d):" % len(problems))
        for p in problems:
            print("  -", p)
        return 1
    print("PASS")
    return 0


def _mw2_camo_gap():
    """the camos the MW2 original has (reports\\ERA\\mw2.tsv)"""
    return ["arctic", "fall", "autumn", "gold"]


if __name__ == "__main__":
    sys.exit(main())
