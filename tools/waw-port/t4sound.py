"""Read WaW T4 sound alias lists out of an OAT memory dump (OAT_MEMDUMP).

Writes a TSV: zone, alias, variation, type, dir, file, volMin, volMax, distMin, distMax.
The audio itself is a streamed file in the WaW .iwd (dir/name) or a loaded sound in the zone.

    python t4sound.py <mem dir> [out.tsv]
"""
import io
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import t4struct

ASSET_TYPE_SOUND = 9


class ZoneMemory:
    def __init__(self, folder):
        self.blocks = []
        with io.open(os.path.join(folder, "blocks.txt"), encoding="utf-8") as handle:
            for line in handle:
                name, index, base, size = line.split()
                if int(size) == 0:
                    continue
                data = open(os.path.join(folder, name.replace(":", "_") + ".bin"), "rb").read()
                self.blocks.append((int(base, 16), int(size), data))

    def locate(self, address):
        for base, size, data in self.blocks:
            if base <= address < base + size:
                return data, address - base
        raise KeyError("address 0x%X is not in any block" % address)

    def u32(self, address):
        data, off = self.locate(address)
        return struct.unpack_from("<I", data, off)[0]

    def string(self, address):
        if address == 0:
            return None
        data, off = self.locate(address)
        end = data.find(b"\0", off)
        return data[off:end].decode("latin-1")

    def read(self, address, size):
        data, off = self.locate(address)
        return data[off:off + size]


def main():
    folder = sys.argv[1]
    out_path = sys.argv[2] if len(sys.argv) > 2 else os.path.join(folder, "sounds.tsv")
    mem = ZoneMemory(folder)
    assets = []
    with io.open(os.path.join(folder, "assets.txt"), encoding="utf-8") as handle:
        count = int(handle.readline())
        for _ in range(count):
            t, addr = handle.readline().split()
            assets.append((int(t), int(addr, 16)))

    fields, size = t4struct.layout("snd_alias_t")
    offsets = {name: offset for name, offset, _count, _type, _fsize in fields}
    print("snd_alias_t size %d, aliasName at %d, soundFile at %d"
          % (size, offsets["aliasName"], offsets["soundFile"]))
    name_at = offsets["aliasName"]
    file_at = offsets["soundFile"]
    vol_min = offsets["volMin"]
    vol_max = offsets["volMax"]
    dist_min = offsets["distMin"]
    dist_max = offsets["distMax"]

    rows = []
    for asset_type, address in assets:
        if asset_type != ASSET_TYPE_SOUND:
            continue
        list_name, head, count = struct.unpack("<III", mem.read(address, 12))
        alias = mem.string(list_name)
        if count == 0 or head == 0:
            rows.append((alias, "-", "-", "", "", "", "", "", ""))
            continue
        for i in range(count):
            raw = mem.read(head + i * size, size)
            alias_name = mem.string(struct.unpack_from("<I", raw, name_at)[0])
            sound_file = struct.unpack_from("<I", raw, file_at)[0]
            kind = ""
            directory = ""
            filename = ""
            if sound_file:
                header = mem.read(sound_file, 20)
                file_type = header[0]
                exists = header[1]
                if file_type == 1:  # SAT_LOADED: LoadedSound { name, sound {data, size} }
                    loaded_name = struct.unpack_from("<I", header, 4)[0]
                    kind = "loaded"
                    filename = mem.string(loaded_name) or ""
                elif file_type == 2:  # SAT_STREAMED: StreamFileName { hash, dir, name }
                    directory_ptr, filename_ptr = struct.unpack_from("<II", header, 8)
                    kind = "streamed"
                    directory = mem.string(directory_ptr) or ""
                    filename = mem.string(filename_ptr) or ""
                elif file_type == 3:
                    kind = "primed"
                else:
                    kind = "type%d" % file_type
                if not exists:
                    kind += "-missing"
            values = struct.unpack_from("<ffff", raw, vol_min)
            rows.append((alias, alias_name, kind, directory, filename,
                         "%.3f" % values[0], "%.3f" % values[1],
                         "%.0f" % struct.unpack_from("<f", raw, dist_min)[0],
                         "%.0f" % struct.unpack_from("<f", raw, dist_max)[0]))
    with io.open(out_path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("alias\tvariation\ttype\tdir\tfile\tvolMin\tvolMax\tdistMin\tdistMax\n")
        for row in rows:
            handle.write("\t".join(row) + "\n")
    print("%d rows -> %s" % (len(rows), out_path))


if __name__ == "__main__":
    main()
