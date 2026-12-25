#!/usr/bin/env python
# MW2-GAPS (25 Dec): the kits our client adds to a gun at run time, read from the source that applies
# them - src\client\component\stock_weapons.cpp, attachment_add_rows / _mw2 / attachment_remove_rows.
#
# Why it is needed: tools\weapon-check\cac-kits.txt is a dump of the 7 Dec CAC and cannot know a kit
# the client started adding later (the ATTACH-FIT-1 tables and the 14 MW2-GAPS pairs). Both tools
# that answer "does this gun really have that kit" read the same tables here, so the era file, the
# check and the client cannot drift apart:
#   * gen-mw2-json.py  - the era's attachment list per gun (the CAC list);
#   * check-cac.py     - "every kit the era offers exists on the gun".
#
# attachment_add_rows_mw2 is applied by the client only while the era is mw2, so it is the era's own
# list and is reported separately from the shared rows.
import io
import os
import re

ROW = r'\{"([a-z0-9_]+)",\s*"([a-z0-9_]+)",\s*"([a-z0-9_]*)",\s*"([a-z0-9_]*)"\}'


def _table(text, name):
    m = re.search(name + r'\[\]\s*=\s*\{(.*?)\n\t\t\};', text, re.S)
    if not m:
        return []
    return [{'gun': r.group(1), 'kit': r.group(2), 'attach1': r.group(3), 'attach2': r.group(4)}
            for r in re.finditer(ROW, m.group(1))]


def read(repo):
    """-> (shared adds, mw2-only adds, removes); each a list of {gun, kit, attach1, attach2}."""
    path = os.path.join(repo, 'src', 'client', 'component', 'stock_weapons.cpp')
    text = io.open(path, encoding='utf-8', errors='replace').read()
    return (_table(text, 'attachment_add_rows'),
            _table(text, 'attachment_add_rows_mw2'),
            _table(text, 'attachment_remove_rows'))


def per_gun(rows):
    """gun ref -> [kit] in table order."""
    out = {}
    for row in rows:
        out.setdefault(row['gun'], []).append(row['kit'])
    return out
