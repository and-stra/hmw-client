"""Write the arena blocks of the 23 WaW ports (WAW-PILOT-1-15 item 1).

Every mode the map can carry, same rules as the Plutonium maps (work\\nuked\\gen_plut_arenas.py and
tools\\aw-port\\check-map.ps1 6b), counted from the map ents:

  dm, war                     no map entity
  dom                         2+ flag_primary
  sd                          sd_bomb + sd_bomb_pickup_trig + 2 bombzone
  sab                         sab_bomb_allies + sab_bomb_axis (or the sd set)
  ctf                         ctf_flag_zone_trig + ctf_flag_allies/axis
  koth                        2+ hq_hardpoint (mwx_mode_tags spawns the radios)
  hp                          the koth set: HMW's hp reads hq_hardpoint on these maps
  conf gun infect oic aon cranked sharpshooter rpg slasher mugger sas arena reinforce srescue
                              H1 modes that run on dm/war spawns
  dd, dz                      need dd_bombzone (WaW ships bombzone only) - left out
  twar                        not an H1 mode - left out

mapimage is the port's own loading screen (work\\stage\\mwx_ui_waw), mapoverlay the compass overlay.

The `longname` is the name WaW itself shows, read from the game's own localized tables
(`work\\waw\\waw_map_names.py`): the `MPUI_<ZONE>` key of the base maps, and for the DLC maps the
retail name from the `PATCH_<ZONE>` key, because their `MPUI_*` entries are pre-release leftovers
(mp_kwai = "Kwai", mp_docks = "Docks", mp_stalingrad = "Stalingrad" with the placeholder text
"Stalingrad map description"; the retail names are Banzai, Sub Pens and Corrosion). The file name
of the port stays the zone name.

    python tools\\waw-port\\gen-waw-arenas.py [--dry]
"""
import argparse
import collections
import io
import os
import re

PARTY = ('conf gun infect oic aon cranked sharpshooter rpg slasher mugger sas arena reinforce srescue')
ROOT = r'F:\hmw-workspace\work\waw\pipeline'

# WaW zone -> (name the game shows, where it was read)
NAMES = {
    'mp_airfield': ('Airfield', 'MPUI_AIRFIELD'),
    'mp_asylum': ('Asylum', 'MPUI_ASYLUM'),
    'mp_bgate': ('Breach', 'PATCH_BGATE (DLC; MPUI_DESC_MAP_BROADSIDE is a pre-release leftover)'),
    'mp_castle': ('Castle', 'MPUI_CASTLE'),
    'mp_courtyard': ('Courtyard', 'MPUI_COURTYARD'),
    'mp_docks': ('Sub Pens', 'PATCH_SUB_PENS (DLC; MPUI_DOCKS = "Docks" is the pre-release name)'),
    'mp_dome': ('Dome', 'MPUI_DOME'),
    'mp_downfall': ('Downfall', 'MPUI_DOWNFALL_CAPS (the lower case entry has no value)'),
    'mp_drum': ('Battery', 'PATCH_DRUM (DLC, no MPUI_DRUM key)'),
    'mp_hangar': ('Hangar', 'MPUI_HANGAR'),
    'mp_kneedeep': ('Knee Deep', 'MPUI_KNEEDEEP'),
    'mp_kwai': ('Banzai', 'PATCH_KWAI (DLC; MPUI_KWAI = "Kwai" is the pre-release name)'),
    'mp_makin': ('Makin', 'MPUI_MAKIN'),
    'mp_makin_day': ('Makin Day', 'MPUI_MAKIN_DAY'),
    'mp_nachtfeuer': ('Nightfire', 'MPUI_NACHTFEUER'),
    'mp_outskirts': ('Outskirts', 'MPUI_OUTSKIRTS'),
    'mp_roundhouse': ('Roundhouse', 'MPUI_ROUNDHOUSE'),
    'mp_seelow': ('Seelow', 'MPUI_SEELOW'),
    'mp_shrine': ('Cliffside', 'MPUI_SHRINE'),
    'mp_stalingrad': ('Corrosion', 'PATCH_STALINGRAD (DLC; MPUI_STALINGRAD has the placeholder '
                                  '"Stalingrad map description")'),
    'mp_suburban': ('Upheaval', 'MPUI_SUBURBAN'),
    'mp_subway': ('Station', 'MPUI_SUBWAY'),
    'mp_vodka': ('Revolution', 'PATCH_VODKA (DLC, no MPUI_VODKA key)'),
}

# One plain English line per map, written from the map's own loading screen and its WaW
# description, with the setting from the map script (marines vs japanese = Pacific, russian vs
# german = Europe). No em dashes. The same line goes into the arena and the map select tab.
DESCRIPTIONS = {
    'mp_airfield': 'A wrecked plane on a Pacific beach at the end of the runway',
    'mp_asylum': 'Dark wards and corridors of an asylum at night',
    'mp_bgate': 'A shelled gate and wet streets in Berlin',
    'mp_castle': 'A Japanese hilltop castle above the mist',
    'mp_courtyard': 'A burning Japanese courtyard and temple',
    'mp_docks': 'A harbour of submarine pens, cranes and deep water',
    'mp_dome': 'The ruined top floor and dome of the Reichstag',
    'mp_downfall': 'The Reichstag in ruins under artillery fire',
    'mp_drum': 'A gun battery on a harbour at dusk',
    'mp_hangar': 'A vast aircraft hangar with a plane inside',
    'mp_kneedeep': 'Huts on stilts in a flooded swamp',
    'mp_kwai': 'A wooden bridge over a jungle river with a Japanese flag',
    'mp_makin': 'A palm hut on a beach at dusk',
    'mp_makin_day': 'Makin in daylight, white sand and shallow water',
    'mp_nachtfeuer': 'A burning Berlin street at night',
    'mp_outskirts': 'A country village on the edge of Berlin',
    'mp_roundhouse': 'A rail yard of sheds, trains and smoke',
    'mp_seelow': 'Trenches and a bridge over the river at Seelow',
    'mp_shrine': 'Cliffs above the sea with a Japanese bunker',
    'mp_stalingrad': 'A factory yard in Stalingrad',
    'mp_suburban': 'A Berlin suburb of houses, gardens and fences',
    'mp_subway': 'A metro station under a ruined city',
    'mp_vodka': 'A wooden church in a Russian village',
}

TEXT = """{{
	map         "{map}"
	longname    "{name}"
	gametype    "{modes}"
	description "{description}"
	mapimage    "loadscreen_{map}"
	mapoverlay  "compass_overlay_map_{short}"
	allieschar  "{allies}"
	axischar    "{axis}"
	mappack     "0"
}}
"""

# WaW's own faction ref -> the row the client adds (src/client/component/factions.cpp). The WaW
# allies get `marines_waw` (WaW's American flag) so the AW maps keep `marines` and its emblem.
FACTION_ROWS = {
    'marines': 'marines_waw',
    'japanese': 'japanese',
    'russian': 'russian',
    'german': 'german',
}


def factions(script_path):
    """The map script's own game["allies"] / game["axis"] (WAW-PILOT-1-18 item 5)."""
    if not os.path.isfile(script_path):
        return 'marines_waw', 'opfor'
    text = io.open(script_path, encoding='latin-1', errors='replace').read()
    allies = re.search(r'game\[\s*"allies"\s*\]\s*=\s*"([^"]+)"', text)
    axis = re.search(r'game\[\s*"axis"\s*\]\s*=\s*"([^"]+)"', text)
    return (FACTION_ROWS.get(allies.group(1), 'marines_waw') if allies else 'marines_waw',
            FACTION_ROWS.get(axis.group(1), 'opfor') if axis else 'opfor')


def counts(ents_path):
    text = io.open(ents_path, encoding='latin-1', errors='replace').read()
    counter = collections.Counter()
    for block in re.findall(r"\{[^{}]*\}", text):
        match = re.search(r'"targetname"\s+"([^"]+)"', block)
        if match:
            counter[match.group(1)] += 1
    return counter


def modes(counter):
    get = lambda name: counter.get(name, 0)
    supported = ['dm', 'war']
    if get('flag_primary') >= 2:
        supported.append('dom')
    if get('sd_bomb') > 0 and get('sd_bomb_pickup_trig') > 0 and get('bombzone') >= 2:
        supported.append('sd')
    if (get('sab_bomb_allies') > 0 and get('sab_bomb_axis') > 0) or 'sd' in supported:
        supported.append('sab')
    if get('ctf_flag_zone_trig') > 0 and (get('ctf_flag_allies') > 0 or get('ctf_flag_axis') > 0):
        supported.append('ctf')
    if get('hq_hardpoint') >= 2:
        supported += ['koth', 'hp']
    return supported + PARTY.split()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--dry', action='store_true')
    ap.add_argument('--root', default=ROOT, help='the batch folder of the ports (pipeline.ps1 passes its -Batch)')
    args = ap.parse_args()
    root = args.root

    for port in sorted(d for d in os.listdir(root) if d.startswith('mp_waw_')):
        waw = 'mp_' + port[len('mp_waw_'):]
        ents = os.path.join(root, port, 'oat', 'maps', 'mp', waw + '.d3dbsp.ents')
        if not os.path.isfile(ents):
            print('%s: no ents, skipped' % port)
            continue
        mode_list = modes(counts(ents))
        name, source = NAMES.get(waw, (port.replace('mp_waw_', '').replace('_', ' ').title(), '-'))
        description = DESCRIPTIONS.get(waw, 'A World at War map')
        short = port[len('mp_'):]   # waw_dome: the renamed compass overlay is compass_overlay_map_waw_dome
        allies, axis = factions(os.path.join(root, port, 'oat', 'maps', 'mp', waw + '.gsc'))
        text = TEXT.format(map=port, name=name, description=description, short=short,
                           allies=allies, axis=axis, modes=' '.join(mode_list))
        path = os.path.join(root, port, 'scripts', port + '.arena')
        if args.dry:
            print('would write %s: %s' % (os.path.basename(path), ' '.join(mode_list)))
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        io.open(path, 'w', encoding='utf-8', newline='\r\n').write(text)
        print('%-22s %s' % (port, ' '.join(mode_list)))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
