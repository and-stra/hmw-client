"""Read the four T4 world assets out of OAT's loaded zone memory.

OAT (local patch, never pushed) writes, with OAT_MEMDUMP set, one .bin per zone
memory block plus blocks.txt (name, index, base address, size) and assets.txt
(asset count, then "type address" per top-level asset).  Pointers in the loaded
image are real addresses, so address -> (block, offset) -> file offset is enough
to follow every array.
"""
import os
import struct
import sys

sys.path.insert(0, r'F:\hmw-workspace\work\waw')
import t4struct

MEM = os.environ.get('T4_ZONE_MEMORY', r'F:\hmw-workspace\work\waw\oatmem32')
ASSET_TYPES = {'gfxworld': 17, 'mapents': 16, 'gameworldmp': 15, 'comworld': 13, 'clipmap': 12}


class ZoneMemory:
    def __init__(self, folder=MEM):
        self.blocks = []
        with open(folder + r'\blocks.txt') as f:
            for line in f:
                name, index, base, size = line.split()
                if int(size) == 0:
                    continue
                path = folder + '\\' + name.replace(':', '_') + '.bin'
                data = open(path, 'rb').read()
                self.blocks.append((int(base, 16), int(size), data))

    def locate(self, address):
        for base, size, data in self.blocks:
            if base <= address < base + size:
                return data, address - base
        raise KeyError('address 0x%X is not in any block' % address)

    def u32(self, address):
        data, off = self.locate(address)
        return struct.unpack_from('<I', data, off)[0]

    def string(self, address):
        if address == 0:
            return None
        data, off = self.locate(address)
        end = data.find(b'\0', off)
        return data[off:end].decode('latin-1')

    def array(self, address, count, elem_size):
        data, off = self.locate(address)
        return data[off:off + count * elem_size]

    def read(self, address, size):
        data, off = self.locate(address)
        return data[off:off + size]


def read_asset(mem, struct_name, address):
    """Field dict of a struct: pointers stay addresses, scalars are unpacked."""
    fields, size = t4struct.layout(struct_name)
    raw = mem.read(address, size)
    out = {'_address': address, '_size': size}
    for name, offset, count, type_name, fsize in fields:
        if type_name:
            out[name] = ('struct' if count == 1 else 'struct_array', raw[offset:offset + fsize], count, type_name)
        elif count == 1:
            out[name] = struct.unpack_from('<I', raw, offset)[0]
        else:
            out[name] = list(struct.unpack_from('<%dI' % count, raw, offset))
    return out


def main():
    mem = ZoneMemory()
    assets = []
    with open(MEM + r'\assets.txt') as f:
        count = int(f.readline())
        for _ in range(count):
            t, addr = f.readline().split()
            assets.append((int(t), int(addr, 16)))
    print('zone memory: %d blocks, %d assets' % (len(mem.blocks), len(assets)))
    print('blocks: %s' % ', '.join('%s %d' % (hex(b), s) for b, s, _ in mem.blocks))

    for type_name, type_index in ASSET_TYPES.items():
        found = [a for t, a in assets if t == type_index]
        print('\n== %s (type %d): %d in the asset array' % (type_name, type_index, len(found)))
        struct_name = {'gfxworld': 'GfxWorld', 'mapents': 'MapEnts', 'gameworldmp': 'GameWorldMp',
                       'comworld': 'ComWorld', 'clipmap': 'clipMap_t'}[type_name]
        for address in found:
            a = read_asset(mem, struct_name, address)
            name = mem.string(a['name'])
            print('   at 0x%X size %d name "%s"' % (address, a['_size'], name))
            if type_name == 'gfxworld':
                for key in ('baseName', 'planeCount', 'nodeCount', 'surfaceCount', 'skyCount',
                            'lightmapCount', 'modelCount', 'cullGroupCount', 'reflectionProbeCount',
                            'primaryLightCount', 'vertexCount', 'indexCount'):
                    if key in a:
                        v = a[key]
                        if key in ('baseName',):
                            v = mem.string(v)
                        print('      %-20s %s' % (key, v))
                print('      bounds (first 6 u32 as float): %s'
                      % ['%.3g' % x for x in struct.unpack('<6f', mem.read(address + a['_size'] - 24, 24))])
            if type_name == 'mapents':
                print('      numEntityChars %d entityString 0x%X' % (a['numEntityChars'], a['entityString']))
                text = mem.read(a['entityString'], min(a['numEntityChars'], 120))
                print('      head: %r' % text[:100])
            if type_name == 'comworld':
                print('      primaryLightCount %d primaryLights 0x%X' % (a['primaryLightCount'], a['primaryLights']))
            if type_name == 'gameworldmp':
                print('      path 0x%X' % a['path'])
            if type_name == 'clipmap':
                for key in ('planeCount', 'nodeCount', 'numStaticModels', 'numMaterials', 'numSubModels', 'numBrushes'):
                    if key in a:
                        print('      %-20s %s' % (key, a[key]))


if __name__ == '__main__':
    main()



