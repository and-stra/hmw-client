"""Map mp_dome's WaW fx and sound names to H1 stock names by keyword (WAW-PILOT-1 item 3).

No WaW fx or sound name exists in H1's common_mp, so the conversion has two options: a T4
converter (not written yet) or a substitute by name/kind. This writes the candidate table so the
substitution is a decision, not a guess.

    python work\\waw\\fx_sound_map.py <waw zone csv> <h1 listing> <out dir>
"""
import io
import os
import re
import sys

KEYWORDS = {
    'fire': ['fire', 'flame', 'burn'],
    'smoke': ['smoke', 'dust'],
    'explosion': ['explosion', 'explode', 'arty', 'artillery', 'grenade'],
    'spark': ['spark', 'electric', 'ember'],
    'water': ['water', 'splash', 'rain', 'drip'],
    'blood': ['blood', 'gore', 'impact_flesh'],
    'insect': ['insect', 'fly', 'bug'],
    'wind': ['wind', 'leaves', 'foliage'],
    'muzzle': ['muzzle', 'flash'],
    'tracer': ['tracer', 'bullet'],
    'debris': ['debris', 'rubble', 'chunk'],
    'light': ['light', 'glow', 'lamp', 'flare'],
}


def read_names(path, prefixes):
    out = {}
    for line in io.open(path, encoding='utf-8', errors='replace'):
        parts = line.strip().split(',', 1)
        if len(parts) == 2 and parts[0] in prefixes:
            out.setdefault(parts[0], []).append(parts[1].lstrip(','))
    return out


def keywords(name):
    low = name.lower()
    hits = []
    for kind, words in KEYWORDS.items():
        if any(w in low for w in words):
            hits.append(kind)
    return hits


def main():
    waw_csv, h1_listing, out_dir = sys.argv[1:4]
    waw = read_names(waw_csv, {'fx', 'sound'})
    h1 = read_names(h1_listing, {'fx', 'sound'})

    os.makedirs(out_dir, exist_ok=True)
    for kind, prefix in (('fx', 'fx'), ('sound', 'sound')):
        rows = ['waw_name\tkind\tcandidates_h1']
        for name in sorted(waw.get(prefix, [])):
            kinds = keywords(name)
            candidates = []
            for h1_name in h1.get(prefix, []):
                h1_kinds = keywords(h1_name)
                if kinds and set(kinds) & set(h1_kinds):
                    candidates.append(h1_name)
            rows.append('%s\t%s\t%s' % (name, ','.join(kinds) or '-', ','.join(candidates[:4]) or '-'))
        path = os.path.join(out_dir, '%s-map.tsv' % kind)
        io.open(path, 'w', encoding='utf-8', newline='\n').write('\n'.join(rows) + '\n')
        mapped = sum(1 for r in rows[1:] if not r.endswith('\t-'))
        print('%s: %d names, %d with a keyword candidate -> %s' % (kind, len(rows) - 1, mapped, path))


if __name__ == '__main__':
    main()
