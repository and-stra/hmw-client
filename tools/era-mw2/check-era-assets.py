#!/usr/bin/env python
# SIDE / integrator (era-int), 24 Dec 2026, v13 item 2: the data cross-check.
#
#   python tools\era-mw2\check-era-assets.py [--joined <json>]
#   -> reports\ERA\era-assets-check.tsv, exit 1 on any FAIL
#
# For every era that has its own lists (mwr, mw2 - era hmw is "today", empty on purpose) it asks
# whether each ref the era offers really exists in the game folder:
#   * guns:        weapon,<ref>_mp          in asset_listing\h1\*.zone
#   * attachments: attachment,<kit>         in the same listings
#   * camos:       the camotable row exists and its image material is in the listings
#   * perks:       the ref is a row of MWR's perktable (dump) or of HMW's perktable (the runtime
#                  table in docs\subsystems\weapons\hmw-reference.md section 3.2)
#   * streaks:     weapon,<ref>
#   * roles:       the ref is checked by its prefix (gun / weapon / attachment / xmodel / material)
# It does not prove the asset loads in a match - that is MAIN's game run. It proves the name is not
# a typo and not a name from another era's content.
import glob
import io
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
LISTING = os.path.join(GAME, 'asset_listing', 'h1')
PERKTABLE = r'F:\refs\binaries\h1_dump\h1_dump\mp\perktable.csv'
CAMOTABLE = r'F:\refs\binaries\h1_dump\h1_dump\mp\camotable.csv'
REFDOC = os.path.join(REPO, 'docs', 'subsystems', 'weapons', 'hmw-reference.md')
OUT = r'F:\hmw-workspace\reports\ERA\era-assets-check.tsv'

rows = []


def add(era, kind, item, state, note=''):
    rows.append((era, kind, item, state, note))


def listing_sets():
    r"""weapon / attachment / material / xmodel names the game has.

    Two sources, because neither alone is current:
      * asset_listing\h1\*.zone - the zone listings, last written 11 Dec 2026 (stock + HMW zones);
      * GAME\zone_source\*.csv - the CSVs the last build of OUR zones was made from (current; the
        tacknife copies, for example, are in mwx_attachments.csv but not in the 11 Dec listing).
    """
    weapons, attachments, materials, models = set(), set(), set(), set()

    def take(kind, name):
        if not name:
            return
        if kind == 'weapon':
            weapons.add(name)
        elif kind == 'attachment':
            attachments.add(name)
        elif kind == 'material':
            materials.add(name.split('/')[-1])
        elif kind == 'xmodel':
            models.add(name)

    for path in glob.glob(os.path.join(LISTING, '*.zone')):
        for line in io.open(path, encoding='utf-8', errors='replace'):
            parts = [p.strip() for p in line.strip().split(',')]
            if len(parts) < 2:
                continue
            take(parts[0], parts[-1])

    for path in glob.glob(os.path.join(GAME, 'zone_source', '*.csv')):
        for line in io.open(path, encoding='utf-8', errors='replace'):
            line = line.strip()
            if not line or line.startswith('//'):
                continue
            parts = [p.strip() for p in line.split(',')]
            if len(parts) < 2:
                continue
            take(parts[0], parts[-1])

    return weapons, attachments, materials, models


def kit_assets():
    """gun ref -> {kit ref: [attachment assets]} from the CAC dump (cac-kits.txt).

    The class code names a kit (acogh2, sho, silencerar); the attachment asset behind it can have
    another name (acog, ...). The dump writes it as kit=asset(+asset2).
    """
    path = os.path.join(REPO, 'tools', 'weapon-check', 'cac-kits.txt')
    out = {}
    if not os.path.isfile(path):
        return out
    for line in io.open(path, encoding='utf-8', errors='replace'):
        parts = line.rstrip('\n').split('|')
        if len(parts) < 4 or parts[0] not in ('Primary', 'Secondary'):
            continue
        gun, kit_list = parts[2], parts[3]
        mapping = {}
        for entry in kit_list.split(','):
            if not entry:
                continue
            if '=' in entry:
                kit, assets = entry.split('=', 1)
                mapping[kit] = [a for a in assets.split('+') if a]
            else:
                mapping[entry] = [entry]
        out[gun] = mapping
    return out


def perk_refs():
    refs = set()
    if os.path.isfile(PERKTABLE):
        for line in io.open(PERKTABLE, encoding='utf-8', errors='replace'):
            for cell in line.split(','):
                cell = cell.strip()
                if cell.startswith('specialty_') or cell.endswith('_mp'):
                    refs.add(cell)
    doc = io.open(REFDOC, encoding='utf-8', errors='replace').read()
    start = doc.find('### 3.2')
    end = doc.find('## 4.')
    if start > 0 and end > start:
        refs |= set(re.findall(r'`((?:specialty_)[a-z0-9_]+)`', doc[start:end]))
    return refs


def camo_rows():
    out = {}
    if os.path.isfile(CAMOTABLE):
        for line in io.open(CAMOTABLE, encoding='utf-8', errors='replace'):
            parts = line.rstrip('\n').split(',')
            if len(parts) > 8 and re.match(r'^\d+$', parts[0]):
                out[parts[1]] = parts[8]
    return out


def main():
    joined_path = r'F:\hmw-workspace\tmp\era-joined.json'
    if '--joined' in sys.argv:
        joined_path = sys.argv[sys.argv.index('--joined') + 1]
    if not os.path.isfile(joined_path):
        raise SystemExit('missing %s (run: python tools\\era\\gen-era.py --dump %s)'
                         % (joined_path, joined_path))
    joined = json.load(io.open(joined_path, encoding='utf-8'))
    eras = joined['eras']

    weapons, attachments, materials, models = listing_sets()
    perks = perk_refs()
    camos = camo_rows()

    def check_ref(era, kind, ref):
        """returns (ok, note) for one ref by its prefix"""
        if not isinstance(ref, str) or ref == '':
            return None, ''
        if ref.startswith('specialty_'):
            if ref in perks:
                return True, 'perk row'
            return False, 'not a perk row in MWR/HMW perktable'
        if ref in weapons:
            return True, 'weapon'
        if ref + '_mp' in weapons:
            return True, 'weapon'
        if ref in attachments:
            return True, 'attachment'
        if ref in camos:
            image = camos[ref]
            if image == '' or image in materials:
                return True, 'camo row'
            return False, 'camo row, image %s missing' % image
        if ref in models:
            return True, 'xmodel'
        if ref.split('/')[-1] in materials:
            return True, 'material'
        if ref.startswith(('h1_', 'h2_', 'iw5_', 'iw9_', 'iw6_')):
            return False, 'no weapon/attachment/material of that name'
        return None, 'unknown class'

    for era in ('mwr', 'mw2'):
        data = eras[era]
        guns = []
        for group in ('primary', 'secondary'):
            for cls, refs in data.get('guns', {}).get(group, {}).items():
                for ref in refs:
                    guns.append(ref)
        bad = []
        for ref in guns:
            if ref.startswith('specialty_'):
                continue
            if ref + '_mp' not in weapons:
                bad.append(ref)
        add(era, 'guns', '%d refs' % len(guns), 'PASS' if not bad else 'FAIL',
            ('no weapon asset: ' + ','.join(bad)) if bad else 'every gun has <ref>_mp')

        kits = 0
        bad = []
        kitmap = kit_assets()
        for gun, refs in data.get('attachments', {}).items():
            mapping = kitmap.get(gun, {})
            for kit in refs:
                kits += 1
                assets = mapping.get(kit, [kit])
                missing = [a for a in assets if a not in attachments]
                if missing:
                    bad.append('%s:%s(%s)' % (gun, kit, ','.join(missing)))
        add(era, 'attachments', '%d kits' % kits, 'PASS' if not bad else 'FAIL',
            ('no attachment asset: ' + ','.join(bad[:6])) if bad else 'every kit is an attachment asset')

        camo_list = data.get('camos', [])
        bad = [c for c in camo_list if c not in camos]
        add(era, 'camos', '%d camos' % len(camo_list), 'PASS' if not bad else 'FAIL',
            ('no camotable row: ' + ','.join(bad)) if bad else 'every camo is a camotable row')

        perk_list = []
        for slot in data.get('perks', {}).values():
            perk_list.extend(slot)
        perk_list.extend(data.get('perk_pro', {}).values())
        bad = [p for p in perk_list if p not in perks]
        add(era, 'perks', '%d refs' % len(perk_list), 'PASS' if not bad else 'FAIL',
            ('not a perk row: ' + ','.join(bad)) if bad else 'every perk is a table row')

        streaks = [s.get('ref') for s in data.get('killstreaks', []) if isinstance(s, dict)]
        bad = [s for s in streaks if s not in weapons]
        add(era, 'killstreaks', '%d refs' % len(streaks), 'PASS' if not bad else 'FAIL',
            ('no weapon asset: ' + ','.join(bad)) if bad else 'every streak is a weapon asset')

        roles = data.get('roles', {}) or {}
        bad, unknown = [], []
        for role, value in roles.items():
            values = value if isinstance(value, list) else [value]
            for one in values:
                ok, note = check_ref(era, 'role', one)
                if ok is False:
                    bad.append('%s=%s (%s)' % (role, one, note))
                elif ok is None:
                    unknown.append('%s=%s' % (role, one))
        add(era, 'roles', '%d roles' % len(roles), 'PASS' if not bad else 'FAIL',
            ('not in the game folder: ' + '; '.join(bad[:5])) if bad else
            ('every role resolves; unknown class: ' + ','.join(unknown[:3]) if unknown else
             'every role resolves to an asset'))

    fails = [r for r in rows if r[3] == 'FAIL']
    lines = ['# era data cross-check (integrator, tools\\era-mw2\\check-era-assets.py)',
             '# era\tkind\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS' % (len(fails), len([r for r in rows if r[3] == 'PASS'])))
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-4s %-12s %-9s %-5s %s' % (r[0], r[1], r[2], r[3], r[4][:70]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
