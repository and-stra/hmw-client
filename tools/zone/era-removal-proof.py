#!/usr/bin/env python
"""era-removal-proof - the offline half of the removal rule (AGENTS.md) for the parked list.

Three proofs are needed per group before an asset may leave a zone:
  (a) no asset references it,
  (b) its name is in no GSC/Lua/CSV/menu/fx/sound text, HMW's own included,
  (c) the test-mode missing-asset log stays empty over a run that calls every killstreak,
      mode and menu  -> only MAIN's game run can prove this one.
This script produces (a) and (b), and splits every hit into "inside the group" (the
referencing asset belongs to the same parked gun, so it leaves with it) and "outside"
(something else needs it - a real blocker).

    python era-removal-proof.py --out F:\\hmw-workspace\\reports\\ERA\\removal-proof.md
"""
import argparse
import collections
import json
import os
import re
import sys

GAME = os.environ.get("HMW_GAME_DIR") or r"F:\games\Call of Duty Modern Warfare Remastered"
REPORTS = r"F:\hmw-workspace\reports\ERA"
LISTING_DIR = os.path.join(GAME, "asset_listing", "h1")
TEXT_ROOTS = [
    (r"F:\hmw-client-era-zones\data\mwx", "ours"),
    (os.path.join(GAME, "mwx"), "ours"),
    (r"F:\refs\dumps", "dump"),
    (r"F:\hmw-workspace\work\dump", "dump"),
]
TEXT_EXT = (".gsc", ".lua", ".csv", ".cfg", ".txt", ".menu", ".arena", ".json")
GROUP_RE = re.compile(r"parked (?:gun|namespace) ([a-z0-9_]+)")


def read_removals(path):
    groups = collections.defaultdict(list)
    with open(path, encoding="utf-8") as f:
        head = f.readline().rstrip("\n").split("\t")
        for line in f:
            row = dict(zip(head, line.rstrip("\n").split("\t")))
            groups[row["reason"]].append(row)
    return groups


def group_key(reason):
    m = GROUP_RE.search(reason)
    return m.group(1) if m else reason


def references():
    """(referencing asset, referenced name) from the zone listings and JSON sidecars"""
    pairs = []
    if os.path.isdir(LISTING_DIR):
        for f in os.listdir(LISTING_DIR):
            if not f.endswith(".zone"):
                continue
            zone = f[:-5]
            with open(os.path.join(LISTING_DIR, f), encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    parts = line.rstrip("\r\n").split(",")
                    if len(parts) >= 3:
                        pairs.append(("zone:" + zone, parts[-1]))
    src = os.path.join(GAME, "zonetool")
    if os.path.isdir(src):
        for zone in os.listdir(src):
            root = os.path.join(src, zone)
            for dirpath, _dirs, files in os.walk(root):
                for f in files:
                    if not f.endswith(".json"):
                        continue
                    owner = os.path.splitext(f)[0]
                    try:
                        data = json.load(open(os.path.join(dirpath, f), encoding="utf-8",
                                              errors="replace"))
                    except (ValueError, OSError):
                        continue
                    stack = [data]
                    while stack:
                        node = stack.pop()
                        if isinstance(node, dict):
                            stack.extend(node.values())
                        elif isinstance(node, list):
                            stack.extend(node)
                        elif isinstance(node, str) and 2 < len(node) < 120 and " " not in node:
                            pairs.append((owner, node))
    return pairs


def text_corpus():
    for root, kind in TEXT_ROOTS:
        if not os.path.isdir(root):
            continue
        for dirpath, _dirs, files in os.walk(root):
            for f in files:
                if not f.lower().endswith(TEXT_EXT):
                    continue
                path = os.path.join(dirpath, f)
                try:
                    if os.path.getsize(path) > 8 * 1048576:
                        continue
                    yield path, kind, open(path, encoding="utf-8", errors="replace").read().lower()
                except OSError:
                    continue


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", default=os.path.join(REPORTS, "removals-zones-1.tsv"))
    ap.add_argument("--out", default=os.path.join(REPORTS, "removal-proof.md"))
    args = ap.parse_args(argv)

    groups = read_removals(args.list)
    pairs = references()
    print("# reference pairs: %d" % len(pairs))
    corpus = list(text_corpus())
    print("# text files: %d" % len(corpus))

    # name -> {group} for the parked list, and the group of every referencing asset
    owner_of = {}
    keys = {}
    for reason, rows in groups.items():
        key = group_key(reason)
        keys[reason] = key
        for row in rows:
            owner_of[row["name"]] = key

    def group_of_ref(name):
        """which parked group a referencing asset belongs to, if any"""
        low = name.lower()
        for key in set(keys.values()):
            if key in low:
                return key
        return None

    out = ["# Removal proofs (offline half) - parked list, %d groups" % len(groups), ""]
    out.append("(a) = no other asset references the name, (b) = the name is in no text.")
    out.append("A hit *inside* the group leaves with that group; a hit *outside* is a blocker.")
    out.append("(c) needs MAIN's game run with the missing-asset log; nothing is removed now")
    out.append("(Claude, 24 Dec 16:20: parked content stays until both eras run).")
    out.append("")
    out.append("| group | assets | MB | (a) refs in/out | (b) text in/out | outside refs (top) | verdict |")
    out.append("|---|---|---|---|---|---|---|")
    for reason in sorted(groups, key=lambda r: -len(groups[r])):
        rows = groups[reason]
        key = keys[reason]
        names = set(r["name"] for r in rows)
        size = sum(int(r["bytes"]) for r in rows if r["bytes"] != "-1") / 1048576.0
        ref_in = ref_out = 0
        outside = collections.Counter()
        for owner, target in pairs:
            if target not in names:
                continue
            if owner.startswith("zone:"):
                ref_out += 1          # a zone needs it; the zone is not the group
                outside[owner[5:]] += 1
            elif group_of_ref(owner) == key:
                ref_in += 1
            else:
                ref_out += 1
                outside[owner] += 1
        text_in = text_out = 0
        text_where = collections.Counter()
        for path, kind, text in corpus:
            for name in names:
                low = name.lower()
                if len(low) < 4 or low not in text:
                    continue
                if group_of_ref(os.path.basename(path)) == key:
                    text_in += 1
                else:
                    text_out += 1
                    text_where[kind + ":" + os.path.basename(path)] += 1
        verdict = "clean outside the group" if ref_out == 0 and text_out == 0 else "needs a look"
        out.append("| %s | %d | %.0f | %d / %d | %d / %d | %s | %s |" % (
            reason, len(rows), size, ref_in, ref_out, text_in, text_out,
            ", ".join("%s x%d" % (k, v) for k, v in outside.most_common(3)) or "-",
            verdict))
    out.append("")
    out.append("(a) sources: zone asset listings (`type,,name`) and the JSON sidecars of our zone")
    out.append("sources (materials, weapons, attachments). (b) sources: every .gsc/.lua/.csv/")
    out.append(".cfg/.txt/.menu/.json under data\\mwx, the game's mwx dir and the zone dumps.")
    out.append("A zone listing hit counts as *outside*: the zone needs the name by definition.")
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
