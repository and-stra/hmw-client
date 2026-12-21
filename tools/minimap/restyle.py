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
DOT_DROP = 14          # the dot grid is this much darker than its fill
DOT_STEP = 5           # dot grid pitch
WALL = 235             # thin light grey line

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


def restyle(img):
    w, h = img.w, img.h
    inside, level, wall = classify(img)
    tex = soft_texture(w, h)
    out = bytearray(w * h * 4)
    for y in range(h):
        for x in range(w):
            i = y * w + x
            if not inside[i]:
                c = OUTSIDE
            elif wall[i]:
                c = (WALL, WALL, WALL)
            elif level[i]:
                v = level[i] - DOT_DROP if (x % DOT_STEP == 0 and y % DOT_STEP == 0) else level[i]
                c = (v, v, v)
            else:
                g = tex[i]
                c = (g, g, g)
            o = i * 4
            out[o] = c[0]
            out[o + 1] = c[1]
            out[o + 2] = c[2]
            out[o + 3] = 255
    return png.PNG(w, h, out), dict(inside=inside, level=level, wall=wall)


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


def sheet(orig, out, refs, dst, maps):
    """Contact sheet: per map the original next to the restyled image, then the MWR refs."""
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
    w = cols * (cell * 2 + pad) + pad
    h = rows * (cell + label + pad) + pad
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
        w, h = sheet(args.orig, args.out, refs, args.sheet, maps)
        print("\nsheet %s (%dx%d)" % (args.sheet, w, h))


if __name__ == "__main__":
    main()
