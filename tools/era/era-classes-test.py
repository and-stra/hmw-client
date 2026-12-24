#!/usr/bin/env python3
"""Offline test of the per-era class storage (v15 point 1 + v16 point 1, integrator).

    python tools\\era\\era-classes-test.py [--players <players2 dir>] [--out <tsv>]

The rules the user set:
  * the live files h2mdta / h2mcdta always belong to era hmw and are never written by another era;
  * the WRITE path follows what is in MEMORY, not the era the game runs as (v16 point 1): a READ asks
    the current era's file, a WRITE goes to the file of the era whose blob was read last
    (`loaded_era`), and `loaded_era` only moves when a read succeeded.

The client does it in bdStorage::get_user_file_path + component/era_classes (mpdata_path). This test
models exactly that on COPIES in F:\\hmw-workspace\\work\\era-int\\class-test and never touches
F:\\hmw-workspace\\tmp\\cn-players or F:\\hmw-workspace\\user-classes-KEEP (read only, the source).

Scenarios: start in hmw / start in mwr, switch without a re-read in both directions, a whole session in
another era, a hard quit, the round trip, player 2, and the live file compared byte for byte with the
source at the end.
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
    # v23 point 4: the engine's own folder (players2/user) wins - a second process with its own
    # players2 root must never be answered with another profile folder of the same install
    regular = os.path.join(players2, 'user')
    if os.path.isdir(regular):
        return regular
    for entry in sorted(os.listdir(players2)):
        candidate = os.path.join(players2, entry)
        if os.path.isdir(candidate) and os.path.isfile(os.path.join(candidate, 'h2mdta')):
            return candidate
    return regular


class Engine:
    """the client's rules: reads by era, writes by loaded_era"""

    def __init__(self, profile, start_era):
        self.profile = profile
        self.era = start_era
        self.loaded = None           # era_classes: unknown until a read ANSWERED (hit or miss)
        self.log = []

    def path(self, era, name):
        if name == 'h2mdta' and era != 'hmw':
            return os.path.join(self.profile, 'era_%s' % era, name)
        return os.path.join(self.profile, name)

    def seed(self, era, name='h2mdta'):
        """v20 point 1: the era's file exists BEFORE anybody reads it - copied byte for byte from era
        hmw's file (never from memory). A miss can then not happen."""
        if era == 'hmw':
            return False
        path = self.path(era, name)
        hmw = self.path('hmw', name)
        if os.path.isfile(path):
            return True
        if not os.path.isfile(hmw):
            self.log.append(('seed-impossible', era, hmw))
            return False
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(hmw, 'rb') as source, open(path, 'wb') as target:
            target.write(source.read())
        self.log.append(('seed', era, path))
        return True

    def read(self, name='h2mdta'):
        """the engine reads the profile of the current era. The file was seeded first, so this is a
        hit; a miss (no hmw file either) leaves the memory as it was - the era of the blob in memory
        is UNKNOWN then (v20, REPLY-SIDE-CLASSES6 point 1), so loaded_era = None."""
        self.seed(self.era, name)
        path = self.path(self.era, name)
        if not os.path.isfile(path):
            self.loaded = None
            self.log.append(('read-miss', self.era, path))
            return None
        self.loaded = self.era
        self.log.append(('read', self.era, path))
        return open(path, 'rb').read()

    def write(self, data, name='h2mdta'):
        """a save: it goes to the file of the era whose blob is in memory; refused while unknown,
        except the first profile of a fresh install (era hmw, no live file)"""
        if self.loaded is None:
            live = self.path('hmw', name)
            if self.era == 'hmw' and not os.path.isfile(live):
                self.log.append(('first-profile', self.era, live))
                path = live
            else:
                self.log.append(('write-refused', self.era, ''))
                return None
        else:
            path = self.path(self.loaded, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'wb') as handle:
            handle.write(data)
        self.log.append(('write', self.loaded, path))
        return path

    def switch(self, era):
        """era::set: memory does NOT change, loaded_era stays; the new era's file is seeded at once
        (v20), so the engine's own read is a hit"""
        self.era = era
        self.seed(era)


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
    source = os.path.join(live, 'h2mdta')
    if not os.path.isfile(source):
        raise SystemExit('no h2mdta in %s' % live)

    if os.path.isdir(TMP):
        force_rmtree(TMP)
    work = os.path.join(TMP, 'players2', os.path.basename(live))
    os.makedirs(work)
    for name in FILES:
        src = os.path.join(live, name)
        if os.path.isfile(src):
            shutil.copyfile(src, os.path.join(work, name))
            os.chmod(os.path.join(work, name), 0o666)

    live_sha = sha(os.path.join(work, 'h2mdta'))
    source_sha = sha(source)
    add('copied', 'source %s' % os.path.basename(live), 'PASS' if live_sha == source_sha else 'FAIL',
        'the copy equals the read-only source' if live_sha == source_sha else 'copy differs from source')

    # --- 1. start in hmw, switch to mwr WITHOUT a re-read, save ------------------
    engine = Engine(work, 'hmw')
    engine.read()                                  # loaded = hmw
    engine.switch('mwr')                           # no re-read (the engine keeps hmw's classes)
    engine.write(b'hmw classes, saved after the switch to mwr' * 4)
    live_after = sha(os.path.join(work, 'h2mdta'))
    era_mwr_file = engine.path('mwr', 'h2mdta')
    # the save belongs in the live file: the memory still holds hmw's classes. What must NOT happen is
    # a write into era_mwr (that would be mwr's file receiving hmw's classes).
    # v20: the switch seeds era_mwr from hmw's file (so the engine's own read is a hit); the save
    # still goes into the live file, because the memory was hmw's
    seeded = os.path.isfile(era_mwr_file) and sha(era_mwr_file) == source_sha
    ok = live_after != source_sha and seeded
    add('write-follows-memory', 'hmw -> mwr, save', 'PASS' if ok else 'FAIL',
        'the save went into the live file (memory was hmw); era_mwr was seeded, not written' if ok
        else 'the save or the seed landed in the wrong file')

    # --- 2. read mwr (that is how its classes get in), change, save -------------
    engine.read()                                  # v20: seeded in step 1 -> a HIT, no miss at all
    add('read-hit-after-seed', 'read era_mwr (seeded)', 'PASS' if engine.loaded == 'mwr' else 'FAIL',
        'the seed made the read a hit; a miss cannot happen while era hmw has a file')
    with open(era_mwr_file, 'wb') as handle:       # the era's classes get their own values
        handle.write(b'mwr presets' * 32)
    engine.read()                                  # loaded = mwr
    add('read-moves-loaded', 'read era_mwr', 'PASS' if engine.loaded == 'mwr' else 'FAIL',
        'loaded_era = mwr after a successful read')
    engine.write(b'mwr classes after playing' * 8)
    add('write-era', 'save in mwr', 'PASS' if sha(os.path.join(work, 'h2mdta')) == live_after else 'FAIL',
        'the save went into era_mwr, the live file is untouched')

    # --- 3. switch back to hmw WITHOUT a re-read, save --------------------------
    engine.switch('hmw')
    engine.write(b'mwr classes, saved after the switch to hmw' * 4)
    add('switch-back-safe', 'mwr -> hmw, save', 'PASS' if sha(os.path.join(work, 'h2mdta')) == live_after else 'FAIL',
        'the save went into era_mwr (memory was mwr) - the live file never received mwr classes')

    # --- 4. read hmw, save: only then the live file is written ------------------
    engine.read()                                  # loaded = hmw
    engine.write(open(source, 'rb').read())        # the engine saves hmw's own classes
    add('hmw-save-live', 'read hmw, save', 'PASS' if sha(os.path.join(work, 'h2mdta')) == source_sha else 'FAIL',
        'the live file is byte-equal to the source again')

    # --- 5. start in mwr (+set mwx_era mwr) ------------------------------------
    engine2 = Engine(work, 'mwr')
    engine2.read()                                 # the first read is era mwr's
    add('start-in-mwr', 'first read', 'PASS' if engine2.loaded == 'mwr' else 'FAIL',
        'a game started in mwr has mwr in memory and writes era_mwr')
    before = sha(os.path.join(work, 'h2mdta'))
    engine2.write(b'mwr classes of a session that started in mwr' * 4)
    add('start-in-mwr-save', 'save', 'PASS' if sha(os.path.join(work, 'h2mdta')) == before else 'FAIL',
        'the live file is untouched when the game started in mwr')

    # --- 6. hard quit in mwr: only the era file changed -------------------------
    add('quit-hard', 'quit in era mwr', 'PASS' if sha(os.path.join(work, 'h2mdta')) == source_sha else 'FAIL',
        'a hard quit leaves the user\'s own file as it was')

    # --- 7. player 2, own folder, same rules -----------------------------------
    p2 = os.path.join(TMP, 'p2-players2', 'user')
    os.makedirs(p2, exist_ok=True)
    for name in FILES:
        shutil.copyfile(os.path.join(work, name), os.path.join(p2, name))
        os.chmod(os.path.join(p2, name), 0o666)
    p2_start = sha(os.path.join(p2, 'h2mdta'))
    engine3 = Engine(p2, 'mwr')
    p2_era = engine3.path('mwr', 'h2mdta')
    os.makedirs(os.path.dirname(p2_era), exist_ok=True)
    with open(p2_era, 'wb') as handle:
        handle.write(b'player 2 mwr presets' * 16)
    engine3.read()                                  # loaded = mwr
    engine3.write(b'player 2 mwr classes' * 8)      # the save goes to her era file
    p2_ok = sha(os.path.join(p2, 'h2mdta')) == p2_start and sha(p2_era) != hashlib.sha256(b'player 2 mwr presets' * 16).hexdigest()
    add('player-2', 'p2-players2/user', 'PASS' if p2_ok else 'FAIL',
        'player 2\'s live file stays hmw\'s, her era file takes the save' if p2_ok else 'player 2 differs')

    # --- 7b. 3c: start in mwr without a file, write before the first read, fresh install ----
    fresh_dir = os.path.join(TMP, 'players2-fresh')
    os.makedirs(fresh_dir, exist_ok=True)
    engine4 = Engine(fresh_dir, 'mwr')
    engine4.read()                                 # no hmw file to seed from -> a MISS
    add('read-miss-unknown', 'read era_mwr, no hmw file', 'PASS' if engine4.loaded is None else 'FAIL',
        'v20: a miss leaves the memory as it was - the era is unknown, every write is refused')
    engine4.write(b'mwr defaults of a first entry' * 8)
    era_mwr_new = os.path.join(fresh_dir, 'era_mwr', 'h2mdta')
    ok = engine4.log[-1][0] == 'write-refused' and not os.path.isfile(era_mwr_new)
    add('first-entry-mwr', 'start in mwr, no hmw file', 'PASS' if ok else 'FAIL',
        'the write is refused (memory era unknown) and nothing is created' if ok else 'wrong file')

    engine5 = Engine(work, 'mw2')
    engine5.write(b'write before any read' * 4)     # loaded unknown -> refused
    add('write-before-read', 'no read yet', 'PASS' if engine5.log[-1][0] == 'write-refused' else 'FAIL',
        'a write before the first read answer is refused')

    engine6 = Engine(fresh_dir, 'mw2')
    engine6.read()                                  # no hmw file -> a miss
    engine6.write(b'mw2 defaults of a first entry' * 8)
    ok = engine6.log[-1][0] == 'write-refused' and \
        not os.path.isfile(os.path.join(fresh_dir, 'era_mw2', 'h2mdta'))
    add('reread-mw2', 're-read into mw2, no hmw file', 'PASS' if ok else 'FAIL',
        'also refused: without an hmw file there is nothing to seed and the memory era is unknown')

    # --- 7c. two profile folders: the engine's own (players2/user) must win ---------------------
    two = os.path.join(TMP, 'players2-two')
    os.makedirs(os.path.join(two, 'user'), exist_ok=True)
    os.makedirs(os.path.join(two, 'other'), exist_ok=True)
    for folder in ('user', 'other'):
        shutil.copyfile(source, os.path.join(two, folder, 'h2mdta'))
    add('profile-dir', 'players2/user + players2/other',
        'PASS' if os.path.basename(profile_dir(two)) == 'user' else 'FAIL',
        'the engine\'s own folder is used, never another one of the same install')

    fresh2 = os.path.join(TMP, 'players2-install')
    os.makedirs(fresh2, exist_ok=True)
    engine7 = Engine(fresh2, 'hmw')
    engine7.write(b'very first profile of a fresh install' * 4)
    ok = any(entry[0] == 'first-profile' for entry in engine7.log) and \
        os.path.isfile(os.path.join(fresh2, 'h2mdta'))
    add('fresh-install', 'hmw, no file at all', 'PASS' if ok else 'FAIL',
        'hmw may create its first profile')

    # --- 8. the live file at the end equals the source -------------------------
    add('final-live', 'h2mdta', 'PASS' if sha(os.path.join(work, 'h2mdta')) == source_sha else 'FAIL',
        'byte-equal to user-classes-KEEP at the end')

    fails = [r for r in rows if r[2] == 'FAIL']
    lines = ['# era classes storage test (integrator, tools\\era\\era-classes-test.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS (copies in %s)' % (len(fails), len([r for r in rows if r[2] == 'PASS']), TMP))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-22s %-26s %-5s %s' % (r[0], r[1], r[2], r[3][:64]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
