"""Bake a WaW skybox model into a cubemap for H1 (WAW-PILOT-1-23 item 1).

WaW does not use a cubemap for its sky: the worldspawn names a **model** (`skyboxmodel`, e.g.
`skybox_ber3b`), an xmodel whose surfaces carry the sky texture and its cloud/horizon layers with
alpha. IW3/H1 have no such field, so the reference Castle port put a plain cubemap in its place.

This renders the model into H1's 6 cube faces offline: the camera sits at the model origin, one ray
per pixel, the nearest triangle gives the UV, the material's texture gives the colour, and the
surfaces are alpha-blended in model order (sky, bottom clouds, top clouds, horizon). Unlit. The
result replaces the map's sky image (the one its sky material already samples), as a cubemap IWI
(6 faces, DXT1, `IMG_FLAG_CUBEMAP`) - the form H1's image parser reads.

    python tools\\waw-port\\skybake.py --obj <model.obj> --mtl <model.mtl> --images <dir>
        --out <skyimage.iwi> [--size 1024] [--sun "242 136 0"] [--test <png>] [--dry]
"""
import argparse
import io
import math
import os
import struct
import sys
import zlib

# ---------------------------------------------------------------------------------------------
# DDS

def rgb565(value):
    return ((value >> 11 & 31) * 255 // 31, (value >> 5 & 63) * 255 // 63, (value & 31) * 255 // 31)


class Image:
    def __init__(self, width, height, rgba):
        self.width = width
        self.height = height
        self.rgba = rgba

    def sample(self, u, v):
        """bilinear, u/v in [0,1] with v=0 at the top"""
        x = u * (self.width - 1)
        y = v * (self.height - 1)
        x0, y0 = int(x), int(y)
        x1, y1 = min(x0 + 1, self.width - 1), min(y0 + 1, self.height - 1)
        fx, fy = x - x0, y - y0
        out = []
        for c in range(4):
            p00 = self.rgba[(y0 * self.width + x0) * 4 + c]
            p10 = self.rgba[(y0 * self.width + x1) * 4 + c]
            p01 = self.rgba[(y1 * self.width + x0) * 4 + c]
            p11 = self.rgba[(y1 * self.width + x1) * 4 + c]
            out.append((p00 * (1 - fx) + p10 * fx) * (1 - fy) + (p01 * (1 - fx) + p11 * fx) * fy)
        return out


def read_dds(path):
    data = open(path, 'rb').read()
    height, width = struct.unpack_from('<II', data, 12)
    fourcc = data[84:88]
    bits, = struct.unpack_from('<I', data, 88)
    alpha_mask, = struct.unpack_from('<I', data, 104)
    out = bytearray(width * height * 4)
    if fourcc in (b'DXT1', b'DXT3', b'DXT5'):
        block = 8 if fourcc == b'DXT1' else 16
        at = 128
        for by in range(0, height, 4):
            for bx in range(0, width, 4):
                chunk = data[at:at + block]
                at += block
                colour = chunk[8:16] if block == 16 else chunk
                c0, c1, idx = struct.unpack_from('<HHI', colour, 0)
                p0, p1 = rgb565(c0), rgb565(c1)
                if c0 > c1:
                    palette = [p0, p1,
                               tuple((2 * p0[i] + p1[i]) // 3 for i in range(3)),
                               tuple((p0[i] + 2 * p1[i]) // 3 for i in range(3))]
                else:
                    palette = [p0, p1, tuple((p0[i] + p1[i]) // 2 for i in range(3)), (0, 0, 0)]
                alpha = [255] * 16
                if fourcc == b'DXT3':
                    packed = struct.unpack_from('<Q', chunk, 0)[0]
                    alpha = [((packed >> (4 * i)) & 0xF) * 255 // 15 for i in range(16)]
                elif fourcc == b'DXT5':
                    a0, a1 = chunk[0], chunk[1]
                    abits = struct.unpack_from('<Q', chunk, 2)[0]
                    table = [a0, a1]
                    if a0 > a1:
                        table += [((7 - i) * a0 + i * a1) // 7 for i in range(1, 7)]
                    else:
                        table += [((5 - i) * a0 + i * a1) // 5 for i in range(1, 5)] + [0, 255]
                    alpha = [table[(abits >> (3 * i)) & 7] for i in range(16)]
                for i in range(16):
                    x, y = bx + (i % 4), by + (i // 4)
                    if x >= width or y >= height:
                        continue
                    r, g, b = palette[(idx >> (2 * i)) & 3]
                    o = (y * width + x) * 4
                    out[o:o + 4] = bytes((r, g, b, alpha[i]))
    else:
        # uncompressed 32 bit (A8R8G8B8 or X8R8G8B8) or 24 bit
        at = 128
        if bits == 24:
            for y in range(height):
                for x in range(width):
                    b, g, r = data[at], data[at + 1], data[at + 2]
                    at += 3
                    o = (y * width + x) * 4
                    out[o:o + 4] = bytes((r, g, b, 255))
        else:
            for i in range(width * height):
                b, g, r = data[at], data[at + 1], data[at + 2]
                a = data[at + 3] if alpha_mask else 255
                at += 4
                out[i * 4:i * 4 + 4] = bytes((r, g, b, a))
    return Image(width, height, bytes(out))


# ---------------------------------------------------------------------------------------------
# OBJ

class Surface:
    def __init__(self, name):
        self.name = name
        self.material = None
        self.tris = []          # [(v0, v1, v2)] with (position, uv) pairs


def read_obj(path, mtl_path):
    vertices, uvs = [], []
    surfaces = []
    current = None
    for line in io.open(path, encoding='utf-8', errors='replace'):
        parts = line.split()
        if not parts:
            continue
        if parts[0] == 'v':
            vertices.append(tuple(float(x) for x in parts[1:4]))
        elif parts[0] == 'vt':
            # OBJ v = 0 is the BOTTOM row of the texture, a DDS row 0 is the TOP row: flip once here,
            # so both the raster path and the ray path sample with v=0 at the top
            # (WAW-PILOT-1-27 item 0: the horizon band came out upside down without this)
            uvs.append((float(parts[1]), 1.0 - float(parts[2])))
        elif parts[0] == 'o':
            current = Surface(parts[1] if len(parts) > 1 else 'surf')
            surfaces.append(current)
        elif parts[0] == 'usemtl' and current is not None:
            current.material = parts[1]
        elif parts[0] == 'f' and current is not None:
            corners = []
            for token in parts[1:]:
                bits = token.split('/')
                vi = int(bits[0]) - 1
                ti = int(bits[1]) - 1 if len(bits) > 1 and bits[1] else vi
                corners.append((vertices[vi], uvs[ti] if ti < len(uvs) else (0.0, 0.0)))
            for i in range(1, len(corners) - 1):
                current.tris.append((corners[0], corners[i], corners[i + 1]))
    textures = {}
    if mtl_path and os.path.isfile(mtl_path):
        material = None
        for line in io.open(mtl_path, encoding='utf-8', errors='replace'):
            parts = line.split()
            if not parts:
                continue
            if parts[0] == 'newmtl':
                material = parts[1]
            elif parts[0] == 'map_Kd' and material:
                textures[material] = parts[1]
    return surfaces, textures


# ---------------------------------------------------------------------------------------------
# cube faces (D3D order: +X -X +Y -Y +Z -Z), u/v in [-1,1]

FACES = ('px', 'nx', 'py', 'ny', 'pz', 'nz')


def face_direction(face, u, v):
    """The engine direction of a texel, u and v in [-1, 1] with v measured DOWN the image.

    These are the plain D3D cube rules in engine axes (x forward, y left, z up), which is how H1
    samples the world's sky cubemap (WAW-PILOT-1-26 item 1): on the X faces the horizon is a vertical
    line in the image, on the Y faces a horizontal one.
    """
    if face == 'px':
        return (1.0, -v, -u)
    if face == 'nx':
        return (-1.0, -v, u)
    if face == 'py':
        return (u, 1.0, v)
    if face == 'ny':
        return (u, -1.0, -v)
    if face == 'pz':
        return (u, -v, 1.0)
    return (u, -v, -1.0)


def intersect(origin, direction, tri):
    """Moller-Trumbore; returns (t, u, v) or None."""
    (a, au), (b, bu), (c, cu) = tri
    e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
    e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
    pvec = (direction[1] * e2[2] - direction[2] * e2[1],
            direction[2] * e2[0] - direction[0] * e2[2],
            direction[0] * e2[1] - direction[1] * e2[0])
    det = e1[0] * pvec[0] + e1[1] * pvec[1] + e1[2] * pvec[2]
    if abs(det) < 1e-9:
        return None
    inv = 1.0 / det
    tvec = (origin[0] - a[0], origin[1] - a[1], origin[2] - a[2])
    u = (tvec[0] * pvec[0] + tvec[1] * pvec[1] + tvec[2] * pvec[2]) * inv
    if u < -1e-6 or u > 1 + 1e-6:
        return None
    qvec = (tvec[1] * e1[2] - tvec[2] * e1[1],
            tvec[2] * e1[0] - tvec[0] * e1[2],
            tvec[0] * e1[1] - tvec[1] * e1[0])
    v = (direction[0] * qvec[0] + direction[1] * qvec[1] + direction[2] * qvec[2]) * inv
    if v < -1e-6 or u + v > 1 + 1e-6:
        return None
    t = (e2[0] * qvec[0] + e2[1] * qvec[1] + e2[2] * qvec[2]) * inv
    return (t, u, v) if t > 0 else None


def rotate_z(vector, degrees):
    radians = degrees * math.pi / 180.0
    c, s = math.cos(radians), math.sin(radians)
    return (vector[0] * c - vector[1] * s, vector[0] * s + vector[1] * c, vector[2])


FACE_AXIS = {'px': (0, 1), 'nx': (0, -1), 'py': (1, 1), 'ny': (1, -1), 'pz': (2, 1), 'nz': (2, -1)}


def clip_plane(polygon, axis, sign):
    """Sutherland-Hodgman against sign * p[axis] >= 1e-6; polygon items are (position, uv)"""
    out = []
    for index, current in enumerate(polygon):
        previous = polygon[index - 1]
        inside_current = sign * current[0][axis] >= 1e-6
        inside_previous = sign * previous[0][axis] >= 1e-6
        if inside_current != inside_previous:
            t = (sign * previous[0][axis] - 1e-6) / (sign * previous[0][axis] - sign * current[0][axis])
            position = tuple(previous[0][i] + (current[0][i] - previous[0][i]) * t for i in range(3))
            uv = tuple(previous[1][i] + (current[1][i] - previous[1][i]) * t for i in range(2))
            out.append((position, uv))
        if inside_current:
            out.append(current)
    return out


def project(face, position):
    """cube face projection of an engine-space point, returns (u, v) in [-1, 1], v down"""
    x, y, z = position
    if face == 'px':
        return (-z / x, -y / x)
    if face == 'nx':
        return (z / -x, -y / -x)
    if face == 'py':
        return (x / y, z / y)
    if face == 'ny':
        return (x / -y, -z / -y)
    if face == 'pz':
        return (x / z, -y / z)
    return (-x / -z, -y / -z)


def is_cloud_layer(surface):
    """the two tiled cloud domes of a WaW skybox model (mc/mtl_skybox_<x>_bot_clouds, _top_clouds)"""
    name = surface.material or ''
    return 'cloud' in name.lower()


def bake_raster(surfaces, images, size, model_up='y', yaw_offset=0.0, keep_clouds=False):
    """same result as bake(), by rasterising the model instead of casting rays.

    Model space is Y up, engine space is Z up: a vertex (x, y, z) becomes (x, -z, y). A yaw offset
    turns the model under the camera. Every surface is drawn in model order with its texture alpha,
    clipped to each cube face plane and barycentric-filled; texture sampling is bilinear.

    WAW-PILOT-1-28 item 3: the two cloud layers are skipped unless `keep_clouds` is set. Their UVs
    are 6x-tiled radial maps squeezed into a 6 degree band, so baking them leaves hard tile edges
    across the sky and a rectangular seam at the zenith (reports\WAW-PILOT-1\cloud-clouds-*.png);
    the dome alone is the cleaner sky (cloud-dome-*.png).
    """
    faces = {name: bytearray(size * size * 4) for name in FACES}
    cos_yaw, sin_yaw = math.cos(math.radians(yaw_offset)), math.sin(math.radians(yaw_offset))
    for surface in surfaces:
        if not keep_clouds and is_cloud_layer(surface):
            continue
        image = images.get(surface.material)
        if image is None:
            continue
        width, height, pixels = image.width, image.height, image.rgba
        for tri in surface.tris:
            polygon = []
            for position, uv in tri:
                x, y, z = position
                engine = (x, -z, y)
                if yaw_offset:
                    engine = (engine[0] * cos_yaw - engine[1] * sin_yaw,
                              engine[0] * sin_yaw + engine[1] * cos_yaw, engine[2])
                polygon.append((engine, uv))
            for face in FACES:
                axis, sign = FACE_AXIS[face]
                clipped = clip_plane(polygon, axis, sign)
                if len(clipped) < 3:
                    continue
                buffer = faces[face]
                for index in range(1, len(clipped) - 1):
                    _raster(buffer, size, face, clipped[0], clipped[index], clipped[index + 1],
                            width, height, pixels)
    return faces


def _raster(buffer, size, face, a, b, c, width, height, pixels):
    ax, ay = project(face, a[0])
    bx, by = project(face, b[0])
    cx, cy = project(face, c[0])
    x0, y0 = (ax + 1.0) * 0.5 * size, (ay + 1.0) * 0.5 * size
    x1, y1 = (bx + 1.0) * 0.5 * size, (by + 1.0) * 0.5 * size
    x2, y2 = (cx + 1.0) * 0.5 * size, (cy + 1.0) * 0.5 * size
    area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
    if abs(area) < 1e-9:
        return
    inverse = 1.0 / area
    min_x = max(0, int(min(x0, x1, x2)))
    max_x = min(size - 1, int(max(x0, x1, x2)) + 1)
    min_y = max(0, int(min(y0, y1, y2)))
    max_y = min(size - 1, int(max(y0, y1, y2)) + 1)
    if min_x > max_x or min_y > max_y:
        return
    # Perspective: a texture coordinate is linear on the model's triangle, not on the cube face. Divide
    # by the depth, interpolate, multiply back. Without it (until 23 Dec 2026) each face had its own
    # distortion and the sky broke at the four vertical corners of the cube (45, 135, 225, 315 degrees).
    axis = FACE_AXIS[face][0]
    q0, q1, q2 = 1.0 / abs(a[0][axis]), 1.0 / abs(b[0][axis]), 1.0 / abs(c[0][axis])
    u0, v0 = a[1][0] * q0, a[1][1] * q0
    u1, v1 = b[1][0] * q1, b[1][1] * q1
    u2, v2 = c[1][0] * q2, c[1][1] * q2
    for py in range(min_y, max_y + 1):
        fy = py + 0.5
        row = py * size
        for px in range(min_x, max_x + 1):
            fx = px + 0.5
            w0 = ((x1 - fx) * (y2 - fy) - (x2 - fx) * (y1 - fy)) * inverse
            w1 = ((x2 - fx) * (y0 - fy) - (x0 - fx) * (y2 - fy)) * inverse
            w2 = 1.0 - w0 - w1
            if w0 < -1e-6 or w1 < -1e-6 or w2 < -1e-6:
                continue
            depth = 1.0 / (q0 * w0 + q1 * w1 + q2 * w2)
            tu = (u0 * w0 + u1 * w1 + u2 * w2) * depth
            tv = (v0 * w0 + v1 * w1 + v2 * w2) * depth
            # bilinear: a sky texel covers several cube texels, nearest sampling showed them as blocks.
            # Across the picture the texture wraps, up and down it does not (sky would bleed into ground).
            gx = (tu - math.floor(tu)) * width - 0.5
            gy = (tv - math.floor(tv)) * height - 0.5
            sx = math.floor(gx)
            sy = math.floor(gy)
            tx = gx - sx
            ty = gy - sy
            nx = (sx + 1) % width
            sx %= width
            ny = min(height - 1, sy + 1)
            sy = max(0, sy)
            s00 = (sy * width + sx) * 4
            s10 = (sy * width + nx) * 4
            s01 = (ny * width + sx) * 4
            s11 = (ny * width + nx) * 4
            f11 = tx * ty
            f10 = tx - f11
            f01 = ty - f11
            f00 = 1.0 - tx - ty + f11
            alpha = (pixels[s00 + 3] * f00 + pixels[s10 + 3] * f10 + pixels[s01 + 3] * f01 + pixels[s11 + 3] * f11) / 255.0
            if alpha <= 0.002:
                continue
            target = (row + px) * 4
            for channel in (0, 1, 2):
                value = (pixels[s00 + channel] * f00 + pixels[s10 + channel] * f10
                         + pixels[s01 + channel] * f01 + pixels[s11 + channel] * f11)
                buffer[target + channel] = min(255, int(value * alpha + buffer[target + channel] * (1.0 - alpha) + 0.5))


def bake(surfaces, images, size, origin=(0.0, 0.0, 0.0), model_up='y', yaw_offset=0.0, keep_clouds=False):
    """one RGBA buffer per face, surfaces alpha-blended in order.

    The cube faces are in ENGINE space (Z up), the skybox models are authored with Y up (their
    bounds are symmetric in X and Z and short in Y), so every ray is rotated into model space:
    (x, y, z)_engine -> (x, z, -y)_model. `yaw_offset` turns the model under the camera, so the
    sun in the picture lands on the worldspawn's `sundirection` azimuth.
    """
    faces = {name: bytearray(size * size * 4) for name in FACES}
    for face in FACES:
        buffer = faces[face]
        for py in range(size):
            v = (py + 0.5) / size * 2.0 - 1.0   # v runs DOWN the image
            for px in range(size):
                u = (px + 0.5) / size * 2.0 - 1.0
                direction = face_direction(face, u, v)
                length = (direction[0] ** 2 + direction[1] ** 2 + direction[2] ** 2) ** 0.5
                direction = (direction[0] / length, direction[1] / length, direction[2] / length)
                if yaw_offset:
                    direction = rotate_z(direction, -yaw_offset)
                if model_up == 'y':
                    direction = (direction[0], direction[2], -direction[1])
                elif model_up == '-y':
                    direction = (direction[0], -direction[2], direction[1])
                r = g = b = 0.0
                alpha = 0.0
                for surface in surfaces:
                    if not keep_clouds and is_cloud_layer(surface):
                        continue
                    image = images.get(surface.material)
                    if image is None:
                        continue
                    best = None
                    for tri in surface.tris:
                        hit = intersect(origin, direction, tri)
                        if hit and (best is None or hit[0] < best[0]):
                            best = (hit[0], hit[1], hit[2], tri)
                    if best is None:
                        continue
                    _t, bu, bv, tri = best
                    (a, au), (b2, bu2), (c, cu2) = tri
                    w0 = 1.0 - bu - bv
                    tu = au[0] * w0 + bu2[0] * bu + cu2[0] * bv
                    tv = au[1] * w0 + bu2[1] * bu + cu2[1] * bv
                    src = image.sample(tu % 1.0, tv % 1.0)
                    sa = src[3] / 255.0
                    r = src[0] * sa + r * (1 - sa)
                    g = src[1] * sa + g * (1 - sa)
                    b = src[2] * sa + b * (1 - sa)
                    alpha = sa + alpha * (1 - sa)
                o = (py * size + px) * 4
                buffer[o:o + 4] = bytes((int(max(0, min(255, r))), int(max(0, min(255, g))),
                                         int(max(0, min(255, b))), 255))
    return faces


# ---------------------------------------------------------------------------------------------
# output

def encode_bc1(rgba, width, height):
    """DXT1 with 4 colour interpolation (no alpha, the sky is opaque)."""
    out = bytearray((width // 4) * (height // 4) * 8)
    at = 0
    for by in range(0, height, 4):
        for bx in range(0, width, 4):
            pixels = []
            for i in range(16):
                o = ((by + i // 4) * width + bx + i % 4) * 4
                pixels.append((rgba[o], rgba[o + 1], rgba[o + 2]))
            lo = tuple(min(p[c] for p in pixels) for c in range(3))
            hi = tuple(max(p[c] for p in pixels) for c in range(3))
            c0 = (hi[0] >> 3 << 11) | (hi[1] >> 2 << 5) | (hi[2] >> 3)
            c1 = (lo[0] >> 3 << 11) | (lo[1] >> 2 << 5) | (lo[2] >> 3)
            if c0 < c1:
                c0, c1 = c1, c0
            p0, p1 = rgb565(c0), rgb565(c1)
            palette = [p0, p1,
                       tuple((2 * p0[i] + p1[i]) // 3 for i in range(3)),
                       tuple((p0[i] + 2 * p1[i]) // 3 for i in range(3))]
            indices = 0
            for i, pixel in enumerate(pixels):
                best, best_distance = 0, None
                for index, colour in enumerate(palette):
                    d = sum((pixel[c] - colour[c]) ** 2 for c in range(3))
                    if best_distance is None or d < best_distance:
                        best, best_distance = index, d
                indices |= best << (2 * i)
            out[at:at + 8] = struct.pack('<HHI', c0, c1, indices)
            at += 8
    return bytes(out)


def write_cubemap_iwi(path, faces, size):
    """IWi v8 DXT1 cubemap: 6 faces in D3D order, 1 level.

    Header (iw5 GfxImageFileHeader): tag, version, flags (u32, MAPTYPE_CUBE = 0x10000,
    NOPICMIP|NOMIPMAPS so no chain is expected), format (u8, 0x0B = DXT1), unused, dims, sizes.
    """
    face_size = size * size // 2
    total = face_size * 6
    flags = 0x10000 | 0x1 | 0x2          # CUBE | NOPICMIP | NOMIPMAPS
    header = (b'IWi' + bytes([8]) + struct.pack('<I', flags) + bytes([0x0B, 0])
              + struct.pack('<3h', size, size, 1)
              + struct.pack('<4i', total + 32, total + 32, total + 32, total + 32))
    with open(path, 'wb') as handle:
        handle.write(header)
        for name in FACES:
            handle.write(encode_bc1(faces[name], size, size))


def mip_chain(rgba, size):
    """box downsample to the next level"""
    half = size // 2
    out = bytearray(half * half * 4)
    for y in range(half):
        for x in range(half):
            for c in range(4):
                total = 0
                for dy in (0, 1):
                    for dx in (0, 1):
                        total += rgba[((y * 2 + dy) * size + x * 2 + dx) * 4 + c]
                out[(y * half + x) * 4 + c] = total // 4
    return out


def write_cubemap_dds(path, faces, size, min_level=4):
    """DDS BC1_UNORM_SRGB cubemap, 6 faces in D3D order, one mip chain down to `min_level`.

    The format is written with a DX10 header so it is exactly DXGI_FORMAT_BC1_UNORM_SRGB (71).
    WAW-PILOT-1-26 item 2 wrote 70 (linear) and the sky went black on every ported map; the main
    worker's test (DONE-NIGHT-SKY, 22 Dec 22:30) shows that 71 draws (clouds, horizon upright).
    Do not change it back to 70 without a picture.
    """
    levels = []
    level = size
    current = {name: bytes(faces[name]) for name in FACES}
    while True:
        levels.append((level, dict(current)))
        if level <= min_level:
            break
        current = {name: mip_chain(current[name], level) for name in FACES}
        level //= 2
    payload = bytearray()
    for name in FACES:
        for level_size, buffers in levels:
            payload += encode_bc1(buffers[name], level_size, level_size)
    flags = 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000   # caps|height|width|pixfmt|mips|linearsize
    header = struct.pack('<7I', 124, flags, size, size, size * size // 2, 0, len(levels))
    header += b'\x00' * 44
    header += struct.pack('<2I', 32, 0x4) + b'DX10' + b'\x00' * 20
    header += struct.pack('<4I', 0x8 | 0x1000 | 0x400000, 0xFE00, 0, 0)
    header += struct.pack('<I', 0)
    dx10 = struct.pack('<5I', 71, 3, 0x4, 1, 0)           # BC1_UNORM_SRGB, TEXTURE2D, TEXTURECUBE, 1, 0
    with open(path, 'wb') as handle:
        handle.write(b'DDS ' + header + dx10 + bytes(payload))


def sun_azimuth(faces, size):
    """(yaw, elevation, luminance) of the brightest pixel, in engine degrees"""
    best = (-1.0, 0.0, 0.0)
    for face in FACES:
        buffer = faces[face]
        for py in range(0, size, 2):
            v = (py + 0.5) / size * 2.0 - 1.0
            for px in range(0, size, 2):
                u = (px + 0.5) / size * 2.0 - 1.0
                o = (py * size + px) * 4
                luma = 0.299 * buffer[o] + 0.587 * buffer[o + 1] + 0.114 * buffer[o + 2]
                if luma > best[0]:
                    direction = face_direction(face, u, v)
                    length = (direction[0] ** 2 + direction[1] ** 2 + direction[2] ** 2) ** 0.5
                    best = (luma, math.degrees(math.atan2(direction[1], direction[0])),
                            math.degrees(math.asin(direction[2] / length)))
    return best[1], best[2], best[0]


def png(path, width, height, rgb):
    raw = b''.join(b'\x00' + rgb[y * width * 3:(y + 1) * width * 3] for y in range(height))

    def chunk(tag, data):
        c = struct.pack('>I', len(data)) + tag + data
        return c + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)

    io.open(path, 'wb').write(b'\x89PNG\r\n\x1a\n'
                              + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
                              + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--obj', required=True)
    ap.add_argument('--mtl')
    ap.add_argument('--images', required=True)
    ap.add_argument('--out')
    ap.add_argument('--size', type=int, default=1024)
    ap.add_argument('--sun', help='"yaw pitch roll" from sundirection, for the report')
    ap.add_argument('--test', help='write the six faces as one PNG (orientation test)')
    ap.add_argument('--model-up', default='y', choices=('y', '-y', 'z'),
                    help='up axis of the skybox model (WaW sky models are Y up)')
    ap.add_argument('--align-sun', action='store_true',
                    help='turn the model so the brightest spot lands on the sundirection azimuth')
    ap.add_argument('--keep-clouds', action='store_true',
                    help='bake the tiled cloud layers too (they leave tile edges and a zenith seam)')
    ap.add_argument('--slow', action='store_true',
                    help='ray cast instead of rasterising (the reference for checking a bake)')
    ap.add_argument('--dry', action='store_true')
    args = ap.parse_args()

    surfaces, textures = read_obj(args.obj, args.mtl)
    images = {}
    for material, relative in textures.items():
        path = os.path.normpath(os.path.join(os.path.dirname(args.obj), relative))
        if not os.path.isfile(path):
            path = os.path.normpath(os.path.join(args.images, os.path.basename(relative)))
        if os.path.isfile(path):
            images[material] = read_dds(path)
            print('%-40s %dx%d' % (material, images[material].width, images[material].height))
        else:
            print('%-40s MISSING %s' % (material, relative))
    triangles = sum(len(s.tris) for s in surfaces)
    print('%d surfaces, %d triangles, %d textures, baking %dx%d x6%s'
          % (len(surfaces), triangles, len(images), args.size, args.size,
             ', sun ' + args.sun if args.sun else ''))
    if not images:
        print('no textures: the material file %s did not resolve, refusing to write a black sky'
              % (args.mtl or '(none)'))
        return 2

    faces = bake_raster(surfaces, images, args.size, model_up=args.model_up,
                          keep_clouds=args.keep_clouds) if not args.slow \
        else bake(surfaces, images, args.size, model_up=args.model_up, keep_clouds=args.keep_clouds)
    yaw, elevation, luma = sun_azimuth(faces, args.size)
    print('brightest spot at yaw %.1f pitch %.1f (luma %.0f)%s'
          % (yaw, elevation, luma, ', sundirection ' + args.sun if args.sun else ''))
    if luma < 8:
        print('the bake is black (luma %.0f), refusing to write it' % luma)
        return 3
    if args.align_sun and args.sun:
        target = float(args.sun.split()[0])
        delta = (target - yaw + 180.0) % 360.0 - 180.0
        if abs(delta) >= 1.0:
            print('turning the model %.1f degrees so the sun lands on %.1f' % (delta, target))
            faces = bake(surfaces, images, args.size, model_up=args.model_up, yaw_offset=delta)
            yaw, elevation, luma = sun_azimuth(faces, args.size)
            print('brightest spot now at yaw %.1f pitch %.1f' % (yaw, elevation))
    if args.test:
        # the six faces side by side, with a marker for +X (red) and +Z (green)
        marked = {}
        for name in FACES:
            buffer = bytearray(faces[name])
            for y in range(args.size):
                for x in range(args.size):
                    o = (y * args.size + x) * 4
                    edge = 2 if x < 4 or y < 4 else 0
                    if name == 'px' and edge:
                        buffer[o:o + 4] = bytes((255, 0, 0, 255))
                    if name == 'pz' and edge:
                        buffer[o:o + 4] = bytes((0, 255, 0, 255))
            marked[name] = buffer
        small = 128
        sheet = bytearray(small * 6 * small * 3)
        for index, name in enumerate(FACES):
            for y in range(small):
                for x in range(small):
                    src = ((y * args.size // small) * args.size + (x * args.size // small)) * 4
                    d = (y * small * 6 + index * small + x) * 3
                    sheet[d:d + 3] = marked[name][src:src + 3]
        png(args.test, small * 6, small, bytes(sheet))
        print('orientation test -> %s' % args.test)

    if args.out and not args.dry:
        if args.out.lower().endswith('.dds'):
            write_cubemap_dds(args.out, faces, args.size)
        else:
            write_cubemap_iwi(args.out, faces, args.size)
        print('wrote %s (%d bytes)' % (args.out, os.path.getsize(args.out)))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
