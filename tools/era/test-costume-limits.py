#!/usr/bin/env python3
"""Offline check of the costume table's engine limits for all 142 maps (v18).

The engine registers the costume models per category and refuses a table that exceeds the limits
(MODES, lane 2: "too many gloves models registered: limit 32", "too many shirt models: limit 256").
Our client rebuilds the table per map: HMW's own rows + the WaW/AW armies + the TWO armies of the map
that loads. This script counts the resulting models for every map and fails when one goes over.

Inputs: the dumped HMW costume table (hmw_pre_gfx), reports\\ERA\\map-armies.tsv,
reports\\ERA\\port-armies.tsv, and armies.cpp (the WaW/AW army tables).

    python tools\\era\\test-costume-limits.py [--table <dump.csv>]
"""
import argparse
import collections
import csv
import os
import re
import sys

MAPS = r'F:\hmw-workspace\reports\ERA\map-armies.tsv'
PORT = r'F:\hmw-workspace\reports\ERA\port-armies.tsv'
ARMIES_CPP = r'F:\hmw-client-era-mwr\src\client\component\armies.cpp'
TABLE = r'F:\hmw-workspace\work\faults\game\dump\assets\mp\costumemodeltable.csv'

LIMITS = {'shirt': 256, 'gloves': 32, 'head': 4096}   # the head limit is high: the stock table
                                                      # already registers 1932 heads


def load_table(path):
    """category -> set(models) and rows, from the dumped HMW costume table."""
    models = collections.defaultdict(set)
    rows = collections.Counter()
    for r in csv.reader(open(path, encoding='utf-8', errors='replace', newline='')):
        if len(r) < 14:
            continue
        cat = r[1].strip().lower()
        if not cat:
            continue
        rows[cat] += 1
        models[cat].add(r[0].strip().lower())
        if r[7].strip():
            models[cat].add(r[7].strip().lower())
    return models, rows


def load_waw_aw():
    """the WaW/AW rows armies.cpp adds: (shirt models, head models, gloves models)."""
    text = open(ARMIES_CPP, encoding='utf-8', errors='replace').read()
    shirts, heads, gloves = set(), set(), set()

    block = text.split('class_defs[] =')[1].split('};')[0]
    waw_classes = dict(re.findall(r'\{"([a-z]+)",\s*"([a-z]+)"\}', block))

    for faction, prefix, hands, hands_sniper in re.findall(
            r'\{"([a-z_]+)",\s*"[a-z]+",\s*"(char_[a-z0-9_]+)",\s*"[a-z_]+",\s*"[!a-z]+",\s*"([a-z0-9_]+)"'
            r'(?:,\s*"([a-z0-9_]+)")?', text):
        for waw_cls in waw_classes.values():
            shirts.add((prefix + 'body_' + waw_cls).lower())
            heads.add((prefix + 'head_' + waw_cls).lower())
        gloves.add(hands.lower())
        if hands_sniper:
            gloves.add(hands_sniper.lower())

    # AW: aw_armies[] carries explicit body/head names per class
    for army_block in re.findall(r'\{aw_environment.*?\}\},', text, re.S):
        for body, head in re.findall(r'\{"([a-z0-9_]+)",\s*"[a-z0-9_]+",\s*"[a-z0-9_]+",\s*"([a-z0-9_]+)"\}',
                                     army_block):
            shirts.add(body.lower())
            heads.add(head.lower())

    return shirts, heads, gloves


def load_port_armies():
    out = {}
    for r in csv.DictReader(open(PORT, encoding='utf-8', newline=''), delimiter='\t'):
        entry = out.setdefault(r['army'], {'shirt': set(), 'head': set(), 'gloves': set()})
        entry['shirt'].add(r['body'].lower())
        entry['head'].add(r['head'].lower())
        entry['gloves'].add(r['hands'].lower())
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--table', default=TABLE)
    args = ap.parse_args()

    if not os.path.isfile(args.table):
        print('no costume table dump at %s (dump it: dumpasset stringtable mp/costumemodeltable.csv hmw_pre_gfx)'
              % args.table)
        return 2

    base, base_rows = load_table(args.table)
    waw_shirts, waw_heads, waw_gloves = load_waw_aw()
    port = load_port_armies()
    maps = list(csv.DictReader(open(MAPS, encoding='utf-8', newline=''), delimiter='\t'))

    print('HMW table: %d rows | shirts %d, heads %d, gloves %d'
          % (sum(base_rows.values()), len(base['shirt']), len(base['head']), len(base['gloves'])))
    print('always added (WaW/AW): shirts %d, heads %d, gloves %d'
          % (len(waw_shirts), len(waw_heads), len(waw_gloves)))

    worst = {'shirt': 0, 'head': 0, 'gloves': 0}
    failures = []
    for m in maps:
        shirts = set(base['shirt']) | waw_shirts
        heads = set(base['head']) | waw_heads
        gloves = set(base['gloves']) | waw_gloves

        for ref in (m['allies'], m['axis']):
            army = port.get(ref)
            if army:
                shirts |= army['shirt']
                heads |= army['head']
                gloves |= army['gloves']

        counts = {'shirt': len(shirts), 'head': len(heads), 'gloves': len(gloves)}
        for cat, count in counts.items():
            worst[cat] = max(worst[cat], count)
            if count > LIMITS[cat]:
                failures.append('%s: %s %d > %d' % (m['map'], cat, count, LIMITS[cat]))

    print('worst over all %d maps: shirts %d/%d, heads %d/%d, gloves %d/%d'
          % (len(maps), worst['shirt'], LIMITS['shirt'], worst['head'], LIMITS['head'],
             worst['gloves'], LIMITS['gloves']))
    if failures:
        print('FAIL (%d):' % len(failures))
        for f in failures[:20]:
            print('  -', f)
        return 1

    print('PASS - every map stays inside the engine limits')
    return 0


if __name__ == '__main__':
    sys.exit(main())
