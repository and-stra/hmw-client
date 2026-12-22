"""The 23 WaW MP map names, read from WaW's own localized string tables (WAW-PILOT-1-16).

Layout of a localized zone's string table: `value\\x00key\\x00` (the entry has a small binary
header, so the value starts after the last non printable byte). The map names are the
`MPUI_<MAP>` keys; `MPUI_<MAP>_CAPS` is the upper case form and `MPUI_DESC_MAP_<MAP>` the one line
description the game shows on the map's loading screen.

    python work\\waw\\waw_map_names.py            # table: zone, key, name, caps, description
"""
import re
import zlib

ROOT = r'D:\Games\Call of Duty World at War\zone\english'
ZONES = ('localized_common_mp', 'localized_code_post_gfx_mp')
MAPS = ('airfield', 'asylum', 'bgate', 'castle', 'courtyard', 'docks', 'dome', 'downfall', 'drum',
        'hangar', 'kneedeep', 'kwai', 'makin', 'makin_day', 'nachtfeuer', 'outskirts', 'roundhouse',
        'seelow', 'shrine', 'stalingrad', 'suburban', 'subway', 'vodka')


def stream(zone):
    data = open('%s\\%s.ff' % (ROOT, zone), 'rb').read()
    start = data.find(b'\x78\x01', 8)
    return zlib.decompressobj().decompress(data[start:start + (64 << 20)])


def clean(value):
    text = value.decode('latin-1', 'replace')
    start = 0
    for index, char in enumerate(text):
        if 32 <= ord(char) < 127:
            start = index
            break
    return text[start:].strip()


def main():
    pairs = {}
    for zone in ZONES:
        text = stream(zone)
        for match in re.finditer(rb'([^\x00]{1,400})\x00(MPUI_[A-Z0-9_]+)\x00', text):
            pairs.setdefault(match.group(2).decode(), clean(match.group(1)))

    print('%-12s %-22s %-14s %s' % ('zone', 'key', 'name', 'description'))
    for zone in MAPS:
        upper = zone.upper()
        candidates = [upper]
        # the DLC maps are keyed by their retail name in some places
        for alias in ('shrine', 'docks', 'subway', 'stalingrad', 'vodka', 'drum', 'bgate', 'kwai'):
            pass
        key = None
        for candidate in candidates:
            if 'MPUI_' + candidate in pairs:
                key = 'MPUI_' + candidate
                break
        if key is None:
            print('%-12s %-22s %s' % (zone, '-', 'NOT FOUND'))
            continue
        caps = pairs.get(key + '_CAPS', '')
        desc = pairs.get('MPUI_DESC_MAP_' + upper, '')
        print('%-12s %-22s %-14s %s' % (zone, key, pairs[key], desc[:60]))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
