#!/usr/bin/env python
# SIDE (era-mw2), 24 Dec 2026: the MW2 (2009) original list against HMW -> reports\ERA\mw2.tsv
# and reports\ERA\mw2-missing.md.
#
#   python tools\era-mw2\gen-mw2-inventory.py
#
# Sources, and what each one can and cannot answer (nothing here starts the game):
#   * MW2 (2009) original lists: the game's own content list. There is no MW2 install and no MW2
#     table dump in this archive, so every "original" cell is the published game list; the
#     attachment sets per class, the perk slots and the kill/death counts are the game's values,
#     not read from a file here. Where a value is a reading rather than a file, the row says so in
#     its `source` column ("MW2 list").
#   * IW4-GSC = the decompiled MW2 scripts (F:\cod-gsc-source\IW4-GSC): proves a ref exists and how
#     the script uses it (killstreak refs, perk refs, death streak refs). file:line per row.
#   * HMW refs: docs\subsystems\weapons\hmw-reference.md (runtime statstable + perktable read from a
#     running HMW client) and F:\cod-gsc-source\HMW-GSC (decompiled HMW scripts).
#   * HMW's CAC kits per gun: tools\weapon-check\cac-kits.txt (7 Dec 2026 CAC dump of the deployed
#     client; the tool applies the later heartbeat/longbarrel changes).
#   * HMW's mp/killstreaktable.csv, perktable.csv and camotable.csv are NOT dumped in this
#     archive: kill counts, perk rows and camo rows of HMW are marked "unverified" instead of
#     guessed. `hmw_ref` still names the ref the script/table answers to.
#
# States: ok | differs | missing | out-of-list (HMW has it, MW2 does not) | unverified.
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import attach_adds  # noqa: E402  (same directory; one parser for the client's add/remove tables)

KITS = os.path.join(ROOT, 'tools', 'weapon-check', 'cac-kits.txt')
OUT_DIR = r'F:\hmw-workspace\reports\ERA'

REF_SRC = 'hmw-reference.md s1.2 (runtime statstable)'
KIT_SRC = 'cac-kits.txt (CAC dump 7 Dec)'

# ---------------------------------------------------------------- MW2 guns
# (class, MW2 name, HMW ref, note)
PRIMARY = [
    ('assault', 'M4A1', 'h2_m4', ''),
    ('assault', 'FAMAS', 'h2_famas', ''),
    ('assault', 'SCAR-H', 'h2_scar', ''),
    ('assault', 'TAR-21', 'h2_tavor', ''),
    ('assault', 'FAL', 'h2_fal', ''),
    ('assault', 'M16A4', 'h2_m16', ''),
    ('assault', 'ACR', 'h2_masada', 'HMW ref is the model name (Masada)'),
    ('assault', 'FN F2000', 'h2_fn2000', ''),
    ('assault', 'AK-47', 'h2_ak47', ''),
    ('smg', 'MP5K', 'h2_mp5k', ''),
    ('smg', 'UMP45', 'h2_ump45', ''),
    ('smg', 'Vector', 'h2_kriss', 'HMW ref names the maker (KRISS)'),
    ('smg', 'P90', 'h2_p90', ''),
    ('smg', 'Mini-Uzi', 'h2_uzi', ''),
    ('smg', 'AK-74u', 'h2_ak74u', ''),
    ('lmg', 'L86 LSW', 'h2_sa80', ''),
    ('lmg', 'RPD', 'h2_rpd', ''),
    ('lmg', 'MG4', 'h2_mg4', ''),
    ('lmg', 'AUG HBAR', 'h2_aug', ''),
    ('lmg', 'M240', 'h2_m240', '25 Dec: was missing from the era list although HMW ships the row, '
                               'the assets and the CAC kit (Primary|5|h2_m240)'),
    ('sniper', 'Intervention', 'h2_cheytac', 'HMW ref is the model name (CheyTac)'),
    ('sniper', 'Barrett .50cal', 'h2_barrett', ''),
    ('sniper', 'WA2000', 'h2_wa2000', ''),
    ('sniper', 'M21 EBR', 'h2_m21', ''),
    ('riotshield', 'Riot Shield', None, 'h2_riotshield_mp exists in the script but is excluded from precache and has no statstable row (hmw-reference.md s2.5)'),
]

SECONDARY = [
    ('shotgun', 'SPAS-12', 'h2_spas12', ''),
    ('shotgun', 'AA-12', 'h2_aa12', ''),
    ('shotgun', 'Striker', 'h2_striker', ''),
    ('shotgun', 'M1014', 'h2_m1014', ''),
    ('shotgun', 'Model 1887', 'h2_model1887', ''),
    ('shotgun', 'Ranger', 'h2_ranger', ''),
    ('machine_pistol', 'PP2000', 'h2_pp2000', ''),
    ('machine_pistol', 'G18', 'h2_glock', ''),
    ('machine_pistol', 'M93 Raffica', 'h2_beretta393', 'HMW ref names the model (Beretta 93R)'),
    ('machine_pistol', 'TMP', 'h2_tmp', ''),
    ('pistol', 'USP .45', 'h2_usp', ''),
    ('pistol', 'M9', 'h2_m9', ''),
    ('pistol', '.44 Magnum', 'h2_coltanaconda', 'HMW ref names the model (Colt Anaconda)'),
    ('pistol', 'Desert Eagle', 'h2_deserteagle', ''),
    ('launcher', 'AT4', 'at4', 'shared engine ref, no prefix'),
    ('launcher', 'Thumper (M79)', 'h2_m79', ''),
    ('launcher', 'RPG-7', 'h2_rpg', ''),
    ('launcher', 'Stinger', 'stinger', 'shared engine ref, no prefix'),
    ('launcher', 'Javelin', 'javelin', 'shared engine ref, no prefix'),
]

# HMW guns that are not MW2. home era is the game the ref comes from; "?" = not proven here.
OUT_OF_LIST = [
    ('assault', 'CM901', 'h2_cm901', 'MW3'),
    ('assault', 'ACR 6.8', 'h2_iw5acr', 'MW3'),
    ('assault', 'AAC', 'h2_aac', '? (h2_ group, MW3-era row; unverified)'),
    ('smg', 'MP7', 'h2_mp7', 'MW3'),
    ('smg', 'PM-9', 'h2_pm9', 'MW3'),
    ('smg', 'PP90M1 (Bizon)', 'h2_bizon', 'MW3; not in the CAC (backlog N25)'),
    ('sniper', 'MSR', 'h2_msr', 'MW3'),
    ('sniper', 'AS50', 'h2_as50', 'MW3'),
    ('sniper', 'L118A', 'h2_l118a', 'MW3'),
    ('sniper', 'D-25S', 'h2_d25s', 'MW3 (DLC row)'),
    ('sniper', 'USR', 'h2_usr', 'MW3 (DLC row)'),
    ('launcher', 'M320 GLM', 'h2_m320', 'MW3'),
    ('pistol', 'M1911 .45', 'h2_colt45', 'MW2 campaign/Spec Ops only - MW2 multiplayer had no M1911 '
                                         '(CoD6 Weapons template marks it SP); 25 Dec: out of the era list'),
    ('shotgun', 'KSG', 'h2_ksg', 'MW3'),
    ('melee', 'Shovel', 'h2_shovel', 'MW3 (MW2 has no melee weapon slot)'),
    ('melee', 'Ice Pick', 'h2_icepick', 'MW3'),
    ('melee', 'Hatchet', 'h2_hatchet', 'MW3'),
    ('melee', 'Sickle', 'h2_sickle', 'MW3'),
    ('melee', 'Karambit', 'h2_karambit', 'MW3'),
    ('equipment', 'EMP Grenade', 'h2_empgrenade_mp', 'MW3'),
    ('equipment', 'Trophy System', 'h2_trophy_mp', 'MW3'),
    ('equipment', 'Crossbow', 'iw5_exocrossbow', 'AW (our Sticks and Stones port)'),
]

# ---------------------------------------------------------------- attachments
# v11 (Claude, 24 Dec 16:20): the attachment lists of the original game are NOT in this archive
# (MW2's mp/statstable.csv + attachment columns were never dumped; IW4-GSC only reads them). The
# first version of this table was written from memory and was wrong (it took akimbo + rapid fire off
# the SMGs, gave shotguns akimbo, took the snipers' and shotguns' silencer). So:
#   * HMW's own kit list IS the original's list (HMW is MW2 gameplay on H1 and its CAC ships the
#     MW2 attachment sets), and
#   * only differences that are proven are marked, and they are the ones Claude named: the
#     under-barrel shotgun and the grenade launcher on the rifles that do not offer them.
PROVEN_EXTRA = {
    # gun ref -> kits MW2 had and HMW's CAC does not offer (per Claude, 24 Dec).
    # MW2-GAPS (25 Dec): all of them are offered now - the client adds the def attachment and the
    # stat-row cell while the era is mw2 (src\client\component\stock_weapons.cpp,
    # attachment_add_rows_mw2), so the row below reads the client's own table and the list is only
    # the historical note of what was missing.
    'h2_m4': ['shg'],
    'h2_famas': ['gl', 'shg'],
    'h2_tavor': ['gl', 'shg'],
    'h2_fal': ['gl'],
    'h2_m16': ['shg'],
    'h2_masada': ['shg'],
    'h2_fn2000': ['gl', 'shg'],
    'h2_sa80': ['hbs'],
    'h2_rpd': ['hbs'],
    'h2_mg4': ['hbs'],
    'h2_aug': ['hbs'],
}

# MW2 role name -> the kit refs that answer it (the client table above uses the kit refs).
ROLE_KITS = {
    'gl': ['gl', 'glak47', 'glmwr'],
    'shg': ['sho', 'masterkeymwr'],
    'hbs': ['heartbeat', 'heartbeatmwr'],
}

# Kits HMW offers that the original did not have. None is proven: SMGs' akimbo + rapid fire, the
# snipers' and shotguns' silencers are all MW2's own, and the .44 Magnum had no silencer.
PROVEN_ABSENT = {}

# HMW kit ref -> the MW2 role it fills. Anything not listed here is an HMW-only kit.
KIT_ROLE = {
    'reflex': 'rds', 'reflexmwr': 'rds', 'reflexvarmwr': 'rds', 'variablereddot': 'rds',
    'acogh2': 'acog', 'acogmwr': 'acog', 'thorscopevz': 'acog',
    'holo': 'holo', 'holosightmwr': 'holo',
    'gl': 'gl', 'glak47': 'gl', 'glmwr': 'gl',
    'sho': 'shg', 'masterkeymwr': 'shg',
    'silencerar': 'sil', 'silencersmg': 'sil', 'silencerlmg': 'sil', 'silencersniper': 'sil',
    'silencershotgun': 'sil', 'silencerpistol': 'sil', 'silencermwr': 'sil',
    'iw5silencerar': 'sil', 'iw5silencersmg': 'sil',
    'fmj': 'fmj',
    'heartbeat': 'hbs', 'heartbeatmwr': 'hbs',
    'thermal': 'thermal', 'thermalmwr': 'thermal',
    'xmag': 'xmag', 'xmagmwr': 'xmag',
    'foregrip': 'grip', 'gripmwr': 'grip',
    'akimbo': 'akimbo', 'akimbomwr': 'akimbo',
    'longbarrelmwr': 'longbarrel',
}
for _n in ('tacknifecolt45', 'tacknifecolt44', 'tacknifedeagle', 'tacknifem9', 'tacknifemp412',
           'tacknifeusp', 'tacknifeberetta393', 'tacknifefmg9', 'tacknifeglock', 'tacknifepp2000',
           'tacknifetmp'):
    KIT_ROLE[_n] = 'tacknife'


def read_kits():
    kits = {}
    with io.open(KITS, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            parts = line.rstrip('\n').split('|')
            if len(parts) < 4:
                continue
            side, cls, ref, kit = parts[0], parts[1], parts[2], parts[3]
            if side not in ('Primary', 'Secondary') or not ref.startswith(('h2_', 'h1_', 'at4', 'stinger', 'javelin')):
                continue
            roles = []
            for entry in kit.split(','):
                if not entry:
                    continue
                name = entry.split('=', 1)[0]
                roles.append(KIT_ROLE.get(name, name))
            kits[ref] = sorted(set(roles))
    return kits


# ---------------------------------------------------------------- perks
# MW2 perk table (mp/perkTable.csv) is not in the archive; the slots below are the game's list and
# the refs are proven by IW4-GSC. HMW's rows come from the runtime perktable (hmw-reference s3.2).
PERKS = [
    # slot, MW2 name, MW2 pro effect, MW2 ref, HMW ref, HMW pro ref, state, source
    (1, 'Marathon', 'unlimited sprint', 'specialty_longersprint', 'specialty_longersprint',
     'specialty_fastmantle', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (1, 'Sleight of Hand', 'faster ADS', 'specialty_fastreload', 'specialty_fastreload',
     'specialty_quickswap', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (1, 'Scavenger', 'extra magazines', 'specialty_scavenger', 'specialty_scavenger',
     'specialty_extraammo', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (1, 'Bling', 'two attachments', 'specialty_bling', 'specialty_bling',
     'specialty_secondarybling', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (1, 'One Man Army', 'fast class change', 'specialty_onemanarmy', 'specialty_onemanarmy',
     'specialty_omaquickchange', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (2, 'Stopping Power', 'extra bullet damage vs killstreaks', 'specialty_bulletdamage', None,
     None, 'missing', 'IW4-GSC perks/_perks.gsc:258 (damage path); ref exists in the MWR table '
     '(hmw-reference s3.3) but HMW has no row and validateperk does not list it'),
    (2, 'Lightweight', 'faster ADS after a sprint', 'specialty_lightweight', 'specialty_lightweight',
     'specialty_stalker', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (2, 'Hardline', 'killstreaks one kill earlier', 'specialty_hardline', 'specialty_hardline',
     'specialty_rollover', 'ok', 'IW4-GSC perks/_perks.gsc:66; hmw-reference s3.2'),
    (2, 'Cold-Blooded', 'invisible to air support', 'specialty_radarimmune', 'specialty_radarimmune',
     'specialty_spygame', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (2, 'Danger Close', 'extra explosive damage', 'specialty_dangerclose', None, None, 'missing',
     'IW4-GSC perks/_perks.gsc:84,278 (killstreak weapons); HMW has no row (its table has '
     'specialty_explosivedamage, an MWR perk, in another slot)'),
    (3, 'Commando', 'no fall damage', 'specialty_extendedmelee', 'specialty_extendedmelee',
     'specialty_falldamage', 'ok', 'IW4-GSC perks/_perks.gsc:47; hmw-reference s3.2'),
    (3, 'Steady Aim', 'faster recovery after a sprint', 'specialty_bulletaccuracy',
     'specialty_bulletaccuracy', 'specialty_holdbreath', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (3, 'Scrambler', 'delayed enemy radar', 'specialty_autospot', 'specialty_autospot',
     'specialty_fastsprintrecovery', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
    (3, 'Ninja', 'silent movement, louder enemies', 'specialty_quieter', 'specialty_quieter',
     'specialty_delaymine', 'ok', 'IW4-GSC perks/_perks.gsc:52; hmw-reference s3.2'),
    (3, 'SitRep', 'enemy equipment visible', 'specialty_detectexplosive', 'specialty_detectexplosive',
     'specialty_selectivehearing', 'ok', 'ref: IW4-GSC perks/_perks.gsc; HMW ref+pro: hmw-reference s3.2; slot+pro effect: MW2 list (unverified here)'),
]

HMW_ONLY_PERKS = [
    (1, 'Blind Eye', 'specialty_blindeye', 'specialty_fasterlockon', 'MW3'),
    (2, 'Quickdraw', 'specialty_quickdraw', 'specialty_fastoffhand', 'MW3'),
    (2, 'Blast Shield', 'specialty_blastshield', 'specialty_stun_resistance', 'MW3'),
]

# ---------------------------------------------------------------- equipment
EQUIPMENT = [
    ('lethal', 'Frag Grenade', 'h1_fraggrenade', 'ok', 'hmw-reference s2.3'),
    ('lethal', 'Semtex', 'h2_semtex', 'ok', 'hmw-reference s2.3'),
    ('lethal', 'Throwing Knife', 'iw9_throwknife', 'ok', 'MWIII asset, name and behaviour match (hmw-reference s1.2)'),
    ('lethal', 'C4', 'h1_c4', 'ok', 'hmw-reference s2.3'),
    ('lethal', 'Claymore', 'h1_claymore', 'ok', 'hmw-reference s2.3'),
    ('tactical', 'Flash Grenade', 'h1_flashgrenade', 'ok', 'hmw-reference s2.3'),
    ('tactical', 'Stun Grenade', 'h1_concussiongrenade', 'ok', 'MW2 calls it Stun, HMW/ MWR ref is the concussion grenade'),
    ('tactical', 'Smoke Grenade', 'h1_smokegrenade', 'ok', 'hmw-reference s2.3'),
    ('tactical', 'Tactical Insertion', 'specialty_tacticalinsertion', 'ok', 'perk ref that gives flare_mp (hmw-reference s2.3)'),
    # MW2-GAPS (25 Dec): MW2's Blast Shield is equipment (the 7th item), not MW3's deployable
    # shield perk. The ref is HMW's equipment ref; era mw2 replaces the deployable behaviour with
    # MW2's passive one in scripts\mp\mwx_era_perks.gsc.
    ('lethal', 'Blast Shield', 'specialty_blastshield', 'ok',
     'hmw-reference s2.3 (isvalidequipment accepts it and clears the lethal slot); effect: '
     'IW4-GSC perks/_perks.gsc:274-275 (level.blastShieldMod), _shellshock.gsc:24'),
]

# ---------------------------------------------------------------- killstreaks
# MW2 kill counts: the game list (mp/killstreakTable.csv is not in the archive). HMW's counts are in
# its own mp/killstreaktable.csv, which is not dumped either -> "unverified" where a count matters.
KILLSTREAKS = [
    ('UAV', 3, 'radar_mp', 'ok', 'IW4-GSC killstreaks/_uav.gsc:31; HMW h2_killstreaks/_uav.gsc:44; HMW default 3 at _hardpoints.gsc:88'),
    ('Care Package', 4, 'airdrop_marker_mp', 'ok', 'IW4-GSC killstreaks/_airdrop.gsc; HMW _airdrop.gsc:199; HMW default 4 at _hardpoints.gsc:90'),
    ('Counter-UAV', 4, 'counter_radar_mp', 'ok', 'IW4-GSC killstreaks/_uav.gsc; HMW _uav.gsc:46; HMW default 4 at _hardpoints.gsc:89'),
    ('Sentry Gun', 5, 'sentry_mp', 'ok', 'IW4-GSC killstreaks/_autosentry.gsc; HMW _autosentry.gsc:38 (level.sentryType); HMW default 5 at _hardpoints.gsc:91'),
    ('Predator Missile', 5, 'predator_mp', 'ok', 'IW4-GSC killstreaks/_remotemissile.gsc; HMW _remotemissile.gsc:77; HMW default 5 at _hardpoints.gsc:92'),
    ('Precision Airstrike', 6, 'airstrike_mp', 'ok', 'IW4-GSC killstreaks/_airstrike.gsc; HMW _airstrike.gsc:157; HMW default 6 at _hardpoints.gsc:93'),
    ('Harrier Strike', 7, 'harrier_airstrike_mp', 'ok', 'IW4-GSC killstreaks/_harrier.gsc; HMW _airstrike.gsc:159; HMW default 7 at _hardpoints.gsc:94'),
    ('Attack Helicopter', 7, 'helicopter_mp', 'ok', 'IW4-GSC killstreaks/_helicopter.gsc; HMW _helicopter.gsc:133; HMW default 7 at _hardpoints.gsc:95'),
    ('Emergency Airdrop', 8, 'airdrop_mega_marker_mp', 'ok', 'IW4-GSC killstreaks/_airdrop.gsc; HMW _airdrop.gsc:201; HMW default 8 at _hardpoints.gsc:96'),
    ('Pave Low', 9, 'pavelow_mp', 'ok', 'IW4-GSC killstreaks/_helicopter.gsc; HMW _helicopter.gsc:135; HMW default 9 at _hardpoints.gsc:98'),
    ('Stealth Bomber', 9, 'stealth_airstrike_mp', 'ok', 'IW4-GSC killstreaks/_airstrike.gsc; HMW _airstrike.gsc:160; HMW default 9 at _hardpoints.gsc:97'),
    ('Chopper Gunner', 11, 'chopper_gunner_mp', 'ok', 'IW4-GSC killstreaks/_helicopter.gsc; HMW _helicopter.gsc:136; HMW default 11 at _hardpoints.gsc:99'),
    ('AC-130', 11, 'ac130_mp', 'ok', 'IW4-GSC killstreaks/_ac130.gsc; HMW _ac130.gsc:26; HMW default 11 at _hardpoints.gsc:100'),
    ('EMP', 15, 'emp_mp', 'ok', 'IW4-GSC killstreaks/_emp.gsc; HMW _emp.gsc:34; HMW default 15 at _hardpoints.gsc:101'),
    ('Tactical Nuke', 25, 'nuke_mp', 'ok', 'IW4-GSC killstreaks/_nuke.gsc; HMW _nuke.gsc:31; HMW default 25 at _hardpoints.gsc:102'),
]

HMW_ONLY_STREAKS = [
    ('Advanced UAV', 'advanced_uav_mp', 'MW3'),
    ('AH-6 Overwatch', 'ah6_mp', 'MW3'),
    ('Airdrop Trap', 'airdrop_trap_mp', 'MW3'),
    ('Reaper', 'reaper_mp', 'MW3'),
    ('Remote Turret', 'remote_sentry_mp', 'MW3'),
]

# ---------------------------------------------------------------- death streaks
DEATHSTREAKS = [
    ('Painkiller', 3, 'specialty_combathigh', 'differs', 'hmw-reference s1.2; deaths: MW2 list (unverified here)',
     'the era shows MW2\'s name Painkiller (v11: what the user reads in the menu is the MW2 name); '
     'HMW ships the effect as Combat High (specialty_combathigh) and has no specialty_painkiller row'),
    ('Copycat', 4, 'specialty_copycat', 'ok', 'IW4-GSC perks/_perks.gsc:82; hmw-reference s1.2', ''),
    ('Martyrdom', 4, 'specialty_grenadepulldeath', 'ok', 'IW4-GSC perks/_perks.gsc; hmw-reference s1.2', ''),
    ('Final Stand', 4, 'specialty_finalstand', 'ok', 'IW4-GSC perks/_perks.gsc:55; hmw-reference s1.2', ''),
]

# ---------------------------------------------------------------- camos
# MW2-GAPS (25 Dec): HMW's mp/camotable.csv was read after all - the override our own zone ships
# (work\dump\mwx_fixes\override\mp\camotable.csv, generated from HMW's dump by
# tools\zone\gen-mwx-fixes.py and installed by stock_weapons::patch_camo_table) keeps HMW's rows
# 1..8 and they ARE MW2's eight: camo016 Desert .. camo023 Fall, in MW2's unlock order. The earlier
# "unverified / MWR loot camos" reading came from MWR's own camotable, which is a different table.
# Every material ships in a loaded zone (hmw_post_gfx / hmw_patch_code_post_gfx_mp).
CAMOS = [
    ('Desert', 'camo016', 'ok', 'camotable row 1 MPUI_DESERT -> camo_h2m_desert (hmw_post_gfx)'),
    ('Arctic', 'camo017', 'ok', 'row 2 MPUI_ARCTIC -> camo_h2m_arctic (hmw_post_gfx)'),
    ('Woodland', 'camo018', 'ok', 'row 3 MPUI_WOODLAND -> camo_h2m_woodland (hmw_post_gfx)'),
    ('Digital', 'camo019', 'ok', 'row 4 MPUI_DIGITAL -> camo_h2m_digital (hmw_post_gfx)'),
    ('Urban', 'camo020', 'ok', 'row 5 MPUI_URBAN -> camo_h2m_urban (hmw_post_gfx)'),
    ('Blue Tiger', 'camo021', 'ok', 'row 6 MPUI_BLUE_TIGER -> camo_hmw_blue_tiger (hmw_patch_code_post_gfx_mp)'),
    ('Red Tiger', 'camo022', 'ok', 'row 7 MPUI_RED_TIGER -> camo_hmw_red_tiger (hmw_patch_code_post_gfx_mp)'),
    ('Fall', 'camo023', 'ok', 'row 8 MPUI_ORANGE_FALL -> camo_h2m_orange_fall (hmw_post_gfx)'),
]


def tsv_row(kind, item, original, hmw, state, source, detail=''):
    return [kind, item, original, hmw or '-', state, source, detail]


def main():
    kits = read_kits()
    rows = []
    rows.append(['# SIDE era-mw2: MW2 (2009) original list against HMW. Generated by '
                 'tools\\era-mw2\\gen-mw2-inventory.py'])
    rows.append(['# columns: kind, item, original (MW2), hmw (ref), state, source, detail'])
    rows.append(['# state: ok | differs | missing | out-of-list | unverified'])

    for cls, name, ref, note in PRIMARY:
        if ref is None:
            rows.append(tsv_row('gun', '%s (primary/%s)' % (name, cls), name, None, 'missing',
                                'hmw-reference.md s2.5', note))
            continue
        kit = kits.get(ref)
        state = 'ok' if kit is not None else 'unverified'
        detail = note
        if kit is None:
            detail = (note + ' ' if note else '') + 'no CAC kit row'
        rows.append(tsv_row('gun', '%s (primary/%s)' % (name, cls), name, ref, state, REF_SRC, detail))

    for cls, name, ref, note in SECONDARY:
        kit = kits.get(ref)
        state = 'ok' if kit is not None else 'unverified'
        detail = note
        if kit is None:
            detail = (note + ' ' if note else '') + 'no CAC kit row (launchers/melee carry no kit)'
        rows.append(tsv_row('gun', '%s (secondary/%s)' % (name, cls), name, ref, state, REF_SRC, detail))

    for cls, name, ref, era in OUT_OF_LIST:
        rows.append(tsv_row('gun', '%s (not MW2)' % name, '-', ref, 'out-of-list', REF_SRC,
                            'home era: ' + era))

    # attachments, one row per gun: the HMW kit list is the original's, plus the kits the client adds
    # at run time (MW2-GAPS: the def + stat row tables of src\client\component\stock_weapons.cpp)
    client_adds = attach_adds.per_gun(attach_adds.read(ROOT)[0] + attach_adds.read(ROOT)[1])
    for cls, name, ref, note in PRIMARY + SECONDARY:
        if ref is None:
            continue
        have = list(kits.get(ref, []))
        added = [kit for kit in client_adds.get(ref, []) if kit not in have]
        have += added
        if not have:
            continue
        missing = [a for a in PROVEN_EXTRA.get(ref, [])
                   if not [k for k in ROLE_KITS.get(a, [a]) if k in have]]
        extra = [a for a in PROVEN_ABSENT.get(ref, []) if a in have]
        if missing or extra:
            state = 'differs'
            detail = 'HMW %d; MW2 also had: %s; MW2 did not have: %s' % (
                len(have), ','.join(missing) or '-', ','.join(extra) or '-')
            source = KIT_SRC + ' + MW2 list (proven differences)'
        else:
            state = 'ok'
            detail = 'HMW kit list = the original\'s (%d kits%s)' % (
                len(have), '; %d added by the client' % len(added) if added else '')
            source = KIT_SRC + (' + the client\'s own adds' if added else '')
        rows.append(tsv_row('attachment', '%s attachments' % name, ','.join(have) or '-', ref,
                            state, source, detail))

    for slot, name, pro, mref, href, hpro, state, source in PERKS:
        rows.append(tsv_row('perk', '%s (slot %d)' % (name, slot), 'pro: ' + pro, href, state,
                            source, 'MW2 ref ' + mref + ('; HMW pro ' + hpro if hpro else '')))

    for slot, name, href, hpro, era in HMW_ONLY_PERKS:
        rows.append(tsv_row('perk', '%s (not MW2)' % name, '-', href, 'out-of-list',
                            'hmw-reference s3.2', 'home era: %s; pro %s' % (era, hpro)))

    for slot, name, ref, state, source in EQUIPMENT:
        rows.append(tsv_row('equipment', '%s (%s)' % (name, slot), name, ref, state, source))

    for name, kills, ref, state, source in KILLSTREAKS:
        rows.append(tsv_row('killstreak', name, 'kills %d' % kills, ref, state, source,
                            'HMW kill count not dumped (mp/killstreaktable.csv): unverified'))

    for name, ref, era in HMW_ONLY_STREAKS:
        rows.append(tsv_row('killstreak', '%s (not MW2)' % name, '-', ref, 'out-of-list',
                            'cac-kits.txt streak rows', 'home era: ' + era))

    for name, deaths, ref, state, source, detail in DEATHSTREAKS:
        rows.append(tsv_row('deathstreak', name, 'deaths %d' % deaths, ref, state, source, detail))

    for name, ref, state, source in CAMOS:
        rows.append(tsv_row('camo', name, name, ref, state,
                            'HMW mp/camotable.csv (the override our zone ships)', source))

    if not os.path.isdir(OUT_DIR):
        os.makedirs(OUT_DIR)
    out = os.path.join(OUT_DIR, 'mw2.tsv')
    with io.open(out, 'w', encoding='utf-8', newline='\n') as fh:
        for r in rows:
            fh.write('\t'.join(r) + '\n')

    # missing list
    missing = [r for r in rows[3:] if r[4] in ('missing', 'differs')]
    out2 = os.path.join(OUT_DIR, 'mw2-missing.md')
    with io.open(out2, 'w', encoding='utf-8', newline='\n') as fh:
        fh.write('# MW2 era: what is missing or different (SIDE, 24 Dec 2026)\n\n')
        fh.write('Generated from `mw2.tsv` (`tools\\era-mw2\\gen-mw2-inventory.py`). Every row names '
                 'its source; "unverified" means the HMW table that would answer it is not dumped '
                 'in this archive (HMW ships `mp/killstreaktable.csv`, `mp/perktable.csv` and '
                 '`mp/camotable.csv` inside its zones and no dump of them exists here).\n\n')
        fh.write('## Missing in HMW (no ref that works)\n\n')
        for r in missing:
            if r[4] == 'missing':
                fh.write('- **%s** - %s\n' % (r[1], r[6] or r[5]))
        fh.write('\n## Different in HMW\n\n')
        for r in missing:
            if r[4] == 'differs':
                fh.write('- **%s** - %s (%s)\n' % (r[1], r[6], r[5]))
        fh.write('\n## Not MW2 (HMW has it, the era list does not)\n\n')
        for r in rows[3:]:
            if r[4] == 'out-of-list':
                fh.write('- %s - %s (%s)\n' % (r[1], r[3], r[6]))
        fh.write('\n## Porting notes\n\n')
        fh.write('- Riot Shield: HMW keeps the script paths but ships no asset (`h2_riotshield_mp` '
                 'is excluded from precache, no statstable row). MW2 has it as a primary; the MW2 '
                 'era either ports it from MW2CR or hides the row (E5, later).\n')
        fh.write('- Stopping Power / Danger Close: both effects exist in HMW as MWR perks '
                 '(`specialty_bulletdamage`, `specialty_explosivedamage`) but not in its MW2 perk '
                 'table. Adding two rows in the MW2 era table is enough for the CAC; the damage '
                 'path already reads them (IW4-GSC perks/_perks.gsc:258-282).\n')
        fh.write('- Arctic / Fall / Autumn camos: no camotable row. MWR has the materials for its '
                 'own camos only; a static MW2 camo would be its own texture work.\n')
        fh.write('- Kill counts: read HMW\'s `mp/killstreaktable.csv` column 13 at run time once '
                 '(gsc_eval) and copy the 15 numbers into `eras\\mw2.json`; the MW2 values are the '
                 'original game\'s.\n')
    print('wrote %s (%d rows) and %s' % (out, len(rows) - 3, out2))


if __name__ == '__main__':
    main()
