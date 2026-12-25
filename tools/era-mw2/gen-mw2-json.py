#!/usr/bin/env python
# SIDE (era-mw2), 24 Dec 2026: writes data\mwx\eras\mw2.json from the same tables as the inventory
# (tools\era-mw2\gen-mw2-inventory.py), so the era file and the report cannot drift apart.
#
#   python tools\era-mw2\gen-mw2-json.py
#
# The schema is ERA-CONTRACT.md ("One source: data\mwx\eras.json"): name, short, logo, colors,
# lua_skip, gsc_skip, tables, guns, attachments, camos, lethal, tactical, perks, killstreaks,
# deathstreaks, feel, crate. modes/roles belong to MODES' file (eras\modes.json) and are not here.
#
# Attachments: the era may only offer a kit that both MW2 had and this install has, so the per-gun
# list is MW2's set (roles) mapped back to the HMW kit refs that exist on that gun in the CAC dump.
import importlib.util
import io
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
OUT = os.path.join(REPO, 'data', 'mwx', 'eras', 'mw2.json')

spec = importlib.util.spec_from_file_location(
    'mw2inv', os.path.join(HERE, 'gen-mw2-inventory.py'))
inv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inv)

import sys

sys.path.insert(0, HERE)
import attach_adds  # noqa: E402  (same directory; the two tools share the parser)

# canonical role -> the HMW kit ref this install uses for it, per class family (first that exists)
ROLE_REFS = {
    'acog': ['acogh2', 'acogmwr'],
    'rds': ['reflex', 'reflexmwr'],
    'holo': ['holo', 'holosightmwr'],
    'gl': ['gl', 'glak47', 'glmwr'],
    'shg': ['sho', 'masterkeymwr'],
    'sil': ['silencerar', 'silencersmg', 'silencerlmg', 'silencersniper', 'silencershotgun',
            'silencerpistol', 'silencermwr'],
    'fmj': ['fmj'],
    'hbs': ['heartbeat'],
    'thermal': ['thermal', 'thermalmwr'],
    'xmag': ['xmag', 'xmagmwr'],
    'grip': ['foregrip', 'gripmwr'],
    'akimbo': ['akimbo'],
    'tacknife': None,  # per gun: tacknife<gun>
}


def kits_per_gun():
    """gun ref -> ordered list of HMW kit refs, from the CAC dump (raw refs, not roles)."""
    out = {}
    with io.open(inv.KITS, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            parts = line.rstrip('\n').split('|')
            if len(parts) < 4:
                continue
            ref, kit = parts[2], parts[3]
            if not kit:
                continue
            names = [e.split('=', 1)[0] for e in kit.split(',') if e]
            out[ref] = names
    return out


def era_attachments():
    """gun ref -> the kit refs this era offers.

    v11: HMW's CAC kit list IS the original's attachment list (no MW2 statstable/attachment dump
    exists here), so the era offers exactly the kits HMW offers for that gun. The only proven
    differences are the ones the inventory marks (under-barrel shotgun / grenade launcher on some
    rifles): those are not offered, because the asset does not exist on the gun.

    MW2-GAPS (25 Dec): the dump is from 7 Dec and cannot know a kit the client started adding later,
    so the client's own tables are the second source - attachment_add_rows for every era and
    attachment_add_rows_mw2 for this one (read by tools\\era-mw2\\attach_adds.py). A remove row takes
    the kit off again.
    """
    raw = kits_per_gun()
    adds, adds_mw2, removes = attach_adds.read(REPO)
    extra = attach_adds.per_gun(adds + adds_mw2)
    gone = attach_adds.per_gun(removes)
    result = {}
    for cls, name, ref, _note in inv.PRIMARY + inv.SECONDARY:
        if ref is None:
            continue
        have = list(raw.get(ref, []))
        for kit in extra.get(ref, []):
            if kit not in have:
                have.append(kit)
        have = [kit for kit in have if kit not in gone.get(ref, [])]
        if not have:
            continue
        result[ref] = have
    return result


def guns():
    primary = {}
    secondary = {}
    for cls, name, ref, _note in inv.PRIMARY:
        if ref is None:
            continue
        primary.setdefault(cls, []).append(ref)
    for cls, name, ref, _note in inv.SECONDARY:
        secondary.setdefault(cls, []).append(ref)
    return {'primary': primary, 'secondary': secondary}


def main():
    perks = {1: [], 2: [], 3: []}
    perk_pro = {}
    for slot, name, pro, mref, href, hpro, state, source in inv.PERKS:
        if not href:
            continue
        perks[slot].append(href)
        if hpro:
            perk_pro[href] = hpro

    # HMW's table has no row for these two; the era's own table does (eras/mw2/mp/perktable.csv)
    perks[2].insert(0, 'specialty_bulletdamage')
    perks[2].append('specialty_explosivedamage')
    for ref in ('specialty_bulletdamage', 'specialty_explosivedamage'):
        perk_pro[ref] = ref + '_pro'

    streaks = [{'ref': ref, 'kills': kills} for name, kills, ref, state, source in inv.KILLSTREAKS]
    deathstreaks = []
    for name, deaths, ref, state, source, detail in inv.DEATHSTREAKS:
        deathstreaks.append({'ref': ref, 'deaths': deaths, 'name': name})

    data = {
        '_generated': 'tools\\era-mw2\\gen-mw2-json.py (SIDE, era-mw2) - do not edit by hand',
        '_note': 'MW2 colours = HMW\'s own accent (the era mw2 menu look is today\'s HMW look, v11; '
                 'same values as frame hmw in eras.json) - MW2 (2009) was dark with orange-gold '
                 'accents, not green. The logo is our own text plate (assets\\ui\\era): no MW2 '
                 'wordmark exists in HMW\'s or our zones (checked the asset listings; only '
                 'mw2_main_background, in common_ignore). perk_pro is not in MAIN\'s frame schema '
                 'yet: base perk -> pro ref, the era mw2 script carries the same table. camos / '
                 'perks / equipment rows are table-level (mp/camotable.csv, mp/perktable.csv, '
                 'mp/customweapons.csv): the era lists below are what MAIN\'s lookup filter must '
                 'answer with; the Lua side filters the CAC weapon rows only.',
        'name': 'Modern Warfare 2',
        'short': 'MW2',
        'title': 'MODERN WARFARE 2',
        'logo': 'mwx_era_logo_mw2',
        'colors': {
            'accent': [0.95, 0.55, 0.10],
            'accent_dim': [0.38, 0.22, 0.04],
            'background': [0.06, 0.06, 0.07]
        },
        # MW2 keeps the HMW layer: nothing is skipped per file, the filtering is by the lists below.
        'lua_skip': [],
        'gsc_skip': [],
        'tables': {'mp/perktable.csv': 'stock'},
        'guns': guns(),
        'attachments': era_attachments(),
        # MW2's eight static camos in MW2's unlock order (desert, arctic, woodland, digital, urban,
        # blue tiger, red tiger, fall). HMW's mp/camotable.csv rows 1..8 are exactly those, with the
        # refs camo016..camo023 and materials that ship (MW2-GAPS 25 Dec: read from the camotable
        # override our zone carries, work\dump\mwx_fixes\override\mp\camotable.csv;
        # tools\era-mw2\check-cac.py proves the mapping and the materials).
        'camos': ['camo%03d' % n for n in range(16, 24)],
        'lethal': ['h1_fraggrenade', 'h2_semtex', 'iw9_throwknife', 'h1_c4', 'h1_claymore',
                   # MW2-GAPS (25 Dec): MW2's Blast Shield is equipment (one of the 7), not a perk:
                   # the ref is the one HMW's own equipment list accepts (custom_weapons.gsc
                   # isvalidequipment), and the MW2 effect (explosive damage cut, no shellshock) is
                   # scripted in scripts\mp\mwx_era_perks.gsc for era mw2.
                   'specialty_blastshield'],
        'tactical': ['h1_flashgrenade', 'h1_concussiongrenade', 'h1_smokegrenade',
                     'specialty_tacticalinsertion'],
        'perks': {str(k): v for k, v in perks.items()},
        'perk_pro': perk_pro,
        'killstreaks': streaks,
        'deathstreaks': deathstreaks,
        'feel': {},  # filled from reports\ERA\feel.tsv (gen-mw2-json.py --feel)
        # the 10 MW2 classes (reports\ERA\mw2-presets.json, MWR checked every ref against this file);
        # the class storage fills a new era's ten slots with them (v16 point 3)
        'presets': json.load(io.open(r'F:\hmw-workspace\reports\ERA\mw2-presets.json',
                                     encoding='utf-8'))['presets'],
        'crate': {
            'model': 'com_plasticcase',
            'look': 'team plastic case (h2_getTeamCrateModel, HMW _airdrop.gsc:588) with the '
                    'signal smoke grenade; MW2 care package, no faction wooden crate'
        }
    }

    feel_path = os.path.join(os.path.dirname(inv.OUT_DIR), 'ERA', 'feel.tsv')
    if os.path.isfile(feel_path):
        data['feel'] = read_feel(feel_path)

    if not os.path.isdir(os.path.dirname(OUT)):
        os.makedirs(os.path.dirname(OUT))
    # the fragment shape the loader joins (data\\mwx\\eras\\README.md): the era name wraps the object
    with io.open(OUT, 'w', encoding='utf-8', newline='\n') as fh:
        fh.write(json.dumps({'mw2': data}, indent='\t', ensure_ascii=False))
        fh.write('\n')
    print('wrote %s (%d guns, %d attachment lists, %d streaks)' % (
        OUT, sum(len(v) for v in data['guns']['primary'].values()) +
        sum(len(v) for v in data['guns']['secondary'].values()),
        len(data['attachments']), len(streaks)))


def read_feel(path):
    """feel.tsv: key<TAB>mwr<TAB>hmw<TAB>mw2<TAB>source -> {key: mw2 value}."""
    out = {}
    with io.open(path, encoding='utf-8') as fh:
        for line in fh:
            if line.startswith('#') or not line.strip():
                continue
            cols = line.rstrip('\n').split('\t')
            if len(cols) < 4:
                continue
            key, mw2 = cols[0], cols[3]
            out[key] = mw2 if mw2 not in ('', '-') else None
    return out


if __name__ == '__main__':
    main()
