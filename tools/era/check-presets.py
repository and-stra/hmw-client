#!/usr/bin/env python3
"""The era's class presets against the game's own defaults (v16 item 5).

For era mwr: the five stock presets must be the five default classes of `mp/classtable.csv` (the
game's own table, dumped from the stock game), and nothing in any preset may name something MWR
does not have - no death streak, no MW2-only equipment (semtex), no foreign gun.

    python tools\\era\\check-presets.py [--fragment data/mwx/eras/mwr.json]
"""
import csv
import json
import os
import sys

STOCK_TABLE = r'F:\refs\binaries\h1_dump\h1_dump\mp\classtable.csv'
FRAGMENT = r'F:\hmw-client-era-mwr\data\mwx\eras\mwr.json'

# what the game's classtable row is called -> the preset field
FIELDS = {
    'loadoutPrimary': 'primary',
    'loadoutPrimaryAttachKit': 'primary_kit',
    'loadoutSecondary': 'secondary',
    'loadoutSecondaryAttachKit': 'secondary_kit',
    'loadoutEquipment': 'lethal',
    'loadoutOffhand': 'tactical',
    'loadoutPerk1': 'perk1',
    'loadoutPerk2': 'perk2',
    'loadoutPerk3': 'perk3',
}

# the MWR kit names in the game table -> the names the CAC/statstable uses
KITS = {'gl': 'glmwr', 'silencer': 'silencermwr', 'reflex': 'reflexmwr', 'acog': 'acogmwr',
        'grip': 'gripmwr', 'thermal': 'thermalmwr', 'holo': 'holosightmwr', 'xmag': 'xmagmwr'}

FORBIDDEN = ('semtex', 'deathstreak', 'specialty_deathstreak', 'h2_', 'iw5_', 'iw6_')


def stock_classes():
    rows = list(csv.reader(open(STOCK_TABLE, encoding='utf-8', errors='replace', newline='')))
    header = rows[0]
    out = []
    for column in range(1, 6):
        entry = {}
        for row in rows[1:]:
            if not row:
                continue
            field = FIELDS.get(row[0])
            if field:
                value = row[column] if column < len(row) else ''
                entry[field] = KITS.get(value, value)
        out.append(entry)
    return out


def main():
    fragment = FRAGMENT
    if '--fragment' in sys.argv:
        fragment = sys.argv[sys.argv.index('--fragment') + 1]

    table = json.load(open(fragment, encoding='utf-8'))['mwr']
    presets = table.get('presets') or []
    problems = []

    if len(presets) != 10:
        problems.append('presets: %d, expected 10' % len(presets))

    # 1. nothing the era does not have
    for i, preset in enumerate(presets):
        for key, value in preset.items():
            if not isinstance(value, str):
                continue
            low = value.lower()
            for bad in FORBIDDEN:
                if bad in low:
                    problems.append('presets[%d] %s: %s names %r (not in MWR)'
                                    % (i, preset.get('name'), key, value))
        if 'deathstreak' in preset or 'death_streak' in preset:
            problems.append('presets[%d] %s: carries a death streak (MWR has none)'
                            % (i, preset.get('name')))

    # 2. the five stock presets against the game's five defaults
    stock = stock_classes()
    for i, expected in enumerate(stock):
        if i >= len(presets):
            break
        preset = presets[i]
        for field, want in expected.items():
            got = preset.get(field)
            if got in (None, '', 'none'):
                got = 'none'
            if want in ('', 'none', 'specialty_null'):
                want = 'none'
            if got != want:
                problems.append('presets[%d] %s: %s is %r, the game default is %r'
                                % (i, preset.get('name'), field, got, want))

    print('presets: %d | stock defaults compared: %d | problems: %d'
          % (len(presets), len(stock), len(problems)))
    for p in problems:
        print('  -', p)
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
