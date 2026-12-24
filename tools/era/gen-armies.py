#!/usr/bin/env python3
"""Generate the port-army costume table (v15 item 2) and check every name.

For every army of the Modern Warfare 2 and Modern Warfare 3 ports it picks, per class, the body and
head model (first candidate that exists in a shipped zone) and the 1P hands, then writes

  * the C++ initializer (F:\\hmw-client-era-mwr\\src\\client\\component\\armies_port_data.hpp)
  * reports\\ERA\\port-armies.tsv (army, class, body, head, hands) for the offline test

    python tools\\era\\gen-armies.py [--check]
"""
import os
import sys

LIST = r'F:\games\Call of Duty Modern Warfare Remastered\asset_listing\h1'
OUT_HPP = r'F:\hmw-client-era-mwr\src\client\component\armies_port_data.hpp'
OUT_TSV = r'F:\hmw-workspace\reports\ERA\port-armies.tsv'

CLASSES = ['assault', 'smg', 'lmg', 'shotgun', 'sniper']

# per army: body candidates per class, head candidates per class, hands
# the first existing candidate wins; every name is checked below
ARMIES = {
    # --- Modern Warfare 3 ---------------------------------------------------
    'delta': {
        'body': [['mp_body_delta_elite_assault_aa', 'mp_body_delta_elite_assault_ab'],
                 ['mp_body_delta_elite_smg_a', 'mp_body_delta_elite_smg_b'],
                 ['mp_body_delta_elite_lmg_a', 'mp_body_delta_elite_lmg_b'],
                 ['mp_body_delta_elite_shotgun_a'],
                 ['mp_body_ally_delta_sniper']],
        'head': [['head_delta_elite_a'], ['head_delta_elite_b'], ['head_delta_elite_c'],
                 ['head_delta_elite_d'], ['head_ally_delta_sniper']],
        'hands': ['viewhands_delta'],
    },
    'ic': {
        'body': [['mp_body_henchmen_assault_a', 'mp_body_henchmen_assault_b'],
                 ['mp_body_henchmen_smg_a', 'mp_body_henchmen_smg_b'],
                 ['mp_body_henchmen_lmg_a', 'mp_body_henchmen_lmg_b'],
                 ['mp_body_henchmen_shotgun_a', 'mp_body_henchmen_shotgun_b'],
                 ['mp_body_opforce_henchmen_sniper']],
        'head': [['head_henchmen_a', 'head_henchmen_aa'], ['head_henchmen_b', 'head_henchmen_bb'],
                 ['head_henchmen_c', 'head_henchmen_cc'], ['head_henchmen_aaa', 'head_henchmen_d'],
                 ['head_opforce_henchmen_sniper']],
        'hands': ['viewhands_henchmen'],
    },
    'sas': {
        'body': [['mp_body_sas_urban_assault'], ['mp_body_sas_urban_smg'],
                 ['mp_body_sas_urban_lmg'], ['mp_body_sas_urban_shotgun'],
                 ['mp_body_ally_sas_sniper']],
        'head': [['head_sas_a'], ['head_sas_b'], ['head_sas_c'],
                 ['head_sas_ct_shotgun_mp', 'head_sas_a'], ['head_ally_sas_sniper']],
        'hands': ['viewhands_sas'],
    },
    'russian': {
        'body': [['mp_body_russian_military_assault_a_airborne', 'mp_body_russian_military_assault_a'],
                 ['mp_body_russian_military_smg_a_airborne', 'mp_body_russian_military_smg_a'],
                 ['mp_body_russian_military_lmg_a_airborne', 'mp_body_russian_military_lmg_a'],
                 ['mp_body_russian_military_shotgun_a_airborne', 'mp_body_russian_military_shotgun_a'],
                 ['mp_body_opforce_russian_air_sniper']],
        'head': [['head_russian_military_aa', 'head_russian_military_a'],
                 ['head_russian_military_bb', 'head_russian_military_b'],
                 ['head_russian_military_d', 'head_russian_military_cc'],
                 ['head_russian_military_f', 'head_russian_military_e'],
                 ['head_opforce_russian_air_sniper']],
        'hands': ['viewhands_russian_a', 'viewhands_russian_airborne'],
    },
    'pmcmw3': {
        'body': [['mp_body_pmc_africa_assault_a'], ['mp_body_pmc_africa_smg_a'],
                 ['mp_body_pmc_africa_lmg_a'], ['mp_body_pmc_africa_shotgun_a'],
                 ['mp_body_ally_pmc_sniper']],
        'head': [['head_pmc_africa_a'], ['head_pmc_africa_b'], ['head_pmc_africa_c'],
                 ['head_pmc_africa_d'], ['head_pmc_africa_e']],
        'hands': ['viewhands_pmc'],
    },
    'africa': {
        'body': [['mp_body_africa_militia_assault_a'], ['mp_body_africa_militia_smg_b'],
                 ['mp_body_africa_militia_lmg_b'], ['mp_body_africa_militia_shotgun_b'],
                 ['mp_body_opforce_ghillie_urban_sniper']],
        'head': [['head_africa_militia_a_mp'], ['head_africa_militia_b_mp'],
                 ['head_africa_militia_c_mp'], ['head_africa_militia_d'],
                 ['head_opforce_russian_urban_sniper', 'head_opforce_henchmen_sniper']],
        'hands': ['viewhands_african_militia'],
    },
    'gign': {
        'body': [['mp_body_gign_paris_assault'], ['mp_body_gign_paris_smg'],
                 ['mp_body_gign_paris_lmg'], ['mp_body_gign_paris_shotgun'],
                 ['mp_body_ally_sniper_ghillie_desert']],
        'head': [['head_gign_a'], ['head_gign_b'], ['head_gign_c'], ['head_gign_d'],
                 ['head_op_sniper_ghillie_desert']],
        'hands': ['viewhands_sas'],
    },
    # --- Modern Warfare 2 ---------------------------------------------------
    'rangers': {
        'body': [['body_h2_us_army_ar'], ['body_h2_us_army_smg'], ['body_h2_us_army_lmg'],
                 ['body_h2_us_army_assault'], ['mp_body_ally_sniper_ghillie_desert']],
        'head': [['head_h2_us_army_assault'], ['head_h2_us_army_smg'], ['head_h2_us_army_lmg'],
                 ['head_h2_us_army_assault'], ['head_op_sniper_ghillie_desert']],
        'hands': ['viewhands_rangers'],
    },
    'tf141': {
        'body': [['body_h2_tf141_assault'], ['body_h2_tf141_smg'], ['body_h2_tf141_assault'],
                 ['body_h2_tf141_assault'], ['mp_body_ally_sniper_ghillie_desert']],
        'head': [['head_h2_tf141_assault'], ['head_h2_tf141_smg'], ['head_h2_tf141_lmg'],
                 ['head_h2_tf141_assault'], ['head_op_sniper_ghillie_desert']],
        'hands': ['viewhands_tf141'],
    },
    'seals': {
        'body': [['body_h2_seal_assault'], ['body_h2_seal_smg'], ['body_h2_seal_assault'],
                 ['body_h2_seal_assault'], ['mp_body_ally_sniper_ghillie_desert']],
        'head': [['head_h2_seal_assault'], ['head_h2_seal_smg'], ['head_h2_seal_lmg'],
                 ['head_h2_seal_assault'], ['head_op_sniper_ghillie_desert']],
        'hands': ['viewhands_udt'],
    },
    'opfor': {
        'body': [['body_h2_opforce_assault'], ['body_h2_opforce_smg'], ['body_h2_opforce_lmg'],
                 ['body_h2_opforce_assault'], ['mp_body_opforce_ghillie_urban_sniper']],
        'head': [['head_h2_opforce_assault'], ['head_h2_opforce_smg'], ['head_h2_opforce_lmg'],
                 ['head_h2_opforce_assault'], ['head_opforce_russian_urban_sniper']],
        'hands': ['viewhands_h1_arab_desert_mp_camo'],
    },
    'airborne': {
        'body': [['body_h2_airborne_assault'], ['body_h2_airborne_smg'], ['body_h2_airborne_lmg'],
                 ['body_h2_airborne_assault'], ['mp_body_opforce_ghillie_urban_sniper']],
        'head': [['head_h2_airborne_assault'], ['head_h2_airborne_smg'], ['head_h2_airborne_lmg'],
                 ['head_h2_airborne_assault'], ['head_opforce_russian_urban_sniper']],
        'hands': ['globalViewhands_mw2_airborne'],
    },
    'militia': {
        'body': [['body_h2_militia_assault'], ['body_h2_militia_smg'], ['body_h2_militia_lmg'],
                 ['body_h2_militia_assault'], ['mp_body_opforce_ghillie_urban_sniper']],
        'head': [['head_h2_militia_assault'], ['head_h2_militia_smg'], ['head_h2_militia_lmg'],
                 ['head_h2_militia_assault'], ['head_opforce_russian_urban_sniper']],
        'hands': ['globalViewhands_mw2_militia'],
    },
}


def load_index():
    index = set()
    for fn in os.listdir(LIST):
        if not fn.endswith('.zone'):
            continue
        with open(os.path.join(LIST, fn), encoding='utf-8', errors='replace') as f:
            for line in f:
                parts = line.strip().split(',')
                if len(parts) >= 2:
                    index.add(parts[1].strip().lower())
    return index


def resolve(index, candidates):
    for name in candidates:
        if name.lower() in index:
            return name
    return None


def main():
    index = load_index()
    rows = []
    problems = []
    for army, spec in ARMIES.items():
        hands = resolve(index, spec['hands'])
        if not hands:
            problems.append('%s: no hands of %s' % (army, spec['hands']))
        for i, cls in enumerate(CLASSES):
            body = resolve(index, spec['body'][i])
            head = resolve(index, spec['head'][i])
            if not body:
                problems.append('%s %s: no body of %s' % (army, cls, spec['body'][i]))
            if not head:
                problems.append('%s %s: no head of %s' % (army, cls, spec['head'][i]))
            rows.append((army, cls, body or '?', head or '?', hands or '?'))

    print('armies: %d | rows: %d | problems: %d' % (len(ARMIES), len(rows), len(problems)))
    for p in problems:
        print('  -', p)

    with open(OUT_TSV, 'w', encoding='utf-8', newline='\n') as f:
        f.write('army\tclass\tbody\thead\thands\n')
        for r in rows:
            f.write('\t'.join(r) + '\n')

    lines = []
    lines.append('// generated by tools/era/gen-armies.py - do not edit by hand.')
    lines.append('// The army of a Modern Warfare 2 / 3 port map: the costume table key is the map arena\'s')
    lines.append('// faction ref (allieschar/axischar), so both sides of a map get their own army.')
    lines.append('struct port_army_def')
    lines.append('{')
    lines.append('\tconst char* army;')
    lines.append('\tconst char* body[5];  // assault, smg, lmg, shotgun, sniper')
    lines.append('\tconst char* head[5];')
    lines.append('\tconst char* hands;')
    lines.append('};')
    lines.append('')
    lines.append('constexpr port_army_def port_armies[] =')
    lines.append('{')
    for army in ARMIES:
        bodies = [r[2] for r in rows if r[0] == army]
        heads = [r[3] for r in rows if r[0] == army]
        hands = next(r[4] for r in rows if r[0] == army)
        lines.append('\t{"%s",' % army)
        lines.append('\t\t{"%s"},' % '", "'.join(bodies))
        lines.append('\t\t{"%s"},' % '", "'.join(heads))
        lines.append('\t\t"%s"},' % hands)
    lines.append('};')
    lines.append('')
    with open(OUT_HPP, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(lines))

    print('-> %s' % OUT_HPP)
    print('-> %s' % OUT_TSV)
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
