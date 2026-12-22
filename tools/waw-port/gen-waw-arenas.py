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

    python tools\\waw-port\\gen-waw-arenas.py [--dry]
"""
import argparse
import collections
import io
import os
import re

PARTY = ('conf gun infect oic aon cranked sharpshooter rpg slasher mugger sas arena reinforce srescue')
ROOT = r'F:\hmw-workspace\work\waw\pipeline'

TEXT = """{{
	map         "{map}"
	longname    "{name}"
	gametype    "{modes}"
	description "World at War (ported)"
	mapimage    "loadscreen_{map}"
	mapoverlay  "compass_overlay_map_{short}"
	allieschar  "marines"
	axischar    "opfor"
	mappack     "0"
}}
"""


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
    args = ap.parse_args()

    for port in sorted(d for d in os.listdir(ROOT) if d.startswith('mp_waw_')):
        waw = 'mp_' + port[len('mp_waw_'):]
        ents = os.path.join(ROOT, port, 'oat', 'maps', 'mp', waw + '.d3dbsp.ents')
        if not os.path.isfile(ents):
            print('%s: no ents, skipped' % port)
            continue
        mode_list = modes(counts(ents))
        name = port.replace('mp_waw_', '').replace('_', ' ').title()
        short = port[len('mp_'):]   # waw_dome: the renamed compass overlay is compass_overlay_map_waw_dome
        text = TEXT.format(map=port, name=name, short=short, modes=' '.join(mode_list))
        path = os.path.join(ROOT, port, 'scripts', port + '.arena')
        if args.dry:
            print('would write %s: %s' % (os.path.basename(path), ' '.join(mode_list)))
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        io.open(path, 'w', encoding='utf-8', newline='\r\n').write(text)
        print('%-22s %s' % (port, ' '.join(mode_list)))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
