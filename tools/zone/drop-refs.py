#!/usr/bin/env python3
"""Check that no material in the zone drop list is still *named* by a script or a table.

PT-FIX-3 follow-up (Claude, 9 Dec): the material drop (`tools\\zone\\unreferenced-materials.txt`,
made by tools\\parity\\material-closure.py) removed materials that no *asset graph* edge reaches -
but a GSC or Lua script can name a material in a string (`precacheshader("gfx_smk_white_atlas")`,
`RegisterMaterial("pointflash")`), and a game table can name one in a cell. Those references are not
edges in the dumped asset graph, so the closure missed them: the drop removed the reaper/remote-turret
killstreak HUD materials and two more, and the game then looked for them at runtime (it loads the UI
zones to resolve the miss, which deadlocked a map load).

This scans the script/table sources for every drop-list name (whole token, case-insensitive) and
prints the hits as `name<TAB>file`. Exit 1 when anything is found: the name must be removed from the
drop list (the material restored) or the script/table must stop naming it.

    python drop-refs.py --game <GAME> [--hmw-dump <refs dump>] [--drop <list>] [--out <tsv>]

Sources: the HMW rawfile dump (GSC/Lua), GAME\\dump (scripts, tables, compiled LUI - the per-zone
asset lists `<zone>/<zone>.csv` are skipped), our own Lua/GSC in GAME\\mwx and data\\mwx.
"""
import argparse
import json
import os
import re
import sys

SCRIPT_EXT = ('.gsc', '.lua', '.vision', '.sun', '.arena', '.cfg', '.txt')
ASSET_ROW = re.compile(
    rb'^(xmodel|xanim|material|image|sound|fx|weapon|attachment|rawfile|stringtable|localizedstrings|'
    rb'techset|physcollmap|xmodelsurfs|xsurface|scriptable|tracer|light|sun|clut|loaded_sound|sndcurve|'
    rb'reverb[a-z]*|netconststrings|luafile|impactfx|aitype|addon_map_ents|col_map_mp|com_map|map_ents|'
    rb'gfx_map|fx_map|font|menu|menu_list|bmg|vehicle|destructible|dlight|volume|misc|game_map|subdiv|'
    rb'lensflare|name|type),', re.I)
IDENT = re.compile(rb'[A-Za-z0-9_]')


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument('--game', required=True)
    ap.add_argument('--hmw-dump', default=r'F:\refs\dumps\game-newpc\hmw_files')
    ap.add_argument('--drop', default='')
    ap.add_argument('--out', default='')
    ap.add_argument('--min-len', type=int, default=4)
    args = ap.parse_args(argv)

    repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    drop = args.drop or os.path.join(repo, 'tools', 'zone', 'unreferenced-materials.txt')
    if not os.path.isfile(drop):
        print('drop list missing: %s' % drop)
        return 0

    names = [l.strip() for l in open(drop, encoding='utf-8', errors='replace')
             if l.strip() and not l.startswith('//') and len(l.strip()) >= args.min_len]
    roots = [args.hmw_dump, os.path.join(args.game, 'dump'),
             os.path.join(args.game, 'mwx', 'ui_scripts'), os.path.join(args.game, 'mwx', 'maps'),
             os.path.join(repo, 'data', 'mwx')]

    sources = []
    for root in roots:
        if not os.path.isdir(root):
            continue
        for dirpath, _, filenames in os.walk(root):
            for fn in filenames:
                low = fn.lower()
                p = os.path.join(dirpath, fn)
                if low.endswith('.csv'):
                    # a per-zone asset list is named after its folder (`dump\<zone>\<zone>.csv`)
                    if os.path.splitext(os.path.basename(p))[0] == os.path.basename(dirpath):
                        continue
                    try:
                        head = open(p, 'rb').read(400)
                    except OSError:
                        continue
                    if ASSET_ROW.match(head.split(b'\n', 1)[0]):
                        continue  # a per-zone asset list, not a table
                elif not low.endswith(SCRIPT_EXT):
                    continue
                try:
                    if os.path.getsize(p) > 40 * 1024 * 1024:
                        continue
                    sources.append((p, open(p, 'rb').read().lower()))
                except OSError:
                    pass

    hits = []
    for n in names:
        nb = n.lower().encode()
        for p, blob in sources:
            start = 0
            while True:
                i = blob.find(nb, start)
                if i < 0:
                    break
                left = blob[i - 1:i] if i > 0 else b' '
                right = blob[i + len(nb):i + len(nb) + 1]
                if not IDENT.match(left) and not IDENT.match(right):
                    hits.append((n, p))
                    break
                start = i + 1

    for n, p in hits:
        print('%s\t%s' % (n, p))
    print('drop-refs: %d drop-list name(s) still named by a script or table (%d source file(s) scanned)'
          % (len(hits), len(sources)))
    if args.out:
        with open(args.out, 'w', encoding='utf-8') as f:
            for n, p in hits:
                f.write('%s\t%s\n' % (n, p))
    return 1 if hits else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
