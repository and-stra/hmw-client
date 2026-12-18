#!/usr/bin/env python3
"""Emulate an Arxan entry/exit guard of the H1 game module and print what it writes to the code.

    python tools\\arxan\\guard-emu.py 0x14031FE60 0x14031FF10

arg 1 = the guarded game function (prologue + jmp into the Arxan section), arg 2 = the real body it
calls (skipped, so only the guards run). Needs `unicorn` + `capstone` and the decrypted module dump
(F:\\refs, never in a repo). Output: the stores that decrypt, and after the body the stores that
scramble the code again (the ones code_guard in arxan.cpp removes). See docs/subsystems/arxan.md.
"""
import collections
import struct
import sys

from unicorn import UC_ARCH_X86, UC_HOOK_CODE, UC_HOOK_MEM_WRITE, UC_MODE_64, Uc, UcError
from unicorn.x86_const import UC_X86_REG_RAX, UC_X86_REG_RCX, UC_X86_REG_RIP, UC_X86_REG_RSP

DUMP = r"F:\refs\binaries\runtime-dumps\h1_mp64_ship-menu-dump.bin"
BASE = 0x140000000
TEXT_END = 0x1408C0000
STACK = 0x10000000
RETURN = 0x140311938  # behind a call instruction: the guard checks its caller


def main():
    entry, body = (int(v, 16) for v in sys.argv[1:3])
    image = open(DUMP, "rb").read()
    mu = Uc(UC_ARCH_X86, UC_MODE_64)
    mu.mem_map(BASE, (len(image) + 0xFFF) & ~0xFFF)
    mu.mem_write(BASE, image)
    mu.mem_map(STACK, 0x200000)
    sp = STACK + 0x100000
    mu.mem_write(sp, struct.pack("<Q", RETURN))
    mu.reg_write(UC_X86_REG_RSP, sp)
    mu.reg_write(UC_X86_REG_RCX, 1)
    writes = {False: collections.OrderedDict(), True: collections.OrderedDict()}
    state = {"body": False}

    def on_write(uc, _access, address, size, _value, _user):
        if not STACK <= address < STACK + 0x200000:
            rip = uc.reg_read(UC_X86_REG_RIP)
            row = writes[state["body"]].setdefault((rip, address < TEXT_END), [address, address, 0])
            row[0], row[1], row[2] = min(row[0], address), max(row[1], address + size), row[2] + size

    def on_code(uc, address, _size, _user):
        if address == RETURN:
            uc.emu_stop()
        elif address == body:
            stack = uc.reg_read(UC_X86_REG_RSP)
            uc.reg_write(UC_X86_REG_RIP, struct.unpack("<Q", uc.mem_read(stack, 8))[0])
            uc.reg_write(UC_X86_REG_RSP, stack + 8)
            uc.reg_write(UC_X86_REG_RAX, 0)
            state["body"] = True

    mu.hook_add(UC_HOOK_MEM_WRITE, on_write)
    mu.hook_add(UC_HOOK_CODE, on_code)
    try:
        mu.emu_start(entry, 0, count=40_000_000)
    except UcError as error:
        print("stopped:", error, hex(mu.reg_read(UC_X86_REG_RIP)))
    for after in (False, True):
        print("after the body (scramble):" if after else "before the body (decrypt):")
        for (rip, in_text), (low, high, count) in writes[after].items():
            print("  store 0x%X: %6d bytes in 0x%X-0x%X%s" % (rip, count, low, high, "" if in_text else " (Arxan section)"))
    if not state["body"]:
        print("the body was never reached")


if __name__ == "__main__":
    main()
