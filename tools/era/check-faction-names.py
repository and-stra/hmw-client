#!/usr/bin/env python3
"""Every asset name built from a faction ref must exist (v22 point 1).

    python tools\\era\\check-faction-names.py

HMW builds asset names from the faction ref by concatenation (`"com_plasticcase_" + ref` in
h2_killstreaks\\_airdrop), and since v17 the stock maps answer MWR-only refs (`opfor_mwr`,
`russian_mwr`) - which built `com_plasticcase_opfor_mwr`, a name no zone ships (lane 2, Crash).

`mwx_armies::mwx_crate_base_ref` maps such a ref back to its base. This check mirrors that mapping and
verifies the crate of **every** ref our arenas answer and every factions.cpp row carries against the
game's own asset lists. The row's other assets (emblem, head icon, music, flags) are checked too; a name
that our own zone parts ship (`faction_128_*`, `waw_*`, `at_`/`se_`, the WaW flag icons) is reported as
SKIP, because those lists are H1/HMW's and do not contain our parts.
"""
import glob
import io
import os
import re

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = r'F:\hmw-workspace\reports\ERA\faction-names.tsv'
LISTS = (
    r'F:\refs\dumps\patch_common_mp\patch_common_mp.csv',
    r'F:\refs\dumps\hmw_patch_common_mp_hmw_patch_common_mp.csv',
    r'F:\refs\dumps\game-newpc\patch_ui_mp\patch_ui_mp.csv',
    r'F:\refs\dumps\ui_mp\ui_mp.csv',
)
ZONE_DIRS = (r'F:\asset_listing\h1',)

# shipped by our own zone parts, so not in the H1/HMW lists above
OUR_ZONE_PREFIXES = ('faction_128_', 'waw_', 'at_', 'se_', 'hudicon_', 'mwx_')

# mwx_armies::mwx_crate_base_ref + mwx_team_crate_model, mirrored
BASE_REF = {
    'opfor_mwr': 'opfor',
    'russian_mwr': 'russian',
    'marines_mwr': 'marines',
    'sas_mwr': 'sas',
}
CRATE = {
    'opfor': 'com_plasticcase_arab',
    'marines': 'com_plasticcase_rangers',
    'marines_waw': 'com_plasticcase_rangers',
    'rangers': 'com_plasticcase_rangers',
    'sas': 'com_plasticcase_taskforce141',
    'tf141': 'com_plasticcase_taskforce141',
    'russian': 'com_plasticcase_ussr',
    'japanese': 'com_plasticcase_militia',
    'german': 'com_plasticcase_militia',
}

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def base_ref(ref):
    if ref in BASE_REF:
        return BASE_REF[ref]
    if ref.endswith('_mwr'):
        return ref[:-4]
    return ref


def crate_of(ref):
    base = base_ref(ref)
    return CRATE.get(base, 'com_plasticcase_' + base)


def asset_names():
    names = set()
    for path in LISTS:
        if not os.path.isfile(path):
            continue
        for line in io.open(path, encoding='utf-8', errors='replace'):
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            if ',' in line:
                parts = line.split(',')
                for part in parts[1:4]:
                    part = part.strip()
                    if part:
                        names.add(part)
            else:
                names.add(line)
    for folder in ZONE_DIRS:
        for path in glob.glob(os.path.join(folder, '*.zone')):
            for line in io.open(path, encoding='utf-8', errors='replace'):
                line = line.strip()
                if not line or ',' not in line:
                    continue
                _, name = line.split(',', 1)
                names.add(name.strip())
    return names


def arena_refs():
    path = os.path.join(REPO, 'src', 'client', 'component', 'arena.cpp')
    text = io.open(path, encoding='utf-8', errors='replace').read()
    refs = set()
    for match in re.finditer(r'\{"(mp_[a-z0-9_]+)",\s*"([a-z0-9_]+)",\s*"([a-z0-9_]+)"', text):
        refs.add(match.group(2))
        refs.add(match.group(3))
    return refs


ROW = re.compile(r'\{"([a-z0-9_]+)",\s*"[a-z0-9_]+",\s*"[A-Za-z0-9_]+",\s*"[A-Za-z0-9_]+",'
                 r'\s*"([^"]*)",\s*"([^"]*)",\s*"([^"]*)",\s*"([^"]*)",\s*"([^"]*)",\s*"([^"]*)"'
                 r'(?:,\s*"([^"]*)")?')


def faction_rows():
    """[(ref, the row's own crate or "", [other assets])] from factions.cpp"""
    path = os.path.join(REPO, 'src', 'client', 'component', 'factions.cpp')
    text = io.open(path, encoding='utf-8', errors='replace').read()
    out = []
    for match in ROW.finditer(text):
        ref = match.group(1)
        emblem, emblem_soft, voice, spawn, victory, head_icon, crate = match.groups()[1:8]
        crate = crate or ''
        assets = [value for value in (emblem, emblem_soft, spawn, victory, head_icon) if value]
        out.append((ref, crate, assets))
    return out


def main():
    names = asset_names()
    if not names:
        raise SystemExit('no asset lists found')

    refs = set(arena_refs())
    for ref, _, _ in faction_rows():
        refs.add(ref)

    own_crates = {ref: crate for ref, crate, _ in faction_rows() if crate}

    fails = 0
    for ref in sorted(refs):
        # the row's own crate wins (factions.cpp column 18); otherwise HMW builds the name by
        # concatenation and mwx_crate_base_ref has to map an MWR ref back to its base
        crate = own_crates.get(ref) or crate_of(ref)
        ok = crate in names
        if not ok and crate.endswith('_mwr'):
            note = 'built from an MWR ref without the base mapping'
        elif ok:
            note = 'in the asset lists'
        elif ref in own_crates:
            note = 'the row\'s own value (its zone part is not in these lists)'
        else:
            note = 'no zone ships it'
        add('crate', '%s -> %s' % (ref, crate), 'PASS' if ok else
            ('SKIP' if ref in own_crates else 'FAIL'), note)
        fails += 0 if ok or ref in own_crates else 1

    for ref, _, assets in faction_rows():
        for asset in assets:
            if asset in names:
                add('row', '%s: %s' % (ref, asset), 'PASS', 'in the asset lists')
            elif asset.startswith(OUR_ZONE_PREFIXES):
                add('row', '%s: %s' % (ref, asset), 'SKIP', 'shipped by our own zone part')
            else:
                # the dump lists carry models/images of two zones only; MWR's own materials and
                # sounds (h1_faction_*, mp_spawn_*) are not in them, so a name that is missing here
                # is reported, not failed - the crate above is the one HMW builds by concatenation
                add('row', '%s: %s' % (ref, asset), 'SKIP', 'not in the H1/HMW dump lists')

    lines = ['# faction refs -> built asset names (tools\\era\\check-faction-names.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(row) for row in rows]
    lines.append('# %d FAIL, %d PASS, %d SKIP over %d ref(s)' % (
        fails, len([r for r in rows if r[2] == 'PASS']), len([r for r in rows if r[2] == 'SKIP']),
        len(refs)))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        if row[2] == 'FAIL':
            print('%-6s %-46s %-5s %s' % (row[0], row[1][:46], row[2], row[3][:44]))
    print('%d FAIL, %d PASS, %d SKIP over %d ref(s) -> %s' % (
        fails, len([r for r in rows if r[2] == 'PASS']), len([r for r in rows if r[2] == 'SKIP']),
        len(refs), OUT))
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
