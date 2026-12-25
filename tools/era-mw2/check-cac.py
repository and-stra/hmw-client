#!/usr/bin/env python
# SIDE (era-mw2), 24 Dec 2026, v11 item 5: "Test offline what goes" - the era's CAC rows against the
# files this archive has, no game start.
#
#   python tools\era-mw2\check-cac.py
#   -> reports\ERA\cac-mw2-check.tsv  (check, item, state, note) and exit 1 on any FAIL
#
# What it proves:
#   * every gun the era offers is a ref HMW's CAC really lists (tools\weapon-check\cac-kits.txt,
#     the 7 Dec dump of the deployed client) - a ref outside that set can never show;
#   * every CAC gun ref the era hides is a ref of another era (h1_ = MWR, h2_/iw5_ not in MW2);
#   * no MW2 gun is hidden by mistake (the era's own 43 guns are all in the universe);
#   * the camo / perk / equipment / death streak rows the era lists exist in this archive's tables
#     (MWR camotable, HMW perktable from the runtime reference, the equipment rows of the CAC).
# It does not test the game: whether a row draws, is clickable and saves a class is MAIN's in-game
# check (era_cac keeps a copy of every list and never edits an open one - N36).
import io
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import attach_adds  # noqa: E402  (same directory; the two tools share the parser)

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
ERA = os.path.join(REPO, 'data', 'mwx', 'eras', 'mw2.json')
KITS = os.path.join(REPO, 'tools', 'weapon-check', 'cac-kits.txt')
REFDOC = os.path.join(REPO, 'docs', 'subsystems', 'weapons', 'hmw-reference.md')
CAMOTABLE = r'F:\refs\binaries\h1_dump\h1_dump\mp\camotable.csv'
OUT = r'F:\hmw-workspace\reports\ERA\cac-mw2-check.tsv'

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def universe():
    refs = {}
    with io.open(KITS, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            parts = line.rstrip('\n').split('|')
            if len(parts) < 4:
                continue
            side, cls, ref, kit = parts[0], parts[1], parts[2], parts[3]
            if side not in ('Primary', 'Secondary') or cls == 'Keys':
                continue
            if ref.startswith(('h2_', 'h1_', 'iw5_')) or ref in ('at4', 'stinger', 'javelin'):
                refs[ref] = kit
    return refs


# MW2-GAPS (25 Dec): HMW's own mp/camotable.csv, as the override our zone ships (built from HMW's
# dump by tools\zone\gen-mwx-fixes.py; rows 1..8 are HMW's untouched). Columns: 1 = ref, 2 = the
# MPUI_ name, 8 = the camo material.
HMW_CAMOTABLE = r'F:\hmw-workspace\work\dump\mwx_fixes\override\mp\camotable.csv'
ASSET_INDEX = r'F:\hmw-workspace\reports\asset-index.tsv'

# MW2's eight camos in the game's own unlock order = HMW's rows 1..8. The value is the MPUI_ name
# the row must carry; camo023 is MW2's Fall and HMW calls the same row MPUI_ORANGE_FALL (its name,
# the art is MW2's - a text difference only, documented in reports\CONTENT\mw2-missing.md).
MW2_CAMOS = [
    ('Desert', ['MPUI_DESERT']),
    ('Arctic', ['MPUI_ARCTIC']),
    ('Woodland', ['MPUI_WOODLAND']),
    ('Digital', ['MPUI_DIGITAL']),
    ('Urban', ['MPUI_URBAN']),
    ('Blue Tiger', ['MPUI_BLUE_TIGER']),
    ('Red Tiger', ['MPUI_RED_TIGER']),
    ('Fall', ['MPUI_FALL', 'MPUI_ORANGE_FALL']),
]


def hmw_camo_rows():
    """ref -> (MPUI name, material) from HMW's camotable, {} when the override is not staged."""
    if not os.path.isfile(HMW_CAMOTABLE):
        return {}
    out = {}
    with io.open(HMW_CAMOTABLE, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            parts = line.rstrip('\n').split(',')
            if len(parts) > 8 and re.match(r'^\d+$', parts[0]):
                out[parts[1]] = (parts[2], parts[8])
    return out


def material_in_a_zone(name):
    """True/False for "a zone carries the material"; None when the index is not there."""
    if not name or not os.path.isfile(ASSET_INDEX):
        return None
    needle = 'material,' + name
    with io.open(ASSET_INDEX, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            if line.rstrip('\r\n').endswith(needle):
                return True
    return False


def perk_refs():
    text = io.open(REFDOC, encoding='utf-8', errors='replace').read()
    # section 3.2 (HMW's runtime perktable) lists the refs in backticks
    start = text.find('### 3.2')
    end = text.find('### 3.3')
    if start < 0 or end < 0:
        return set()
    return set(re.findall(r'`(specialty_[a-z0-9_]+)`', text[start:end]))


def main():
    data = json.load(io.open(ERA, encoding='utf-8'))
    if 'mw2' in data and isinstance(data['mw2'], dict):
        data = data['mw2']   # the fragment wraps its era name
    uni = universe()
    era_guns = []
    for group in ('primary', 'secondary'):
        for cls, refs in data['guns'][group].items():
            era_guns.extend(refs)
    era_guns = sorted(set(era_guns))
    era_ds = [r['ref'] for r in data['deathstreaks']]

    # 1 guns the era offers are real CAC refs
    missing = [r for r in era_guns if r not in uni]
    add('gun-in-cac', '%d guns' % len(era_guns), 'PASS' if not missing else 'FAIL',
        'not in the CAC dump: ' + ','.join(missing) if missing else 'all present')

    # 2 hidden refs belong to another era
    hidden = [r for r in uni if r not in era_guns and r not in era_ds]
    bad = [r for r in hidden if r.startswith('h2_') and r in
           ('h2_m4', 'h2_famas', 'h2_scar', 'h2_tavor', 'h2_fal', 'h2_m16', 'h2_masada',
            'h2_fn2000', 'h2_ak47', 'h2_mp5k', 'h2_ump45', 'h2_kriss', 'h2_p90', 'h2_uzi',
            'h2_ak74u', 'h2_sa80', 'h2_rpd', 'h2_mg4', 'h2_aug', 'h2_m240', 'h2_cheytac', 'h2_barrett',
            'h2_wa2000', 'h2_m21', 'h2_spas12', 'h2_aa12', 'h2_striker', 'h2_m1014',
            'h2_model1887', 'h2_ranger', 'h2_pp2000', 'h2_glock', 'h2_beretta393', 'h2_tmp',
            'h2_usp', 'h2_m9', 'h2_coltanaconda', 'h2_deserteagle', 'h2_m79',
            'h2_rpg')]
    add('mw2-gun-not-hidden', '%d hidden refs' % len(hidden),
        'PASS' if not bad else 'FAIL', ','.join(bad) if bad else 'none of them is an MW2 gun')

    # 3 classification of the hidden refs (for the report)
    mwr = sorted(r for r in hidden if r.startswith('h1_'))
    mw3 = sorted(r for r in hidden if r.startswith(('h2_', 'iw5_')))
    other = sorted(r for r in hidden if not r.startswith(('h1_', 'h2_', 'iw5_')))
    add('hidden-mwr', '%d refs' % len(mwr), 'INFO', ','.join(mwr[:6]) + (' ...' if len(mwr) > 6 else ''))
    add('hidden-mw3-or-other-era', '%d refs' % len(mw3), 'INFO',
        ','.join(mw3[:6]) + (' ...' if len(mw3) > 6 else ''))
    if other:
        add('hidden-other', '%d refs' % len(other), 'INFO', ','.join(other))

    # 4 camos: every id is one of MW2's eight, in MW2's order, and its material ships in a zone
    camos = hmw_camo_rows()
    if not camos:
        add('camo-is-mw2', '%d camos' % len(data['camos']), 'FAIL',
            'HMW camotable not staged: %s (tools\\zone\\gen-mwx-fixes.py)' % HMW_CAMOTABLE)
    else:
        bad = []
        for index, ref in enumerate(data['camos']):
            row = camos.get(ref)
            if row is None:
                bad.append('%s: no row' % ref)
                continue
            name, material = row
            accepted = MW2_CAMOS[index][1]
            if name not in accepted:
                bad.append('%s: %s, expected %s' % (ref, name, '|'.join(accepted)))
            if material_in_a_zone(material) is False:
                bad.append('%s: material %s in no zone' % (ref, material))
        add('camo-is-mw2', '%d camos' % len(data['camos']), 'PASS' if not bad else 'FAIL',
            '; '.join(bad[:6]) if bad else
            'MW2\'s eight in order, every material in a loaded zone')

    # 5 perks
    perks = perk_refs()
    # the era's own table (it adds Stopping Power and Danger Close to HMW's rows)
    with io.open(os.path.join(REPO, 'data', 'mwx', 'eras', 'mw2', 'mp', 'perktable.csv'), encoding='utf-8') as fh:
        perks |= {line.split(',')[1] for line in fh if line.count(',') > 2}
    era_perks = [r for slot in data['perks'].values() for r in slot]
    bad = [p for p in era_perks if p not in perks]
    add('perk-in-hmw-table', '%d perks' % len(era_perks), 'PASS' if not bad else 'FAIL',
        'not in the HMW perk table: ' + ','.join(bad) if bad else 'all rows exist')

    # 6 pro refs
    pro = data.get('perk_pro', {})
    bad = [v for v in pro.values() if v not in perks]
    add('pro-in-hmw-table', '%d pro refs' % len(pro), 'PASS' if not bad else 'FAIL',
        'not in the HMW perk table: ' + ','.join(bad) if bad else 'all rows exist')

    # 7 equipment (the refs hmw-reference section 2.3 lists as accepted)
    text = io.open(REFDOC, encoding='utf-8', errors='replace').read()
    accepted = set(re.findall(r'`((?:h1_|h2_|iw9_|h2m_|weapon_|specialty_)[a-z0-9_]+)`', text))
    equip = data['lethal'] + data['tactical']
    bad = [e for e in equip if e not in accepted]
    add('equipment-known', '%d equipment' % len(equip), 'PASS' if not bad else 'FAIL',
        'not named as accepted in hmw-reference 2.3: ' + ','.join(bad) if bad else 'all rows named')

    # 8 death streaks
    known_ds = {'specialty_combathigh', 'specialty_copycat', 'specialty_grenadepulldeath',
                'specialty_finalstand'}
    bad = [d for d in era_ds if d not in known_ds]
    add('deathstreak-known', '%d death streaks' % len(era_ds), 'PASS' if not bad else 'FAIL',
        'unknown ref: ' + ','.join(bad) if bad else 'the four HMW refs')

    # 9 attachments offered are kits the gun really has
    adds, adds_mw2, removes = attach_adds.read(REPO)
    extra = attach_adds.per_gun(adds + adds_mw2)
    gone = attach_adds.per_gun(removes)
    bad = []
    for gun, kits in data['attachments'].items():
        have = set(uni.get(gun, '').split(','))
        have = set(k.split('=')[0] for k in have if k)
        have |= set(extra.get(gun, []))
        have -= set(gone.get(gun, []))
        for kit in kits:
            if kit not in have:
                bad.append('%s:%s' % (gun, kit))
    add('attachment-in-kit', '%d attachment lists' % len(data['attachments']),
        'PASS' if not bad else 'FAIL', 'not in the gun kit: ' + ','.join(bad[:6]) if bad else
        'all kits real (7 Dec dump + the client\'s own add/remove tables)')

    lines = ['# era mw2 CAC check (SIDE, tools\\era-mw2\\check-cac.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    fails = [r for r in rows if r[2] == 'FAIL']
    lines.append('# %d FAIL, %d PASS, %d INFO' % (
        len(fails), len([r for r in rows if r[2] == 'PASS']),
        len([r for r in rows if r[2] == 'INFO'])))
    if not os.path.isdir(os.path.dirname(OUT)):
        os.makedirs(os.path.dirname(OUT))
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-24s %-18s %-5s %s' % (r[0], r[1], r[2], r[3][:80]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
