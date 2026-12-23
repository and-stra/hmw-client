"""Bone-index confusion table for an H1 (zonetool dump) skinned model (NIGHT2-SIDE item 2).

Why: the converted WaW soldiers render clean in the bind pose but explode as soon as an
animation drives them. The bind pose is drawn from `baseMat` (inverse bind matrices), so a
wrong vertex->bone assignment is invisible there: every bone is at its bind transform.

Test: for every vertex, compare the bone(s) the surface assigns to it (the rigid vert list
for 1-weight verts, the blendVerts index for 2+ weights) with the bone(s) whose bind-pose
origin is nearest to the vertex. On a correct model the assignment is right for most
vertices; a wrong index unit/offset/order shows up as a constant mapping in the confusion
table (assigned -> nearest).

    python bone-confusion.py <model.xmb> <surfdir> [--top N] [--verts N]

The .xmb/.xsb are zonetool dumps (tag stream, see read-xsb.py); the reader order is
F:\\x64-zt-develop\\src\\games\\h1\\assets\\xmodel.cpp::dump and xsurface.cpp::dump.
"""
import argparse
import collections
import io
import math
import os
import struct
import sys

TAG_ARRAY, TAG_OFFSET, TAG_STRING, TAG_RAW = 8, 9, 6, 10
XMODEL_SIZE = 0x2A8
XSURFACE_SIZE = 0x108
XMODELSURFS_SIZE = 0x38
RIGIDVERTLIST_SIZE = 16
PACKED_VERTEX_SIZE = 32
PACKED_MOTION_VERTEX_SIZE = 16
BLENDVERTSUNKNOWN_SIZE = 32


class Reader:
    def __init__(self, data):
        self.data = data
        self.at = 0

    def u8(self):
        v = self.data[self.at]
        self.at += 1
        return v

    def u32(self):
        v = struct.unpack_from("<I", self.data, self.at)[0]
        self.at += 4
        return v

    def raw(self, n):
        v = self.data[self.at:self.at + n]
        self.at += n
        return v

    def string(self):
        end = self.data.find(b"\0", self.at)
        s = self.data[self.at:end].decode("latin-1")
        self.at = end + 1
        return s

    def array(self, elem_size, what="array"):
        """tagged array -> (count, offset) or (None, None); validates the framing."""
        tag = self.u8()
        if tag == TAG_OFFSET:
            self.u32(); self.u32()
            return None, None
        if tag not in (TAG_ARRAY, TAG_RAW):
            raise ValueError("%s: expected array tag, got %d at 0x%X" % (what, tag, self.at - 1))
        existing = self.u8()
        if existing == 0:
            return None, None
        count = self.u32()
        start = self.at
        # dump_raw writes the size in BYTES (tag 10), dump_array writes the element count (tag 8)
        self.at += count if tag == TAG_RAW else count * elem_size
        return count, start


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (aw * bx + ax * bw + ay * bz - az * by,
            aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw,
            aw * bw - ax * bx - ay * by - az * bz)


def rotate(q, v):
    """v rotated by the unit quaternion q (x, y, z, w)."""
    x, y, z, w = q
    vx, vy, vz = v
    tx = 2.0 * (y * vz - z * vy)
    ty = 2.0 * (z * vx - x * vz)
    tz = 2.0 * (x * vy - y * vx)
    return (vx + w * tx + (y * tz - z * ty),
            vy + w * ty + (z * tx - x * tz),
            vz + w * tz + (x * ty - y * tx))


def read_xmb(path):
    data = io.open(path, "rb").read()
    r = Reader(data)
    n, start = r.array(XMODEL_SIZE, "asset")
    if n != 1:
        raise ValueError("asset count %s" % n)
    hdr = data[start:start + XMODEL_SIZE]
    num_bones, num_roots, numsurfs = hdr[8], hdr[9], hdr[10]
    name = None
    tag = r.u8()
    if tag == TAG_STRING:
        r.u8()
        name = r.string()
    else:
        raise ValueError("name tag %d at 0x%X" % (tag, r.at - 1))
    nb, nstart = r.array(4, "boneNames")     # scr_string_t is 4 bytes in H1
    if nb != num_bones:
        raise ValueError("boneNames count %s != numBones %d" % (nb, num_bones))
    names = []
    for _ in range(num_bones):
        tag = r.u8()
        if tag != TAG_STRING:
            raise ValueError("bone name tag %d at 0x%X" % (tag, r.at - 1))
        r.u8()
        names.append(r.string())
    pc, pstart = r.array(1, "parentList")     # numBones - numRootBones (u8, 1-based parents)
    ac, astart = r.array(8, "tagAngles")      # XModelAngle: 4 shorts (quat x y z w, /32767)
    tc, tstart = r.array(12, "tagPositions")  # XModelTagPos: 3 floats (local position)
    cc, _ = r.array(1, "partClassification")
    bc, bstart = r.array(32, "baseMat")       # DObjAnimMat: quat[4], trans[3], transWeight
    if bc != num_bones:
        raise ValueError("baseMat count %s != numBones %d" % (bc, num_bones))
    # baseMat holds the bind pose itself (quat + the bone's position in model space), verified
    # against the workbench's bone table: bone 1 trans == its world position
    origins = [struct.unpack_from("<3f", data, bstart + b * 32 + 16) for b in range(num_bones)]
    return {"name": name, "numBones": num_bones, "numRoots": num_roots, "numsurfs": numsurfs,
            "boneNames": names, "origins": origins, "readTo": r.at, "size": len(data)}


def read_xsb(path):
    data = io.open(path, "rb").read()
    r = Reader(data)
    n, start = r.array(XMODELSURFS_SIZE, "modelSurfs")
    if n != 1:
        raise ValueError("XModelSurfs count %s" % n)
    tag = r.u8()
    if tag == TAG_STRING:
        r.u8()
        name = r.string()
    else:
        raise ValueError("surfs name tag %d" % tag)
    nsurf, sstart = r.array(XSURFACE_SIZE, "surfs")
    surfs = []
    for i in range(nsurf or 0):
        at = sstart + i * XSURFACE_SIZE
        flags, vert_count, tri_count = struct.unpack_from("<HHH", data, at)
        rigid_count = data[at + 6]
        subdiv_count = data[at + 7]
        blend_counts = struct.unpack_from("<8h", data, at + 8)
        # stream order: verts0, triIndices, triIndices2, rigidVertLists, [collision trees],
        # unknown0, blendVerts, blendVertsTable, lmapUnwrap, tensionData, tensionAccumTable,
        # subdiv, blendShapes
        vcount, vstart = r.array(PACKED_MOTION_VERTEX_SIZE if (flags & 8) else PACKED_VERTEX_SIZE, "verts0")
        r.array(6, "triIndices")
        r.array(6, "triIndices2")
        rcount, rstart = r.array(RIGIDVERTLIST_SIZE, "rigidVertLists")
        rigid = []
        for v in range(rcount or 0):
            off = rstart + v * RIGIDVERTLIST_SIZE
            bone_offset, rc_vert, tri_offset, rc_tri = struct.unpack_from("<4H", data, off)
            rigid.append((bone_offset, rc_vert, rc_tri))
            collision = struct.unpack_from("<Q", data, off + 8)[0]
            if collision:
                tag = r.u8()
                if tag != TAG_ARRAY and tag != TAG_RAW and tag != TAG_OFFSET:
                    raise ValueError("collision tree tag %d" % tag)
                if tag == TAG_OFFSET:
                    r.u32(); r.u32()
                else:
                    r.u8()
                    if tag == TAG_RAW:
                        n = r.u32()
                        r.raw(n)                      # dump_single: sizeof(XSurfaceCollisionTree) = 0x38
                    else:
                        if r.u32() != 1:
                            raise ValueError("collision tree count")
                        r.raw(0x38)
                r.array(2, "leafs")                   # XSurfaceCollisionLeaf (u16)
                r.array(0x10, "nodes")                # XSurfaceCollisionNode (0x10)
        r.array(1, "unknown0")                      # dump_raw: byte count = 16 * vertCount
        bv_bytes, bv_start = r.array(1, "blendVerts")   # dump_raw: byte count
        tbl_bytes, tbl_start = r.array(1, "blendVertsTable")   # dump_raw: 32 * vertCount
        r.array(1, "lmapUnwrap")                    # dump_raw: byte count = 4 * vertCount
        r.array(1, "tensionData")                   # dump_raw: byte count
        r.array(1, "tensionAccumTable")             # dump_raw: byte count
        shapes, _ = r.array(0x20, "blendShapes")    # BlendShape, 0x20 each
        for _ in range(shapes or 0):
            r.array(0x20, "blendShapeVerts")        # BlendShapeVert, 0x20 each
        surfs.append({"index": i, "flags": flags, "vertCount": vert_count, "triCount": tri_count,
                      "blendCounts": blend_counts, "verts0": (vcount, vstart),
                      "rigid": rigid, "blendVerts": ((bv_bytes or 0) // 2, bv_start),
                      "blendTable": (tbl_bytes or 0, tbl_start)})
    return {"name": name, "surfs": surfs, "size": len(data)}


def analyze(model, surf_files, top, max_verts):
    origins = model["origins"]
    names = model["boneNames"]
    nb = model["numBones"]

    def nearest(point):
        best, bestd = -1, 1e30
        for b, o in enumerate(origins):
            d = (o[0] - point[0]) ** 2 + (o[1] - point[1]) ** 2 + (o[2] - point[2]) ** 2
            if d < bestd:
                best, bestd = b, d
        return best, math.sqrt(bestd)

    total = 0
    ok = 0
    offset_hist = collections.Counter()      # assigned - nearest
    confusion = collections.Counter()        # (assigned, nearest)
    out_of_range = collections.Counter()
    ranks = collections.Counter()            # rank of the assigned bone among the nearest bones
    dists = []                               # distance vertex -> its assigned bone origin
    per_surf = []
    for path in surf_files:
        data = surfs_data_cache[path]
        surfs = read_xsb(path)
        for s in surfs["surfs"]:
            vcount, vstart = s["verts0"]
            if not vcount:
                continue
            n = min(vcount, max_verts)
            verts = [struct.unpack_from("<3f", data, vstart + v * 32) for v in range(n)]
            assigned = [None] * n
            # rigid vertices come FIRST, one XRigidVertList range each; boneOffset is bone*64
            rigid_verts = 0
            for bone_offset, rc_vert, tri_offset in s["rigid"]:
                for _ in range(rc_vert):
                    if rigid_verts < n:
                        assigned[rigid_verts] = bone_offset // 64
                    rigid_verts += 1
            # then the skinned vertices, grouped by weight count; the class per vertex is
            # blendVertsTable[vertex*32+30..31] (u16), the weight buffer is walked in that order:
            #   [bone0*64] [bone1*64 weight1] [bone2*64 weight2] ...   (2k-1 u16 per vertex)
            tbl_bytes, tbl_start = s["blendTable"]
            words, wstart = s["blendVerts"]
            if tbl_bytes and wstart is not None:
                table_count = tbl_bytes // 32
                raw = struct.unpack_from("<%dH" % words, data, wstart)
                cursor = 0
                for weight_count in range(1, 9):
                    for vertex in range(rigid_verts, min(table_count, n)):
                        cls = struct.unpack_from("<H", data, tbl_start + vertex * 32 + 30)[0]
                        if cls != weight_count:
                            continue
                        used = min(weight_count, 4)
                        bones = []
                        weights = []
                        for w in range(used):
                            if cursor >= len(raw):
                                break
                            if w == 0:
                                bones.append(raw[cursor] // 64)
                                cursor += 1
                                if used == 1:
                                    weights.append(1.0)
                            else:
                                if cursor + 1 >= len(raw):
                                    break
                                bones.append(raw[cursor] // 64)
                                weights.append(raw[cursor + 1] / 65536.0)
                                cursor += 2
                        for _ in range(4, weight_count):
                            cursor += 2
                        if bones:
                            # primary bone = the heaviest influence
                            k = max(range(len(bones)), key=lambda i: weights[i] if i < len(weights) else 0.0)
                            assigned[vertex] = bones[k]
            cnt = 0
            for v, p in enumerate(verts):
                a = assigned[v]
                if a is None:
                    continue
                order = sorted(range(len(origins)),
                               key=lambda b: (origins[b][0] - p[0]) ** 2 + (origins[b][1] - p[1]) ** 2
                               + (origins[b][2] - p[2]) ** 2)
                exp = order[0]
                rank = order.index(a) + 1 if a < len(origins) else 999
                ranks[rank] += 1
                dist = math.sqrt((origins[a][0] - p[0]) ** 2 + (origins[a][1] - p[1]) ** 2
                                 + (origins[a][2] - p[2]) ** 2) if a < len(origins) else 1e9
                dists.append(dist)
                total += 1
                cnt += 1
                if a == exp:
                    ok += 1
                else:
                    offset_hist[a - exp] += 1
                confusion[(a, exp)] += 1
                if a >= nb:
                    out_of_range[a] += 1
            per_surf.append((os.path.basename(path), s["index"], cnt, s["blendCounts"], len(s["rigid"])))

    print("model %r: %d bones (%d roots), verts compared %d, assigned==nearest %d (%.1f%%)"
          % (model["name"], nb, model["numRoots"], total, ok, 100.0 * ok / total if total else 0))
    if dists:
        dists.sort()
        print("  distance vertex -> assigned bone: p50 %.1f p90 %.1f p99 %.1f"
              % (dists[len(dists) // 2], dists[int(len(dists) * 0.9)], dists[int(len(dists) * 0.99)]))
    within3 = sum(c for r, c in ranks.items() if r <= 3)
    within5 = sum(c for r, c in ranks.items() if r <= 5)
    print("  assigned bone rank among the nearest: top1 %d, top3 %d (%.1f%%), top5 %d (%.1f%%), >10 %d"
          % (ranks.get(1, 0), within3, 100.0 * within3 / total if total else 0,
             within5, 100.0 * within5 / total if total else 0,
             sum(c for r, c in ranks.items() if r > 10)))
    if out_of_range:
        print("  OUT OF RANGE indices: %s" % dict(list(out_of_range.items())[:10]))
    print("  assigned-nearest histogram (top 12): %s" % offset_hist.most_common(12))
    print("  confusion (assigned -> nearest), top %d:" % top)
    for (a, e), c in confusion.most_common(top):
        an = names[a] if a < nb else "?"
        en = names[e] if e < nb else "?"
        print("    %3d %-28s -> %3d %-28s %5d" % (a, an, e, en, c))
    print("  surfaces: %d (file, surf, verts, blendCounts, rigidLists)" % len(per_surf))
    for row in per_surf[:12]:
        print("    %s %2d %5d %s rigid=%d" % row)
    return per_surf


surfs_data_cache = {}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("xmb")
    ap.add_argument("surfdir")
    ap.add_argument("--top", type=int, default=20)
    ap.add_argument("--verts", type=int, default=100000)
    ap.add_argument("--prefix", default="", help="only .xsb files whose name starts with this")
    args = ap.parse_args()
    model = read_xmb(args.xmb)
    files = [os.path.join(args.surfdir, f) for f in sorted(os.listdir(args.surfdir))
             if f.endswith(".xsb") and f.startswith(args.prefix)]
    for f in files:
        surfs_data_cache[f] = io.open(f, "rb").read()
    analyze(model, files, args.top, args.verts)
    return 0


if __name__ == "__main__":
    sys.exit(main())
