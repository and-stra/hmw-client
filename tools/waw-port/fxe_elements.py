"""Read a zonetool H1 fx dump (`.fxe`) and print every element's spawn fields.

    python work\\waw\\fxe_elements.py <file.fxe> [...]

The dump stream (x64-zt `assetmanager::dumper` + `src/games/h1/assets/fxeffectdef.cpp` `dump`):

    [type=ARRAY][existing][size int32][FxEffectDef 64 raw bytes]      <- dump_single
    [type=STRING][len][chars]                                        <- dump_string(name)
    [type=ARRAY][existing][count int32][count * FxElemDef 0x140]     <- dump_array(elemDefs)

H1's FxElemDef is { flags, flags2, spawn{ intervalMsec, count }, ... } (0x140 bytes), so the field
the engine divides by sits at element + 8. WaW's "unlimited" count is 2147483647.
"""
import struct
import sys

ELEM_SIZE = 0x140
ARRAY = 8
STRING = 6


def read_int(data, at):
    return struct.unpack_from('<i', data, at)[0]


def parse(path):
    data = open(path, 'rb').read()
    at = 0
    if data[at] != ARRAY:
        raise ValueError('not an array record at 0 (%d)' % data[at])
    at += 1 + 1                                   # type, existing
    size = read_int(data, at)
    at += 4
    header = at
    at += 64
    flags, total, loop_life, n_loop, n_shot, n_emit = struct.unpack_from('<6i', data, header + 8)
    if data[at] != STRING:
        raise ValueError('no name string at %d (%d)' % (at, data[at]))
    end = data.index(b'\x00', at + 2)             # [type][existing][chars\0]
    name = data[at + 2:end].decode('latin-1')
    at = end + 1
    if data[at] != ARRAY:
        raise ValueError('no elemDefs array at %d (%d)' % (at, data[at]))
    existing = data[at + 1]
    count = read_int(data, at + 2)
    at += 6
    elements = []
    for i in range(count):
        base = at + i * ELEM_SIZE
        elem_flags, elem_flags2 = struct.unpack_from('<2i', data, base)
        interval, spawn_count = struct.unpack_from('<2i', data, base + 8)
        elem_type = data[base + 0x118] if base + 0x118 < len(data) else -1
        elements.append((i, elem_type, interval, spawn_count, elem_flags, elem_flags2))
    return name, n_loop, n_shot, n_emit, elements


def main():
    bad = 0
    for path in sys.argv[1:]:
        try:
            name, n_loop, n_shot, n_emit, elements = parse(path)
        except Exception as exc:                  # noqa: BLE001 - a dump that does not parse
            print('%s: cannot read (%s)' % (path.split('\\')[-1], exc))
            continue
        loops = [e for e in elements if e[0] < n_loop]
        zero = [e for e in loops if e[2] == 0 or e[3] == 0]
        if zero or len(sys.argv) <= 2:
            print('%s: looping %d oneshot %d emission %d' % (name, n_loop, n_shot, n_emit))
            for e in loops:
                print('   elem %d type %d interval %d count %d flags %08X/%08X'
                      % (e[0], e[1], e[2], e[3], e[4] & 0xFFFFFFFF, e[5] & 0xFFFFFFFF))
        bad += len(zero)
    print('looping elements with a zero interval/count: %d' % bad)


if __name__ == '__main__':
    main()
