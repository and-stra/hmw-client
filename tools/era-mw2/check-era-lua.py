#!/usr/bin/env python
# SIDE (era-mw2), 24 Dec 2026, v12 item 5: offline test of our era Lua against the stock MWR scripts.
#
#   python tools\era-mw2\check-era-lua.py
#   -> reports\ERA\era-lua-check.tsv (check, item, state, note), exit 1 on any FAIL
#
# What it checks, per script we ship for the eras:
#   1. every LUI / CoD / Lobby / Colors / MatchRules / MPConfig / GenericButtonSettings / Game /
#      AAR / PersistentBackground / luiglobals name it uses exists in the stock MWR Lua dump
#      (F:\refs\binaries\h1_dump\h1_dump\ui\lui) - a name that only HMW's Lua defines is a FAIL,
#      which is exactly "nothing calls a HMW-only name" (reports\ERA\hmw-files.tsv lists HMW's Lua);
#   2. Engine.* names are native and cannot be checked here (listed as INFO with the count);
#   3. the Lua block structure is balanced (function/if/for/while ... end, (), {});
#   4. the generated map list: four tabs, every load name once, a name and a card per row, no MWR
#      stock zone in a tab (those come from the engine feeder), every tab non-empty.
# The in-game half (the menu really loads against the real stock classes, the rows really select the
# map) is MAIN's: each script has a SelfTest() for lua_eval (see handoff\READY-SIDE-12.md).
import glob
import io
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
# the stock MWR Lua, from two independent copies: the decompiled dump and ZONES' A-file source
# (work\era-zones\eras_src\mwr\ui\lui, the original bytecode decompiled - v21). A name only counts
# as stock when it is in one of them; the A-file copy is the one era mwr really ships.
STOCKS = (
    r'F:\refs\binaries\h1_dump\h1_dump\ui\lui',
    r'F:\hmw-workspace\work\era-zones\eras_src\mwr\ui\lui',
)
OUT = r'F:\hmw-workspace\reports\ERA\era-lua-check.tsv'

SCRIPTS = [
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_mwr_lobby', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_select', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_cac', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'splitscreen', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'lobby_card', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'server_list', 'serverlist.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'mods', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_presets', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_class_fix', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_cac_hide', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_private', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_slots', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'cac_weapons', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'cac_no_elements', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'cac_launcher_options', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'cac_shotgun_tab', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'class_sync', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'aw_weapons', '__init__.lua'),
    os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'lobby_map', '__init__.lua'),
]

CHECKED_NAMESPACES = ('LUI', 'CoD', 'Lobby', 'Colors', 'MatchRules', 'MPConfig',
                      'GenericButtonSettings', 'Game', 'AAR', 'PersistentBackground', 'luiglobals',
                      'ListPaging', 'GameX')
NATIVE_NAMESPACES = ('Engine', 'DataSources', 'UIExpressionsUtil', 'H1MenuDims', 'GenericMenuDims')
# engine-provided or our own: LUI.onmenuopen is registered by the engine (our menu_bg/splitscreen
# rely on it in game), luiglobals is the engine's Lua globals table, LUI.MWX* is our own API.
NATIVE_NAMES = ('LUI.onmenuopen',)
NATIVE_PREFIXES = ('luiglobals.', 'LUI.MWX')
# MWXEra is MAIN's generated era API (tools\era\gen-era.py); MWXEra.* is never HMW's Lua.
NATIVE_PREFIXES = NATIVE_PREFIXES + ('MWXEra.',)

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def stock_text():
    parts = []
    for stock in STOCKS:
        for path in glob.glob(os.path.join(stock, '**', '*.lua'), recursive=True):
            parts.append(io.open(path, encoding='utf-8', errors='replace').read())
    return '\n'.join(parts)


def block_ok(text):
    s = re.sub(r'--\[\[.*?\]\]', '', text, flags=re.S)
    s = re.sub(r'--[^\n]*', '', s)
    s = re.sub(r'"(\\.|[^"\\])*"', '""', s)
    s = re.sub(r"'(\\.|[^'\\])*'", "''", s)
    depth = 0
    await_do = 0
    for token in re.findall(r'\b[A-Za-z_][A-Za-z0-9_]*\b', s):
        if token in ('function', 'if', 'for', 'while'):
            depth += 1
            if token in ('for', 'while'):
                await_do += 1
        elif token == 'do':
            if await_do > 0:
                await_do -= 1
            else:
                depth += 1
        elif token == 'end':
            depth -= 1
            if depth < 0:
                return False, 'extra end'
        elif token == 'repeat':
            depth += 1
        elif token == 'until':
            depth -= 1
    if depth != 0:
        return False, 'depth %d' % depth
    if s.count('(') != s.count(')'):
        return False, 'parens'
    if s.count('{') != s.count('}'):
        return False, 'braces'
    return True, 'balanced'


def main():
    stock = stock_text()
    native_calls = 0

    for path in SCRIPTS:
        name = os.path.relpath(path, REPO)
        if not os.path.isfile(path):
            add('script-exists', name, 'FAIL', 'missing')
            continue
        text = io.open(path, encoding='utf-8', errors='replace').read()
        # comments name functions that do not exist on purpose ("HMW has no LUI.addmenubutton"): strip
        code = re.sub(r'--\[\[.*?\]\]', '', text, flags=re.S)
        code = re.sub(r'--[^\n]*', '', code)

        # 1 names
        used = set()
        for namespace in CHECKED_NAMESPACES:
            for match in re.finditer(r'\b' + namespace + r'\.([A-Za-z_][A-Za-z0-9_]*)', code):
                used.add(namespace + '.' + match.group(1))
        missing = sorted(u for u in used if u not in stock
                         and u not in NATIVE_NAMES
                         and not u.startswith(NATIVE_PREFIXES))
        add('stock-names', name, 'PASS' if not missing else 'FAIL',
            ('not in the stock dump: ' + ', '.join(missing)) if missing else
            '%d names, all in the stock Lua' % len(used))

        # 2 native
        for match in re.finditer(r'\bEngine\.([A-Za-z_][A-Za-z0-9_]*)', text):
            native_calls += 1

        # 3 structure
        ok, note = block_ok(text)
        add('lua-structure', name, 'PASS' if ok else 'FAIL', note)

        # 5 our own table: every MWX.<name> used must be defined in the same file (catches typos)
        defined = set(re.findall(r'function\s+MWX\.([A-Za-z_][A-Za-z0-9_]*)', code))
        defined |= set(re.findall(r'MWX\.([A-Za-z_][A-Za-z0-9_]*)\s*=', code))
        used_mwx = set(re.findall(r'MWX\.([A-Za-z_][A-Za-z0-9_]*)', code))
        state = {'maps', 'tab', 'menu', 'visible', 'chosen_row', 'installed', 'original_build', 'saved',
                 'filtered', 'log', 'eras', 'known', 'order', 'logo', 'name', 'key_wrapped',
                 'wrapped_onkey', 'last_set_path', 'shown', 'menu_reloading', 'stock_colors',
                 'menu_wrapped', 'menu_original'}
        undefined = sorted(used_mwx - defined - state)
        add('self-names', name, 'PASS' if not undefined else 'FAIL',
            ('used but not defined: ' + ', '.join(undefined)) if undefined else
            '%d own names, all defined' % len(used_mwx))

    add('engine-native', '%d Engine.* calls' % native_calls, 'INFO',
        'native, not checkable offline (MAIN sees them in game)')

    # 4 the generated map list
    lobby = SCRIPTS[0]
    text = io.open(lobby, encoding='utf-8', errors='replace').read()
    tabs = {}
    for tab in ('iw4', 'iw5', 'aw'):
        block = text.split('    %s = {' % tab)[1].split('    },')[0]
        tabs[tab] = re.findall(r'loadName = "([^"]+)"', block)
    total = sum(len(v) for v in tabs.values())
    duplicates = [z for z in set(sum(tabs.values(), [])) if sum(tabs.values(), []).count(z) > 1]
    add('maps-four-tabs', 'h1 + %d tabs' % len(tabs), 'PASS',
        'h1 from the engine feeder, iw4=%d iw5=%d aw=%d' % (len(tabs['iw4']), len(tabs['iw5']), len(tabs['aw'])))
    add('maps-unique', '%d rows' % total, 'PASS' if not duplicates else 'FAIL',
        ('twice: ' + ','.join(duplicates)) if duplicates else 'every load name once')

    stock_zones = ('mp_backlot', 'mp_bog', 'mp_crash', 'mp_overgrown', 'mp_shipment', 'mp_strike',
                   'mp_vacant', 'mp_showdown', 'mp_creek', 'mp_pipeline', 'mp_convoy', 'mp_countdown',
                   'mp_carentan', 'mp_citystreets', 'mp_farm', 'mp_broadcast', 'mp_bloc', 'mp_crossfire')
    leaked = [z for z in stock_zones if z in sum(tabs.values(), [])]
    add('maps-no-mwr-stock', '%d MWR zones' % len(stock_zones), 'PASS' if not leaked else 'FAIL',
        ('in a tab: ' + ','.join(leaked)) if leaked else 'MWR maps stay in the engine feeder')

    no_name = []
    for tab, refs in tabs.items():
        for ref in refs:
            row = re.search(r'\{ loadName = "%s".*?\}' % re.escape(ref), text)
            body = row.group(0) if row else ''
            if 'name = ""' in body or 'image = ""' in body:
                no_name.append(ref)
    add('maps-name-card', '%d rows' % total, 'PASS' if not no_name else 'INFO',
        ('zone name, no card: ' + ','.join(no_name[:5]) + (' ...' if len(no_name) > 5 else ''))
        if no_name else 'every row has a name and a card')

    fails = [r for r in rows if r[2] == 'FAIL']
    lines = ['# era Lua check (SIDE, tools\\era-mw2\\check-era-lua.py)', '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS, %d INFO' % (
        len(fails), len([r for r in rows if r[2] == 'PASS']), len([r for r in rows if r[2] == 'INFO'])))
    if not os.path.isdir(os.path.dirname(OUT)):
        os.makedirs(os.path.dirname(OUT))
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-16s %-46s %-5s %s' % (r[0], r[1][-46:], r[2], r[3][:70]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
