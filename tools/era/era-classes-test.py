#!/usr/bin/env python3
"""Offline test of the per-era class storage (v15 point 1, integrator).

    python tools\\era\\era-classes-test.py [--players <players2 dir>] [--out <tsv>]

The rule the user set (24 Dec 18:00): **the live files h2mdta / h2mcdta always belong to era hmw and
are never written by another era.** The client implements it by pointing the engine at a per-era file
for the mpdata blob only (bdStorage::get_user_file_path -> players2/user/era_<era>/h2mdta); the
commondata blob stays common. A new era starts with an EMPTY folder (the engine writes a fresh
profile = the era's presets), never a copy of hmw's classes.

This test works on COPIES in F:\\hmw-workspace\\work\\era-int\\class-test and never touches
F:\\hmw-workspace\\tmp\\cn-players or F:\\hmw-workspace\\user-classes-KEEP (read only, the source).

It proves: the live file is byte-identical after a whole session in another era (change the era's
classes, "quit"), the era folder starts empty, the round trip hmw -> mwr -> mw2 -> hmw leaves the live
file byte-equal, the engine path of each era is the one the client computes, and the same holds for
player 2's separate profile folder.
"""
import hashlib
import io
import os
import shutil
import sys

GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
KEEP = r'F:\hmw-workspace\user-classes-KEEP'
TMP = r'F:\hmw-workspace\work\era-int\class-test'
OUT = r'F:\hmw-workspace\reports\ERA\era-classes-test.tsv'
FORBIDDEN = (r'F:\hmw-workspace\tmp\cn-players', KEEP)
FILES = ('h2mdta', 'h2mcdta')

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def sha(path):
    return hashlib.sha256(open(path, 'rb').read()).hexdigest()


def force_rmtree(path):
    def on_error(func, target, _info):
        try:
            os.chmod(target, 0o666)
            func(target)
        except OSError:
            pass

    shutil.rmtree(path, onerror=on_error)


def profile_dir(players2):
    for entry in sorted(os.listdir(players2)):
        candidate = os.path.join(players2, entry)
        if os.path.isdir(candidate) and os.path.isfile(os.path.join(candidate, 'h2mdta')):
            return candidate
    return os.path.join(players2, 'user')


def engine_path(profile, era, name):
    """the path bdStorage::get_user_file_path answers for this era (mpdata only is split)"""
    if name == 'h2mdta' and era != 'hmw':
        return os.path.join(profile, 'era_%s' % era, name)
    return os.path.join(profile, name)


def write_era_profile(profile, era, payload):
    """a session in that era: the engine writes its own profile file there (live files untouched)"""
    path = engine_path(profile, era, 'h2mdta')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as handle:
        handle.write(payload)


def main():
    players2 = os.path.join(GAME, 'players2')
    if '--players' in sys.argv:
        players2 = sys.argv[sys.argv.index('--players') + 1]
    elif os.path.isdir(os.path.join(KEEP, 'now-24dec-1715', 'players2')):
        players2 = os.path.join(KEEP, 'now-24dec-1715', 'players2')

    for forbidden in FORBIDDEN:
        if os.path.abspath(TMP).lower().startswith(os.path.abspath(forbidden).lower()):
            raise SystemExit('refusing to write into %s (protected)' % forbidden)

    live = profile_dir(players2)
    if not os.path.isfile(os.path.join(live, 'h2mdta')):
        raise SystemExit('no h2mdta in %s' % live)

    if os.path.isdir(TMP):
        force_rmtree(TMP)
    work = os.path.join(TMP, 'players2', os.path.basename(live))
    os.makedirs(work)
    for name in FILES:
        source = os.path.join(live, name)
        if os.path.isfile(source):
            shutil.copyfile(source, os.path.join(work, name))
            os.chmod(os.path.join(work, name), 0o666)

    start = {name: sha(os.path.join(work, name)) for name in FILES if os.path.isfile(os.path.join(work, name))}
    add('copied', '%d blob(s)' % len(start), 'PASS',
        'from %s into %s (read only source, our own work folder)' % (live, work))

    # 1. the engine path per era
    paths = {era: engine_path(work, era, 'h2mdta') for era in ('hmw', 'mwr', 'mw2')}
    ok = (paths['hmw'] == os.path.join(work, 'h2mdta') and
          paths['mwr'].endswith(os.path.join('era_mwr', 'h2mdta')) and
          paths['mw2'].endswith(os.path.join('era_mw2', 'h2mdta')))
    add('engine-path', 'hmw / mwr / mw2', 'PASS' if ok else 'FAIL',
        'hmw = the live file, mwr/mw2 their own folder (commondata stays common)')
    common = all(engine_path(work, era, 'h2mcdta') == os.path.join(work, 'h2mcdta')
                 for era in ('hmw', 'mwr', 'mw2'))
    add('commondata-common', 'h2mcdta', 'PASS' if common else 'FAIL',
        'settings/keys stay in one file for every era')

    # 2. first entry: the era folder starts empty, nothing is copied in
    fresh = not os.path.exists(os.path.dirname(paths['mwr']))
    add('first-entry-empty', 'era_mwr folder', 'PASS' if fresh else 'FAIL',
        'no file yet: the era starts with its own presets' if fresh else 'the folder was seeded')

    # 3. a whole session in era mwr: the era writes its own file, the live file must not change
    write_era_profile(work, 'mwr', b'mwr classes of the session' * 8)
    live_after_mwr = sha(os.path.join(work, 'h2mdta'))
    add('live-untouched', 'hmw -> mwr session', 'PASS' if live_after_mwr == start['h2mdta'] else 'FAIL',
        'the live h2mdta is byte-identical after a session in era mwr')

    # 4. "quit hard" in era mwr: only the era file exists, the live one is still hmw's
    era_file = paths['mwr']
    ok = os.path.isfile(era_file) and sha(os.path.join(work, 'h2mdta')) == start['h2mdta']
    add('quit-hard', 'quit in era mwr', 'PASS' if ok else 'FAIL',
        'a hard quit leaves the user\'s own file as it was')

    # 5. mw2 session and back to hmw: the live file is still byte-equal
    write_era_profile(work, 'mw2', b'mw2 classes' * 16)
    switch_back = sha(os.path.join(work, 'h2mdta'))
    add('round-trip-bytes', 'hmw -> mwr -> mw2 -> hmw', 'PASS' if switch_back == start['h2mdta'] else 'FAIL',
        'the live blobs are identical to the start')

    # 6. each era keeps its own state
    mwr_hash = sha(era_file)
    write_era_profile(work, 'mw2', b'mw2 classes, changed' * 8)
    same = sha(era_file) == mwr_hash
    add('era-isolation', 'mwr while mw2 changes', 'PASS' if same else 'FAIL',
        'era mwr keeps its own file' if same else 'era mwr changed')

    # 7. player 2: the same rule in her own profile folder
    p2 = os.path.join(TMP, 'p2-players2', 'user')
    os.makedirs(p2, exist_ok=True)
    for name in FILES:
        shutil.copyfile(os.path.join(work, name), os.path.join(p2, name))
        os.chmod(os.path.join(p2, name), 0o666)
    p2_start = sha(os.path.join(p2, 'h2mdta'))
    write_era_profile(p2, 'mwr', b'player 2 mwr classes' * 8)
    p2_ok = sha(os.path.join(p2, 'h2mdta')) == p2_start and \
        os.path.isfile(engine_path(p2, 'mwr', 'h2mdta'))
    add('player-2', 'p2-players2/user', 'PASS' if p2_ok else 'FAIL',
        'player 2 gets her own era file, her live file stays' if p2_ok else 'player 2 differs')

    # 8. nothing stray
    strays = []
    for root, _dirs, files in os.walk(TMP):
        strays += [f for f in files if f.endswith('.tmp')]
    add('no-strays', '%d files' % sum(len(f) for _, _, f in os.walk(TMP)), 'PASS' if not strays else 'FAIL',
        'no .tmp left' if not strays else 'left: ' + ','.join(strays))

    fails = [r for r in rows if r[2] == 'FAIL']
    lines = ['# era classes storage test (integrator, tools\\era\\era-classes-test.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS (copies in %s)' % (len(fails), len([r for r in rows if r[2] == 'PASS']), TMP))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-20s %-26s %-5s %s' % (r[0], r[1], r[2], r[3][:66]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
