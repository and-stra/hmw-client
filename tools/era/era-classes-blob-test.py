#!/usr/bin/env python3
"""Offline test of the profile-blob codec (v18 point 2c).

    python tools\\era\\era-classes-blob-test.py

The engine's mpdata file is `u32 crc32(inflated) little endian` + one zlib stream of the player data
(21076 bytes). This is what `component/era_classes.cpp` (pack_blob / unpack_blob) implements for the
per-era class switch, and this test proves the format on the user's own files - READ ONLY, they are
only read, the round trip happens in memory.

Cases: every h2mdta under user-classes-KEEP unpacks with a matching checksum; repacking gives the same
inflated bytes back; a wrong checksum is rejected; a truncated stream is rejected.
"""
import glob
import io
import os
import struct
import sys
import zlib

KEEP = r'F:\hmw-workspace\user-classes-KEEP'
OUT = r'F:\hmw-workspace\reports\ERA\era-classes-blob-test.tsv'

rows = []


def add(check, item, state, note=''):
    rows.append((check, item, state, note))


def unpack(data):
    """returns (ok, blob, why)"""
    if len(data) <= 4:
        return False, b'', 'file too short'
    checksum = struct.unpack('<I', data[:4])[0]
    try:
        blob = zlib.decompress(data[4:])
    except zlib.error as error:
        return False, b'', 'inflate failed: %s' % error
    if zlib.crc32(blob) & 0xFFFFFFFF != checksum:
        return False, b'', 'checksum mismatch'
    return True, blob, 'ok'


def pack(blob):
    return struct.pack('<I', zlib.crc32(blob) & 0xFFFFFFFF) + zlib.compress(blob, 6)


def main():
    files = sorted(glob.glob(os.path.join(KEEP, '**', 'h2mdta'), recursive=True))
    if not files:
        raise SystemExit('no h2mdta under %s' % KEEP)

    ok_files = 0
    for path in files:
        label = os.path.relpath(path, KEEP)
        data = open(path, 'rb').read()
        ok, blob, why = unpack(data)
        add('unpack', label, 'PASS' if ok and len(blob) == 21076 else 'FAIL',
            'inflated %d B, crc ok' % len(blob) if ok else why)
        if not ok:
            continue
        ok_files += 1

        repacked = pack(blob)
        ok2, blob2, why2 = unpack(repacked)
        same = ok2 and blob2 == blob
        add('repack', label, 'PASS' if same else 'FAIL',
            'round trip identical (%d B packed)' % len(repacked) if same else why2)

        header = struct.unpack('<I', data[:4])[0]
        mine = struct.unpack('<I', repacked[:4])[0]
        add('checksum-equal', label, 'PASS' if header == mine else 'FAIL',
            'crc32 of the inflated data, little endian' if header == mine else
            '%08x != %08x' % (header, mine))

    if ok_files:
        first = open(files[0], 'rb').read()
        broken = bytearray(first)
        broken[0] ^= 0xFF
        ok, _, _ = unpack(bytes(broken))
        add('reject-bad-crc', 'first file, header flipped', 'PASS' if not ok else 'FAIL',
            'a wrong checksum is rejected')

        truncated = first[:-40]
        ok, _, _ = unpack(truncated)
        add('reject-truncated', 'first file minus 40 B', 'PASS' if not ok else 'FAIL',
            'a truncated stream is rejected')

    fails = [r for r in rows if r[2] == 'FAIL']
    lines = ['# era classes blob codec test (integrator, tools\\era\\era-classes-blob-test.py)',
             '# check\titem\tstate\tnote']
    lines += ['\t'.join(r) for r in rows]
    lines.append('# %d FAIL, %d PASS over %d file(s)' % (
        len(fails), len([r for r in rows if r[2] == 'PASS']), len(files)))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    for r in rows:
        print('%-18s %-40s %-5s %s' % (r[0], r[1][-40:], r[2], r[3][:50]))
    print('-> %s' % OUT)
    return 1 if fails else 0


if __name__ == '__main__':
    raise SystemExit(main())
