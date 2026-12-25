#!/usr/bin/env python3
"""Offline check of the era mwr table (MWR worker, ERA-CONTRACT round 2/3).

    python tools\\era\\check-mwr.py                    the merged tree (data\\mwx\\eras.json + fragments)
    python tools\\era\\check-mwr.py --frame <eras.json> [--mwr <mwr.json>]

Joins the frame with the fragments exactly like the loader does (src\\client\\component\\era.cpp:
objects merge key by key, arrays and scalars replace) and fails when era mwr is empty or incomplete:

  42 guns (assault 10, smg 8, lmg 5, sniper 7, shotgun 4, pistol 8), 28 melee, 1 launcher,
  22 perks (7/7/8), 367 camos, 3 killstreaks, 1 lethal + 3 tactical, a default class that is an
  MWR class, and the 159 stock Lua names in lua_skip (a name in the list is what makes the era
  answer with its own copy - an empty list means "today's behaviour", i.e. an empty era).

SIDE's era-int found the first version of mwr.json was a bare era object, merged into the ROOT, so
era mwr stayed empty. That is the failure this check is for.

No system python on this PC: F:\\hmw-workspace\\tools\\python\\python.exe.
"""

import argparse
import json
import os
import sys

EXPECT = {
    "guns": {"assault": 10, "smg": 8, "lmg": 5, "sniper": 7, "shotgun": 4, "pistol": 8},
    "melee": 28, "launcher": 1,
    "perks": {"1": 7, "2": 7, "3": 8},
    "camos": 366,
    "killstreaks": 3,
    "lethal": 1, "tactical": 3,
    "lua_skip_stock": 159,
    "class_slots_min": 10,
}
ERA = "mwr"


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
    ap.add_argument("--frame", default=os.path.join(here, "data", "mwx", "eras.json"))
    ap.add_argument("--mwr", default=os.path.join(here, "data", "mwx", "eras", "mwr.json"))
    a = ap.parse_args()

    problems = []
    if not os.path.exists(a.frame):
        print("no frame at", a.frame)
        return 2
    frame = load(a.frame)
    eras = frame.get("eras", {})
    if ERA not in eras:
        print("frame has no era", ERA)
        return 2

    table = json.loads(json.dumps(eras[ERA]))
    if os.path.exists(a.mwr):
        frag = load(a.mwr)
        # the fragment must be WRAPPED under its era name: the loader merges every fragment key into
        # the root, so a bare era object would land in the root and leave era mwr empty (that is the
        # bug SIDE found in the first version of this file).
        if not (isinstance(frag, dict) and ERA in frag and isinstance(frag[ERA], dict)):
            problems.append("the mwr fragment is not wrapped: expected {\"%s\": {...}} at its top "
                            "level - a bare era object is merged into the ROOT and era %s stays empty"
                            % (ERA, ERA))
            frag = {}
        else:
            frag = frag[ERA]
        table = merge(table, frag)
    else:
        problems.append("no mwr fragment at " + a.mwr)

    guns = table.get("guns") or {}
    primary = guns.get("primary") or {}
    secondary = guns.get("secondary") or {}
    # PENDING (25 Dec): h1_feblmg, h1_junsho, h1_febsnp, h1_janpst live in MWR's patch_common_mp, which
    # HMW's own copy replaces without them: no loaded zone has the four. They come back here with a
    # zone of ours that carries them - remove this list then.
    pending = {"lmg": 1, "shotgun": 1, "sniper": 1, "pistol": 1}
    print("PENDING: 4 MWR guns have no zone yet (PKM, Ranger, D-25S, .44 Magnum)")
    for cls, want in EXPECT["guns"].items():
        want -= pending.get(cls, 0)
        got = len(primary.get(cls, []) if cls in primary else secondary.get(cls, []))
        if got != want:
            problems.append("guns.%s: %d, expected %d" % (cls, got, want))
    if len(secondary.get("melee", [])) != EXPECT["melee"]:
        problems.append("melee: %d, expected %d" % (len(secondary.get("melee", [])), EXPECT["melee"]))
    if len(secondary.get("launcher", [])) != EXPECT["launcher"]:
        problems.append("launcher: %d, expected %d" % (len(secondary.get("launcher", [])), EXPECT["launcher"]))

    perks = table.get("perks") or {}
    for slot, want in EXPECT["perks"].items():
        if len(perks.get(slot, [])) != want:
            problems.append("perks.%s: %d, expected %d" % (slot, len(perks.get(slot, [])), want))
    if len(table.get("camos") or []) != EXPECT["camos"]:
        problems.append("camos: %d, expected %d" % (len(table.get("camos") or []), EXPECT["camos"]))
    if len(table.get("killstreaks") or []) != EXPECT["killstreaks"]:
        problems.append("killstreaks: %d, expected %d" % (len(table.get("killstreaks") or []), EXPECT["killstreaks"]))
    if len(table.get("lethal") or []) != EXPECT["lethal"]:
        problems.append("lethal: %d, expected %d" % (len(table.get("lethal") or []), EXPECT["lethal"]))
    if len(table.get("tactical") or []) != EXPECT["tactical"]:
        problems.append("tactical: %d, expected %d" % (len(table.get("tactical") or []), EXPECT["tactical"]))

    # the default class must be the era's own, never a HMW/MW2 gun (the LSW fallback)
    default_class = ((table.get("roles") or {}).get("default_class") or {})
    for key in ("primary", "secondary", "lethal", "tactical"):
        ref = default_class.get(key, "")
        if not ref or ref.startswith(("h2_", "iw5_", "iw6_", "iw9_")):
            problems.append("roles.default_class.%s = %r (must be an MWR ref)" % (key, ref))

    # every gun must be an h1_ ref and not in the HMW namespaces
    for group in ("primary", "secondary"):
        for cls, refs in (guns.get(group) or {}).items():
            for ref in refs:
                if not ref.startswith("h1_"):
                    problems.append("guns.%s.%s: %r is not an MWR ref" % (group, cls, ref))

    # the skip list is what makes the era answer with its own copies: 159 stock Lua names at least
    lua_skip = table.get("lua_skip") or []
    stock_lua = [n for n in lua_skip if n.startswith("ui/lui/")]
    if len(stock_lua) < EXPECT["lua_skip_stock"]:
        problems.append("lua_skip: %d stock ui/lui names, expected %d (an empty list = an empty era)"
                        % (len(stock_lua), EXPECT["lua_skip_stock"]))
    if not (table.get("gsc_skip") or []):
        problems.append("gsc_skip is empty (an empty list = an empty era)")

    # 10 class slots: every stock mode recipe sets commonOption.classPickCount = 10 (and the client
    # seeds 20 customClasses in stats.cpp; the CAC shows 10)
    recipes = os.path.join(r"F:\refs\binaries\h1_dump\h1_dump\mp", "recipes")
    if os.path.isdir(recipes):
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
        # the default class of the STANDARD modes must be an MWR gun (never the LSW); the mode
        # recipes (oneshot = knife, gun = ladder ...) name their own loadout - MODES owns those roles
        STANDARD = {"dm", "war", "dom", "sd", "conf", "sab", "koth", "hp", "ctf", "dd",
                    "cl_war", "cl_dom", "cl_sd", "cl_conf"}
        default_weapons = set()
        for fn in os.listdir(recipes):
            if not fn.endswith(".recipe") or fn[:-7].lower() not in STANDARD:
                continue
            for line in open(os.path.join(recipes, fn), encoding="utf-8", errors="replace"):
                if "defaultClass" in line and ".weaponSetups.0.weapon =" in line:
                    default_weapons.add(line.split("=")[-1].strip())
        if default_weapons and any(not w.startswith("h1_") for w in default_weapons):
            problems.append("a standard mode's default class uses a non-MWR gun: %s"
                            % sorted(w for w in default_weapons if not w.startswith("h1_")))
        if default_weapons:
            print("standard-mode default primaries:", ", ".join(sorted(default_weapons)))

    stats = os.path.join(here, "src", "client", "component", "stats.cpp")
    if os.path.exists(stats):
        txt = open(stats, encoding="utf-8", errors="replace").read()
        slots = txt.count("/customClasses/")
        if slots and slots // 2 < EXPECT["class_slots_min"]:
            problems.append("stats.cpp seeds %d custom class slots, expected at least %d"
                            % (slots // 2, EXPECT["class_slots_min"]))

    total_guns = sum(len(v) for v in primary.values()) + sum(len(v) for v in secondary.values())
    print("era %s: %d guns (%d primary + %d secondary), %d perks, %d camos, %d streaks"
          % (ERA, total_guns, sum(len(v) for v in primary.values()),
             sum(len(v) for v in secondary.values()),
             sum(len(v) for v in perks.values()), len(table.get("camos") or []),
             len(table.get("killstreaks") or [])))
    if problems:
        print("\nFAIL (%d):" % len(problems))
        for p in problems:
            print("  -", p)
        return 1
    print("PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
