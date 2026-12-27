"""Building blocks. Sizes are given in glTF axes (width X, height Y, depth Z);
in Blender that is (X, Z, Y). Origins sit at the bounding box centre and every
bevel goes inward so the bounding box is exact."""
import random
from math import sin, cos, pi, radians, sqrt

import bmesh
from mathutils import Vector, Matrix

from .common import (Asset, new_bm, rbox, loft, prism, shade, paint_faces, paint_layer, xform, bounds)


def rrect(hw, hh, c, csegs=2, grooves=None, gw=0.024, gd=0.013):
    """CCW rounded rectangle profile with optional V grooves.
    grooves: {'bottom'|'right'|'top'|'left': [t in 0..1, ...]}"""
    grooves = grooves or {}
    pts = []

    def side(p0, p1, inward, key):
        p0 = Vector(p0)
        p1 = Vector(p1)
        inward = Vector(inward)
        pts.append(p0)
        d = p1 - p0
        dn = d.normalized()
        for t in sorted(grooves.get(key, [])):
            c0 = p0 + d * t
            pts.append(c0 - dn * gw / 2)
            pts.append(c0 + inward * gd)
            pts.append(c0 + dn * gw / 2)
        pts.append(p1)

    def arc(cx, cy, a0):
        for k in range(1, csegs):
            a = radians(a0 + 90.0 * k / csegs)
            pts.append(Vector((cx + c * cos(a), cy + c * sin(a))))

    side((-hw + c, -hh), (hw - c, -hh), (0, 1), "bottom")
    arc(hw - c, -hh + c, -90)
    side((hw, -hh + c), (hw, hh - c), (-1, 0), "right")
    arc(hw - c, hh - c, 0)
    side((hw - c, hh), (-hw + c, hh), (0, -1), "top")
    arc(-hw + c, hh - c, 90)
    side((-hw, hh - c), (-hw, -hh + c), (1, 0), "left")
    arc(-hw + c, -hh + c, 180)
    return pts


def _wood(asset_id, size, axis, grooves, bevel=0.028, gw=0.024, gd=0.013):
    """size: glTF (x, y, z). axis: 'x' = grain along glTF X, 'y' = grain along glTF Y (up)."""
    a = Asset(asset_id, weighted=True)
    sx, sy, sz = size
    if axis == "x":
        length, hw, hh = sx, sz / 2, sy / 2          # profile u -> Blender Y, v -> Blender Z
        mk = lambda u, v, t: Vector((t, u, v))
    else:
        length, hw, hh = sy, sx / 2, sz / 2          # profile u -> Blender X, v -> Blender Y
        mk = lambda u, v, t: Vector((u, v, t))
    prof = rrect(hw, hh, bevel, 2, grooves, gw, gd)
    b = bevel
    su, sv = (hw - b) / hw, (hh - b) / hh
    hl = length / 2

    def loop(t, ku, kv):
        return [mk(p.x * ku, p.y * kv, t) for p in prof]

    s1, s2 = 0.66, 0.34
    loops = [loop(-hl, su * s2, sv * s2), loop(-hl, su * s1, sv * s1), loop(-hl, su, sv), loop(-hl + b, 1, 1),
             loop(hl - b, 1, 1), loop(hl, su, sv), loop(hl, su * s1, sv * s1), loop(hl, su * s2, sv * s2)]
    bm = loft(loops, band_mats=[1, 1, 0, 0, 0, 1, 1], cap_mats=(1, 1),
              band_paint=[0.80, None, None, None, None, None, 0.80])
    a.root.add(bm, ["mat_wood_light", "mat_wood_dark"], smooth=40)
    return a


def wood_plank_long():
    return _wood("block_wood_plank_long", (2.4, 0.2, 0.6), "x", {"top": [1 / 3, 2 / 3], "bottom": [1 / 3, 2 / 3]})


def wood_plank_short():
    return _wood("block_wood_plank_short", (1.2, 0.2, 0.6), "x", {"top": [1 / 3, 2 / 3], "bottom": [1 / 3, 2 / 3]})


def wood_post():
    g = {"top": [0.5], "bottom": [0.5], "left": [0.5], "right": [0.5]}
    return _wood("block_wood_post", (0.4, 1.6, 0.4), "y", g)


def wood_post_short():
    g = {"top": [0.5], "bottom": [0.5], "left": [0.5], "right": [0.5]}
    return _wood("block_wood_post_short", (0.4, 0.8, 0.4), "y", g)


def wood_cube():
    g = {"top": [0.5], "bottom": [0.5], "left": [0.5], "right": [0.5]}
    return _wood("block_wood_cube", (0.6, 0.6, 0.6), "y", g, bevel=0.035, gw=0.03, gd=0.016)


# ---------------------------------------------------------------- stone ----
def chip_corners(bm, half, rng, count, dmin=0.07, dmax=0.13, mat=1, skew=(0.5, 1.3)):
    """Knock off corners with planes; the cuts only ever remove material."""
    corners = [(sx, sy, sz) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    rng.shuffle(corners)
    for c in corners[:count]:
        cpos = Vector((c[0] * half[0], c[1] * half[1], c[2] * half[2]))
        nrm = Vector((c[0] * rng.uniform(*skew), c[1] * rng.uniform(*skew), c[2] * rng.uniform(*skew)))
        nrm.normalize()
        depth = rng.uniform(dmin, dmax)
        res = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-6,
                                     plane_co=cpos - nrm * depth, plane_no=nrm, clear_outer=True, clear_inner=False)
        edges = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
        before = set(bm.faces)
        bmesh.ops.holes_fill(bm, edges=edges, sides=0)
        for f in bm.faces:
            if f not in before:
                f.material_index = mat
    bm.normal_update()


def _stone(asset_id, size, seed, chips, bevel=0.04):
    a = Asset(asset_id, weighted=True)
    rng = random.Random(seed)
    sb = (size[0], size[2], size[1])
    bm = rbox(sb, bevel, 2)
    chip_corners(bm, (sb[0] / 2, sb[1] / 2, sb[2] / 2), rng, chips)
    a.root.add(bm, ["mat_stone", "mat_stone_dark"], smooth=38)
    return a


def stone_block():
    return _stone("block_stone_block", (1.2, 0.6, 0.6), 11, 3)


def stone_cube():
    return _stone("block_stone_cube", (0.6, 0.6, 0.6), 29, 3)


def stone_slab():
    return _stone("block_stone_slab", (2.4, 0.3, 0.6), 37, 3, bevel=0.035)


def stone_pillar():
    a = Asset("block_stone_pillar", weighted=True)
    rng = random.Random(51)
    hw = 0.25
    hh = 0.8
    prof = rrect(hw, hw, 0.04, 2)
    b = 0.03
    ks = (hw - 0.035) / hw
    kb = (hw - b) / hw
    levels = [(-hh, kb), (-hh + b, 1), (-hh + 0.20, 1), (-hh + 0.235, ks), (hh - 0.235, ks), (hh - 0.20, 1),
              (hh - b, 1), (hh, kb)]
    loops = [[Vector((p.x * k, p.y * k, z)) for p in prof] for z, k in levels]
    bm = loft(loops)
    chip_corners(bm, (hw, hw, hh), rng, 3, 0.05, 0.08, skew=(0.85, 1.15))
    a.root.add(bm, ["mat_stone", "mat_stone_dark"], smooth=38)
    return a


# ---------------------------------------------------------------- glass ----
def _glass(asset_id, size, frame, faces_axes):
    """faces_axes: Blender axes (0, 1, 2) whose two faces get a recessed pane."""
    a = Asset(asset_id, weighted=True)
    sb = (size[0], size[2], size[1])
    bm = rbox(sb, 0.02, 1)
    recess = 0.012
    shine_parts = []
    targets = []
    for f in bm.faces:
        if len(f.verts) != 4:
            continue
        n = f.normal
        for ax in faces_axes:
            if abs(abs(n[ax]) - 1.0) < 1e-4:
                targets.append(f)
    for f in targets:
        n = f.normal.copy()
        bmesh.ops.inset_individual(bm, faces=[f], thickness=frame, depth=0.0, use_even_offset=True)
        r2 = bmesh.ops.inset_individual(bm, faces=[f], thickness=0.018, depth=-recess, use_even_offset=True)
        for rf in r2["faces"]:
            rf.material_index = 1
        # diagonal glint streaks floating just above the pane (still inside the box)
        c = f.calc_center_median()
        up = Vector((0, 0, 1)) if abs(n.z) < 0.5 else Vector((0, 1, 0))
        right = up.cross(n).normalized()
        ext_r = max(abs((v.co - c).dot(right)) for v in f.verts)
        ext_u = max(abs((v.co - c).dot(up)) for v in f.verts)
        for quad in ([(-0.80, 0.25), (-0.52, 0.25), (-0.12, 0.80), (-0.40, 0.80)],
                     [(-0.40, 0.25), (-0.30, 0.25), (0.10, 0.80), (0.00, 0.80)]):
            sb_ = new_bm()
            vs = [sb_.verts.new(c + right * (q[0] * ext_r) + up * (q[1] * ext_u) + n * 0.004) for q in quad]
            fc = sb_.faces.new(vs)
            sb_.normal_update()
            if fc.normal.dot(n) < 0:
                fc.normal_flip()
            shine_parts.append(sb_)
    bm.normal_update()
    a.root.add(bm, ["mat_glass", "mat_glass_edge"], smooth=38)
    for sp in shine_parts:
        a.root.add(sp, "mat_glass_shine", smooth="flat")
    return a


def glass_panel():
    return _glass("block_glass_panel", (1.2, 1.6, 0.15), 0.07, (1,))


def glass_cube():
    return _glass("block_glass_cube", (0.6, 0.6, 0.6), 0.055, (0, 1, 2))


# ----------------------------------------------------------------- roof ----
def wood_roof():
    a = Asset("block_wood_roof", weighted=True)
    hw, hh, hd = 1.2, 0.4, 0.3
    eave = 0.06
    flat = 0.035
    rows = 4
    step = 0.03

    def slope(sign):
        p0 = Vector((sign * hw, -hh + eave))
        p1 = Vector((sign * flat, hh))
        d = p1 - p0
        nrm = Vector((d.y, -d.x)).normalized()       # outward for sign = +1
        if nrm.x * sign < 0:
            nrm = -nrm
        pts = [p0]
        for i in range(1, rows):
            pi_ = p0 + d * (i / rows)
            pts.append(pi_ - nrm * step)
            pts.append(pi_)
        pts.append(p1)
        return pts

    right = slope(1)
    left = slope(-1)
    prof = [Vector((-hw, -hh)), Vector((hw, -hh))] + right + list(reversed(left))
    cen = Vector((0.0, -hh + 0.8 / 3))
    b = 0.025
    ins = [cen + (p - cen) * 0.93 for p in prof]
    loops = [[Vector((p.x, y, p.y)) for p in pr] for y, pr in ((-hd, ins), (-hd + b, prof), (hd - b, prof), (hd, ins))]
    bm = loft(loops, band_mats=[0, 0, 0], cap_mats=(1, 1))
    # material and paint per face: shingle rows on the slopes
    shingle, under = [], []
    for f in bm.faces:
        n = f.normal
        if abs(n.y) > 0.9:
            continue
        if n.z > 0.2 and abs(n.x) > 0.2:
            f.material_index = 2
            row = int((f.calc_center_median().z + hh) / (2 * hh) * rows)
            if row % 2 == 1:
                shingle.append(f)
        elif n.z < -0.2 and abs(n.x) > 0.2:
            f.material_index = 2
            under.append(f)
        elif n.z > 0.9:
            f.material_index = 2
    paint_faces(bm, shingle, 0.86)
    paint_faces(bm, under, 0.62)
    a.root.add(bm, ["mat_wood_light", "mat_wood_dark", "mat_roof_red"], smooth=38)
    return a


# ------------------------------------------------------------------ TNT ----
def _letter_T(w, h, t):
    return [(-w / 2, h / 2), (-w / 2, h / 2 - t), (-t / 2, h / 2 - t), (-t / 2, -h / 2), (t / 2, -h / 2),
            (t / 2, h / 2 - t), (w / 2, h / 2 - t), (w / 2, h / 2)]


def _letter_N(w, h, t, dk):
    return [(-w / 2, -h / 2), (-w / 2 + t, -h / 2), (-w / 2 + t, h / 2 - dk), (w / 2 - t, -h / 2), (w / 2, -h / 2),
            (w / 2, h / 2), (w / 2 - t, h / 2), (w / 2 - t, -h / 2 + dk), (-w / 2 + t, h / 2), (-w / 2, h / 2)]


def tnt_crate():
    a = Asset("block_tnt_crate", weighted=True)
    H = 0.3
    band = 0.105            # height of the dark bands
    rec = 0.016             # how far the red middle sits inside the box
    c = 0.03
    prof = rrect(H, H, c, 1)          # 8 points
    b = 0.025
    kb = (H - b) / H
    # two dark bands (top and bottom), each a closed chamfered slab
    for sgn in (-1, 1):
        z_out, z_in = sgn * H, sgn * (H - band)
        levels = [(z_in, 1.0), (z_out - sgn * b, 1.0), (z_out, kb)]
        loops = [[Vector((p.x * k, p.y * k, z)) for p in prof] for z, k in levels]
        a.root.add(loft(loops), "mat_tnt_dark", smooth=38)
    # recessed red middle
    hm = H - rec
    mid = prism([(-hm, -hm), (hm, -hm), (hm, hm), (-hm, hm)], -(H - band), H - band, 0, 0)
    for f in [f for f in mid.faces if abs(f.normal.z) > 0.5]:
        bmesh.ops.delete(mid, geom=[f], context="FACES")
    a.root.add(mid, "mat_tnt_red", smooth=38)
    # raised lettering on the four sides
    lw, lh, lt = 0.135, 0.25, 0.048
    gap = 0.028
    top = rec - 0.002
    polys = []
    for dx, poly in ((-(lw + gap), _letter_T(lw, lh, lt)), (0.0, _letter_N(lw, lh, lt, 0.10)),
                     (lw + gap, _letter_T(lw, lh, lt))):
        polys.append([(x + dx, y) for x, y in poly])
    for k in range(4):
        for poly in polys:
            # prism wants CCW seen from +Z; letter outlines above are CW for T, CCW for N -> fix by area sign
            area = sum(poly[i][0] * poly[(i + 1) % len(poly)][1] - poly[(i + 1) % len(poly)][0] * poly[i][1]
                       for i in range(len(poly)))
            pl = poly if area > 0 else list(reversed(poly))
            lbm = prism(pl, 0.0, top)
            # local (x right, y up, z out) -> side k of the crate
            m = Matrix.Rotation(radians(90 * k), 4, "Z") @ Matrix.Translation((0, -hm, 0)) \
                @ Matrix.Rotation(radians(90), 4, "X")
            lbm.transform(m)
            lbm.normal_update()
            a.root.add(lbm, "mat_tnt_text", smooth=38)
    return a


GENERATORS = [wood_plank_long, wood_plank_short, wood_post, wood_post_short, wood_cube, stone_block, stone_cube,
              stone_slab, stone_pillar, glass_panel, glass_cube, wood_roof, tnt_crate]
