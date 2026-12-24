"""Check the script-string hash against the ENGINE'S OWN instructions (MODES v9 item 1).

The exe on disk is Arxan-protected, so the real bytes come from the runtime image dump
F:\\refs\\binaries\\runtime-dumps\\h1_mp64_ship-menu-dump.bin (file offset = RVA).

  F:\\hmw-workspace\\tools\\python\\python.exe check-engine-code.py [--dump <bin>]

1. decodes SL_FreeString (game+0x508120) and asserts every instruction the hash and the bucket walk
   rely on: the text at +8, the signed char, 31, the len >= 0x100 rule, the 0xFFFF modulus and +1,
   the 0x3FFFF link mask, and the loop with no link == 0 test;
2. implements that algorithm here and compares it with the C++ header's output
   (test-scan.exe --vectors, built by test.rsp).
"""
import subprocess
import sys
from pathlib import Path

from capstone import Cs, CS_ARCH_X86, CS_MODE_64

BASE = 0x140000000
DUMP = Path(r'F:\refs\binaries\runtime-dumps\h1_mp64_ship-menu-dump.bin')
HERE = Path(__file__).resolve().parent
VECTORS = HERE / 'test-scan.exe'

# address -> (mnemonic, operand text) as capstone prints it
EXPECTED = {
    0x50813A: ('lea', 'r9, [rdx + 8]'),
    0x50815A: ('movsx', 'eax, byte ptr [r9]'),
    0x508160: ('imul', 'ecx, ecx, 0x1f'),
    0x508166: ('add', 'ecx, eax'),
    0x508173: ('cmp', 'ebx, 0x100'),
    0x50817D: ('shr', 'ecx, 2'),
    0x508180: ('mul', 'ecx'),
    0x508189: ('shr', 'edx, 0xf'),
    0x50818C: ('imul', 'eax, edx, 0xffff'),
    0x508192: ('sub', 'ecx, eax'),
    0x508194: ('lea', 'edi, [rcx + 1]'),
    0x5081BE: ('and', 'r8d, 0x3ffff'),
    0x5081D1: ('cmp', 'dword ptr [rsi + 4], ebp'),
    0x50821C: ('jne', '0x140508201'),
}


def engine_hash(text: bytes, length: int) -> int:
    if length >= 0x100:
        return length >> 2

    h = 0
    i = 0

    while True:
        if i >= len(text):
            break

        c = text[i]

        if c == 0:
            break

        if length != 0 and i >= length:
            break

        h = (31 * h + (c - 256 if c >= 0x80 else c)) & 0xFFFFFFFF
        i += 1

    return h


def engine_bucket(text: bytes, length: int) -> int:
    return engine_hash(text, length) % 0xFFFF + 1


def check_code(dump: Path) -> int:
    code = dump.read_bytes()[0x508120:0x508230]
    md = Cs(CS_ARCH_X86, CS_MODE_64)
    instructions = {insn.address - BASE: (insn.mnemonic, insn.op_str) for insn in md.disasm(code, BASE + 0x508120)}

    failures = 0

    for rva, expected in EXPECTED.items():
        actual = instructions.get(rva)

        if actual != expected:
            print('FAIL %#x: expected %s %s, found %s' % (rva, expected[0], expected[1], actual))
            failures += 1
        else:
            print('PASS %#x: %s %s' % (rva, expected[0], expected[1]))

    # the walk loop must not test the link for 0 (that is the engine's missing end condition)
    loop = [insn for insn in md.disasm(code, BASE + 0x508201) if 0x508201 <= insn.address - BASE <= 0x50821C]
    bad = [insn for insn in loop if insn.mnemonic in ('test', 'cmp') and ('r8d' in insn.op_str or '0' == insn.op_str)]

    if bad:
        print('FAIL the loop tests the link: %s' % bad)
        failures += 1
    else:
        print('PASS the walk loop (0x508201..0x50821C) has no link == 0 test: the endless case is real')

    return failures


def check_vectors() -> int:
    if not VECTORS.exists():
        print('SKIP vectors: %s is not built (cl @test.rsp)' % VECTORS)
        return 0

    output = subprocess.run([str(VECTORS), '--vectors'], capture_output=True, check=True).stdout
    failures = 0

    for line in output.decode('latin-1').splitlines():
        if not line or line.startswith('#'):
            continue

        text, length, hashed, bucket = line.split('\t')
        raw = text.encode('latin-1')
        length = int(length)

        if engine_hash(raw, length) != int(hashed) or engine_bucket(raw, length) != int(bucket):
            print('FAIL vector %r len %d: engine %d/%d, header %s/%s' % (
                raw, length, engine_hash(raw, length), engine_bucket(raw, length), hashed, bucket))
            failures += 1

    print('%s vectors from test-scan.exe match the engine algorithm' % ('all' if failures == 0 else 'FAILED'))
    return failures


def main() -> int:
    dump = Path(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[1] == '--dump' else DUMP

    if not dump.exists():
        print('SKIP: %s is missing' % dump)
        return 0

    failures = check_code(dump)
    failures += check_vectors()

    print('%d failure(s)' % failures)
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
