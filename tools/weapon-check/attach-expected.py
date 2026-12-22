#!/usr/bin/env python3
"""The approved attachment table (ATTACH-FIT-1): tasks\\ATTACH-PROPOSAL.md after its "User decisions".

Writes work\\attach-audit\\expected.tsv (gun, slot, family, class, role, state, reason) and
audit.py compares every gun's offered kits against it (differences.tsv, target 0 rows).

State per gun x role
  keep      offered today and stays
  add       the proposal adds it (def append + stat row)
  remove    offered today, goes away
  ruled-out not offered, and not added (no 1P/3P tag, no sense on the gun, built-in)
  none      not part of the gun's class set (the proposal prints ".")

The proposal's tables are the source; this script applies the user decisions that overrode them
(21 Dec 22:45, "Sounds good"):
  decision 1  grip: keep on every MWR SMG (add it on h1_ak74u/h1_mp5 - gripmwr is stat-only, no
              mount tag needed), keep LMG/SHT as proposed, remove it from the two MWR rifles only.
              Overrides the proposal's "grip-rule" removals/ruled-outs on the SMGs.
  decision 2  MWR pistol reflex: as proposed (Prokolot/BR9 ruled out, M9/1911/USP45 unchanged).
  decision 3  a kit without the 1P tag stays ruled out (as proposed).
  decision 6  tactical knife on Beretta 393/FMG9/Glock/PP2000/TMP (as proposed).
  decision 7  Model 1887/Ranger: FMJ + akimbo only (as proposed).
  decision 8  M60E4/SAW/R700 silencer: remove (as proposed).
X20/Q21B (10-11 Dec, before this task): the MW3 heartbeat kit is offered on every primary, so a
heartbeat offer on an HMW primary is kept even where the proposal has no heartbeat column.
SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the AW exocrossbow loses the sensor (def, kit list, stat
row) - its row is a removal; the nine guns without a mount point keep the kit (no model drawn).

usage: python -I attach-expected.py [--proposal F:\\hmw-workspace\\tasks\\ATTACH-PROPOSAL.md]
                                    [--out F:\\hmw-workspace\\work\\attach-audit]
"""
import argparse
import os
import re

WORK = r"F:\hmw-workspace"
CELLS = {"K": "keep", "A": "add", "R": "remove", "X": "ruled-out", ".": "none"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--proposal", default=os.path.join(WORK, "tasks", "ATTACH-PROPOSAL.md"))
    ap.add_argument("--out", default=os.path.join(WORK, "work", "attach-audit"))
    a = ap.parse_args()

    rows = []
    head = None
    section = ""
    with open(a.proposal, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("## "):
                section = line[3:].strip()
                head = None
                continue
            if not line.startswith("|"):
                continue
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if cells[0] == "gun":
                head = cells
                continue
            if not head or len(cells) != len(head) or not cells[0].startswith("h"):
                continue
            gun, slot = cells[0], cells[1]
            for i in range(2, len(head)):
                role = head[i].split()[0].lower()
                word = cells[i].split()[0] if cells[i] else "."
                state = CELLS.get(word)
                if state is None:
                    raise SystemExit("%s/%s: unknown cell %r" % (gun, role, cells[i]))
                reason = cells[i][len(word):].strip()
                rows.append([gun, slot, role, state, reason, section])

    # decision 1: grip stays on the MWR SMGs (add it where it is missing), leaves the MWR rifles.
    # The class comes from the section title (the SMGs are the `mwr-smg` table).
    for r in rows:
        gun, slot, role, state, reason, section = r
        if role != "grip":
            continue
        if "mwr-smg" in section:
            r[3] = "add" if gun in ("h1_ak74u", "h1_mp5") else "keep"
            r[4] = "decision 1: grip stays on the SMGs"
        elif "mwr-ast" in section and state == "remove":
            r[4] = "decision 1: grip leaves the MWR rifles"

    # X20: heartbeat is offered on every primary; the proposal's tables only list it where the class
    # set had it. Keep it wherever it is offered today (matrix.tsv).
    matrix = os.path.join(a.out, "matrix.tsv")
    offered = {}
    if os.path.exists(matrix):
        with open(matrix, encoding="utf-8", errors="replace") as f:
            head = None
            for line in f:
                cells = line.rstrip("\n").split("\t")
                if cells[0] == "gun":
                    head = cells
                    continue
                if not head:
                    continue
                for i in range(5, len(head) - 1):
                    if cells[i] in ("ok", "extra", "no-stats", "dup"):
                        offered.setdefault(cells[0], set()).add(head[i])
    for r in rows:
        if r[2] == "heartbeat" and r[3] == "none" and "heartbeat" in offered.get(r[0], set()):
            r[3] = "keep"
            r[4] = "X20: heartbeat on every primary"
    # ... and the HMW tables have no heartbeat column at all: add the row where the gun offers it.
    have = {(r[0], r[2]) for r in rows}
    slots = {r[0]: (r[1], r[5]) for r in rows}
    for gun, roles in offered.items():
        if "heartbeat" in roles and (gun, "heartbeat") not in have:
            slot, section = slots.get(gun, ("", ""))
            rows.append([gun, slot, "heartbeat", "keep", "X20: heartbeat on every primary", section])

    # The AW exo crossbow is outside the class tables (class "-"): its own two kits stay, no action
    # (ATTACH-PROPOSAL "Coverage").
    for role in ("acog", "reflex"):
        rows.append(["iw5_exocrossbow", "Secondary", role, "keep", "own kits, no class set",
                     "AW exo crossbow (no class, no action)"])

    # SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the crossbow loses the heartbeat sensor completely
    # (def add, kit list and stat row), so its X20 row becomes a removal - this overrides the keep
    # above, which the old matrix (before the fix) still shows.
    for r in rows:
        if r[0] == "iw5_exocrossbow" and r[2] == "heartbeat":
            r[3] = "remove"
            r[4] = "decision 9: the crossbow loses the sensor (def, kit list, stat row)"

    # SIDE-ATTACH-FIX-2: the thermal scope on the two ported ARs shows a white ADS screen (asset,
    # material, overlay, zoom and the def fields match the stock-good ak47/m4 - the ported model's
    # `_thermal_ads` anim is the difference), so the kit is not offered there (user rule).
    for r in rows:
        if r[0] in ("h2_cm901", "h2_g36c") and r[2] == "thermal":
            r[3] = "remove"
            r[4] = "SIDE-ATTACH-FIX-2: white ADS screen, the ported model cannot mount it cleanly"

    os.makedirs(a.out, exist_ok=True)
    out = os.path.join(a.out, "expected.tsv")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write("gun\tslot\trole\tstate\treason\tsection\n")
        for r in rows:
            f.write("\t".join(r) + "\n")

    counts = {}
    guns = {r[0] for r in rows}
    for r in rows:
        counts[r[3]] = counts.get(r[3], 0) + 1
    print("%d rows, %d guns -> %s" % (len(rows), len(guns), out))
    print("  " + " ".join("%s=%d" % (k, v) for k, v in sorted(counts.items())))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
