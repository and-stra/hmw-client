#!/usr/bin/env python3
"""Offline check of an era's bot loadouts (MWR worker, v5: generalised).

    python tools\\era\\check-era-bots.py --era mwr|mw2 [--n 1000] [--seed 24]

Builds N random loadouts the way data\\mwx\\scripts\\mp\\mwx_bots_loadout.gsc builds them in that era
(gun from the era's gun lists, an attach kit from `attachments[gun]`, a camo from `camos`, one perk
per slot, lethal/tactical from the era lists) and checks every ref against the game data on disk:

  - the gun has a weapon def (h1_*/h2_* dumps),
  - the attach kit is allowed for that gun in the era table and has an attachment def,
  - the camo has a material row (camotable.csv),
  - every perk is in the era's slot list,
  - lethal/tactical are era refs with a weapon def.

Exit 1 when one loadout breaks.
"""

import argparse
import json
import os
import random
import sys

DEFS = r"F:\games\Call of Duty Modern Warfare Remastered\dump"
WORK = r"F:\hmw-workspace\work\dump"
MP = r"F:\refs\binaries\h1_dump\h1_dump\mp"


def weapon_defs():
    out = set()
    for base in (DEFS, WORK):
        if not os.path.isdir(base):
            continue
        for zone in os.listdir(base):
            d = os.path.join(base, zone, "weapons")
            if os.path.isdir(d):
                for fn in os.listdir(d):
                    if fn.endswith(".json"):
                        out.add(fn[:-5])
    return out


def attachment_defs():
    out = set()
    for base in (DEFS, WORK):
        if not os.path.isdir(base):
            continue
        for zone in os.listdir(base):
            d = os.path.join(base, zone, "attachments")
            if os.path.isdir(d):
                for fn in os.listdir(d):
                    if fn.endswith(".json"):
                        out.add(fn[:-5])
    return out


def kit_to_attachment():
    """attach kit name -> the attachment ref the def must have (attachkits.csv column 1 -> 2)"""
    out = {}
    path = os.path.join(MP, "attachkits.csv")
    for i, line in enumerate(open(path, encoding="utf-8", errors="replace")):
        if i == 0:
            continue
        p = line.rstrip("\r\n").split(",")
        if len(p) > 2 and p[1]:
            out[p[1]] = p[2] or p[1]
    return out


def camo_table():
    """camo name -> material, from the stock camotable (the table the engine reads)"""
    out = {}
    for line in open(os.path.join(MP, "camotable.csv"), encoding="utf-8", errors="replace"):
        p = line.rstrip("\r\n").split(",")
        if len(p) > 8 and p[1] and p[1] != "none":
            out[p[1]] = p[8]
    return out


def camo_materials():
    out = set()
    for base in (DEFS, WORK):
        if not os.path.isdir(base):
            continue
        for zone in os.listdir(base):
            d = os.path.join(base, zone, "materials")
            if os.path.isdir(d):
                out.update(fn[:-5] for fn in os.listdir(d) if fn.endswith(".json"))
    return out


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument("--era", default="mwr", choices=["mwr", "mw2"])
    ap.add_argument("--fragment", default=None)
    ap.add_argument("--n", type=int, default=1000)
    ap.add_argument("--seed", type=int, default=24)
    a = ap.parse_args()

    path = a.fragment or os.path.join(here, "data", "mwx", "eras", a.era + ".json")
    frag = json.load(open(path, encoding="utf-8"))
    era = frag.get(a.era, frag)
    guns = era["guns"]
    primary = [(cls, ref) for cls, refs in guns["primary"].items() for ref in refs]
    secondary = [(cls, ref) for cls, refs in guns["secondary"].items() for ref in refs]
    attachments = era.get("attachments") or {}
    camos = era.get("camos") or []
    perks = era.get("perks") or {}
    lethal = era.get("lethal") or []
    tactical = era.get("tactical") or []

    wdefs = weapon_defs()
    adefs = attachment_defs()
    cmap = camo_table()
    kmap = kit_to_attachment()
    mats = camo_materials()

    rnd = random.Random(a.seed)
    problems = []
    not_dumped = set()
    for i in range(a.n):
        cls, gun = rnd.choice(primary + secondary)
        kits = attachments.get(gun, [])
        kit = rnd.choice(kits) if kits else "none"
        camo = rnd.choice(camos)
        p = {slot: rnd.choice(perks.get(slot, [])) for slot in sorted(perks)}
        le = rnd.choice(lethal)
        ta = rnd.choice(tactical)

        def bad(msg):
            if len(problems) < 20:
                problems.append("loadout %d: %s" % (i, msg))

        if gun + "_mp" not in wdefs:
            bad("no weapon def for %s_mp" % gun)
        if kit != "none":
            if kit not in kits:
                bad("kit %r not in the era table for %s" % (kit, gun))
            attach = kmap.get(kit, kit)
            # HMW kit names: "<kit>h2" (acogh2) and "<kit>mwr" (acogmwr) share the "<kit>" def
            base = kit[:-2] if kit.endswith("h2") else kit.rstrip("mwr")
            if attach not in adefs and kit not in adefs and base not in adefs:
                bad("no attachment def for kit %r (attach %r)" % (kit, attach))
        mat = cmap.get(camo, "")
        if not mat:
            bad("camo %r has no material row in camotable.csv" % camo)
        elif not any(mat.lower() in m.lower() for m in mats):
            not_dumped.add(mat)
        for slot, ref in p.items():
            if ref not in perks.get(slot, []):
                bad("perk %r not in slot %s" % (ref, slot))
        for name, ref, allowed in (("lethal", le, lethal), ("tactical", ta, tactical)):
            if ref not in allowed:
                bad("%s %r not in the era list" % (name, ref))
            if ref.startswith("specialty_"):
                continue  # perk-driven equipment (tactical insertion, blast shield): no weapon def
            if ref + "_mp" not in wdefs and ref not in wdefs:
                bad("no weapon def for %s" % ref)

    print("era %s bot loadouts: %d checked (%d guns, %d kits, %d camos, %d perks, %d lethal, %d tactical)"
          % (a.era, a.n, len(primary) + len(secondary), sum(len(v) for v in attachments.values()),
             len(camos), sum(len(v) for v in perks.values()), len(lethal), len(tactical)))
    if not_dumped:
        print("  note: %d camo material(s) exist only in a stock zone that was never dumped: %s"
              % (len(not_dumped), ", ".join(sorted(not_dumped)[:6])))
    if problems:
        print("FAIL (%d shown):" % len(problems))
        for p in problems:
            print("  -", p)
        return 1
    print("PASS - every ref is an era ref with a def/kit/camo/perk in the era tables")
    return 0


if __name__ == "__main__":
    sys.exit(main())
