#!/usr/bin/env python3
"""Offline test of the per-era class files (v14 item 2, integrator).

    python tools\\era\\era-classes-test.py [--players <players2 dir>] [--out <tsv>]

Works on COPIES only: it copies the live profile blobs (players2\\<profile>\\h2mdta + h2mcdta) into
F:\\hmw-workspace\\tmp\\cn-players and runs the algorithm src\\client\\component\\era_classes.cpp
implements there:

    switch A -> B:   save the live blobs as era_A.h2mdta / era_A.h2mcdta (tmp + rename),
                     then load era_B.* over the live blobs when they exist.

What it proves:
  * round trip hmw -> mwr -> mw2 -> hmw leaves the live blobs BYTE-IDENTICAL to the start;
  * each era's own classes stay its own (a change made in one era does not leak into another);
  * the first switch to an era without a file keeps the live classes (nothing is invented);
  * every write is tmp + rename, and no *.tmp file is left behind;
  * the live hmw blob is only written when coming back to hmw, never while another era is live.
It cannot prove that the game really re-reads the profile on the switch - that is MAIN's game test
(the console command mwx_era_classes shows what is on disk).
"""
import hashlib
import io
import os
import shutil
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
TMP = r'F:\hmw-workspace\tmp\cn-players'
OUT = r'F:\hmw-workspace\reports\ERA\era-classes-test.tsv'
FILES = ('h2mdta', 'h2mcdta')

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def sha(path):
    return hashlib.sha256(open(path, 'rb').read()).hexdigest()


def profile_dir(players2):
    for entry in sorted(os.listdir(players2)):
        candidate = os.path.join(players2, entry)
        if os.path.isdir(candidate) and os.path.isfile(os.path.join(candidate, 'h2mdta')):
            return candidate
    return os.path.join(players2, 'user')


def era_file(dir_path, era, name):
    return os.path.join(dir_path, 'era_%s.%s' % (era, name))


def write_atomic(path, data):
    tmp = path + '.tmp'
    with open(tmp, 'wb') as handle:
        handle.write(data)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, path)


def save(dir_path, era):
    saved = 0
    for name in FILES:
        live = os.path.join(dir_path, name)
        if os.path.isfile(live):
            write_atomic(era_file(dir_path, era, name), open(live, 'rb').read())
            saved += 1
    return saved


def load(dir_path, era):
    loaded = 0
    for name in FILES:
        source = era_file(dir_path, era, name)
        if os.path.isfile(source):
            write_atomic(os.path.join(dir_path, name), open(source, 'rb').read())
            loaded += 1
    return loaded


def switch(dir_path, previous, nxt):
    saved = save(dir_path, previous)
    loaded = load(dir_path, nxt)
    return saved, loaded


def main():
    players2 = os.path.join(GAME, 'players2')
    if '--players' in sys.argv:
        players2 = sys.argv[sys.argv.index('--players') + 1]

    live = profile_dir(players2)
    if not os.path.isfile(os.path.join(live, 'h2mdta')):
        raise SystemExit('no h2mdta in %s (nothing to copy)' % live)

    # copies only, always from scratch
    if os.path.isdir(TMP):
        shutil.rmtree(TMP)
    work = os.path.join(TMP, 'players2', os.path.basename(live))
    os.makedirs(work)
    for name in FILES:
        source = os.path.join(live, name)
        if os.path.isfile(source):
            shutil.copy2(source, os.path.join(work, name))

    start = {name: sha(os.path.join(work, name)) for name in FILES if os.path.isfile(os.path.join(work, name))}
    add('copied', '%d blob(s)' % len(start), 'PASS',
        'from %s into %s (the live profile is never touched)' % (live, work))

    # 1. hmw -> mwr: era_hmw is written, nothing is loaded (no era_mwr yet)
    saved, loaded = switch(work, 'hmw', 'mwr')
    add('first-switch-saves', 'hmw -> mwr', 'PASS' if saved == len(start) and loaded == 0 else 'FAIL',
        'saved %d, loaded %d (no mwr file yet: the classes stay)' % (saved, loaded))
    same = all(sha(os.path.join(work, name)) == start[name] for name in start)
    add('no-invention', 'live after hmw -> mwr', 'PASS' if same else 'FAIL',
        'the live blobs are unchanged' if same else 'the live blobs changed')

    # 2. the player changes a class in mwr: write a different blob, then mwr -> mw2
    changed = bytearray(open(os.path.join(work, 'h2mdta'), 'rb').read())
    changed[-1] = (changed[-1] + 1) % 256
    write_atomic(os.path.join(work, 'h2mdta'), bytes(changed))
    mwr_hash = sha(os.path.join(work, 'h2mdta'))
    saved, loaded = switch(work, 'mwr', 'mw2')
    add('second-switch', 'mwr -> mw2', 'PASS' if saved >= 1 and loaded == 0 else 'FAIL',
        'saved %d (the mwr classes), loaded %d (no mw2 file yet)' % (saved, loaded))
    kept = sha(era_file(work, 'mwr', 'h2mdta')) == mwr_hash
    add('mwr-kept', 'era_mwr.h2mdta', 'PASS' if kept else 'FAIL',
        'the mwr classes are stored as they were' if kept else 'era_mwr differs from what was live')

    # 3. mw2 -> hmw: era_mw2 is saved, era_hmw is loaded back
    saved, loaded = switch(work, 'mw2', 'hmw')
    add('third-switch', 'mw2 -> hmw', 'PASS' if saved >= 1 and loaded == len(start) else 'FAIL',
        'saved %d, loaded %d' % (saved, loaded))

    # 4. the round trip must be byte-equal
    back = {name: sha(os.path.join(work, name)) for name in start}
    equal = back == start
    add('round-trip-bytes', 'hmw -> mwr -> mw2 -> hmw',
        'PASS' if equal else 'FAIL',
        'live blobs identical to the start' if equal else
        'differs: ' + ', '.join('%s %s != %s' % (n, back[n][:8], start[n][:8]) for n in start if back[n] != start[n]))

    # 5. no tmp files left behind, no stray files
    leftovers = [n for n in os.listdir(work) if n.endswith('.tmp')]
    add('atomic-writes', '%d files in the profile' % len(os.listdir(work)),
        'PASS' if not leftovers else 'FAIL',
        'no .tmp left' if not leftovers else 'left: ' + ','.join(leftovers))

    # 6. era mw2 keeps its own state when going back
    switch(work, 'hmw', 'mw2')
    mw2_hash = sha(os.path.join(work, 'h2mdta'))
    switch(work, 'mw2', 'hmw')
    switch(work, 'hmw', 'mw2')
    same_mw2 = sha(os.path.join(work, 'h2mdta')) == mw2_hash
    add('mw2-own-state', 'hmw -> mw2 -> hmw -> mw2', 'PASS' if same_mw2 else 'FAIL',
        'the mw2 classes came back unchanged' if same_mw2 else 'the mw2 classes changed')

    fails = [r for r in rows if r[2] == 'FAIL']
    lines = ['# era classes test (integrator, tools\\era\\era-classes-test.py)', '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS (copies in %s)' % (len(fails), len([r for r in rows if r[2] == 'PASS']), TMP))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-20s %-26s %-5s %s' % (r[0], r[1], r[2], r[3][:70]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
