"""Clamp a looping fx element's spawn period in the dumped H1 fx assets (NIGHT 22 Dec, docks).

    python work\\waw\\fix-fx-intervals.py <dump dir> [--write]

Why: `maps/mp_maps/fx_mp_rain_med_spot_xlg` element 0 arrives in the H1 dump with
`intervalMsec 0 count 0` although WaW has 80 / 2147483647, and H1's
`FXIW_SpawnLoopingElems` divides by that field (0xC0000094, mp_waw_docks). The element is the
effect's spot-light element (its whole struct is a stub after the type conversion), so the data
cannot be recovered at that stage - the field is clamped to 1 instead, which makes the engine skip
the element's spawn maths without changing what the effect draws.

The dump format is in `fxe_elements.py`. Prints every element it changes.
"""
import glob
import os
import struct
import sys

ELEM_SIZE = 0x140


def parse(data):
    if data[0] != 8:
        return None
    at = 0
    size = struct.unpack_from('<i', data, 2)[0]
    header = 6
    n_loop = struct.unpack_from('<i', data, header + 20)[0]
    at = header + 64
    if data[at] != 6:
        return None
    end = data.index(b'\x00', at + 2)
    name = data[at + 2:end].decode('latin-1')
    at = end + 1
    if data[at] != 8:
        return None
    count = struct.unpack_from('<i', data, at + 2)[0]
    return name, n_loop, count, at + 6


def main():
    root = sys.argv[1]
    write = '--write' in sys.argv
    changed = 0
    for path in glob.glob(os.path.join(root, 'effects', '**', '*.fxe'), recursive=True):
        data = bytearray(open(path, 'rb').read())
        parsed = parse(data)
        if parsed is None:
            continue
        name, n_loop, count, elements = parsed
        touched = []
        for i in range(min(n_loop, count)):
            base = elements + i * ELEM_SIZE
            interval, spawn_count = struct.unpack_from('<2i', data, base + 8)
            if interval <= 0 or spawn_count <= 0:
                touched.append((i, interval, spawn_count))
                struct.pack_into('<2i', data, base + 8, max(interval, 1), max(spawn_count, 1))
        if touched:
            changed += len(touched)
            print('%s: %s' % (name, ', '.join('elem %d %d/%d -> %d/%d'
                                              % (i, a, b, max(a, 1), max(b, 1)) for i, a, b in touched)))
            if write:
                open(path, 'wb').write(bytes(data))
    print('%d looping element(s) clamped%s' % (changed, '' if write else ' (dry run)'))


if __name__ == '__main__':
    main()
