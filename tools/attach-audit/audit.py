#!/usr/bin/env python3
"""Attachment audit: every CAC gun x the attachment roles the CAC offers (P34, P31, P32).

Static and read-only. It answers three questions without starting the game:

  P34  which gun of a class is missing a kit the rest of the class has (and which one
       carries a kit the rest of the class does not)
  P31  which gun offers two kits of the same role (two silencers, two red dots)
  P32  which offered kit has no row in the gun's stat table (the CAC then draws no bars)

Sources (all read-only)
  tools/weapon-check/cac-kits.txt        the CAC's weapon -> kit -> attachment list, dumped
                                         from the running game (dump-cac-kits.ps1). This is
                                         the deployed offer: def attachments + the kit's
                                         weapon-class column of mp/attachkits.csv.
  work/dump/*/weapons/<gun>_mp.json      the weapon defs: MWR DLC (hmw_mwr_weapons), HMW DLC
                                         (hmw_nightshade), HMW stock (hmw_ar1/hmw_smg/
                                         hmw_shotgun), AW crossbow (hmw_aw_weapons)
  GAME/dump/patch_common_mp/weapons      the stock MWR defs as HMW ships them
  tools/zone/repack.ps1 $DEF_ATTACH_ADD  attachments the zone build appends to a def
  src/client/component/attach_kits.cpp   the MWR kits the client adds to HMW's
                                         mp/attachkits.csv (ref, attaches, classes, template)
  src/client/component/stock_weapons_data.hpp
                                         the mp/statstable.csv rows the client ships: columns
                                         11..40 are the per-gun attachment list, 41..45 the
                                         stat bars. A kit the CAC offers but this row does not
                                         list has no stats for that gun.
  F:/refs/binaries/h1_dump/h1_dump/mp/   stock MWR attachkits.csv (kit -> classes) and
                                         attachmenttable.csv (the stat row of an attachment)
  reports/Q20-attach-matrix.md           the workbench mount matrix (V/W/stat/no-tag) - the
                                         "would the model mount it" evidence for a missing kit
  GAME/asset_listing/h1/*.zone           the loaded asset set (icon presence)

Cell states in matrix.tsv
  ok          one kit of that role is offered, the class has it, and the stat row lists it
  missing     the class has the role, the def/offer does not (P34)
  extra       offered although the class does not have the role (P34, the other direction)
  dup         two kits of the same role on one gun (P31)
  no-stats    offered but the gun's statstable row does not list it (P32)
  should-not  offered although the base model already has it (integrated silencer)
  no-kits     the gun offers no kit at all
  -           not part of the class's set

Usage
  python tools/attach-audit/audit.py [--out F:\\hmw-workspace\\work\\attach-audit]
"""

from __future__ import annotations

import argparse
import ast
import json
import os
import re
import sys
from collections import OrderedDict, defaultdict

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace"
DUMP = os.path.join(WORK, "work", "dump")
REFS_H1 = r"F:\refs\binaries\h1_dump\h1_dump\mp"
Q20 = os.path.join(WORK, "reports", "Q20-attach-matrix.md")

CLASS_OF_ID = {0: "ast", 1: "snp", 2: "lmg", 3: "smg", 4: "sht", 5: "pst", 6: "-"}
CLASS_ORDER = ["ast", "smg", "lmg", "snp", "sht", "pst"]

ROLE_RULES = [
    (r"^silencer", "silencer"),
    (r"^reflexvar", "reflexvar"),
    (r"^(reflex|reddot|mars)", "reflex"),
    (r"^holo", "holo"),
    (r"^acog", "acog"),
    (r"^thermal", "thermal"),
    (r"^(fore)?grip", "grip"),
    (r"^(gl|m203)", "gl"),
    (r"^(sho|shotgun|masterkey)", "underbarrel"),
    (r"^(longbarrel|varzoom|augscope|f2000scope|zoom)", "longbarrel"),
    (r"^xmag", "xmag"),
    (r"^(heartbeat|sensor)", "heartbeat"),
    (r"^fmj", "fmj"),
    (r"^fastfire", "fastfire"),
    (r"^rof", "rof"),
    (r"^stock", "stock"),
    (r"^quickdraw", "quickdraw"),
    (r"^akimbo", "akimbo"),
    (r"^dualmag", "dualmag"),
    (r"^tacknife", "tacknife"),
]
# sights may coexist on one gun (red dot + reflex variant, red dot + holo)
MULTI_OK = {"reflex", "reflexvar", "holo", "acog", "thermal"}
ROLE_ORDER = ["acog", "reflex", "reflexvar", "holo", "thermal", "silencer", "grip", "gl",
              "underbarrel", "longbarrel", "xmag", "heartbeat", "fmj", "fastfire", "rof",
              "stock", "quickdraw", "akimbo", "dualmag", "tacknife", "other"]
Q20_FAMILY = {"acog": "acog", "reflex": "reflex", "reflexvar": "reflexvar", "holo": "holo",
              "thermal": "thermal", "silencer": "silencer", "grip": "grip", "gl": "gl",
              "underbarrel": "underbarrel", "longbarrel": "longbarrel/zoom", "xmag": "stat-only",
              "heartbeat": "heartbeat"}

# cac-kits.txt was dumped on 7 Dec; two later decisions changed the offer, so the tool
# applies them to the dumped list (documented, dated - drop this once the dump is redone):
#   Q21B (7 Dec) + X20 (10-11 Dec): the MWR sensor is retired (its kit row is offered for no
#   weapon class) and every gun that had it uses HMW's MW2 `heartbeat` kit instead.
RETIRED_KITS = {"heartbeatmwr": "heartbeat"}
# SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the crossbow loses the heartbeat sensor completely (the
# X20 def add skips it, its stat cell is gone). The dump predates the fix, so drop the kit from its
# dumped list here - drop this line once cac-kits.txt is dumped again.
DROPPED_KITS = {"iw5_exocrossbow": {"heartbeat"},
                # SIDE-ATTACH-FIX-2: white thermal ADS screen on the two ported ARs -> not offered
                "h2_cm901": {"thermal"}, "h2_g36c": {"thermal"}}
# attachment names that only MWR has - a HMW (h2_*/iw5_*) statstable row carrying one is a
# copy of an MWR row (the kit names of that gun are different, so the CAC has no stat row)
MWR_ONLY_NAMES = {"acogmwr", "holosightmwr", "reflexmwr", "reflexvarmwr", "thermalmwr",
                  "gripmwr", "glmwr", "glpremwr", "masterkeymwr", "masterkeypremwr",
                  "silencermwr", "xmagmwr", "longbarrelmwr", "heartbeatmwr", "akimbomwr",
                  "tacknifemwr"}


def role_of(name: str) -> str:
    n = name.lower()
    n = re.sub(r"^(mwr|h2|iw6|iw5|aw|codol)", "", n)
    n = re.sub(r"(mwr|h2|iw6|iw5|ar|smg|lmg|sniper|pistol|shotgun|snp|sht|pst|ast)$", "", n)
    for pattern, role in ROLE_RULES:
        if re.match(pattern, n):
            return role
    return "other"


def read_cac_kits(path):
    guns = OrderedDict()
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            c = line.split("|")
            if len(c) < 3:
                continue
            kits = OrderedDict()
            if len(c) > 3 and c[3]:
                for kit in c[3].split(","):
                    if not kit or kit.startswith("ERR:"):
                        continue
                    ref, _, attaches = kit.partition("=")
                    ref = RETIRED_KITS.get(ref, ref)
                    attaches = "+".join(RETIRED_KITS.get(x, x) for x in attaches.split("+"))
                    kits[ref] = [a for a in attaches.split("+") if a]
            for ref in DROPPED_KITS.get(c[2], ()):
                kits.pop(ref, None)
            guns[c[2]] = (c[0], kits)
    return guns


def parse_repack_attach_add(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    m = re.search(r"\$DEF_ATTACH_ADD\s*=\s*@\{(.*?)\n\}\n", text, re.S)
    if not m:
        return {}
    return {dm.group(1): [a.strip().strip("'") for a in dm.group(2).split(",") if a.strip()]
            for dm in re.finditer(r"'([a-z0-9_]+_mp)'\s*=\s*@\(([^)]*)\)", m.group(1))}


def parse_stock_attach_fixes(path):
    """stock_weapons.cpp: the ATTACH-FIT-1 add/remove tables (def + stat row) -> (adds, removes),
    each a list of dicts {gun, kit, attach1, attach2}."""
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()

    def table(name):
        m = re.search(name + r"\[\]\s*=\s*\{(.*?)\n\t\t\};", text, re.S)
        if not m:
            return []
        out = []
        for rm in re.finditer(r'\{"([a-z0-9_]+)",\s*"([a-z0-9_]+)",\s*"([a-z0-9_]*)",\s*"([a-z0-9_]*)"\}', m.group(1)):
            out.append({"gun": rm.group(1), "kit": rm.group(2), "attach1": rm.group(3),
                        "attach2": rm.group(4)})
        return out

    return table("attachment_add_rows"), table("attachment_remove_rows")


def parse_client_kits(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    m = re.search(r"kit_rows\[\]\s*=\s*\{(.*?)\n\t\t\};", text, re.S)
    if not m:
        return OrderedDict()
    rows = OrderedDict()
    for rm in re.finditer(r'\{"([a-z0-9_]+)",\s*"([a-z0-9_]*)",\s*"([a-z0-9_]*)",\s*"([^"]*)",\s*"([a-z0-9_]+)"', m.group(1)):
        rows[rm.group(1)] = {"attach1": rm.group(2), "attach2": rm.group(3),
                             "classes": rm.group(4).split(), "template": rm.group(5)}
    return rows


def parse_stat_rows(path):
    """stock_weapons_data.hpp: the statstable rows the client ships -> ref -> {attaches, stats, guid}"""
    out = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    for rm in re.finditer(r'\t\t\{ (".*?) \},\n', text):
        try:
            vals = ast.literal_eval("[" + rm.group(1) + "]")
        except Exception:
            continue
        if len(vals) < 46 or not vals[4]:
            continue
        out[vals[4].lower()] = {
            "attaches": [v.lower() for v in vals[11:41] if v],
            "stats": vals[41:46],
            "guid": vals[49] if len(vals) > 49 else "",
            "prod": vals[66] if len(vals) > 66 else "",
            "name": vals[3],
        }
    return out


def parse_q20(path):
    grid = {}
    if not os.path.exists(path):
        return grid
    with open(path, encoding="utf-8", errors="replace") as f:
        head = None
        for line in f:
            if not line.startswith("|"):
                continue
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if cells[0] == "gun":
                head = cells
                continue
            if head and len(cells) == len(head):
                grid[cells[0]] = {head[i]: cells[i] for i in range(2, len(head))}
    return grid


def load_attachtable(path):
    names = set()
    if not os.path.exists(path):
        return names
    with open(path, encoding="utf-8", errors="replace") as f:
        for i, line in enumerate(f):
            cells = line.strip().split(",")
            if i == 0 or len(cells) < 5:
                continue
            for c in (3, 4):
                if cells[c].strip():
                    names.add(cells[c].strip().lower())
    return names


def load_attachkits(path):
    rows = []
    if not os.path.exists(path):
        return rows
    with open(path, encoding="utf-8", errors="replace") as f:
        for i, line in enumerate(f):
            cells = [c.strip() for c in line.strip().split(",")]
            if i == 0 or len(cells) < 12:
                continue
            rows.append({"ref": cells[1], "attaches": [c for c in cells[2:6] if c],
                         "classes": cells[6].split(), "image": cells[10], "name": cells[8]})
    return rows


def load_assets(game):
    names = set()
    listing = os.path.join(game, "asset_listing", "h1")
    if not os.path.isdir(listing):
        return names
    for fn in os.listdir(listing):
        if fn.endswith(".zone"):
            with open(os.path.join(listing, fn), encoding="utf-8", errors="replace") as f:
                for line in f:
                    c = line.find(",")
                    if c > 0:
                        names.add(line[c + 1:].strip().lower())
    return names


def find_def(gun, def_dirs):
    for d in def_dirs:
        p = os.path.join(d, gun + "_mp.json")
        if os.path.exists(p):
            return p
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=REPO)
    ap.add_argument("--game", default=GAME)
    ap.add_argument("--dump", default=DUMP)
    ap.add_argument("--out", default=os.path.join(WORK, "work", "attach-audit"))
    ap.add_argument("--q20", default=Q20)
    ap.add_argument("--expected", default=os.path.join(WORK, "work", "attach-audit", "expected.tsv"))
    a = ap.parse_args()

    kit_file = os.path.join(a.repo, "tools", "weapon-check", "cac-kits.txt")
    repack = os.path.join(a.repo, "tools", "zone", "repack.ps1")
    client = os.path.join(a.repo, "src", "client", "component", "attach_kits.cpp")
    statfile = os.path.join(a.repo, "src", "client", "component", "stock_weapons_data.hpp")
    stockweapons = os.path.join(a.repo, "src", "client", "component", "stock_weapons.cpp")
    for p in (kit_file, repack, client, statfile, stockweapons):
        if not os.path.exists(p):
            print("missing input: " + p, file=sys.stderr)
            return 2

    guns = read_cac_kits(kit_file)
    def_add = parse_repack_attach_add(repack)
    client_kits = parse_client_kits(client)
    stat_rows = parse_stat_rows(statfile)
    runtime_add, runtime_remove = parse_stock_attach_fixes(stockweapons)
    q20 = parse_q20(a.q20)
    table_names = load_attachtable(os.path.join(REFS_H1, "attachmenttable.csv"))
    stock_kits = {r["ref"]: r for r in load_attachkits(os.path.join(REFS_H1, "attachkits.csv"))}
    assets = load_assets(a.game)

    def_dirs = [os.path.join(a.dump, d, "weapons") for d in
                ("hmw_mwr_weapons", "hmw_nightshade", "hmw_ar1", "hmw_smg", "hmw_shotgun",
                 "hmw_aw_weapons", "hmw_attachments", "crossbow_variants", "assets")]
    def_dirs += [os.path.join(a.game, "dump", "patch_common_mp", "weapons"),
                 os.path.join(a.game, "dump", "common_mp", "weapons")]

    # --- gun table ---------------------------------------------------------------------------
    info = OrderedDict()
    exempt = []
    for gun, (slot, kits) in guns.items():
        path = find_def(gun, def_dirs)
        if not path:
            exempt.append((gun, slot, "no def dump (launcher / killstreak / melee row)"))
            continue
        with open(path, encoding="utf-8", errors="replace") as f:
            d = json.load(f)
        cls = CLASS_OF_ID.get(d.get("weapClass"), "-")
        if d.get("meleeOnly") or "_melee" in gun:
            exempt.append((gun, slot, "melee (no attachment support)"))
            continue
        if not kits:
            exempt.append((gun, slot, "def has no kit offered in the CAC (class %s)" % cls))
            continue
        in_def = [x.lower() for x in (d.get("attachments") or [])]
        added = def_add.get(gun + "_mp", [])
        stat = stat_rows.get(gun)
        family = "mwr" if gun.startswith("h1_") else ("hmw" if gun[:3] in ("h2_", "iw5") else "other")
        dup_entries = sorted({x for x in in_def if in_def.count(x) > 1})
        info[gun] = {
            "slot": slot, "kits": kits, "class": cls, "family": family,
            "dup_entries": dup_entries,
            "def": os.path.relpath(path, a.dump) if path.startswith(a.dump) else os.path.relpath(path, a.game),
            "silenced": bool(d.get("silenced")),
            "def_attaches": sorted(set(in_def) | {x.lower() for x in added}),
            "added": added, "stat": stat,
        }

    # --- ATTACH-FIT-1: the predicted offer after this task's code changes ----------------------
    # The CAC dump is from 7 Dec: the def adds/removes and the new kit rows of the code are applied
    # on top, so the audit describes the deployed state the fit task builds, not the old one.
    # The kit table (ref -> attachments, weapon classes) comes from the dump itself (a kit one gun of
    # a class offers is offered for that class) plus the rows the client adds (attach_kits.cpp).
    kit_table = {}
    for gun, g in info.items():
        for ref, at in g["kits"].items():
            entry = kit_table.setdefault(ref, {"attaches": [x.lower() for x in at], "classes": set()})
            entry["classes"].add(g["class"])
    for ref, row in client_kits.items():
        entry = kit_table.setdefault(ref, {"attaches": [x for x in (row["attach1"], row["attach2"]) if x],
                                           "classes": set()})
        entry["classes"].update(row["classes"])

    for gun, g in info.items():
        def_attaches = set(g["def_attaches"])
        for fix in runtime_add:
            if fix["gun"] == gun:
                def_attaches.add(fix["attach1"].lower())
                if fix["attach2"]:
                    def_attaches.add(fix["attach2"].lower())
        removed = set()
        for fix in runtime_remove:
            if fix["gun"] == gun:
                removed.add(fix["attach1"].lower())
                def_attaches.discard(fix["attach1"].lower())

        # a kit leaves when the def lost one of its attachments
        kits = OrderedDict((ref, at) for ref, at in g["kits"].items()
                           if not (set(x.lower() for x in at) & removed))
        for fix in runtime_add:
            if fix["gun"] != gun or fix["kit"] in kits:
                continue
            entry = kit_table.get(fix["kit"])
            if not entry or g["class"] not in entry["classes"]:
                continue
            at = [x for x in (fix["attach1"], fix["attach2"]) if x]
            if at and all(x.lower() in def_attaches for x in at):
                kits[fix["kit"]] = at
        g["kits"] = kits
        g["def_attaches"] = sorted(def_attaches)

        # the stat row the client ships (our .hpp row, patched by the same tables at runtime)
        if g["stat"]:
            attaches = list(g["stat"]["attaches"])
            for fix in runtime_add:
                if fix["gun"] == gun and fix["kit"] not in attaches:
                    attaches.append(fix["kit"])
            for fix in runtime_remove:
                if fix["gun"] == gun and fix["kit"] in attaches:
                    attaches.remove(fix["kit"])
            g["stat"]["attaches"] = attaches

    # --- the class set: the roles most guns of the class already offer -------------------------
    # The MWR guns (h1_*) and HMW's ported MW2/MW3 guns (h2_*, iw5_*) are different attachment
    # families - they are never compared with each other.
    counts = defaultdict(lambda: defaultdict(int))
    total = defaultdict(int)
    for gun, g in info.items():
        key = (g["family"], g["class"])
        total[key] += 1
        for role in {role_of(k) for k in g["kits"]}:
            counts[key][role] += 1
    class_set = {}
    for key in total:
        need = max(2, (total[key] + 1) // 2)  # a majority of the class's guns, at least two
        class_set[key] = {r: n for r, n in counts[key].items() if n >= need}

    # --- per gun ------------------------------------------------------------------------------
    details = []
    rows = []
    summary = defaultdict(lambda: defaultdict(int))
    for gun, g in info.items():
        cls = g["class"]
        key = (g["family"], cls)
        expected = class_set.get(key, {})
        by_role = defaultdict(list)
        for ref in g["kits"]:
            by_role[role_of(ref)].append(ref)
        cells = {}
        for role in ROLE_ORDER:
            offered = by_role.get(role, [])
            state, why = "-", ""
            if role in expected:
                if not offered:
                    state, why = "missing", "class %s/%s: %d of %d guns have it" % (g["family"], cls, expected[role], total[key])
                elif len(offered) > 1 and role not in MULTI_OK:
                    state, why = "dup", "two kits of one role: " + ", ".join(offered)
                elif len(offered) > 1:
                    state = "ok"
                elif g["stat"] and offered[0] not in g["stat"]["attaches"]:
                    state, why = "no-stats", "statstable row does not list " + offered[0]
                else:
                    state = "ok"
            elif offered:
                state = "extra"
                why = "class %s/%s does not have the role (%d of %d guns)" % (g["family"], cls, counts[key].get(role, 0), total[key])
            if offered and g["silenced"] and role == "silencer":
                state, why = "should-not", "def silenced=1 (integrated suppressor): " + ", ".join(offered)
            elif not offered and g["silenced"] and role == "silencer":
                state, why = "should-not", "def silenced=1 (integrated suppressor): no silencer kit (correct)"
            cells[role] = state
            if state != "-":
                summary[key][state] += 1
            for ref in offered:
                attaches = g["kits"][ref]
                st = state
                if st in ("ok", "extra") and g["stat"] and ref not in g["stat"]["attaches"]:
                    st = "no-stats"
                in_def = all(x.lower() in g["def_attaches"] for x in attaches)
                qfam = Q20_FAMILY.get(role)
                details.append({
                    "gun": gun, "slot": g["slot"], "family": g["family"], "class": cls,
                    "kit": ref, "role": role, "state": st,
                    "in_def": "yes" if in_def else "no",
                    "added_by": "repack" if any(x.lower() in [y.lower() for y in g["added"]] for x in attaches) else "",
                    "in_stat_row": ("?" if not g["stat"] else
                                    ("yes" if ref in g["stat"]["attaches"] else "no")),
                    "table_stat_row": "yes" if ref in table_names else "no",
                    "client_kit": "yes" if ref in client_kits else "no",
                    "icon": ("ok" if stock_kits[ref]["image"].lower() in assets else "missing")
                            if ref in stock_kits and stock_kits[ref]["image"] else "?",
                    "q20_mount": q20.get(gun, {}).get(qfam, "") if qfam else "",
                    "def": g["def"], "why": why,
                })
        rows.append({"gun": gun, "slot": g["slot"], "family": g["family"], "class": cls,
                     "silenced": "yes" if g["silenced"] else "", "cells": cells,
                     "def_attachments": ",".join(g["def_attaches"]),
                     "added": ",".join(g["added"]),
                     "stat_row": "yes" if g["stat"] else "?"})

    # --- ATTACH-FIT-1: every gun against the approved table (expected.tsv) --------------------
    diffs = []
    expected_path = a.expected
    if os.path.exists(expected_path):
        exp = defaultdict(dict)
        with open(expected_path, encoding="utf-8", errors="replace") as f:
            for i, line in enumerate(f):
                cells = line.rstrip("\n").split("\t")
                if i == 0 or len(cells) < 4:
                    continue
                exp[cells[0]][cells[2]] = (cells[3], cells[4] if len(cells) > 4 else "")
        for gun, g in info.items():
            by_role = defaultdict(list)
            for ref in g["kits"]:
                by_role[role_of(ref)].append(ref)
            for role in sorted(set(exp.get(gun, {})) | set(by_role)):
                state, reason = exp.get(gun, {}).get(role, ("not-approved", ""))
                offered = by_role.get(role, [])
                if state == "not-approved":
                    diffs.append([gun, role, state, "offered: " + ",".join(offered),
                                  "role is not in the approved table"])
                    continue
                want = state in ("keep", "add")
                if want and not offered:
                    diffs.append([gun, role, state, "not offered", reason])
                elif want and len(offered) > 1:
                    diffs.append([gun, role, state, "two kits: " + ",".join(offered), reason])
                elif not want and offered:
                    diffs.append([gun, role, state, "offered: " + ",".join(offered), reason])
                elif want and g["stat"] and not any(x in g["stat"]["attaches"] for x in offered):
                    diffs.append([gun, role, state, "no stat row entry: " + ",".join(offered), reason])
    else:
        print("no expected table: " + expected_path, file=sys.stderr)

    # --- write --------------------------------------------------------------------------------
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, "matrix.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("gun\tslot\tfamily\tclass\tsilenced\t" + "\t".join(ROLE_ORDER) + "\tdef_attachments\n")
        for r in rows:
            f.write("\t".join([r["gun"], r["slot"], r["family"], r["class"], r["silenced"]] +
                              [r["cells"].get(role, "-") for role in ROLE_ORDER] +
                              [r["def_attachments"]]) + "\n")

    cols = ["gun", "slot", "family", "class", "kit", "role", "state", "in_def", "added_by",
            "in_stat_row", "table_stat_row", "client_kit", "icon", "q20_mount", "def", "why"]
    with open(os.path.join(a.out, "details.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\t".join(cols) + "\n")
        for d in details:
            f.write("\t".join(str(d[c]) for c in cols) + "\n")

    stock_roles = {c: set() for c in CLASS_ORDER}
    for kit in stock_kits.values():
        for c in kit["classes"]:
            if c in stock_roles:
                stock_roles[c].add(role_of(kit["ref"]))
    with open(os.path.join(a.out, "classes.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("family\tclass\tguns\tstock_mwr_roles\troles_in_class_set\tok\tmissing\textra\tdup\tno-stats\tshould-not\n")
        for key in sorted(total):
            f.write("\t".join(
                [key[0], key[1], str(total[key]),
                 ",".join(sorted(stock_roles.get(key[1], set()))) if key[0] == "mwr" else "-",
                 ",".join("%s(%d)" % (r, n) for r, n in sorted(class_set[key].items()))] +
                [str(summary[key][k]) for k in ("ok", "missing", "extra", "dup", "no-stats", "should-not")]) + "\n")

    with open(os.path.join(a.out, "exempt.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("gun\tslot\twhy\n")
        for gun, slot, why in exempt:
            f.write("%s\t%s\t%s\n" % (gun, slot, why))

    # --- the shipped statstable rows themselves (P32 at the table level) ----------------------
    by_guid = defaultdict(list)
    for ref, row in stat_rows.items():
        by_guid[row["guid"]].append(ref)
    with open(os.path.join(a.out, "statrows.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("finding\tref\tvalue\n")
        for guid, refs in sorted(by_guid.items()):
            if len(refs) > 1 and guid not in ("-1", ""):
                f.write("duplicate GUID\t%s\t%s\n" % (",".join(sorted(refs)), guid))
        for ref, row in sorted(stat_rows.items()):
            if not (ref.startswith("h2_") or ref.startswith("iw5_")):
                continue
            bad = [x for x in row["attaches"] if x in MWR_ONLY_NAMES]
            if bad:
                f.write("HMW gun with MWR attachment names\t%s\t%s\n" % (ref, ",".join(bad)))
        for gun, g in info.items():
            if g["stat"] and not g["stat"]["attaches"]:
                f.write("gun that offers kits has no attachment column\t%s\t%s\n" % (gun, g["class"]))
        for gun, g in info.items():
            if g["silenced"]:
                f.write("integrated suppressor (def silenced=1)\t%s\t%s\n" % (gun, g["class"]))
        for gun, g in info.items():
            if g["dup_entries"]:
                f.write("duplicate attachment entry in the def\t%s\t%s\n" % (gun, ",".join(g["dup_entries"])))

    print("guns %d, rows %d, exempt %d" % (len(rows), len(details), len(exempt)))
    with open(os.path.join(a.out, "differences.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("gun\trole\texpected\tactual\treason\n")
        for d in diffs:
            f.write("\t".join(d) + "\n")
    print("differences to the approved table: %d" % len(diffs))
    for d in diffs[:15]:
        print("  %-18s %-12s %-12s %s" % (d[0], d[1], d[2], d[3]))
    for key in sorted(total):
        print("  %-4s %-4s %2d guns  %s" % (key[0], key[1], total[key], " ".join(
            "%s=%d" % (k, summary[key][k]) for k in ("ok", "missing", "extra", "dup", "no-stats", "should-not"))))
    print("-> " + a.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
