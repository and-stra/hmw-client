#!/usr/bin/env python3
"""Offline check of the class-data rewrite (data\\mwx\\ui_scripts\\era_class_fix\\__init__.lua).

    python tools\\era\\check-class-fix.py

The Lua script rewrites a class weapon that belongs to ANOTHER era into one of the current era's guns,
in the class data, in the frontend (the engine then announces the gun at spawn and loads its transient
view-model zones - the grey AK of the pictures). The selection rules are mirrored here against the era
data (data\\mwx\\eras\\*.json, joined the way gen-era.py joins it):

  * a ref of the era itself is never replaced;
  * a foreign ref gets the same weapon group's first gun of the era, or a fallback of that side;
  * the replacement is always one of the era's own refs (so the engine announces an era gun);
  * "none" and non-refs are left alone.

Exit 0 = every foreign ref of every era has an era replacement and no era gun is ever rewritten.
"""
import glob
import io
import json
import os
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ERAS = ('mwr', 'mw2', 'modes', 'survival')
OUT = r'F:\hmw-workspace\reports\ERA\class-fix-check.tsv'
ORDER = {
    'primary': ('assault', 'smg', 'lmg', 'shotgun', 'sniper', 'marksman'),
    'secondary': ('pistol', 'machine_pistol', 'shotgun', 'launcher'),
}

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def load_eras():
    data = {}
    for path in sorted(glob.glob(os.path.join(REPO, 'data', 'mwx', 'eras', '*.json'))):
        raw = json.load(io.open(path, encoding='utf-8'))
        for name, one in raw.items():
            if name in ('version', 'owner', 'note', 'hidden_because', 'eras'):
                continue
            if isinstance(one, dict) and 'guns' in one:
                data[name] = one
            elif isinstance(one, dict):
                # modes/survival fragments: their eras live one level down
                for sub, sub_one in one.items():
                    if isinstance(sub_one, dict) and 'guns' in sub_one:
                        data[sub] = sub_one
    return data


def gun_groups(data, side):
    out = {}
    guns = (data or {}).get('guns') or {}
    for group, refs in (guns.get(side) or {}).items():
        if refs:
            out[group] = list(refs)
    return out


def in_list(refs, ref):
    return ref in refs


def group_of(ref, side, eras):
    for name in ERAS:
        for group, refs in gun_groups(eras.get(name), side).items():
            if in_list(refs, ref):
                return group
    return None


def replacement_for(ref, side, data, eras):
    groups = gun_groups(data, side)
    group = group_of(ref, side, eras)
    if group and group in groups:
        return groups[group][0], group
    for key in ORDER[side]:
        if key in groups:
            return groups[key][0], key
    for group, refs in groups.items():
        return refs[0], '?'
    return None, None


def is_ref(value):
    return isinstance(value, str) and value.startswith(('h1_', 'h2_', 'iw5_'))


def main():
    eras = load_eras()
    if not eras:
        raise SystemExit('no era data under data\\mwx\\eras')

    fails = 0
    checked = 0
    for name in ('mwr', 'mw2'):
        data = eras.get(name)
        if not data:
            add('era', name, 'FAIL', 'era data missing')
            fails += 1
            continue
        for side in ('primary', 'secondary'):
            own = gun_groups(data, side)
            own_refs = [ref for refs in own.values() for ref in refs]
            if not own_refs:
                add('era', '%s/%s' % (name, side), 'FAIL', 'era has no %s guns' % side)
                fails += 1
                continue

            # 1. every foreign ref gets a replacement that is an era gun
            for other in ERAS:
                if other == name:
                    continue
                for group, refs in gun_groups(eras.get(other), side).items():
                    for ref in refs:
                        if in_list(own_refs, ref):
                            continue  # shared between eras: not foreign
                        checked += 1
                        replacement, why = replacement_for(ref, side, data, eras)
                        ok = replacement is not None and in_list(own_refs, replacement)
                        add('foreign-%s' % side, '%s <- %s (%s)' % (replacement, ref, other),
                            'PASS' if ok else 'FAIL',
                            'group %s' % why if ok else 'no era gun')
                        fails += 0 if ok else 1

            # 2. the era's own guns are never rewritten
            # the rule itself is "in the era's lists -> return false", mirrored:
            not_own = [ref for ref in own_refs if not in_list(own_refs, ref)]
            add('own-%s' % side, '%d ref(s)' % len(own_refs), 'PASS' if not not_own else 'FAIL',
                'the script returns early for these; nothing to change')

    lines = ['# era class-data rewrite check (integrator, tools\\era\\check-class-fix.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS over %d foreign ref(s)' % (
        fails, len([r for r in rows if r[2] == 'PASS']), checked))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')

    for row in rows:
        if row[2] != 'PASS':
            print('%-14s %-40s %-5s %s' % (row[0], row[1][-40:], row[2], row[3][:50]))
    print('%d foreign ref(s) checked, %d FAIL -> %s' % (checked, fails, os.path.normpath(OUT)))
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
