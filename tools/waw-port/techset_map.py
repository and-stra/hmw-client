"""T4 techset -> H1 techset mapping table for mp_dome (item 2 of the night list).

WaW techset names look like  mc_l_sm_r0c0d0n0s0_clothcharr  (material prefix + feature
tokens + material suffix); H1 names look like  l_sm_lmpb_dc1_r0c0_nfwpf  (feature tokens +
flags). The mapping keeps the feature tokens that both engines share and scores the rest by
token overlap; the material suffix is not part of the H1 name.
"""
import os
import re
import sys

WAW_ZONE = r'F:\hmw-workspace\work\waw\dump\t4\mp_dome\zone_source\mp_dome.zone'
H1_LIST = r'F:\hmw-workspace\work\waw\h1list\asset_listing\h1\common_mp.zone'
OUT = r'F:\hmw-workspace\work\waw\techset-map.tsv'

FEATURES = ('l', 'hsm', 'sm', 'unlit', 'r0', 'r1', 'c0', 'c1', 'd0', 'dc1', 'dn1', 'ds1', 'dg1',
            'n0', 'n1', 's0', 'sd0', 'om0', 'lmpb', 'nfwpf', 'ndw', 'evc', 'glow', 'add')


def read_names(path, prefix):
    names = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            line = line.strip()
            if line.startswith(prefix + ','):
                names.append(line.split(',', 1)[1].lstrip(','))
    return names


def tokens(name):
    parts = re.split(r'[_\s]+', name)
    return [p for p in parts if p]


def normalize(name):
    # WaW's _hsm_ family has no H1 counterpart (same note as tools/mw3-port/techset-overrides.txt)
    return name.replace('hsm', 'sm')


def features(name):
    out = []
    for t in tokens(name):
        if t in FEATURES:
            out.append(t)
        else:
            out.extend(x for x in re.findall(r'[a-z]+\d*', t) if x in FEATURES)
    return out


def main():
    waw = read_names(WAW_ZONE, 'techniqueset')
    h1 = read_names(H1_LIST, 'techset')
    print('WaW techniquesets %d, H1 techsets %d' % (len(waw), len(h1)))

    h1_feat = [(name, set(features(name))) for name in h1]
    rows = []
    kinds = {'exact': 0, 'features': 0, 'none': 0}
    for name in waw:
        f = set(features(normalize(name)))
        exact = next((n for n in h1 if n == name), None)
        if exact:
            rows.append((name, ','.join(sorted(f)), exact, 'exact'))
            kinds['exact'] += 1
            continue
        best = None
        best_score = 0.0
        for candidate, cf in h1_feat:
            if not cf or not f:
                continue
            score = len(f & cf) / float(len(f | cf))
            if score > best_score:
                best, best_score = candidate, score
        if best and best_score >= 0.4:
            rows.append((name, ','.join(sorted(f)), best, 'features %.2f' % best_score))
            kinds['features'] += 1
        else:
            rows.append((name, ','.join(sorted(f)), '', 'none'))
            kinds['none'] += 1

    with open(OUT, 'w', encoding='utf-8', newline='\n') as f:
        f.write('waw_techset\tfeatures\th1_techset\tmatch\n')
        for row in rows:
            f.write('\t'.join(row) + '\n')

    print('exact %d, features %d, none %d -> %s' % (kinds['exact'], kinds['features'], kinds['none'], OUT))
    print('sample:')
    for row in rows[:8]:
        print('  %-42s %-24s %-34s %s' % row)


if __name__ == '__main__':
    main()

