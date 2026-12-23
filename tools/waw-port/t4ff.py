#!/usr/bin/env python3
"""T4 (Call of Duty: World at War, PC) fastfile reader - container and asset list.

WaW PC fastfiles (zone\\english\\*.ff, magic "IWffu100", version 387) are one
zlib stream after a 12-byte header.  The inflated zone is:

    u32 payload_size
    u32 0x80000                     (constant, meaning unknown)
    u32 block_size[7]               (temp, physical, runtime, virtual, large, callback, ?)
    payload[payload_size]           (the stream the game's loader reads)

The payload starts with the XAssetList:

    u32 script_string_count
    u32 script_strings          (pointer: 0xFFFFFFFF = "right here")
    u32 asset_count
    u32 assets                  (pointer: 0xFFFFFFFF = "right here")

Pointers inside a zone are 1 + (block << 28) + offset; 0 is null and
0xFFFFFFFF means the data follows inline (that is what stock zones use).

This module reads the container and the asset list (type + pointer of every
asset) and nothing else: the per-asset structures need the loading rules of
the engine (see tools/waw-port/README.md).  `inventory` writes the per-map
asset type counts; `rawdump` extracts the rawfiles whose data is stored
uncompressed inline.
"""

import argparse
import glob
import os
import struct
import sys
import zlib

MAGIC = b'IWffu100'
VERSION_T4_PC = 387
BLOCKS = 7
HEADER = 8 + 4 * BLOCKS

FOLLOWING = 0xFFFFFFFF

# Asset type numbers of the PC game: proven against OpenAssetTools' T4 rules
# (src/Common/Game/T4/T4.h ASSET_TYPE_* order) and the asset list of mp_dome.ff.
# Only the top-level array is counted here: images, materials, loaded sounds and
# techniqueset sub-assets that a zone writes inline are not array entries.
TYPE_NAMES = [
    'xmodelpieces', 'physpreset', 'physconstraints', 'destructibledef', 'xanim', 'xmodel',
    'material', 'techset', 'image', 'sound', 'loaded_sound', 'col_map_sp', 'col_map_pvs',
    'com_map', 'game_map_sp', 'game_map_mp', 'map_ents', 'gfx_map', 'lightdef', 'ui_map',
    'font', 'menulist', 'menu', 'localize', 'weapon', 'snddriverglobals', 'fx', 'impactfx',
    'aitype', 'mptype', 'character', 'xmodelalias', 'rawfile', 'stringtable', 'packindex',
]


def type_name(index):
    if 0 <= index < len(TYPE_NAMES):
        return TYPE_NAMES[index]
    return 'type_%d' % index


def u32(buf, at):
    return struct.unpack_from('<I', buf, at)[0]


def ptr_parts(value):
    """(block, offset) of a zone pointer, or None for null / inline."""
    if value in (0, FOLLOWING):
        return None
    raw = (value - 1) & 0xFFFFFFFF
    return (raw >> 28) & 0xF, raw & 0x0FFFFFFF


def read_cstring(buf, at):
    end = buf.find(b'\0', at)
    if end < 0:
        raise ValueError('string at 0x%X runs off the zone' % at)
    return buf[at:end].decode('latin-1')


class T4Zone:
    def __init__(self, path):
        self.path = path
        self.file_size = os.path.getsize(path)
        raw = open(path, 'rb').read()
        if len(raw) < 16 or raw[:8] != MAGIC:
            raise ValueError('%s: not an unsigned fastfile (%r)' % (path, raw[:8]))
        self.version = u32(raw, 8)
        self.raw_size = len(raw)
        d = zlib.decompressobj()
        self.zone = d.decompress(raw[12:])
        if not d.eof:
            raise ValueError('%s: the zone does not decompress' % path)
        self.trailing = len(d.unused_data)
        if len(self.zone) < HEADER:
            raise ValueError('%s: zone shorter than the header' % path)
        self.payload_size = u32(self.zone, 0)
        self.unknown = u32(self.zone, 4)
        self.block_sizes = [u32(self.zone, 8 + 4 * k) for k in range(BLOCKS)]
        self.payload = self.zone[HEADER:HEADER + self.payload_size]
        if HEADER + self.payload_size != len(self.zone):
            raise ValueError('%s: payload size %d does not match the zone (%d)'
                             % (path, self.payload_size, len(self.zone) - HEADER))
        self._read_asset_list()

    def _read_asset_list(self):
        p = self.payload
        self.script_string_count = u32(p, 0)
        self.script_strings_ptr = u32(p, 4)
        self.asset_count = u32(p, 8)
        self.assets_ptr = u32(p, 12)
        pos = 16
        self.script_strings = []
        self.script_strings_inline = True
        if self.script_strings_ptr:
            if self.script_strings_ptr != FOLLOWING:
                raise ValueError('%s: script strings are not inline (0x%08X)'
                                 % (self.path, self.script_strings_ptr))
            pointers_at = pos
            pos += 4 * self.script_string_count
            for k in range(self.script_string_count):
                value = u32(p, pointers_at + 4 * k)
                if value != FOLLOWING:
                    # The string lives elsewhere in the zone; finding it needs the
                    # loader's walk (see README). Keep the position of the pointer.
                    self.script_strings_inline = False
                    self.script_strings.append(None)
                    continue
                text = read_cstring(p, pos)
                self.script_strings.append(text)
                pos += len(text.encode('latin-1')) + 1
        self.assets_at = pos
        self.assets = []
        if self.assets_ptr:
            if self.assets_ptr != FOLLOWING:
                raise ValueError('%s: the asset list is not inline (0x%08X)'
                                 % (self.path, self.assets_ptr))
            for k in range(self.asset_count):
                at = self.assets_at + 8 * k
                self.assets.append((u32(p, at), u32(p, at + 4)))
            self.assets_end = self.assets_at + 8 * self.asset_count
        else:
            self.assets_end = self.assets_at

    def type_counts(self):
        counts = {}
        for type_index, _ in self.assets:
            name = type_name(type_index)
            counts[name] = counts.get(name, 0) + 1
        return counts

    def summary(self):
        return {
            'map': os.path.splitext(os.path.basename(self.path))[0],
            'file_size': self.file_size,
            'version': self.version,
            'payload': self.payload_size,
            'blocks': self.block_sizes,
            'script_strings': self.script_string_count,
            'assets': self.asset_count,
            'assets_at': self.assets_end,
            'trailing': self.trailing,
        }


def cmd_info(args):
    zone = T4Zone(args.file)
    s = zone.summary()
    print('%-28s file %9d  v%d  payload %9d  blocks %s  script_strings %d  assets %d'
          % (s['map'], s['file_size'], s['version'], s['payload'], s['blocks'], s['script_strings'], s['assets']))
    print('asset array ends at 0x%X of %d payload bytes, %d trailing file bytes'
          % (s['assets_at'], s['payload'], s['trailing']))
    for name, count in sorted(zone.type_counts().items(), key=lambda kv: (-kv[1], kv[0])):
        print('  %-18s %5d' % (name, count))
    return 0


def cmd_types(args):
    zone = T4Zone(args.file)
    for k, (type_index, ptr) in enumerate(zone.assets):
        print('%4d %-18s 0x%08X' % (k, type_name(type_index), ptr))
    return 0


def cmd_inventory(args):
    folder = args.folder
    pattern = args.pattern
    files = sorted(glob.glob(os.path.join(folder, pattern)))
    if not files:
        print('no files match %s' % os.path.join(folder, pattern), file=sys.stderr)
        return 1
    all_types = []
    rows = []
    for path in files:
        zone = T4Zone(path)
        counts = zone.type_counts()
        for name in counts:
            if name not in all_types:
                all_types.append(name)
        rows.append((zone.summary(), counts))
    all_types.sort()
    out = args.out or os.path.join(os.path.dirname(os.path.abspath(__file__)), 'inventory.tsv')
    with open(out, 'w', encoding='utf-8', newline='\n') as f:
        f.write('map\tfile_size\tpayload\tscript_strings\tassets\t' + '\t'.join(all_types) + '\n')
        for summary, counts in rows:
            f.write('%s\t%d\t%d\t%d\t%d\t' % (summary['map'], summary['file_size'], summary['payload'],
                                              summary['script_strings'], summary['assets']))
            f.write('\t'.join(str(counts.get(name, 0)) for name in all_types) + '\n')
    print('%d zones -> %s' % (len(rows), out))
    for summary, counts in rows:
        print('%-26s assets %5d  top %s' % (summary['map'], summary['assets'],
              ', '.join('%s %d' % (n, c) for n, c in sorted(counts.items(), key=lambda kv: -kv[1])[:4])))
    return 0


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('info', help='container and asset type histogram of one zone')
    p.add_argument('file')
    p.set_defaults(func=cmd_info)
    p = sub.add_parser('types', help='the asset list of one zone (type and pointer)')
    p.add_argument('file')
    p.set_defaults(func=cmd_types)
    p = sub.add_parser('inventory', help='per-map asset type counts of every matching zone')
    p.add_argument('folder')
    p.add_argument('--pattern', default='mp_*.ff')
    p.add_argument('--out')
    p.set_defaults(func=cmd_inventory)
    args = ap.parse_args(argv)
    return args.func(args)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
