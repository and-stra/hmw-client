"""Read the static PMem tables of the stock H1 exe by RVA (ZONES v13 point 3).

    python h1-pmem-tables.py [exe]

Prints the 7 block -> memory-type dwords and the g_memoryTypeInfo records, plus the PMem pools
that PMem_AllocFromSource_NoDebug (0x5A4DC0) selects from the `source` argument.
"""
import struct
import sys

EXE = r"F:\refs\binaries\h1_mp64_ship.exe"
BLOCKS = ["TEMP", "PHYSICAL", "RUNTIME", "VIRTUAL", "LARGE", "CALLBACK", "SCRIPT"]


def load(path):
    data = open(path, "rb").read()
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    nsec = struct.unpack_from("<H", data, pe + 6)[0]
    opt = struct.unpack_from("<H", data, pe + 20)[0]
    sec = pe + 24 + opt
    sections = []
    for i in range(nsec):
        name = data[sec + i * 40:sec + i * 40 + 8].rstrip(b"\0").decode("ascii", "replace")
        vsize, vaddr, rsize, rptr = struct.unpack_from("<IIII", data, sec + i * 40 + 8)
        sections.append((name, vaddr, max(vsize, rsize), rptr))
    return data, sections


def rva_to_off(sections, rva):
    for name, vaddr, size, rptr in sections:
        if vaddr <= rva < vaddr + size:
            return rptr + (rva - vaddr)
    raise KeyError("RVA 0x%X is in no section" % rva)


def main(argv):
    path = argv[1] if len(argv) > 1 else EXE
    data, sections = load(path)
    print("exe", path)
    for name, vaddr, size, rptr in sections:
        print("  section %-8s rva %08X size %08X" % (name, vaddr, size))

    print("\nblock -> memory-type index (dword_10B3C48 + i*4):")
    off = rva_to_off(sections, 0x10B3C48)
    types = struct.unpack_from("<7I", data, off)
    for i, t in enumerate(types):
        print("  block %d %-8s type index %d" % (i, BLOCKS[i], t))

    print("\ng_memoryTypeInfo (unk_10B3C08, 12 bytes per record: alignment, type, source):")
    off = rva_to_off(sections, 0x10B3C08)
    recs = struct.unpack_from("<36I", data, off)
    for i in range(0, 36, 3):
        align, mtype, source = recs[i], recs[i + 1], recs[i + 2]
        print("  index %2d: alignment %-10d type %-3d source %-3d" % (i // 3, align, mtype, source))

    print("\npool per source (PMem_AllocFromSource_NoDebug 0x5A4DC0):")
    print("  source 5        -> g_scriptmem  (1 MB low + 17 MB high today: script_mem_low_size,"
          " script_mem_high_size)")
    print("  source 7, 8, 9  -> g_physmem    (28 GB low + 12 GB high)")
    print("  any other       -> g_mem        (4 GB low + 4 GB high)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
