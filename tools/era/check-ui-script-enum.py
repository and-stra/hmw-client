#!/usr/bin/env python3
"""Static check of the era filter in the LUI script loader (v21, REPLY-SIDE-LUA-ENUM).

    python tools\\era\\check-ui-script-enum.py

`ui_scripting::start()` enumerates every RAWFILE of every zone and starts each `__init__.lua`. That
enumeration went past the era filter, so in era mwr HMW's own ui_scripts ran on top of the stock menus
and the era's empty stubs were started as scripts of their own.

The fix has three parts, and all three are checked here in the source (the in-game proof is MAIN's run):
  1. a rawfile name under an era prefix (mwr/, mw2/) is skipped - it is a copy, never a script;
  2. a name the era answers (era::lookup_name) is loaded FROM THE COPY, and a name the era skips
     without a copy is skipped (logged once);
  3. era hmw answers nothing, so its behaviour is unchanged (era::lookup_name returns empty for hmw).
"""
import io
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(REPO, 'src', 'client', 'component')
OUT = r'F:\hmw-workspace\reports\ERA\ui-script-enum.tsv'

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def read(name):
    path = os.path.join(SRC, name)
    if not os.path.isfile(path):
        raise SystemExit('missing %s' % path)
    return io.open(path, encoding='utf-8', errors='replace').read()


def main():
    ui = read('ui_scripting.cpp')
    era = read('era.cpp')

    # the enum callback body (from "check zones for LUI rawfiles" to the queue loop)
    start = ui.find('check zones for LUI rawfiles')
    end = ui.find('for (const auto& entry : loaded_scripts_queue)')
    body = ui[start:end] if start >= 0 and end > start else ''
    add('enum-body', 'ui_scripting::start enum callback', 'PASS' if body else 'FAIL',
        'found' if body else 'the enum callback was not found (renamed?)')

    # 1. the era prefixes
    ok_prefix = 'era::all' in body and 'starts_with(std::string(era_name) + "/")' in body
    add('era-prefix', 'a name under mwr/ or mw2/ is skipped', 'PASS' if ok_prefix else 'FAIL',
        'era::all + starts_with(era_name + "/")' if ok_prefix else 'the prefix guard is missing')

    # 2. the lookup + the copy
    ok_lookup = 'era::lookup_name("rawfile", rawfile_name)' in body
    ok_copy = 'DB_FindXAssetHeader(game::ASSET_TYPE_RAWFILE' in body and 'insert_alphabetically(loaded_scripts_queue, copy' in body
    add('era-copy', 'the era copy is loaded instead of HMW\'s script', 'PASS' if ok_lookup and ok_copy else 'FAIL',
        'lookup + copy loaded' if ok_lookup and ok_copy else 'the lookup or the copy load is missing')

    ok_skip = 'note_copy_miss()' in body and 'skipped_without_copy' in body
    add('skip-no-copy', 'a name the era skips without a copy is skipped + logged', 'PASS' if ok_skip else 'FAIL',
        'counted and reported' if ok_skip else 'the skip path is missing')

    # 3. era hmw answers nothing
    hmw_guard = re.search(r'if \(!state \|\| state->name == hmw \|\| name\.empty\(\)\)\s*\{\s*return \{\};', era)
    add('hmw-unchanged', 'era::lookup_name answers nothing in era hmw', 'PASS' if hmw_guard else 'FAIL',
        'the early return is there' if hmw_guard else 'the hmw early return changed - check-hmw would see a difference')

    # the require path uses the same mapping
    ok_require = 'era::lookup_name("rawfile", target_script)' in ui
    add('require-path', 'a script required by zone name goes through the era filter', 'PASS' if ok_require else 'FAIL',
        'mapped before the zone lookup' if ok_require else 'the require path is not mapped')

    # load order: our own data\mwx\ui_scripts load AFTER the zone scripts (stock menus first, then ours)
    queue_pos = ui.find('for (const auto& entry : loaded_scripts_queue)')
    ours_pos = ui.find('load_scripts((utils::nt::library{}.get_folder() / "mwx" / "ui_scripts")')
    ok_order = queue_pos >= 0 and ours_pos > queue_pos
    add('load-order', 'data\\mwx\\ui_scripts load after the zone scripts', 'PASS' if ok_order else 'FAIL',
        'our scripts come last' if ok_order else 'our scripts no longer load after the zone scripts')

    fails = [row for row in rows if row[2] == 'FAIL']
    lines = ['# era filter in the LUI script loader (tools\\era\\check-ui-script-enum.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(row) for row in rows]
    lines.append('# %d FAIL, %d PASS' % (len(fails), len([r for r in rows if r[2] == 'PASS'])))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        print('%-14s %-52s %-5s %s' % (row[0], row[1][:52], row[2], row[3][:44]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
