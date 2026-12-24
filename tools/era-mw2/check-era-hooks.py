#!/usr/bin/env python3
"""Check every engine/menu name our era scripts use against the stock MWR Lua (v21 point 2).

    python tools\\era-mw2\\check-era-hooks.py

era mwr ships MWR's OWN menus (ZONES' A file, work\\era-zones\\eras_src\\mwr), and since v21 the client
no longer runs HMW's ui_scripts in that era. So every name our scripts touch must be one of:

  * ours              LUI.MWX*, MWXEra*, the tables we define ourselves;
  * stock Lua         defined in the stock source (function LUI.X.Y / LUI.X.Y = ...);
  * engine-provided   CALLED by the stock Lua (H1 defines Cac.*, Engine.*, Lobby.* natively, so a call
                      in the stock menus proves the name exists in the real game);
  * a stock menu name a stock script registers (LUI.onmenuopen("..."), registerType("...")).

A name in none of those categories is a FAIL: that is a name only HMW's Lua defines (gone in era mwr)
or a typo. Exit 0 = every name is accounted for.
"""
import glob
import io
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
STOCKS = (
    r'F:\refs\binaries\h1_dump\h1_dump\ui\lui',
    r'F:\hmw-workspace\work\era-zones\eras_src\mwr\ui\lui',
)
SCRIPTS = (
    'era_select', 'era_mwr_lobby', 'era_cac', 'era_cac_hide', 'era_private', 'era_slots',
    'era_presets',
    'era_class_fix',
    'era_mode_list', 'cac_weapons', 'cac_no_elements', 'cac_launcher_options', 'cac_shotgun_tab',
    'class_sync', 'splitscreen', 'lobby_card', 'lobby_map', 'mods', 'menu_bg', 'menu_keys',
    'mwx_era_lists', 'aw_weapons',
)
OUT = r'F:\hmw-workspace\reports\ERA\era-hooks.tsv'

NAMESPACES = ('Cac', 'Engine', 'LUI', 'Lobby', 'Game', 'MatchRules', 'DataSources', 'CoD', 'AAR',
              'PersistentBackground', 'UIExpressionsUtil', 'H1MenuDims')
OUR_PREFIXES = ('MWX', 'MWXEra')
# engine-provided, never in the stock Lua text: the engine calls our callback when a menu opens
ENGINE_PROVIDED = ('LUI.onmenuopen',)

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def stock_text():
    parts = []
    for stock in STOCKS:
        for path in glob.glob(os.path.join(stock, '**', '*.lua'), recursive=True):
            parts.append(io.open(path, encoding='utf-8', errors='replace').read())
    return '\n'.join(parts)


def defined_names(text):
    """LUI.X.Y = ... / function LUI.X.Y(...) / LUI.X = {}"""
    names = set()
    for match in re.finditer(r'(?:function\s+)?((?:[A-Za-z_]\w*)(?:\.\w+)+)\s*(?:=|\()', text):
        names.add(match.group(1))
    return names


def menu_names(text):
    names = set()
    for match in re.finditer(r'(?:onmenuopen|registerType|RequestAddMenu|RequestRestoreMenu)\s*\(\s*[^,()]*,\s*"([\w/]+)"', text):
        names.add(match.group(1))
    for match in re.finditer(r'registerType\s*\(\s*"([\w/]+)"', text):
        names.add(match.group(1))
    return names


def main():
    stock = stock_text()
    if not stock:
        raise SystemExit('no stock Lua found')
    stock_defs = defined_names(stock)
    stock_menus = menu_names(stock)

    for name in SCRIPTS:
        path = os.path.join(REPO, 'data', 'mwx', 'ui_scripts', name, '__init__.lua')
        if not os.path.isfile(path):
            add(name, 'script', 'SKIP', 'not in this build')
            continue
        text = io.open(path, encoding='utf-8', errors='replace').read()

        # strip comments so a name in a comment is not counted
        code = re.sub(r'--\[\[.*?\]\]', '', text, flags=re.S)
        code = re.sub(r'--[^\n]*', '', code)

        used = set()
        for match in re.finditer(r'\b(%s)\.([A-Za-z_]\w*)(?:\.([A-Za-z_]\w*))?' %
                                 '|'.join(NAMESPACES), code):
            head, second, third = match.group(1), match.group(2), match.group(3)
            if second.startswith(OUR_PREFIXES) or head in ('CoD', 'AAR', 'PersistentBackground'):
                continue
            used.add(head + '.' + second + ('.' + third if third else ''))

        unknown = []
        ours = []
        for full in sorted(used):
            parts = full.split('.')

            if full in ENGINE_PROVIDED:
                continue

            # a name we create ourselves (Cac.__mwx_*, LUI.MWX*) is not a stock name to check
            if any(part.startswith('__mwx') or part.startswith(OUR_PREFIXES) for part in parts[1:]):
                ours.append(full)
                continue

            # stock: defined in the stock source, or merely mentioned by it (engine tables such as
            # LUI.MenuBuilder / LUI.FlowManager / LUI.Alignment are values, not calls)
            ok = full in stock_defs or full in stock or (parts[0] + '.' + parts[1]) in stock
            if not ok:
                unknown.append(full)

        add(name, '%d name(s)' % len(used), 'PASS' if not unknown else 'FAIL',
            ('all stock or engine-provided (%d ours)' % len(ours)) if not unknown
            else 'not in the stock Lua: ' + ', '.join(unknown[:6]))

        # the menu names the script hooks
        for match in re.finditer(r'LUI\.onmenuopen\s*\(\s*"([\w/]+)"', code):
            menu = match.group(1)
            add(name + ':menu', menu, 'PASS' if menu in stock_menus else 'FAIL',
                'a stock menu name' if menu in stock_menus else 'no stock script opens/registers it')

        # the element ids the script looks up in a stock menu must exist in that menu's source
        for match in re.finditer(r'getChildById\s*\(\s*"([\w/]+)"', code):
            element = match.group(1)
            add(name + ':id', element, 'PASS' if element in stock else 'FAIL',
                'a stock element id' if element in stock else 'no stock menu builds this id')

    fails = [row for row in rows if row[2] == 'FAIL']
    lines = ['# era hooks against the stock MWR Lua (tools\\era-mw2\\check-era-hooks.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(row) for row in rows]
    lines.append('# %d FAIL, %d PASS' % (len(fails), len([r for r in rows if r[2] == 'PASS'])))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        if row[2] != 'PASS':
            print('%-22s %-12s %-5s %s' % (row[0], row[1][:12], row[2], row[3][:80]))
    print('%d PASS, %d FAIL -> %s' % (len([r for r in rows if r[2] == 'PASS']), len(fails), OUT))
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
