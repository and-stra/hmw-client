"""WaW fx -> H1 stock fx substitution table for all 23 maps (WAW-PILOT-1 item 3, the fallback).

The T4 FxEffectDef converter exists but the H1 stage crashes on mp_airfield's DECAL elements, so
the maps can also be built with the WaW effect names *substituted* by H1 stock effects. This writes
one candidate per WaW effect name (the fx names of all 23 zones) so the substitution is a decision
with evidence, not a guess.

    python work\\waw\\fx_substitutes.py <t4 dump dir> <h1 listing> <out.tsv>
"""
import io
import os
import re
import sys

# WaW effect name token -> H1 effect name tokens (the words H1 uses for the same thing)
SYNONYMS = {
    'fire': ['fire', 'flame', 'burn'],
    'smoke': ['smoke', 'dust'],
    'dust': ['dust', 'dirt'],
    'explosion': ['explosion', 'explode', 'exp'],
    'arty': ['artillery', 'arty', 'explosion'],
    'spark': ['spark', 'electric', 'ember'],
    'water': ['water', 'splash', 'ripple'],
    'blood': ['blood', 'gore', 'flesh'],
    'insect': ['insect', 'fly', 'bug', 'swarm'],
    'wind': ['wind', 'leaves', 'foliage'],
    'muzzle': ['muzzle', 'flash'],
    'tracer': ['tracer', 'bullet'],
    'debris': ['debris', 'rubble', 'chunk', 'dirt'],
    'light': ['light', 'glow', 'lamp', 'flare'],
    'glow': ['glow', 'light'],
    'godray': ['godray', 'light', 'shaft'],
    'mist': ['mist', 'fog', 'smoke'],
    'bubble': ['bubble', 'water'],
    'wake': ['wake', 'water'],
    'splash': ['splash', 'water'],
}


def zone_names(path, prefix):
    names = []
    for line in io.open(path, encoding='utf-8', errors='replace'):
        line = line.strip()
        if line.startswith(prefix + ','):
            parts = line.split(',')
            names.append(parts[-1].lstrip(','))
    return names


def kinds(name):
    low = name.lower()
    out = []
    for kind, words in SYNONYMS.items():
        if any(w in low for w in words):
            out.append(kind)
    return out


def main():
    t4_root, h1_listing, out_path = sys.argv[1:4]

    waw = {}
    for map_name in sorted(os.listdir(t4_root)):
        zone = os.path.join(t4_root, map_name, 'oat', 'zone_source', '%s.zone' % map_name)
        if not os.path.isfile(zone):
            continue
        for name in zone_names(zone, 'fx'):
            waw.setdefault(name, set()).add(map_name)
    h1 = zone_names(h1_listing, 'fx')

    rows = ['waw_fx\tmaps\tkind\tbest_h1\tscore\talternatives']
    mapped = 0
    for name in sorted(waw):
        want = set(kinds(name))
        scored = []
        for candidate in h1:
            have = set(kinds(candidate))
            if not want or not have:
                continue
            overlap = len(want & have)
            if not overlap:
                continue
            score = overlap / float(len(want)) + 0.5 * (len(want & have) / float(len(want | have)))
            scored.append((score, candidate))
        scored.sort(reverse=True)
        best = scored[0][1] if scored else '-'
        if scored:
            mapped += 1
        rows.append('%s\t%d\t%s\t%s\t%.2f\t%s' % (
            name, len(waw[name]), ','.join(sorted(want)) or '-', best,
            scored[0][0] if scored else 0.0,
            ','.join(c for _, c in scored[1:4]) or '-'))

    io.open(out_path, 'w', encoding='utf-8', newline='\n').write('\n'.join(rows) + '\n')
    print('%d WaW effect names, %d with an H1 candidate -> %s' % (len(waw), mapped, out_path))


if __name__ == '__main__':
    main()
