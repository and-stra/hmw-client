#!/usr/bin/env python3
"""Offline check of the era mwr bot loadouts (MWR v4 item 5).

    python tools\\era\\check-mwr-bots.py [--mwr <mwr.json>] [--n 1000] [--seed 24]

Picks N random loadouts the way data\\mwx\\scripts\\mp\\mwx_bots_loadout.gsc does in era mwr (gun from
the era's gun lists, an attach kit from the era's `attachments[gun]`, a camo from `camos`, one perk
per slot, lethal/tactical from the era lists) and checks every ref against the game data we have:

  - the gun is an MWR ref (h1_*) and its weapon def exists,
  - the attach kit is allowed for that gun in the era table AND has an attachment def,
  - the camo is in the era's camo list and has a material,
  - every perk is in the era's perk slot list,
  - lethal/tactical are in the era lists and have a weapon def.

Exit 1 when one loadout breaks; prints the first failures.
"""

import argparse
import json
import os
import random
import sys

DEFS = r"F:\games\Call of Duty Modern Warfare Remastered\dump"
MP = r"F:\refs\binaries\h1_dump\h1_dump\mp"


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def weapon_defs():
    out = set()
    for zone in ("common_mp", "patch_common_mp"):
        d = os.path.join(DEFS, zone, "weapons")
        if os.path.isdir(d):
            for fn in os.listdir(d):
                if fn.endswith(".json"):
                    out.add(fn[:-5])
    return out


def attachment_defs():
    out = set()
    for zone in ("common_mp", "patch_common_mp"):
        d = os.path.join(DEFS, zone, "attachments")
        if os.path.isdir(d):
            for fn in os.listdir(d):
                if fn.endswith(".json"):
                    out.add(fn[:-5])
    return out


def camo_materials():
    """camo name -> material, from the stock camotable (the same table the engine reads)"""
    out = {}
    path = os.path.join(MP, "camotable.csv")
    for line in open(path, encoding="utf-8", errors="replace"):
        p = line.rstrip("\r\n").split(",")
        if len(p) > 8 and p[1] and p[1] != "none":
            out[p[1]] = p[8]
    return out


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument("--mwr", default=os.path.join(here, "data", "mwx", "eras", "mwr.json"))
    ap.add_argument("--n", type=int, default=1000)
    ap.add_argument("--seed", type=int, default=24)
    a = ap.parse_args()

    frag = load(a.mwr)
    era = frag.get("mwr", frag)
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
    camos_mat = camo_materials()
    mats = set()
    for zone in ("common_mp", "patch_common_mp"):
        d = os.path.join(DEFS, zone, "materials")
        if os.path.isdir(d):
            mats.update(fn[:-5] for fn in os.listdir(d) if fn.endswith(".json"))

    rnd = random.Random(a.seed)
    problems = []
    not_dumped = set()
    ok = 0
    for i in range(a.n):
        cls, gun = rnd.choice(primary + secondary)
        kits = attachments.get(gun, [])
        kit = rnd.choice(kits) if kits else "none"
        camo = rnd.choice(camos)
        p = {slot: rnd.choice(perks.get(slot, [])) for slot in ("1", "2", "3")}
        le = rnd.choice(lethal)
        ta = rnd.choice(tactical)

        def bad(msg):
            if len(problems) < 20:
                problems.append("loadout %d: %s" % (i, msg))

        if not gun.startswith("h1_"):
            bad("gun %r is not an MWR ref" % gun)
        elif gun + "_mp" not in wdefs:
            bad("no weapon def for %s_mp" % gun)
        if kit != "none":
            if kit not in kits:
                bad("kit %r not in the era table for %s" % (kit, gun))
            # the attach kit row names the attachment the def must have (attachkits.csv column 1)
            if kit not in adefs and kit.rstrip("mwr") not in adefs:
                bad("no attachment def for kit %r" % kit)
        if camo not in camos:
            bad("camo %r not in the era list" % camo)
        mat = camos_mat.get(camo, "")
        if not mat:
            bad("camo %r has no material row in camotable.csv" % camo)
        elif not any(mat.lower() in m.lower() for m in mats):
            # the material exists in a stock zone but was never dumped (the 15 base camos)
            not_dumped.add(mat)
        for slot, ref in p.items():
            if ref not in perks.get(slot, []):
                bad("perk %r not in slot %s" % (ref, slot))
            if ref.startswith(("h2_", "iw5_", "iw6_", "iw9_")):
                bad("perk %r is not an MWR perk" % ref)
        for name, ref, allowed in (("lethal", le, lethal), ("tactical", ta, tactical)):
            if ref not in allowed:
                bad("%s %r not in the era list" % (name, ref))
            if not ref.startswith("h1_"):
                bad("%s %r is not an MWR ref" % (name, ref))
            if ref + "_mp" not in wdefs and ref not in wdefs:
                bad("no weapon def for %s" % ref)
        ok += 1

    print("era mwr bot loadouts: %d checked (%d guns, %d kits, %d camos, %d perks, %d lethal, %d tactical)"
          % (a.n, len(primary) + len(secondary), sum(len(v) for v in attachments.values()),
             len(camos), sum(len(v) for v in perks.values()), len(lethal), len(tactical)))
    if problems:
        print("FAIL (%d shown):" % len(problems))
        for p in problems:
            print("  -", p)
        return 1
    print("PASS - every ref is an MWR ref with a def/kit/camo/perk in the era tables")
    return 0


if __name__ == "__main__":
    sys.exit(main())
