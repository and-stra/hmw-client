"""Check every converted WaW player body for out-of-range blend bone indices (NIGHT2-SIDE-2).

    python check-bodies.py <dump1> [<dump2> ...]

Each <dump> is a H1-stage dump folder (xmodel/, xsurface/). Prints, per body model, the number of
vertices whose assigned bone index is >= the model's bone count - 0 means the skinning data is
complete (the old wawport truncated the blend array, so the tail of every surface had garbage).
"""
import glob
import io
import os
import struct
import sys
import importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def bad_groups(surface_data, surface, num_bones):
    """(good, bad) blend groups of one surface; a group is bad when a bone index is out of range."""
    words_bytes, words_start = surface["blendVerts"]
    if not words_bytes:
        return 0, 0
    words = struct.unpack_from("<%dH" % words_bytes, surface_data, words_start)
    cursor = 0
    good = bad = 0
    for k in range(8):
        for _ in range(max(0, surface["blendCounts"][k])):
            stride = 2 * (k + 1) - 1
            if cursor + stride > len(words):
                return good, bad
            group = words[cursor:cursor + stride]
            cursor += stride
            bones = [group[0] // 64] + [group[i] // 64 for i in range(1, stride, 2)]
            if all(b < num_bones for b in bones):
                good += 1
            else:
                bad += 1
    return good, bad


def main():
    conf = load("bone_confusion", os.path.join(HERE, "bone-confusion.py"))
    dumps = sys.argv[1:]
    if not dumps:
        dumps = [os.path.join(HERE, "soldier2", "dump", "localized_mp_dome"),
                 os.path.join(HERE, "makin2", "dump", "localized_mp_makin")]
    total_models = total_good = total_bad = 0
    print("%-42s %5s %7s %7s %7s" % ("model", "bones", "verts", "good", "BAD"))
    for dump in dumps:
        for xmb in sorted(glob.glob(os.path.join(dump, "xmodel", "*player_body*.xmb"))):
            model = conf.read_xmb(xmb)
            prefix = os.path.basename(xmb)[:-4] + "_lod"
            files = sorted(glob.glob(os.path.join(dump, "xsurface", prefix + "*.xsb")))
            good = bad = 0
            for path in files:
                data = io.open(path, "rb").read()
                surfs = conf.read_xsb(path)
                for surface in surfs["surfs"]:
                    g, b = bad_groups(data, surface, model["numBones"])
                    good += g
                    bad += b
            total_models += 1
            total_good += good
            total_bad += bad
            print("%-42s %5d %7d %7d %7d%s" % (model["name"], model["numBones"], good + bad, good, bad,
                                               "" if not bad else "  <-- OUT OF RANGE"))
    print("%d bodies: %d verts with blend data, %d good, %d bad" % (total_models, total_good + total_bad,
                                                                  total_good, total_bad))
    return 0 if total_bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
