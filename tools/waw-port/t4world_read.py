import struct
import sys

sys.path.insert(0, r'F:\hmw-workspace\work\waw')
import t4world

MEM = r'F:\hmw-workspace\work\waw\oatmem32'
mem = t4world.ZoneMemory(MEM)

gfx = open(MEM + r'\gfxworld.bin', 'rb').read()
name_ptr, base_ptr, plane_count, node_count, surfaces, indices_ptr, index_count = struct.unpack_from('<7I', gfx, 0)
print('gfxworld: name "%s", base "%s"' % (mem.string(name_ptr), mem.string(base_ptr)))
print('  planeCount %d  nodeCount %d  ?(0x10) %d  indices 0x%X  indexCount %d'
      % (plane_count, node_count, surfaces, indices_ptr, index_count))
print('  skyBoxModel "%s"' % mem.string(struct.unpack_from('<I', gfx, 0x30)[0]))

# indices: u16 array of indexCount entries
raw = mem.read(indices_ptr, 16)
print('  first 8 indices: %s' % (struct.unpack('<8H', raw),))

# planes: cplane_s (plane_t 16 B + type/signbits + pad = 20 B)
plane_ptr = struct.unpack_from('<I', gfx, 0x14)[0]
raw = mem.read(indices_ptr, 32)
print('  first 2 plane-ish u32 at indices_ptr: %s' % (struct.unpack('<8I', raw),))

clip = open(MEM + r'\clipmap.bin', 'rb').read()
cname = struct.unpack_from('<I', clip, 0)[0]
print('clipmap: name "%s" isInUse %d planeCount %d planes 0x%X'
      % (mem.string(cname), struct.unpack_from('<I', clip, 4)[0], struct.unpack_from('<I', clip, 8)[0],
         struct.unpack_from('<I', clip, 0xC)[0]))
com = open(MEM + r'\comworld.bin', 'rb').read()
print('comworld: name "%s" isInUse %d primaryLightCount %d primaryLights 0x%X'
      % (mem.string(struct.unpack_from('<I', com, 0)[0]), struct.unpack_from('<I', com, 4)[0],
         struct.unpack_from('<I', com, 8)[0], struct.unpack_from('<I', com, 0xC)[0]))
gmp = open(MEM + r'\gameworldmp.bin', 'rb').read()
print('gameworldmp: name "%s" path 0x%X' % (mem.string(struct.unpack_from('<I', gmp, 0)[0]),
                                            struct.unpack_from('<I', gmp, 4)[0]))
