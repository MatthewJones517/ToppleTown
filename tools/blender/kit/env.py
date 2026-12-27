"""Environment props. Ground props have their origin at ground level in the
centre of the base (Blender Z = 0)."""
import random
from math import sin, cos, pi, radians, sqrt, atan2, exp

import bmesh
from mathutils import Vector, Matrix, noise

from .common import (Asset, new_bm, lathe, tube, icosphere, rbox, loft, prism, displace, squash_below, clip_below,
                     cull_interior, paint_faces, paint_layer, xform, bounds, shade, shade_flat, floor_clamp)
from .blocks import rrect


def paint_by(bm, fn):
    lay = paint_layer(bm)
    for f in bm.faces:
        for l in f.loops:
            c = fn(l.vert.co, f)
            if isinstance(c, (int, float)):
                c = (c, c, c)
            l[lay] = (c[0], c[1], c[2], 1.0)


def blob(r, loc, scale=(1, 1, 1), level=2, seed=0.0, amp=0.07, freq=1.3):
    bm = icosphere(r, level, scale=scale)
    displace(bm, r * amp, freq / r, seed=seed, center=(0, 0, 0))
    xform(bm, loc=loc)
    return bm


def fit_height(parts, height):
    top = max(bounds(p[0])[1].z for p in parts)
    k = height / top
    for p in parts:
        xform(p[0], scale=(k, k, k))


def add_all(node, parts, ground=True):
    for p in parts:
        if ground:
            floor_clamp(p[0])
        node.add(p[0], p[1], smooth=p[2] if len(p) > 2 else 60)


def recenter(parts):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for p in parts:
        l, h = bounds(p[0])
        for k in range(3):
            lo[k] = min(lo[k], l[k])
            hi[k] = max(hi[k], h[k])
    c = (lo + hi) / 2
    for p in parts:
        xform(p[0], loc=-c)


# ---------------------------------------------------------------- trees ----
def tree_round():
    a = Asset("tree_round")
    a.ao_ground, a.ao_dist, a.sky, a.ao_strength = 0.0, 1.3, 0.40, 0.7
    trunk = lathe([(0.66, 0.0), (0.50, 0.22), (0.42, 0.75), (0.38, 1.45), (0.41, 2.05), (0.30, 2.7)], 10,
                  cap_bottom=False)
    for v in trunk.verts:
        v.co.x += 0.07 * sin(v.co.z * 1.4)
    displace(trunk, 0.03, 1.5, seed=1.0, radial=False)
    for v in trunk.verts:
        v.co.z = max(0.0, v.co.z)
    a.root.add(trunk, "mat_trunk", smooth=60)
    blobs = [blob(1.75, (0.05, 0.0, 3.28), (1.05, 1.0, 0.92), 3, 1.0),
             blob(1.12, (-1.22, 0.15, 2.72), (1.0, 1.0, 0.9), 2, 2.0),
             blob(1.05, (1.18, -0.2, 2.86), (1.0, 1.0, 0.9), 2, 3.0)]
    hl = blob(0.92, (-0.45, -0.55, 4.02), (1.0, 1.0, 0.85), 2, 4.0)
    cull_interior(blobs + [hl])
    for b in blobs:
        a.root.add(b, "mat_leaf", smooth=70)
    a.root.add(hl, "mat_leaf_light", smooth=70)
    return a


def tree_tall():
    a = Asset("tree_tall")
    a.ao_ground, a.ao_dist, a.sky, a.ao_strength = 0.0, 1.2, 0.45, 0.7
    trunk = lathe([(0.56, 0.0), (0.42, 0.25), (0.36, 1.0), (0.30, 2.0)], 10, cap_bottom=False)
    a.root.add(trunk, "mat_trunk", smooth=60)
    tiers = [(1.45, 3.0, 1.80), (3.25, 2.6, 1.42), (4.95, 2.55, 1.02)]
    parts = []
    for k, (z0, h, R) in enumerate(tiers):
        prof = [(R * 0.45, z0), (R * 0.93, z0 + 0.06 * h), (R, z0 + 0.15 * h), (R * 0.88, z0 + 0.30 * h),
                (R * 0.58, z0 + 0.60 * h), (R * 0.24, z0 + 0.88 * h), (0.0, z0 + h)]
        t = lathe(prof, 14, rfunc=lambda ang, z, r, k=k: r * (1 + 0.05 * sin(3 * ang + k * 1.7)))
        xform(t, loc=(0.05 * sin(k * 2.0), 0.05 * cos(k * 2.0), 0))
        parts.append(t)
    cull_interior(parts)
    for k, t in enumerate(parts):
        a.root.add(t, "mat_leaf_dark", smooth=60)
    return a


def tree_blossom():
    a = Asset("tree_blossom")
    a.ao_ground, a.ao_dist, a.sky, a.ao_strength = 0.0, 1.0, 0.40, 0.7
    path = [(0, 0, -0.05), (0.03, 0, 0.22), (0.10, 0, 0.7), (-0.08, 0, 1.3), (0.04, 0, 1.9), (0.08, 0, 2.3)]
    a.root.add(floor_clamp(tube(path, [0.46, 0.33, 0.27, 0.23, 0.21, 0.16], segs=9, cap_start=False)), "mat_trunk",
               smooth=60)
    a.root.add(tube([(-0.04, 0, 1.25), (-0.45, 0.05, 1.7), (-0.85, 0.1, 2.1)], [0.15, 0.12, 0.09], segs=7),
               "mat_trunk", smooth=60)
    a.root.add(tube([(0.0, 0, 1.55), (0.5, -0.05, 1.95), (0.9, -0.1, 2.3)], [0.14, 0.11, 0.08], segs=7),
               "mat_trunk", smooth=60)
    blobs = [blob(1.18, (0.1, 0.0, 2.80), (1.0, 1.0, 0.92), 3, 5.0),
             blob(0.86, (-0.98, 0.1, 2.38), (1.0, 1.0, 0.9), 2, 6.0),
             blob(0.80, (1.02, -0.1, 2.52), (1.0, 1.0, 0.9), 2, 7.0)]
    hl = blob(0.62, (-0.28, -0.42, 3.42), (1.0, 1.0, 0.9), 2, 8.0)
    cull_interior(blobs + [hl])
    for b in blobs:
        a.root.add(b, "mat_blossom", smooth=70)
    a.root.add(hl, "mat_blossom_light", smooth=70)
    return a


# --------------------------------------------------------------- bushes ----
def _bush(asset_id, specs, mat, accent_mat, dots, dot_mat, seed):
    a = Asset(asset_id)
    a.ao_ground, a.ao_dist, a.sky, a.ao_strength = 0.0, 0.5, 0.40, 0.7
    blobs = [blob(r, loc, sc, 2, seed + i) for i, (r, loc, sc) in enumerate(specs)]
    cull_interior(blobs)
    for i, b in enumerate(blobs):
        clip_below(b, 0.0)
        a.root.add(b, accent_mat if i == len(blobs) - 1 else mat, smooth=70)
    rng = random.Random(seed)
    r0, c0, s0 = specs[0]
    for (th, ph) in dots:
        d = Vector((cos(radians(ph)) * cos(radians(th)), cos(radians(ph)) * sin(radians(th)), sin(radians(ph))))
        p = Vector(c0) + Vector((d.x * r0 * s0[0], d.y * r0 * s0[1], d.z * r0 * s0[2])) * 1.0
        a.root.add(icosphere(0.055, 0, loc=p), dot_mat, smooth=80)
    return a


def bush_a():
    specs = [(0.62, (0.0, 0.0, 0.52), (1.0, 1.0, 0.95)), (0.44, (-0.55, 0.10, 0.33), (1, 1, 0.9)),
             (0.42, (0.52, -0.08, 0.32), (1, 1, 0.9)), (0.36, (0.08, -0.42, 0.28), (1, 1, 0.9))]
    dots = [(250, 35), (285, 10), (220, 5), (310, 40), (200, 50), (270, 62)]
    return _bush("bush_a", specs, "mat_leaf", "mat_leaf_light", dots, "mat_berry", 20.0)


def bush_b():
    specs = [(0.72, (0.1, 0.0, 0.62), (1.1, 1.0, 1.0)), (0.55, (-0.72, 0.05, 0.40), (1, 1, 0.9)),
             (0.50, (0.85, 0.0, 0.36), (1, 1, 0.9)), (0.42, (-0.2, -0.5, 0.33), (1, 1, 0.9)),
             (0.40, (0.42, -0.42, 0.78), (1, 1, 0.9))]
    dots = [(240, 30), (300, 12), (215, 55), (265, 5)]
    return _bush("bush_b", specs, "mat_leaf_dark", "mat_leaf", dots, "mat_petal_white", 30.0)


# ---------------------------------------------------------- small stuff ----
def grass_tuft():
    a = Asset("grass_tuft")
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 0.12, 0.5
    rng = random.Random(5)
    parts = []
    n = 13
    for i in range(n):
        ang = 2 * pi * i / n + rng.uniform(-0.2, 0.2)
        rad = 0.02 + 0.075 * (i % 3) / 2
        o = Vector((rad * cos(ang), rad * sin(ang), 0.0))
        h = 0.35 if i == 0 else rng.uniform(0.17, 0.32)
        lean = Vector((cos(ang), sin(ang), 0)) * rng.uniform(0.03, 0.12)
        w = rng.uniform(0.022, 0.032)
        b = tube([o, o + lean * 0.35 + Vector((0, 0, h * 0.55)), o + lean + Vector((0, 0, h))], [w, w * 0.72, 0.0],
                 segs=3, cap_start=False)
        paint_by(b, lambda co, f, h=h: 0.72 + 0.28 * min(1.0, co.z / (h * 0.6)))
        parts.append((b, "mat_grass", 80))
    fit_height(parts, 0.35)
    add_all(a.root, parts)
    return a


def _stem(pts, r=0.013):
    return (tube(pts, r, segs=5, cap_start=False), "mat_stem", 70)


def flower_a():
    """Daisy."""
    a = Asset("flower_a")
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 0.08, 0.5
    parts = [_stem([(0, 0, 0), (0.012, 0, 0.14), (-0.008, -0.01, 0.30)])]
    for sx, z in ((1, 0.07), (-1, 0.12)):
        leaf = icosphere(1.0, 0, scale=(0.07, 0.028, 0.012))
        xform(leaf, loc=(sx * 0.06, 0, z + 0.03), rot=(0, -sx * 35, sx * 15))
        parts.append((leaf, "mat_stem", 70))
    hm = Matrix.Translation((-0.008, -0.02, 0.325)) @ Matrix.Rotation(radians(52), 4, "X")
    c = icosphere(0.042, 1, scale=(1, 1, 0.6))
    c.transform(hm)
    parts.append((c, "mat_flower_center", 70))
    for i in range(8):
        p = icosphere(1.0, 0, scale=(0.048, 0.024, 0.008))
        xform(p, loc=(0.072, 0, 0.0))
        xform(p, rot=(0, 0, 45 * i))
        p.transform(hm)
        parts.append((p, "mat_petal_white", 70))
    fit_height(parts, 0.40)
    add_all(a.root, parts)
    return a


def flower_b():
    """Tulip."""
    a = Asset("flower_b")
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 0.08, 0.5
    parts = [_stem([(0, 0, 0), (-0.01, 0, 0.14), (0.006, 0, 0.29)])]
    for sx in (1, -1):
        leaf = icosphere(1.0, 0, scale=(0.03, 0.012, 0.12))
        xform(leaf, loc=(sx * 0.045, 0.0, 0.11), rot=(0, sx * 24, sx * 20))
        parts.append((leaf, "mat_stem", 70))
    cup = lathe([(0.0, 0.0), (0.036, 0.008), (0.058, 0.05), (0.052, 0.092), (0.038, 0.122), (0.027, 0.112),
                 (0.0, 0.07)], 9)
    for v in cup.verts:
        if v.co.z > 0.1:
            v.co.z += 0.014 * cos(3 * atan2(v.co.y, v.co.x))
    xform(cup, loc=(0.006, 0, 0.28), rot=(8, 6, 0))
    parts.append((cup, "mat_petal_red", 60))
    parts.append((icosphere(0.02, 0, loc=(0.008, -0.004, 0.355)), "mat_flower_center", 80))
    fit_height(parts, 0.40)
    add_all(a.root, parts)
    return a


def mushroom():
    a = Asset("mushroom")
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 0.15, 0.6
    parts = []
    stem = lathe([(0.095, 0.0), (0.082, 0.05), (0.066, 0.17), (0.07, 0.27)], 10)
    parts.append((stem, "mat_mushroom_stem", 60))
    cap_prof = [(0.06, 0.262), (0.275, 0.232), (0.302, 0.262), (0.286, 0.335), (0.225, 0.42), (0.125, 0.478),
                (0.0, 0.5)]
    cap = lathe(cap_prof, 14, cap_bottom=False)
    for f in cap.faces:
        f.material_index = 1 if f.calc_center_median().z < 0.25 else 0
    parts.append((cap, ["mat_mushroom_cap", "mat_mushroom_stem"], 50))

    def cap_point(rad):
        top = cap_prof[2:]
        for (r1, z1), (r0, z0) in zip(top, top[1:]):
            if r0 <= rad <= r1:
                t = (rad - r0) / (r1 - r0)
                z = z0 + (z1 - z0) * t
                nrm = Vector((z0 - z1, 0, r1 - r0)).normalized()
                return z, nrm
        return 0.5, Vector((0, 0, 1))

    for ang, rad, size in ((265, 0.22, 0.05), (310, 0.14, 0.04), (215, 0.15, 0.036), (350, 0.24, 0.042),
                           (165, 0.25, 0.045), (95, 0.20, 0.05), (40, 0.12, 0.034), (275, 0.05, 0.03),
                           (130, 0.10, 0.03)):
        z, n2 = cap_point(rad)
        ca, sa = cos(radians(ang)), sin(radians(ang))
        nrm = Vector((n2.x * ca, n2.x * sa, n2.z))
        d = icosphere(size, 1, scale=(1, 1, 0.42))
        d.transform(Matrix.Translation(Vector((rad * ca, rad * sa, z)) + nrm * 0.002)
                    @ Vector((0, 0, 1)).rotation_difference(nrm).to_matrix().to_4x4())
        parts.append((d, "mat_mushroom_dot", 70))
    fit_height(parts, 0.50)
    add_all(a.root, parts)
    return a


def _boulder(asset_id, radius, scale, seed, facets, sink):
    a = Asset(asset_id)
    a.ao_ground, a.ao_dist, a.sky, a.ao_strength = 0.0, radius * 0.5, 0.35, 0.65
    rng = random.Random(seed)
    bm = icosphere(radius, 2)
    displace(bm, radius * 0.13, 1.1 / radius, seed=seed, center=(0, 0, 0))
    dirs = []
    while len(dirs) < facets:
        d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.3, 1)))
        if 0.2 < d.length < 1 and all(d.normalized().dot(o) < 0.4 for o in dirs):
            dirs.append(d.normalized())
    for d in dirs:
        dist = radius * rng.uniform(0.80, 0.9)
        for v in bm.verts:
            s = v.co.dot(d)
            if s > dist:
                v.co -= d * (s - dist)
    xform(bm, scale=scale)
    xform(bm, loc=(0, 0, radius * scale[2] * (1.0 - sink)))
    clip_below(bm, 0.0)
    lo, hi = bounds(bm)
    xform(bm, loc=(-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, 0))
    top = max(v.co.z for v in bm.verts)
    for f in bm.faces:
        if f.normal.z > 0.55 and f.calc_center_median().z > top * 0.5:
            f.material_index = 1
    a.root.add(bm, ["mat_rock", "mat_moss"], smooth=28)
    return a


def boulder_a():
    return _boulder("boulder_a", 1.0, (1.0, 0.85, 0.72), 41.0, 6, 0.28)


def boulder_b():
    return _boulder("boulder_b", 0.68, (1.0, 0.9, 0.85), 57.0, 5, 0.22)


def fence_segment():
    a = Asset("fence_segment", weighted=False)
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 0.25, 0.6
    prof = rrect(0.07, 0.07, 0.018, 1)
    levels = [(0.0, 1.0), (0.80, 1.0), (0.86, 0.80), (0.90, 0.42)]
    post = loft([[Vector((p.x * k - 1.0, p.y * k, z)) for p in prof] for z, k in levels], cap_start=False)
    a.root.add(post, "mat_wood_dark", smooth=40)
    for z, ph in ((0.63, 0.0), (0.33, 1.7)):
        pts = []
        for i in range(6):
            t = i / 5
            env = sin(pi * t)
            pts.append((-1.0 + 2.0 * t, 0.012 * env * sin(ph + 5 * t), z - 0.025 * env + 0.012 * env * sin(ph * 2 + 7 * t)))
        rail = tube(pts, [0.052, 0.056, 0.05, 0.055, 0.05, 0.052], segs=6, cap_start=False, cap_end=False,
                    squash=0.72, ref=(0, 0, 1))
        for v in rail.verts:
            v.co.x = max(-1.0, min(1.0, v.co.x))
        a.root.add(rail, "mat_wood_light", smooth=50)
        a.root.add(icosphere(0.02, 0, scale=(1, 0.6, 1), loc=(-1.0, -0.072, z)), "mat_metal", smooth=80)
    a.notes.append("post only at -X end (centred on x=-1.0); rails end exactly at x=+1.0 inside the next post")
    return a


def signpost():
    a = Asset("signpost")
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 0.25, 0.6
    post = tube([(0, 0, 0), (0.012, 0, 0.8), (0.0, 0, 1.56), (0.0, 0, 1.6)], [0.075, 0.066, 0.06, 0.035], segs=8,
                cap_start=False)
    a.root.add(post, "mat_wood_dark", smooth=50)
    poly = [(-0.42, -0.16), (0.24, -0.16), (0.47, 0.0), (0.24, 0.16), (-0.42, 0.16)]
    board = prism(poly, 0.0, 0.055, bottom=True)
    lay = [f for f in board.faces]
    m = Matrix.Translation((0.0, -0.062, 1.20)) @ Matrix.Rotation(radians(-4), 4, "Y") \
        @ Matrix.Rotation(radians(90), 4, "X")
    board.transform(m)
    board.normal_update()
    a.root.add(board, "mat_wood_light", smooth=30)
    for x in (-0.05, 0.05):
        a.root.add(icosphere(0.018, 0, scale=(1, 0.6, 1), loc=(x, -0.12, 1.20 + x * 0.6)), "mat_metal", smooth=80)
    return a


# --------------------------------------------------------------- clouds ----
def _cloud(asset_id, specs, floor, seed):
    a = Asset(asset_id)
    a.ao_dist, a.sky, a.ao_strength = 1.6, 0.55, 0.55
    blobs = []
    for i, (x, y, z, r) in enumerate(specs):
        b = blob(r, (x, y, z), (1.0, 0.8, 0.9), 2, seed + i, amp=0.05)
        squash_below(b, floor, 0.18)
        blobs.append(b)
    cull_interior(blobs)
    parts = [(b, "mat_cloud", 75) for b in blobs]
    recenter(parts)
    add_all(a.root, parts, ground=False)
    return a


def cloud_a():
    return _cloud("cloud_a", [(-2.3, 0, -0.25, 1.25), (-0.6, 0.15, 0.55, 1.95), (1.35, -0.1, 0.15, 1.6),
                              (2.65, 0.05, -0.35, 1.0)], -0.85, 60.0)


def cloud_b():
    return _cloud("cloud_b", [(-3.9, 0, -0.3, 1.2), (-2.3, 0.1, 0.35, 1.8), (-0.2, -0.1, 0.9, 2.3),
                              (2.0, 0.1, 0.3, 1.9), (3.9, 0, -0.35, 1.15)], -0.95, 70.0)


def cloud_c():
    return _cloud("cloud_c", [(-4.7, 0, -0.4, 1.1), (-3.3, 0.1, 0.2, 1.7), (-1.3, -0.1, 0.75, 2.2),
                              (0.9, 0.1, 0.3, 1.8), (2.8, -0.05, 0.85, 2.1), (4.55, 0, -0.3, 1.25)], -1.0, 80.0)


# ---------------------------------------------------- hills and mountain ----
def _hill(asset_id, ax, by, height_fn, seed, rings=9, segs=32):
    a = Asset(asset_id)
    a.ao_ground, a.ao_dist, a.ao_strength = 0.0, 3.0, 0.5
    bm = new_bm()
    off = Vector((seed, seed * 0.5, 0))

    def pt(rho, ang):
        wob = 1.0 + 0.07 * sin(3 * ang + seed) + 0.04 * sin(5 * ang + seed * 2)
        x, y = ax * rho * cos(ang) * wob, by * rho * sin(ang) * wob
        z = height_fn(x, y, rho)
        if rho < 0.999:
            z += 0.35 * noise.noise(Vector((x * 0.12, y * 0.12, 0)) + off) * (1 - rho)
        return Vector((x, y, max(z, 0.0) if rho < 0.999 else 0.0))

    top = bm.verts.new(pt(0.0, 0.0))
    rr = [[bm.verts.new(pt((k / rings) ** 0.9, 2 * pi * i / segs)) for i in range(segs)] for k in range(1, rings + 1)]
    for i in range(segs):
        j = (i + 1) % segs
        bm.faces.new((top, rr[0][i], rr[0][j]))
        for k in range(rings - 1):
            bm.faces.new((rr[k][i], rr[k + 1][i], rr[k + 1][j], rr[k][j]))
    lo, hi = bounds(bm)
    xform(bm, loc=(-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, 0))
    zmax = max(v.co.z for v in bm.verts)
    paint_by(bm, lambda co, f: 0.80 + 0.20 * min(1.0, co.z / (zmax * 0.75)))
    a.root.add(bm, "mat_hill", smooth=80)
    a.notes.append("open bottom")
    return a


def hill_a():
    return _hill("hill_a", 20.0, 12.0, lambda x, y, rho: 8.4 * cos(pi * rho / 2) ** 1.4, 1.0)


def hill_b():
    def hf(x, y, rho):
        base = 6.6 * cos(pi * rho / 2) ** 1.25
        hump = 3.4 * exp(-(((x - 8.5) ** 2) / 26.0 + (y ** 2) / 18.0)) * (1 - rho ** 2)
        dip = -1.6 * exp(-(((x + 1.0) ** 2) / 20.0 + (y ** 2) / 30.0)) * (1 - rho ** 2)
        return base + hump + dip
    return _hill("hill_b", 21.0, 11.0, hf, 2.0)


def _peak(cx, cy, R, H, segs, seed, snow_from, yscale=0.62):
    """Faceted cone with ridges. Returns bmesh with material 0 rock, 1 snow."""
    bm = new_bm()
    rng = random.Random(seed)
    ts = [0.0, 0.22, 0.45, 0.62, 0.76, 0.88]
    jag = [rng.uniform(-1, 1) for _ in range(segs)]
    rings = []
    for k, t in enumerate(ts):
        ring = []
        for i in range(segs):
            ang = 2 * pi * i / segs
            r = R * (1.0 - t ** (1 / 1.7))
            r *= 1.0 + (0.16 * jag[i] + 0.07 * rng.uniform(-1, 1)) * (0.4 + 0.6 * (1 - t))
            z = H * t
            if k == 0:
                z = 0.0
            elif snow_from is not None and k == snow_from:
                z += H * 0.035 * (1 if i % 2 == 0 else -1)
            else:
                z += H * 0.02 * rng.uniform(-1, 1)
            ring.append(bm.verts.new((cx + r * cos(ang), cy + r * sin(ang) * yscale, z)))
        rings.append(ring)
    top = bm.verts.new((cx + R * 0.02, cy, H))
    for k in range(len(ts) - 1):
        for i in range(segs):
            j = (i + 1) % segs
            f = bm.faces.new((rings[k][i], rings[k][j], rings[k + 1][j], rings[k + 1][i]))
            if snow_from is not None and k >= snow_from:
                f.material_index = 1
    for i in range(segs):
        j = (i + 1) % segs
        f = bm.faces.new((rings[-1][i], rings[-1][j], top))
        if snow_from is not None:
            f.material_index = 1
    bm.normal_update()
    return bm


def mountain_far():
    a = Asset("mountain_far")
    a.ao_ground, a.ao_dist, a.ao_strength, a.sky = 0.0, 6.0, 0.5, 0.2
    peaks = [_peak(1.5, 0.0, 23.0, 35.0, 16, 3, 3), _peak(-16.5, 2.0, 15.0, 22.5, 14, 5, 4),
             _peak(17.5, 1.5, 14.0, 18.0, 12, 9, None)]
    cull_interior(peaks)
    lo = min(bounds(p)[0].x for p in peaks)
    hi = max(bounds(p)[1].x for p in peaks)
    k = 60.0 / (hi - lo)
    cen = (lo + hi) / 2
    for p in peaks:
        xform(p, loc=(-cen, 0, 0))
        xform(p, scale=(k, k, 1.0))
        a.root.add(p, ["mat_mountain", "mat_snow"], smooth="flat")
    a.notes.append("open bottom, flat shaded facets")
    return a


# ------------------------------------------------------------- windmill ----
def windmill():
    a = Asset("windmill")
    a.ao_ground, a.ao_dist, a.sky, a.ao_strength = 0.0, 1.4, 0.25, 0.65
    root = a.root
    ph = radians(22.5)
    cosf = cos(radians(22.5))
    root.add(lathe([(1.78, 0.0), (1.78, 0.22), (1.64, 0.92), (1.52, 1.0)], 8, cap_bottom=False, cap_top=False,
                   phase=ph), "mat_stone", smooth=30)

    def tr(z):
        return 1.5 - 0.48 * (z - 1.0) / 4.5

    root.add(lathe([(tr(1.0), 1.0), (tr(2.5), 2.5), (tr(4.0), 4.0), (tr(5.5), 5.5)], 8, cap_bottom=False,
                   cap_top=False, phase=ph), "mat_plaster", smooth=30)
    root.add(lathe([(1.0, 5.45), (1.17, 5.5), (1.17, 5.68), (1.0, 5.72)], 8, cap_bottom=False, cap_top=False,
                   phase=ph), "mat_wood_dark", smooth=30)
    root.add(lathe([(1.36, 5.62), (1.30, 5.74), (0.80, 6.55), (0.0, 7.25)], 8, phase=ph), "mat_roof_red", smooth=30)
    root.add(icosphere(0.14, 1, loc=(0, 0, 7.3)), "mat_gold", smooth=80)
    # door, windows
    door = rbox((0.78, 0.24, 1.32), 0.04, 1)
    xform(door, loc=(0, -1.56, 0.66))
    root.add(door, "mat_wood_dark", smooth=40)
    root.add(icosphere(0.045, 0, loc=(0.24, -1.69, 0.66)), "mat_gold", smooth=80)
    for z, deg, w in ((3.05, 270, 0.44), (4.15, 315, 0.36), (2.4, 225, 0.36)):
        ap = tr(z) * cosf
        m = Matrix.Rotation(radians(deg + 90), 4, "Z")
        win = rbox((w, 0.2, w * 1.25), 0.03, 1)
        xform(win, loc=(0, -ap, z))
        win.transform(m)
        win.normal_update()
        root.add(win, "mat_window", smooth=40)
        sill = rbox((w + 0.14, 0.3, 0.08), 0.0, 1)
        xform(sill, loc=(0, -ap - 0.02, z - w * 0.66))
        sill.transform(m)
        sill.normal_update()
        root.add(sill, "mat_wood_dark", smooth=40)
    # rotor
    hub = Vector((0.0, -1.42, 5.92))
    rotor = a.node("rotor", origin=hub)
    axle = tube([(0, -0.85, 5.92), (0, -1.42, 5.92)], 0.13, segs=8)
    root.add(axle, "mat_wood_dark", smooth=50)
    hb = lathe([(0.24, -0.1), (0.26, 0.06), (0.15, 0.26), (0.0, 0.32)], 10)
    xform(hb, rot=(90, 0, 0))
    xform(hb, loc=hub)
    rotor.add(hb, "mat_wood_dark", smooth=45)
    for k in range(4):
        m = Matrix.Translation(hub + Vector((0, -0.06, 0))) @ Matrix.Rotation(radians(90 * k + 22), 4, "Y")
        pieces = [((0.10, 0.08, 3.0), (0.0, 0.0, 1.6), "mat_wood_dark"),
                  ((0.60, 0.03, 2.25), (0.37, 0.0, 1.925), "mat_sail"),
                  ((0.06, 0.06, 2.25), (0.69, 0.0, 1.925), "mat_wood_dark")]
        for z in (0.83, 1.56, 2.29, 3.02):
            pieces.append(((0.72, 0.06, 0.06), (0.36, -0.02, z), "mat_wood_dark"))
        for size, loc, mat in pieces:
            b = rbox(size, 0.0, 1)
            xform(b, loc=loc)
            b.transform(m)
            b.normal_update()
            rotor.add(b, mat, smooth=40)
    a.meta["rotor_axis_gltf"] = [0, 0, 1]
    return a


# ------------------------------------------------------------ platform ----
def platform_cliff():
    a = Asset("platform_cliff")
    a.ao_dist, a.ao_strength, a.sky = 0.9, 0.7, 0.35
    a.ao_ground = -3.5
    segs = 48
    R = 4.0
    bm = new_bm()
    col = [noise.noise(Vector((cos(2 * pi * i / segs) * 2.1, sin(2 * pi * i / segs) * 2.1, 0.3))) for i in range(segs)]

    def ring(rf, zf):
        out = []
        for i in range(segs):
            ang = 2 * pi * i / segs
            r = min(rf(i), R)
            out.append(bm.verts.new((r * cos(ang), r * sin(ang), zf(i))))
        return out

    def lipz(i):
        return (-0.30, -0.52, -0.72, -0.46)[i % 4]

    def rock(r0, amp, phase):
        return lambda i: r0 * (1.0 + amp * col[(i + phase) % segs] + 0.012 * ((i * 7 + phase) % 5 - 2))

    rings = [
        (ring(lambda i: R, lambda i: 0.0), None),
        (ring(lambda i: R, lipz), "g"),
        (ring(lambda i: 3.70, lambda i: lipz(i) + 0.03), "g"),
        (ring(rock(3.66, 0.05, 0), lambda i: -1.30), "r"),
        (ring(rock(3.40, 0.05, 0), lambda i: -1.38), "d"),
        (ring(rock(3.30, 0.06, 3), lambda i: -2.25), "d"),
        (ring(rock(3.02, 0.06, 3), lambda i: -2.33), "r"),
        (ring(rock(2.86, 0.07, 7), lambda i: -3.15), "r"),
        (ring(rock(2.60, 0.07, 7), lambda i: -3.5), "d"),
    ]
    mi = {"g": 0, "r": 1, "d": 2}
    cen = bm.verts.new((0, 0, 0))
    grass_faces, rock_faces = [], []
    for i in range(segs):
        j = (i + 1) % segs
        f = bm.faces.new((cen, rings[0][0][i], rings[0][0][j]))
        f.material_index = 0
        grass_faces.append(f)
    for (a0, _), (b0, key) in zip(rings, rings[1:]):
        for i in range(segs):
            j = (i + 1) % segs
            f = bm.faces.new((a0[j], a0[i], b0[i], b0[j]))
            f.material_index = mi[key]
            (grass_faces if key == "g" else rock_faces).append(f)
    f = bm.faces.new(rings[-1][0])
    f.material_index = 2
    rock_faces.append(f)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.normal_update()
    shade(bm, 30)
    for f in rock_faces:
        f.smooth = False
    a.root.add(bm, ["mat_grass", "mat_rock", "mat_rock_dark"], smooth=None)
    a.meta["top_radius"] = R
    a.notes.append("flat top disc of radius 4.0 at y=0 (48 sided), base at y=-3.5")
    return a


GENERATORS = [tree_round, tree_tall, tree_blossom, bush_a, bush_b, grass_tuft, flower_a, flower_b, mushroom,
              boulder_a, boulder_b, fence_segment, cloud_a, cloud_b, cloud_c, hill_a, hill_b, mountain_far,
              windmill, platform_cliff, signpost]
