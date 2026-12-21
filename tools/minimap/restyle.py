#!/usr/bin/env python3
"""Deterministic restyle of the AW port minimaps into the MWR look (P6).

The AW `compass_map_<map>` images are either a satellite-photo backdrop with the playable
area drawn on top (dark ground, blue buildings, white walls) or already a flat version
(white backdrop, black ground, grey buildings, white walls). MWR's own compass images are
flat: pure black outside the play area, near-black textured ground, medium grey buildings
with a fine dot grid, thin light grey walls. This script keeps the geometry and only
remaps the look:

  * outside the play area   -> pure black
  * playable ground         -> near black with faint deterministic texture
  * buildings / rooms       -> medium grey + fine dot grid
  * walls and outlines      -> thin light grey lines

Nothing is AI-generated: every pixel comes from a colour/alpha mask of the original, so
the result lines up 1:1 with the source. Subcommands:

  export   decode compass_map_<map>.h1Image/.iwi of every AW port -> <orig>/<map>.png
  restyle  <orig>/<map>.png -> <out>/<map>.png (+ numeric edge-overlay score)
  sheet    one contact sheet (orig | restyled | MWR reference)
  all      export, restyle, sheet

Usage: restyle.py all [--src DIR] [--orig DIR] [--out DIR] [--maps a,b] [--report FILE]
"""

import argparse
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import iwi
import png

# The 30 AW maps of the "AW (2014)" private-match tab (data/mwx/ui_scripts/aw_maps).
AW_MAPS = [
    "mp_refraction", "mp_dam", "mp_lab2", "mp_spark", "mp_climate_3", "mp_comeback",
    "mp_sector17", "mp_lost", "mp_laser2", "mp_detroit", "mp_torqued", "mp_fracture",
    "mp_greenband", "mp_levity", "mp_instinct", "mp_kremlin", "mp_lair", "mp_bigben2",
    "mp_perplex_1", "mp_liberty", "mp_recovery", "mp_venus", "mp_prison", "mp_clowntown3",
    "mp_blackbox", "mp_highrise2", "mp_solar", "mp_seoul2", "mp_terrace", "mp_urban",
]

# AW renamed a few maps: mp_fracture's zone carries compass_map_mp_cargoship2
# (docs/subsystems/ports/aw-maps.md, "a script that names compass_map_mp_fracture gets the
# checkerboard backing").
ALIAS = {"mp_fracture": "mp_cargoship2"}

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
WORK = r"F:\hmw-workspace\work\minimap-style"

# --- output palette (greyscale, matched to MWR's own compass images) -------------------
OUTSIDE = (0, 0, 0)
GROUND = 48            # near-black ground
GROUND_NOISE = 7       # +/- of the soft low-frequency ground texture
BUILDING_DARK = 92     # building fill, darker level (low structures, rooms)
BUILDING = 128         # building fill, main level
ROOF = 156             # building fill, light roofs
WALL = 235             # thin light grey line
OUTLINE = 200          # 1 px bright border on the building edges (MWR draws one)
# The dot grid MWR stamps over the whole play area: measured on refs\mp_crash.png and
# refs\mp_overgrown.png (lattice of 10 px, dots 1-2 px, about 20 luma below the surface).
DOT_STEP = 10          # lattice pitch
DOT_SIZE = 2           # dot is DOT_SIZE x DOT_SIZE px
DOT_DROP = 16          # how much darker than the surface it sits on

# --- input classification --------------------------------------------------------------
# The AW compass images are alpha-masked: everything outside the playable area is
# transparent (alpha 0), the play area is opaque. Inside it the luma has a ground level
# (32..63), a building band (80..199) and a bright band (>= 200) that holds both the walls
# (thin structures) and a few wide light roofs.
ALPHA_IN = 128
BRIGHT_LUM = 200       # wall line (or a wide light structure)
MID_LUM = 80           # building fill: everything between ground and wall
LIGHT_LUM = 160        # inside the building band: light roofs above this
OPEN_R = 2             # a bright blob wider than 2*OPEN_R+1 px is a building, thinner is a wall


def clamp(v):
    return 0 if v < 0 else 255 if v > 255 else v


def luma(r, g, b):
    return (r * 299 + g * 587 + b * 114) // 1000


class Img:
    """RGBA image with the per-pixel channels the masks need."""

    def __init__(self, w, h, px):
        self.w = w
        self.h = h
        self.px = px
        n = w * h
        self.lum = bytearray(n)
        for i in range(n):
            o = i * 4
            self.lum[i] = luma(px[o], px[o + 1], px[o + 2])


def dilate(mask, w, h):
    out = bytearray(mask)
    for i in range(w * h):
        if not mask[i]:
            continue
        x = i % w
        if x:
            out[i - 1] = 1
        if x + 1 < w:
            out[i + 1] = 1
        if i >= w:
            out[i - w] = 1
        if i + w < w * h:
            out[i + w] = 1
    return out


def erode(mask, w, h, r=1):
    """Binary erosion with a (2r+1) square: a pixel survives if all neighbours are set."""
    cur = mask
    for _ in range(r):
        out = bytearray(w * h)
        for y in range(1, h - 1):
            base = y * w
            for x in range(1, w - 1):
                i = base + x
                if (cur[i] and cur[i - 1] and cur[i + 1]
                        and cur[i - w] and cur[i + w]
                        and cur[i - w - 1] and cur[i - w + 1]
                        and cur[i + w - 1] and cur[i + w + 1]):
                    out[i] = 1
        cur = out
    return cur


def dilate_n(mask, w, h, r=1):
    cur = mask
    for _ in range(r):
        cur = dilate(cur, w, h)
    return cur


def classify(img):
    """Split one compass image into (inside, level, wall) masks.

    `level` holds the output grey for building pixels (0 = not a building); `wall` the thin
    light structures.
    """
    w, h = img.w, img.h
    n = w * h
    level = bytearray(n)
    inside = bytearray(n)
    for i in range(n):
        if img.px[i * 4 + 3] >= ALPHA_IN:
            inside[i] = 1
    if sum(inside) < n // 100:
        # no usable alpha mask: fall back to "everything not a light flat backdrop"
        for i in range(n):
            inside[i] = 1 if img.lum[i] < 200 else 0

    bright = bytearray(n)
    mid = bytearray(n)
    for i in range(n):
        if inside[i]:
            if img.lum[i] >= BRIGHT_LUM:
                bright[i] = 1
            elif img.lum[i] >= MID_LUM:
                mid[i] = 1

    # wide bright areas are building fills, thin ones are walls
    core = erode(bright, w, h, OPEN_R)
    wide = dilate_n(core, w, h, OPEN_R)
    building = bytearray(n)
    for i in range(n):
        if mid[i] or (wide[i] and bright[i]):
            building[i] = 1
    wall = bytearray(n)
    for i in range(n):
        if bright[i] and not building[i]:
            wall[i] = 1
    # a mark sitting inside a building fill is part of the fill, not a wall
    for y in range(2, h - 2):
        base = y * w
        for x in range(2, w - 2):
            i = base + x
            if not wall[i]:
                continue
            around = 0
            for dy in (-2, -1, 1, 2):
                for dx in (-2, -1, 0, 1, 2):
                    around += building[i + dy * w + dx]
            if around >= 20:
                wall[i] = 0
                building[i] = 1
    # drop 1-2 px fringes (anti-aliased wall edges) without shrinking real fills
    building = dilate_n(erode(building, w, h, 1), w, h, 1)
    for i in range(n):
        if not building[i]:
            continue
        lum = img.lum[i]
        if lum >= LIGHT_LUM:
            level[i] = ROOF
        elif lum >= MID_LUM + (LIGHT_LUM - MID_LUM) // 2:
            level[i] = BUILDING
        else:
            level[i] = BUILDING_DARK
    return inside, level, wall


def soft_texture(w, h):
    """Faint low-frequency ground texture (two octaves of value noise, ±GROUND_NOISE)."""
    qw, qh = w // 4 + 2, h // 4 + 2
    acc = [0.0] * (qw * qh)
    for cell, amp in ((4, 0.65), (2, 0.35)):
        gw, gh = qw // cell + 2, qh // cell + 2
        grid = [(((i * 1103515245 + cell * 2654435761) >> 9) % 2000) / 1000.0 - 1.0
                for i in range(gw * gh)]
        for y in range(qh):
            gy, fy = divmod(y, cell)
            for x in range(qw):
                gx, fx = divmod(x, cell)
                a = grid[gy * gw + gx]
                b = grid[gy * gw + gx + 1]
                c = grid[(gy + 1) * gw + gx]
                d = grid[(gy + 1) * gw + gx + 1]
                top = a + (b - a) * fx / cell
                bot = c + (d - c) * fx / cell
                acc[y * qw + x] += (top + (bot - top) * fy / cell) * amp
    tex = bytearray(w * h)
    for y in range(h):
        qy, fy = divmod(y, 4)
        row0 = qy * qw
        row1 = row0 + qw
        base = y * w
        for x in range(w):
            qx, fx = divmod(x, 4)
            a = acc[row0 + qx]
            b = acc[row0 + qx + 1]
            c = acc[row1 + qx]
            d = acc[row1 + qx + 1]
            top = a + (b - a) * fx / 4
            bot = c + (d - c) * fx / 4
            v = int((top + (bot - top) * fy / 4) * GROUND_NOISE)
            tex[base + x] = clamp(GROUND + v)
    return tex


def building_outline(level, wall, inside, w, h):
    """1 px bright border on the building edges that face open ground (MWR draws one)."""
    out = bytearray(w * h)
    for y in range(1, h - 1):
        base = y * w
        for x in range(1, w - 1):
            i = base + x
            if not level[i] or wall[i]:
                continue
            for j in (i - 1, i + 1, i - w, i + w):
                if inside[j] and not level[j] and not wall[j]:
                    out[i] = 1
                    break
    return out


def restyle(img):
    w, h = img.w, img.h
    inside, level, wall = classify(img)
    tex = soft_texture(w, h)
    edge = building_outline(level, wall, inside, w, h)
    out = bytearray(w * h * 4)
    for y in range(h):
        dy = y % DOT_STEP
        for x in range(w):
            i = y * w + x
            if not inside[i]:
                c = 0
            elif wall[i]:
                c = WALL
            elif edge[i]:
                c = OUTLINE
            elif level[i]:
                c = level[i]
            else:
                c = tex[i]
            if c and x % DOT_STEP < DOT_SIZE and dy < DOT_SIZE:
                v = c - DOT_DROP
                c = v if v > 0 else 0
            o = i * 4
            out[o] = c
            out[o + 1] = c
            out[o + 2] = c
            out[o + 3] = 255
    return png.PNG(w, h, out), dict(inside=inside, level=level, wall=wall, edge=edge)


def score(orig, masks):
    """Edge-overlay score: original structure vs restyled structure, 1 px tolerance.

    The original's structure is its luma gradient (wall lines, building and ground
    boundaries); the restyle's structure is the wall mask plus the building outline, i.e.
    exactly the geometry it draws (the dot grid is decoration and is not counted).
    """
    w, h = orig.w, orig.h
    inside = masks["inside"]
    wall = masks["wall"]
    level = masks["level"]
    orig_edge = bytearray(w * h)
    lum = orig.lum
    for y in range(1, h - 1):
        base = y * w
        for x in range(1, w - 1):
            i = base + x
            if not inside[i]:
                continue
            dx = abs(lum[i + 1] - lum[i - 1])
            dy = abs(lum[i + w] - lum[i - w])
            if dx + dy >= 48:
                orig_edge[i] = 1
    new_edge = bytearray(w * h)
    for y in range(1, h - 1):
        base = y * w
        for x in range(1, w - 1):
            i = base + x
            if not inside[i]:
                continue
            if wall[i]:
                new_edge[i] = 1
                continue
            v = level[i]
            if (level[i - 1] != v or level[i + 1] != v
                    or level[i - w] != v or level[i + w] != v):
                new_edge[i] = 1
    orig_tol = dilate(dilate(orig_edge, w, h), w, h)
    new_tol = dilate(dilate(new_edge, w, h), w, h)
    a = sum(orig_edge)
    b = sum(new_edge)
    hit = sum(1 for i in range(w * h) if orig_edge[i] and new_tol[i])
    prec = sum(1 for i in range(w * h) if new_edge[i] and orig_tol[i])
    recall = hit / a if a else 0.0
    precision = prec / b if b else 0.0
    f1 = 2 * recall * precision / (recall + precision) if recall + precision else 0.0
    inside_new = 0
    for i in range(w * h):
        if inside[i]:
            inside_new += 1
    inside_orig = sum(inside)
    iou = min(inside_orig, inside_new) / max(inside_orig, inside_new) if inside_orig else 0.0
    return dict(edge_px=a, line_px=b, recall=recall, precision=precision, f1=f1, area_iou=iou)


# --- font for the contact sheet labels (5x7, drawn 2x) --------------------------------
FONT = {
    "A": ".###.|#...#|#...#|#####|#...#|#...#|#...#",
    "B": "####.|#...#|#...#|####.|#...#|#...#|####.",
    "C": ".###.|#...#|#....|#....|#....|#...#|.###.",
    "D": "####.|#...#|#...#|#...#|#...#|#...#|####.",
    "E": "#####|#....|#....|####.|#....|#....|#####",
    "F": "#####|#....|#....|####.|#....|#....|#....",
    "G": ".###.|#...#|#....|#.###|#...#|#...#|.###.",
    "H": "#...#|#...#|#...#|#####|#...#|#...#|#...#",
    "I": "###|.#.|.#.|.#.|.#.|.#.|###",
    "J": "..###|...#.|...#.|...#.|...#.|#..#.|.##..",
    "K": "#...#|#..#.|#.#..|##...|#.#..|#..#.|#...#",
    "L": "#....|#....|#....|#....|#....|#....|#####",
    "M": "#...#|##.##|#.#.#|#.#.#|#...#|#...#|#...#",
    "N": "#...#|##..#|#.#.#|#..##|#...#|#...#|#...#",
    "O": ".###.|#...#|#...#|#...#|#...#|#...#|.###.",
    "P": "####.|#...#|#...#|####.|#....|#....|#....",
    "Q": ".###.|#...#|#...#|#...#|#.#.#|#..#.|.##.#",
    "R": "####.|#...#|#...#|####.|#.#..|#..#.|#...#",
    "S": ".####|#....|#....|.###.|....#|....#|####.",
    "T": "#####|..#..|..#..|..#..|..#..|..#..|..#..",
    "U": "#...#|#...#|#...#|#...#|#...#|#...#|.###.",
    "V": "#...#|#...#|#...#|#...#|#...#|.#.#.|..#..",
    "W": "#...#|#...#|#...#|#.#.#|#.#.#|##.##|#...#",
    "X": "#...#|#...#|.#.#.|..#..|.#.#.|#...#|#...#",
    "Y": "#...#|#...#|.#.#.|..#..|..#..|..#..|..#..",
    "Z": "#####|....#|...#.|..#..|.#...|#....|#####",
    "0": ".###.|#...#|#..##|#.#.#|##..#|#...#|.###.",
    "1": "..#..|.##..|..#..|..#..|..#..|..#..|.###.",
    "2": ".###.|#...#|....#|...#.|..#..|.#...|#####",
    "3": "#####|...#.|..#..|...#.|....#|#...#|.###.",
    "4": "...#.|..##.|.#.#.|#..#.|#####|...#.|...#.",
    "5": "#####|#....|####.|....#|....#|#...#|.###.",
    "6": "..##.|.#...|#....|####.|#...#|#...#|.###.",
    "7": "#####|....#|...#.|..#..|.#...|.#...|.#...",
    "8": ".###.|#...#|#...#|.###.|#...#|#...#|.###.",
    "9": ".###.|#...#|#...#|.####|....#|...#.|.##..",
    "-": ".....|.....|.....|#####|.....|.....|.....",
    "_": ".....|.....|.....|.....|.....|.....|#####",
    " ": ".....|.....|.....|.....|.....|.....|.....",
}


def draw_text(px, w, h, x, y, text, scale, value):
    for ch in text.upper():
        glyph = FONT.get(ch, FONT[" "]).split("|")
        gw = len(glyph[0])
        for gy, row in enumerate(glyph):
            for gx, bit in enumerate(row):
                if bit != "#":
                    continue
                for sy in range(scale):
                    for sx in range(scale):
                        xx, yy = x + gx * scale + sx, y + gy * scale + sy
                        if 0 <= xx < w and 0 <= yy < h:
                            o = (yy * w + xx) * 4
                            px[o] = px[o + 1] = px[o + 2] = value
                            px[o + 3] = 255
        x += (gw + 1) * scale
    return x


def scale_to(img, size):
    """Box-filter downscale to size x size."""
    src, sw, sh = img.px, img.w, img.h
    out = bytearray(size * size * 4)
    for y in range(size):
        y0 = y * sh // size
        y1 = max(y0 + 1, (y + 1) * sh // size)
        for x in range(size):
            x0 = x * sw // size
            x1 = max(x0 + 1, (x + 1) * sw // size)
            r = g = b = n = 0
            for yy in range(y0, y1):
                base = yy * sw
                for xx in range(x0, x1):
                    o = (base + xx) * 4
                    r += src[o]
                    g += src[o + 1]
                    b += src[o + 2]
                    n += 1
            o = (y * size + x) * 4
            out[o] = r // n
            out[o + 1] = g // n
            out[o + 2] = b // n
            out[o + 3] = 255
    return png.PNG(size, size, out)


def export_maps(src, orig, maps):
    os.makedirs(orig, exist_ok=True)
    rows = []
    for m in maps:
        name = ALIAS.get(m, m)
        cand = [os.path.join(src, "compass_map_%s.h1Image" % name),
                os.path.join(src, "compass_map_%s.iwi" % name)]
        hit = next((c for c in cand if os.path.exists(c)), None)
        if hit is None:
            rows.append((m, "-", "missing"))
            continue
        img = iwi.decode(hit)
        dst = os.path.join(orig, m + ".png")
        png.write(dst, img)
        rows.append((m, os.path.basename(hit), "%dx%d" % (img.w, img.h)))
    return rows


def restyle_maps(orig, out, maps, debug_dir=None):
    os.makedirs(out, exist_ok=True)
    if debug_dir:
        os.makedirs(debug_dir, exist_ok=True)
    rows = []
    for m in maps:
        src = os.path.join(orig, m + ".png")
        if not os.path.exists(src):
            rows.append((m, None))
            continue
        img = Img(*_load(src))
        new, masks = restyle(img)
        png.write(os.path.join(out, m + ".png"), new)
        s = score(img, masks)
        rows.append((m, s))
        if debug_dir:
            for key in ("inside", "level", "wall"):
                d = bytearray(len(img.px))
                for i in range(img.w * img.h):
                    v = 255 if masks[key][i] else 0
                    o = i * 4
                    d[o] = d[o + 1] = d[o + 2] = v
                    d[o + 3] = 255
                png.write(os.path.join(debug_dir, "%s-%s.png" % (m, key)), png.PNG(img.w, img.h, d))
    return rows


def _load(path):
    im = png.read(path)
    return im.w, im.h, im.px


def map_class(img, masks):
    """Coarse class of a compass image, for the zoom rows of the contact sheet.

    ground = mostly dark ground with buildings on it, mass = a large mid-grey mass,
    hatched = the original carries a hatch/texture pattern on the ground.
    """
    w, h = img.w, img.h
    inside = masks["inside"]
    level = masks["level"]
    n_in = sum(inside)
    n_bld = sum(1 for i in range(w * h) if inside[i] and level[i])
    n_ground = n_in - n_bld
    tex = 0
    lum = img.lum
    for y in range(1, h - 1):
        base = y * w
        for x in range(1, w - 1):
            i = base + x
            if inside[i] and not level[i]:
                if abs(lum[i + 1] - lum[i - 1]) + abs(lum[i + w] - lum[i - w]) >= 20:
                    tex += 1
    return dict(ground=n_ground / n_in if n_in else 0.0,
                mass=n_bld / n_in if n_in else 0.0,
                texture=tex / n_ground if n_ground else 0.0)


def pick_classes(orig, maps):
    """One representative per class: the map with the strongest trait."""
    stats = []
    for m in maps:
        p = os.path.join(orig, m + ".png")
        if not os.path.exists(p):
            continue
        img = Img(*_load(p))
        inside, level, wall = classify(img)
        stats.append((m, map_class(img, dict(inside=inside, level=level, wall=wall))))
    pick = []
    hatched = [s for s in stats if s[1]["texture"] >= 0.25]
    if hatched:
        pick.append(("hatched", max(hatched, key=lambda s: s[1]["texture"])))
    rest = [s for s in stats if s not in hatched]
    if rest:
        pick.append(("mass", max(rest, key=lambda s: s[1]["mass"])))
        pick.append(("ground", max(rest, key=lambda s: s[1]["ground"])))
    return sorted(pick, key=lambda p: p[0]), stats


def crop_scale(path, size, scale, centre=None):
    """Nearest-neighbour 3x crop (for the zoom rows); centre defaults to the map centre."""
    im = png.read(path)
    if centre is None:
        xs, ys = [], []
        for y in range(im.h):
            for x in range(im.w):
                if im.px[(y * im.w + x) * 4 + 3] >= ALPHA_IN:
                    xs.append(x)
                    ys.append(y)
        if not xs:
            xs, ys = [0, im.w - 1], [0, im.h - 1]
        centre = ((min(xs) + max(xs)) // 2, (min(ys) + max(ys)) // 2)
    x0 = max(0, min(im.w - size, centre[0] - size // 2))
    y0 = max(0, min(im.h - size, centre[1] - size // 2))
    out = bytearray(size * scale * size * scale * 4)
    for y in range(size * scale):
        sy = y0 + y // scale
        for x in range(size * scale):
            s = (sy * im.w + x0 + x // scale) * 4
            d = (y * size * scale + x) * 4
            out[d] = im.px[s]
            out[d + 1] = im.px[s + 1]
            out[d + 2] = im.px[s + 2]
            out[d + 3] = 255
    return png.PNG(size * scale, size * scale, out)


def sheet(orig, out, refs, dst, maps, zoom=()):
    """Contact sheet: per map the original next to the restyled image, the MWR refs, then
    one 3x zoom pair (ours | MWR ref) per map class."""
    cols, cell, pad, label = 3, 320, 10, 26
    cells = []
    for m in maps:
        o = os.path.join(orig, m + ".png")
        n = os.path.join(out, m + ".png")
        if os.path.exists(o) or os.path.exists(n):
            cells.append((m, [o, n]))
    for r in refs:
        if os.path.exists(r):
            cells.append(("MWR " + os.path.basename(r)[:-4], [r]))
    rows = (len(cells) + cols - 1) // cols
    grid_w = cols * (cell * 2 + pad) + pad
    grid_h = rows * (cell + label + pad) + pad
    zcell = 600
    zrows = len(zoom)
    w = max(grid_w, 2 * zcell + 3 * pad)
    h = grid_h + zrows * (zcell + label + pad)
    px = bytearray(w * h * 4)
    for i in range(w * h):
        px[i * 4 + 3] = 255
    for idx, (name, files) in enumerate(cells):
        row, col = divmod(idx, cols)
        x = pad + col * (cell * 2 + pad)
        y = pad + row * (cell + label + pad)
        for k, f in enumerate(files):
            if os.path.exists(f):
                _blit(px, w, h, x + k * cell, y, scale_to(png.read(f), cell))
        draw_text(px, w, h, x + 2, y + cell + 4, name, 2, 200)
    for i, (title, a, b) in enumerate(zoom):
        y = grid_h + i * (zcell + label + pad) + pad
        x0 = (w - (2 * zcell + pad)) // 2
        _blit(px, w, h, x0, y, a)
        _blit(px, w, h, x0 + zcell + pad, y, b)
        draw_text(px, w, h, x0 + 2, y + zcell + 4, title, 2, 220)
        draw_text(px, w, h, x0 + zcell + pad + 2, y + zcell + 4, "MWR MP_CRASH 3X", 2, 220)
    png.write(dst, png.PNG(w, h, px))
    return w, h


def _blit(dst, dw, dh, x0, y0, img):
    for y in range(img.h):
        for x in range(img.w):
            xx, yy = x0 + x, y0 + y
            if 0 <= xx < dw and 0 <= yy < dh:
                s = (y * img.w + x) * 4
                d = (yy * dw + xx) * 4
                dst[d] = img.px[s]
                dst[d + 1] = img.px[s + 1]
                dst[d + 2] = img.px[s + 2]
                dst[d + 3] = 255


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=("export", "restyle", "sheet", "all"))
    ap.add_argument("--src", default=os.path.join(GAME, "dump", "assets", "images"))
    ap.add_argument("--orig", default=os.path.join(WORK, "aw-orig"))
    ap.add_argument("--out", default=os.path.join(WORK, "aw-script"))
    ap.add_argument("--maps", default="")
    ap.add_argument("--sheet", default=os.path.join(WORK, "aw-script", "sheet.png"))
    ap.add_argument("--debug", default="")
    args = ap.parse_args()
    maps = [m for m in args.maps.split(",") if m] or AW_MAPS
    refs = [os.path.join(WORK, "refs", "mp_crash.png"), os.path.join(WORK, "refs", "mp_overgrown.png")]

    if args.cmd in ("export", "all"):
        rows = export_maps(args.src, args.orig, maps)
        print("%-16s %-34s %s" % ("map", "source", "size"))
        for r in rows:
            print("%-16s %-34s %s" % r)
    if args.cmd in ("restyle", "all"):
        rows = restyle_maps(args.orig, args.out, maps, args.debug or None)
        print("\n%-16s %7s %7s %6s %6s %6s %6s" % ("map", "edgepx", "linepx", "recall", "precis", "F1", "area"))
        for m, s in rows:
            if s is None:
                print("%-16s   (no original)" % m)
            else:
                print("%-16s %7d %7d %6.3f %6.3f %6.3f %6.3f"
                      % (m, s["edge_px"], s["line_px"], s["recall"], s["precision"], s["f1"], s["area_iou"]))
    if args.cmd in ("sheet", "all"):
        picks, stats = pick_classes(args.orig, maps)
        zoom = []
        zdir = os.path.join(os.path.dirname(args.sheet), "zoom")
        os.makedirs(zdir, exist_ok=True)
        for cls, (m, st) in picks:
            ours = os.path.join(args.out, m + ".png")
            if not os.path.exists(ours):
                continue
            ref_path = os.path.join(WORK, "refs", "mp_crash.png")
            a = crop_scale(ours, 200, 3)
            b = crop_scale(ref_path, 200, 3, centre=(740, 300))
            zoom.append(("CLASS %s  %s 3X" % (cls.upper(), m.upper()), a, b))
            png.write(os.path.join(zdir, "%s-3x.png" % m), a)
            png.write(os.path.join(zdir, "ref-3x.png"), b)
        w, h = sheet(args.orig, args.out, refs, args.sheet, maps, zoom)
        print("\nzoom rows: %s" % ", ".join("%s=%s" % (c, m) for c, (m, _) in picks))
        print("sheet %s (%dx%d)" % (args.sheet, w, h))


if __name__ == "__main__":
    main()
