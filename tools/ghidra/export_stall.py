# STALL-1B: export the functions on the Create2DTexture failure path (report-only analysis).
# Run: analyzeHeadless F:\refs\ghidra\h1_ours hmw -process h1_mp64_ship-menu-dump.bin
#      -noanalysis -scriptPath F:\hmw-client\tools\ghidra -postScript export_stall.py
import os
from ghidra.app.decompiler import DecompInterface
from ghidra.util.task import ConsoleTaskMonitor
from ghidra.program.model.symbol import SourceType

BASE = 0x140000000
EXPORT = r"F:\refs\ghidra\h1_ours\export"
ADDRESSES = (0xA4AA0, 0xA4C15, 0x3A3648, 0x3A254E, 0x3A3831, 0x1D8710, 0x1D9090, 0x681A4F)

program = currentProgram
fm = program.getFunctionManager()
space = program.getAddressFactory().getDefaultAddressSpace()
dec = DecompInterface()
dec.openProgram(program)
monitor = ConsoleTaskMonitor()

if not os.path.isdir(EXPORT):
    os.makedirs(EXPORT)

for rva in ADDRESSES:
    a = space.getAddress(BASE + rva)
    fn = fm.getFunctionAt(a)
    if fn is None:
        try:
            fn = createFunction(a, "sub_%X" % rva)
        except Exception:
            fn = None
    if fn is None:
        print("no function at %X" % rva)
        continue
    res = dec.decompileFunction(fn, 120, monitor)
    path = os.path.join(EXPORT, "%X.c" % rva)
    with open(path, "w") as f:
        f.write("// %s at %X (STALL-1B export)\n\n" % (fn.getName(), rva))
        f.write(res.getDecompiledFunction().getC() if res and res.decompileCompleted() else "// decompile failed\n")
    print("exported %s" % path)
