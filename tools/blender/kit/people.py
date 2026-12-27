"""Little people: four variants on one chubby base body.

Asset space (Blender): Z up, face toward -Y, origin 0.45 above the soles on the
body axis. Body footprint and headgear stay inside radius 0.30.

Node tree:  <id> (empty) -> body (mesh), head (mesh, origin at the neck pivot)
            head -> face_idle, face_scared, face_ko, headgear
"""
from math import sin, cos, pi, radians, sqrt, atan2

import bmesh
from mathutils import Vector, Matrix

from .common import (Asset, new_bm, lathe, tube, icosphere, prism, paint_faces, xform, shade)

HEAD_ZC = 0.238     # head centre height
HEAD_RZ = 0.212     # head half height  (head spans z 0.026 .. 0.45)
HEAD_R = 0.218      # head radius
HEAD_P = 2.3        # superellipse exponent (slightly boxy = chunky)
NECK = Vector((0.0, 0.0, 0.03))
# Face features are designed on a reference head (radius 0.205, centre 0.25)
# and mapped onto the real head, so the head can be resized in one place.
FACE_S = HEAD_R / 0.205


def fmap(x, z):
    return x * FACE_S, HEAD_ZC + (z - 0.25) * FACE_S


def head_r(z):
    t = (z - HEAD_ZC) / HEAD_RZ
    if abs(t) >= 1.0:
        return 0.0
    return HEAD_R * (1.0 - abs(t) ** HEAD_P) ** (1.0 / HEAD_P) * (1.0 - 0.07 * t)


def head_surf(x, z):
    """Point and normal on the analytic head surface in front view coords."""
    r = head_r(z)
    x = max(-r * 0.985, min(r * 0.985, x))
    y = -sqrt(max(r * r - x * x, 0.0))
    dr = (head_r(z + 1e-4) - head_r(z - 1e-4)) / 2e-4
    n = Vector((x, y, -r * dr)).normalized()
    return Vector((x, y, z)), n


# ------------------------------------------------------------ 2D shapes ----
class Shape:
    def __init__(self):
        self.v = []
        self.f = []


class Disc(Shape):
    def __init__(self, cx, cz, rx, rz, segs=12, rings=2, rot=0.0):
        super().__init__()
        self.c = (cx, cz)
        self.rx, self.rz, self.rot = rx, rz, rot
        cr, sr = cos(rot), sin(rot)
        self.v.append((cx, cz))
        for k in range(1, rings + 1):
            fr = k / rings
            for i in range(segs):
                a = 2 * pi * i / segs
                px, pz = rx * fr * cos(a), rz * fr * sin(a)
                self.v.append((cx + px * cr - pz * sr, cz + px * sr + pz * cr))
        for i in range(segs):
            j = (i + 1) % segs
            self.f.append((0, 1 + i, 1 + j))
        for k in range(1, rings):
            a0 = 1 + (k - 1) * segs
            b0 = 1 + k * segs
            for i in range(segs):
                j = (i + 1) % segs
                self.f.append((a0 + i, b0 + i, b0 + j, a0 + j))

    def rho2(self, x, z):
        dx, dz = x - self.c[0], z - self.c[1]
        cr, sr = cos(-self.rot), sin(-self.rot)
        lx, lz = dx * cr - dz * sr, dx * sr + dz * cr
        return (lx / self.rx) ** 2 + (lz / self.rz) ** 2

    def height(self, base, dome):
        def h(x, z):
            return base + dome * max(0.0, 1.0 - self.rho2(x, z))
        return h


class Stroke(Shape):
    def __init__(self, pts, width, cap=3):
        super().__init__()
        P = [Vector((p[0], p[1])) for p in pts]
        n = len(P)
        hw = width / 2
        L, R = [], []
        tans = []
        for i in range(n):
            t = (P[min(i + 1, n - 1)] - P[max(i - 1, 0)]).normalized()
            tans.append(t)
            nrm = Vector((-t.y, t.x))
            self.v.append(tuple(P[i] + nrm * hw))
            L.append(len(self.v) - 1)
            self.v.append(tuple(P[i] - nrm * hw))
            R.append(len(self.v) - 1)
        for i in range(n - 1):
            self.f.append((R[i], R[i + 1], L[i + 1], L[i]))
        # round caps
        t = tans[-1]
        nrm = Vector((-t.y, t.x))
        ring = [R[-1]]
        for k in range(1, cap):
            a = -pi / 2 + pi * k / cap
            self.v.append(tuple(P[-1] + (t * cos(a) + nrm * sin(a)) * hw))
            ring.append(len(self.v) - 1)
        ring.append(L[-1])
        self.f.append(tuple(ring))
        t = tans[0]
        nrm = Vector((-t.y, t.x))
        ring = [L[0]]
        for k in range(1, cap):
            a = pi / 2 + pi * k / cap
            self.v.append(tuple(P[0] + (t * cos(a) + nrm * sin(a)) * hw))
            ring.append(len(self.v) - 1)
        ring.append(R[0])
        self.f.append(tuple(ring))


class Cross(Shape):
    """X shaped eye for the knocked out face."""
    def __init__(self, cx, cz, L, w, rot=pi / 4):
        super().__init__()
        o = [(L, -w), (L, w), (w, w), (w, L), (-w, L), (-w, w), (-L, w), (-L, -w), (-w, -w), (-w, -L), (w, -L),
             (w, -w)]
        cr, sr = cos(rot), sin(rot)
        self.v.append((cx, cz))
        for (x, z) in o:
            self.v.append((cx + x * cr - z * sr, cz + x * sr + z * cr))
        for i in range(12):
            self.f.append((0, 1 + i, 1 + (i + 1) % 12))


def emit(node, shape, mat, h, low=None, smooth=40):
    """Project a 2D shape onto the head, lifted by h(x, z), with a skirt wall
    that dives back under the surface so nothing floats."""
    bm = new_bm()
    top = []
    index = {}
    for i, (x, z) in enumerate(shape.v):
        p, n = head_surf(*fmap(x, z))
        v = bm.verts.new(p + n * h(x, z))
        top.append(v)
        index[v] = i
    for f in shape.f:
        bm.faces.new([top[i] for i in f])
    bm.normal_update()
    boundary = [e for e in bm.edges if len(e.link_faces) == 1]
    lowv = {}
    for e in boundary:
        f = e.link_faces[0]
        for l in f.loops:
            if l.edge == e:
                v1, v2 = l.vert, l.link_loop_next.vert
                break
        for v in (v1, v2):
            if v not in lowv:
                x, z = shape.v[index[v]]
                p, n = head_surf(*fmap(x, z))
                lowv[v] = bm.verts.new(p + n * (low(x, z) if low else -0.007))
        bm.faces.new((v2, v1, lowv[v1], lowv[v2]))
    bm.normal_update()
    node.add(bm, mat, smooth=smooth)


def _on(parent_h, gap, disc=None, dome=0.0):
    def h(x, z):
        v = parent_h(x, z) + gap
        if disc is not None and dome:
            v += dome * max(0.0, 1.0 - disc.rho2(x, z))
        return v
    return h


def _under(parent_h):
    return lambda x, z: parent_h(x, z) - 0.002


EYE_X, EYE_Z = 0.080, 0.262


def _eyes(node, rx, rz, pup_rx, pup_rz, look=(0.0, 0.0), ez=EYE_Z, highlights=True):
    for sx in (-1, 1):
        w = Disc(sx * EYE_X, ez, rx, rz, segs=12, rings=2)
        hw = w.height(0.0065, 0.0075)
        emit(node, w, "mat_eye_white", hw)
        pc = (sx * EYE_X - sx * 0.006 + look[0], ez - 0.006 + look[1])
        p = Disc(pc[0], pc[1], pup_rx, pup_rz, segs=10, rings=1)
        hp = _on(hw, 0.0035, p, 0.0025)
        emit(node, p, "mat_eye_black", hp, _under(hw))
        if highlights:
            k = pup_rx / 0.031
            g = Disc(pc[0] - 0.011 * k, pc[1] + 0.014 * k, 0.0115 * k, 0.0115 * k, segs=8, rings=1)
            emit(node, g, "mat_eye_white", _on(hp, 0.003), _under(hp))
            if k > 0.7:
                g2 = Disc(pc[0] + 0.011 * k, pc[1] - 0.013 * k, 0.0055 * k, 0.0055 * k, segs=6, rings=1)
                emit(node, g2, "mat_eye_white", _on(hp, 0.003), _under(hp))


def _flat(hv):
    return lambda x, z: hv


def face_idle(node):
    _eyes(node, 0.050, 0.064, 0.031, 0.038)
    for sx in (-1, 1):
        emit(node, Stroke([(sx * 0.048, 0.354), (sx * 0.082, 0.360), (sx * 0.114, 0.346)], 0.012), "mat_brow",
             _flat(0.0065))
        emit(node, Disc(sx * 0.134, 0.198, 0.027, 0.017, segs=8, rings=1), "mat_blush", _flat(0.0055))
    a = 0.044
    pts = [(-a + 2 * a * i / 6, 0.160 + 0.017 * ((-a + 2 * a * i / 6) / a) ** 2) for i in range(7)]
    emit(node, Stroke(pts, 0.012), "mat_mouth", _flat(0.0065))


def face_scared(node):
    _eyes(node, 0.057, 0.073, 0.015, 0.018, look=(0.0, 0.006), ez=0.268)
    for sx in (-1, 1):
        emit(node, Stroke([(sx * 0.038, 0.383), (sx * 0.076, 0.375), (sx * 0.114, 0.356)], 0.013), "mat_brow",
             _flat(0.0065))
    m = Disc(0.0, 0.150, 0.027, 0.032, segs=12, rings=2)
    hm = m.height(0.0065, 0.002)
    emit(node, m, "mat_mouth", hm)
    t = Disc(0.0, 0.134, 0.016, 0.010, segs=8, rings=1)
    emit(node, t, "mat_tongue", _on(hm, 0.003), _under(hm))


def face_ko(node):
    for sx in (-1, 1):
        emit(node, Cross(sx * EYE_X, 0.262, 0.045, 0.0115), "mat_eye_black", _flat(0.007))
        emit(node, Stroke([(sx * 0.044, 0.336), (sx * 0.080, 0.341), (sx * 0.116, 0.328)], 0.013), "mat_brow",
             _flat(0.0065))
    pts = [(-0.052 + 0.104 * i / 12, 0.166 + 0.009 * sin(2 * pi * i / 6)) for i in range(13)]
    mouth = Stroke(pts, 0.011)
    hm = _flat(0.0065)
    emit(node, mouth, "mat_mouth", hm)
    t = Disc(0.026, 0.146, 0.016, 0.023, segs=10, rings=1)
    emit(node, t, "mat_tongue", _on(hm, 0.003), _flat(-0.007))


# ------------------------------------------------------------- the body ----
TORSO = [(0.0, -0.385), (0.095, -0.378), (0.160, -0.345), (0.188, -0.285), (0.192, -0.215), (0.180, -0.140),
         (0.158, -0.075), (0.132, -0.025), (0.108, 0.018), (0.085, 0.050), (0.0, 0.060)]


def torso_r(z):
    for (r0, z0), (r1, z1) in zip(TORSO, TORSO[1:]):
        if z0 <= z <= z1:
            return r0 + (r1 - r0) * (z - z0) / (z1 - z0)
    return 0.0


def base_body(node, torso_mats, torso_fn, sleeve, hand, leg, foot, foot_len=1.0, hand_scale=1.0):
    """sleeve / hand / leg / foot: (left, right) material names (left = -X)."""
    bm = lathe(TORSO, 16)
    for f in bm.faces:
        f.material_index = torso_fn(f.calc_center_median())
    node.add(bm, torso_mats, smooth=50)
    for k, sx in enumerate((-1, 1)):
        legb = lathe([(0.062, -0.435), (0.066, -0.33)], 8, cap_bottom=False, cap_top=False)
        xform(legb, loc=(sx * 0.082, 0.0, 0.0))
        node.add(legb, leg[k], smooth=50)
        footb = lathe([(1.0, 0.0), (0.97, 0.28), (0.84, 0.58), (0.58, 0.84), (0.0, 1.0)], 10)
        xform(footb, loc=(sx * 0.086, -0.036, -0.45), rot=(0, 0, sx * 12), scale=(0.068, 0.098 * foot_len, 0.078))
        node.add(footb, foot[k], smooth=50)
        arm = tube([(sx * 0.135, 0.0, -0.015), (sx * 0.203, -0.012, -0.07), (sx * 0.228, -0.03, -0.15)],
                   [0.05, 0.046, 0.041], segs=8)
        node.add(arm, sleeve[k], smooth=50)
        hb = icosphere(0.05 * hand_scale, 1, scale=(0.95, 1.0, 1.1), loc=(sx * 0.229, -0.035, -0.187))
        node.add(hb, hand[k], smooth=60)
        th = icosphere(0.021 * hand_scale, 0, loc=(sx * 0.212, -0.078, -0.176))
        node.add(th, hand[k], smooth=80)


def base_head(node):
    prof = []
    for k in range(11):
        t = -cos(pi * k / 10)
        z = HEAD_ZC + HEAD_RZ * t
        prof.append((0.0 if k in (0, 10) else head_r(z), z))
    node.add(lathe(prof, 20), "mat_skin", smooth=60)
    nz = fmap(0, 0.210)[1]
    node.add(icosphere(0.021 * FACE_S, 1, scale=(1.15, 1.0, 0.9), loc=(0.0, -head_r(nz) + 0.003, nz)), "mat_skin",
             smooth=80)
    ez = fmap(0, 0.245)[1]
    for sx in (-1, 1):
        node.add(icosphere(0.032 * FACE_S, 0, scale=(0.55, 0.85, 1.0), loc=(sx * (head_r(ez) - 0.002), 0.012, ez)),
                 "mat_skin", smooth=80)


def _villager(asset_id):
    a = Asset(asset_id, root_empty=True)
    a.ao_dist = 0.13
    a.ao_strength = 0.62
    body = a.node("body")
    head = a.node("head", origin=NECK)
    base_head(head)
    for name, fn in (("face_idle", face_idle), ("face_scared", face_scared), ("face_ko", face_ko)):
        fnode = a.node(name, parent=head, origin=NECK, ao_cast=False, ao_recv=False)
        fn(fnode)
    gear = a.node("headgear", parent=head, origin=NECK)
    a.meta["head_pivot_blender"] = tuple(NECK)
    return a, body, head, gear


def _surface_dot(node, x, z, r, mat, level=0, lift=0.0):
    """Small button on the front of the torso."""
    rr = torso_r(z)
    y = -sqrt(max(rr * rr - x * x, 0.0)) - lift
    node.add(icosphere(r, level, scale=(1, 0.7, 1), loc=(x, y, z)), mat, smooth=80)


# --------------------------------------------------------------- farmer ----
def villager_farmer():
    a, body, head, gear = _villager("villager_farmer")

    def tf(c):
        if c.z < -0.12:
            return 1
        if c.y < 0 and abs(c.x) < 0.07 and c.z < -0.03:
            return 1
        return 0

    base_body(body, ["mat_cloth_cream", "mat_cloth_blue"], tf, ("mat_cloth_cream",) * 2, ("mat_skin",) * 2,
              ("mat_cloth_blue",) * 2, ("mat_shoe",) * 2)
    for sx in (-1, 1):
        _surface_dot(body, sx * 0.055, -0.045, 0.017, "mat_gold", 0)
        # overall straps over the shoulders
        x = sx * 0.06
        pts = []
        for z in (-0.055, -0.02, 0.012, 0.038):
            pts.append((x, -sqrt(max(torso_r(z) ** 2 - x * x, 0.0)) - 0.003, z))
        pts.append((x, 0.0, 0.056))
        for z in (0.038, 0.012, -0.035, -0.09, -0.14):
            pts.append((x, sqrt(max(torso_r(z) ** 2 - x * x, 0.0)) + 0.003, z))
        body.add(tube(pts, 0.019, segs=4, squash=0.4, ref=(1, 0, 0)), "mat_cloth_blue", smooth=60)
    # straw hat
    hat_m = Matrix.Translation((0.0, 0.012, 0.394)) @ Matrix.Rotation(radians(-10), 4, "X")
    crown = lathe([(0.166, 0.0), (0.160, 0.05), (0.148, 0.095), (0.116, 0.128), (0.06, 0.142), (0.0, 0.145)], 16,
                  cap_bottom=False)
    gear.add(crown, "mat_straw", smooth=50, matrix=hat_m)
    band = lathe([(0.168, 0.002), (0.176, 0.012), (0.170, 0.042), (0.160, 0.050)], 16, cap_bottom=False,
                 cap_top=False)
    gear.add(band, "mat_cloth_red", smooth=50, matrix=hat_m)
    brim = lathe([(0.10, -0.016), (0.245, -0.020), (0.287, -0.002), (0.284, 0.010), (0.245, -0.004), (0.20, -0.006),
                  (0.10, 0.0)], 16, cap_bottom=False, cap_top=False)
    for v in brim.verts:
        r = sqrt(v.co.x ** 2 + v.co.y ** 2)
        ang = atan2(v.co.y, v.co.x)
        v.co.z += 0.012 * sin(2 * ang + 0.6) * max(0.0, (r - 0.15) / 0.135)
    brim.normal_update()
    rings = []
    for f in brim.faces:
        c = f.calc_center_median()
        r = sqrt(c.x ** 2 + c.y ** 2)
        if f.normal.z > 0.3 and 0.2 < r < 0.26:
            rings.append(f)
    paint_faces(brim, rings, 0.88)
    gear.add(brim, "mat_straw", smooth=50, matrix=hat_m)
    return a


# --------------------------------------------------------------- knight ----
def villager_knight():
    a, body, head, gear = _villager("villager_knight")

    def tf(c):
        if -0.29 < c.z < -0.21:
            return 1
        if c.y < 0 and abs(c.x) < 0.07 and c.z < 0.0:
            return 2
        return 0

    base_body(body, ["mat_metal", "mat_leather", "mat_cloth_red"], tf, ("mat_metal",) * 2, ("mat_metal_dark",) * 2,
              ("mat_metal_dark",) * 2, ("mat_metal_dark",) * 2, hand_scale=1.06)
    for sx in (-1, 1):
        body.add(icosphere(0.068, 1, scale=(1.0, 1.0, 0.8), loc=(sx * 0.150, 0.0, -0.008)), "mat_metal", smooth=60)
    _surface_dot(body, 0.0, -0.09, 0.026, "mat_gold", 0)
    # bucket helmet with an open face
    segs = 24
    z_top, z_mid = 0.462, 0.435

    def R(z):
        return 0.249 - 0.014 * (z - 0.13) / 0.345

    def zbot(i):
        ang = 360.0 * i / segs
        d = abs((ang - 270.0 + 180.0) % 360.0 - 180.0)
        if d <= 46:
            return 0.388
        if d <= 61:
            return 0.262
        return 0.13

    bm = new_bm()
    cols = []
    rim = []
    for i in range(segs):
        ang = 2 * pi * i / segs
        zb = zbot(i)
        col = []
        for k in range(3):
            z = zb + (z_mid - zb) * k / 2
            col.append(bm.verts.new((R(z) * cos(ang), R(z) * sin(ang), z)))
        for kr, dz in ((1.0, 0.0), (0.88, 0.028), (0.60, 0.044)):       # rounded crown
            col.append(bm.verts.new((R(z_top) * kr * cos(ang), R(z_top) * kr * sin(ang), z_top + dz)))
        ncol = len(col)
        cols.append(col)
        ri = max(0.02, head_r(zb) - 0.006)
        rim.append(bm.verts.new((ri * cos(ang), ri * sin(ang), zb)))
    topv = bm.verts.new((0, 0, z_top + 0.05))
    for i in range(segs):
        j = (i + 1) % segs
        for k in range(ncol - 1):
            bm.faces.new((cols[i][k], cols[j][k], cols[j][k + 1], cols[i][k + 1]))
        bm.faces.new((cols[i][ncol - 1], cols[j][ncol - 1], topv))
        bm.faces.new((cols[j][0], cols[i][0], rim[i], rim[j]))
    bm.normal_update()
    gear.add(bm, "mat_metal", smooth=42)
    bandp = [(R(0.39) + 0.001, 0.388), (R(0.41) + 0.013, 0.41), (R(0.43) + 0.001, 0.432)]
    gear.add(lathe(bandp, segs, cap_bottom=False, cap_top=False), "mat_metal_dark", smooth=30)
    for deg in (232, 308):
        ang = radians(deg)
        rr = R(0.41) + 0.012
        gear.add(icosphere(0.013, 0, loc=(rr * cos(ang), rr * sin(ang), 0.41)), "mat_gold", smooth=80)
    # red crest running front to back, and a nasal bar: reads "knight", not "cooking pot"
    y0, z0, ry, rz = 0.012, 0.492, 0.150, 0.100
    poly = [(y0 - ry, z0 - 0.03), (y0 + ry, z0 - 0.03)]
    for k in range(9):
        ang = pi * k / 8
        poly.append((y0 + ry * cos(ang), z0 + rz * sin(ang) * (0.82 + 0.18 * cos(ang))))
    crest = prism(poly, -0.017, 0.017, bottom=True)
    crest.transform(Matrix(((0, 0, 1, 0), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 0, 1))))
    crest.normal_update()
    gear.add(crest, "mat_cloth_red", smooth=40)
    yb = -(R(0.39) + 0.004)
    bar = tube([(0, yb, 0.415), (0, yb - 0.004, 0.34), (0, yb + 0.004, 0.275)], [0.019, 0.017, 0.013], segs=4,
               squash=0.45, ref=(1, 0, 0))
    gear.add(bar, "mat_metal", smooth=40)
    return a


# ----------------------------------------------------------------- king ----
def villager_king():
    a, body, head, gear = _villager("villager_king")

    def tf(c):
        if c.z < -0.29:
            return 1
        if -0.215 < c.z < -0.14:
            return 2
        return 0

    base_body(body, ["mat_cloth_purple", "mat_fur", "mat_gold"], tf, ("mat_cloth_purple",) * 2, ("mat_skin",) * 2,
              ("mat_cloth_purple",) * 2, ("mat_shoe",) * 2)
    # fur collar
    cz, cr, rr = 0.008, 0.114, 0.036
    prof = [(cr + rr * cos(t), cz + rr * sin(t)) for t in (radians(d) for d in (-150, -90, -30, 30, 90, 150))]
    body.add(lathe(prof, 12, cap_bottom=False, cap_top=False), "mat_fur", smooth=70)
    _surface_dot(body, 0.0, -0.178, 0.024, "mat_gem_red", 0, lift=0.004)
    # cape: thin closed shell around the back half
    rows = [(0.008, 0.130), (-0.10, 0.205), (-0.24, 0.240), (-0.385, 0.262)]
    ncol = 9
    bm = new_bm()
    outer, inner = [], []
    for i in range(ncol):
        ang = radians(-8 + 196 * i / (ncol - 1))
        co, ci = [], []
        for (z, r) in rows:
            wob = 1.0 + 0.035 * sin(i * 2.3) * (0.008 - z) / 0.4
            co.append(bm.verts.new((r * wob * cos(ang), r * wob * sin(ang), z)))
            ci.append(bm.verts.new(((r - 0.02) * wob * cos(ang), (r - 0.02) * wob * sin(ang), z)))
        outer.append(co)
        inner.append(ci)
    nr = len(rows)
    for i in range(ncol - 1):
        for k in range(nr - 1):
            bm.faces.new((outer[i][k + 1], outer[i + 1][k + 1], outer[i + 1][k], outer[i][k]))
            bm.faces.new((inner[i][k], inner[i + 1][k], inner[i + 1][k + 1], inner[i][k + 1]))
        bm.faces.new((outer[i][0], outer[i + 1][0], inner[i + 1][0], inner[i][0]))
        bm.faces.new((outer[i + 1][nr - 1], outer[i][nr - 1], inner[i][nr - 1], inner[i + 1][nr - 1]))
    for k in range(nr - 1):
        bm.faces.new((outer[0][k], outer[0][k + 1], inner[0][k + 1], inner[0][k]))
        bm.faces.new((outer[ncol - 1][k + 1], outer[ncol - 1][k], inner[ncol - 1][k], inner[ncol - 1][k + 1]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    body.add(bm, "mat_cloth_red", smooth=50)
    # crown
    cm = Matrix.Translation((0.0, 0.006, 0.392)) @ Matrix.Rotation(radians(-5), 4, "X") \
        @ Matrix.Rotation(radians(5), 4, "Y") @ Matrix.Diagonal((1.05, 1.05, 1.0, 1.0))
    n = 12
    bm = new_bm()
    ob, ot, ib, it = [], [], [], []
    for i in range(n):
        ang = radians(-90 + 360.0 * i / n)
        zt = 0.128 if i % 2 == 0 else 0.062
        for lst, r, z in ((ob, 0.150, 0.0), (ot, 0.174, zt), (ib, 0.130, 0.0), (it, 0.152, zt)):
            lst.append(bm.verts.new((r * cos(ang), r * sin(ang), z)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((ob[i], ob[j], ot[j], ot[i]))
        bm.faces.new((ib[j], ib[i], it[i], it[j]))
        bm.faces.new((ot[i], ot[j], it[j], it[i]))
    bm.normal_update()
    gear.add(bm, "mat_gold", smooth=25, matrix=cm)
    for i in range(0, n, 2):
        ang = radians(-90 + 360.0 * i / n)
        gear.add(icosphere(0.021, 0, loc=(0.163 * cos(ang), 0.163 * sin(ang), 0.14)), "mat_gold", smooth=80,
                 matrix=cm)
    gear.add(lathe([(0.146, 0.02), (0.132, 0.075), (0.085, 0.108), (0.0, 0.118)], 12, cap_bottom=False),
             "mat_cloth_red", smooth=60, matrix=cm)
    gear.add(lathe([(0.146, -0.024), (0.174, -0.014), (0.179, 0.012), (0.164, 0.030), (0.148, 0.030)], 12,
                   cap_bottom=False, cap_top=False), "mat_fur", smooth=60, matrix=cm)
    for deg, mat in ((-90, "mat_gem_red"), (-30, "mat_gem_blue"), (-150, "mat_gem_blue")):
        ang = radians(deg)
        gem = lathe([(0.0, -0.022), (0.016, 0.0), (0.0, 0.022)], 4)
        xform(gem, loc=(0.168 * cos(ang), 0.168 * sin(ang), 0.066), rot=(0, 0, deg + 90), scale=(1, 0.6, 1))
        gear.add(gem, mat, smooth="flat", matrix=cm)
    return a


# --------------------------------------------------------------- jester ----
def villager_jester():
    a, body, head, gear = _villager("villager_jester")
    T, Y = "mat_cloth_teal", "mat_cloth_yellow"
    base_body(body, [T, Y], lambda c: 0 if c.x < 0 else 1, (Y, T), ("mat_skin",) * 2, (Y, T), (T, Y),
              foot_len=1.22)

    # zigzag ruff collar
    def rf(ang, z, r):
        if r < 0.12:
            return r
        idx = int(round(ang / (2 * pi / 16)))
        return 0.205 if idx % 2 == 0 else 0.135

    ruff = lathe([(0.088, -0.018), (0.2, -0.010), (0.088, 0.046)], 16, cap_bottom=False, cap_top=False, rfunc=rf,
                 phase=pi / 16 * 0)
    for f in ruff.faces:
        c = f.calc_center_median()
        ang = atan2(c.y, c.x) % (2 * pi)
        f.material_index = int((ang + pi / 16) / (2 * pi / 8)) % 2
    body.add(ruff, ["mat_cloth_red", "mat_fur"], smooth=30)
    _surface_dot(body, 0.0, -0.07, 0.022, "mat_gold", 0, lift=0.004)
    _surface_dot(body, 0.0, -0.16, 0.022, "mat_gold", 0, lift=0.004)
    _surface_dot(body, 0.0, -0.25, 0.022, "mat_gold", 0, lift=0.004)
    # two point cap
    zs = [0.388, 0.412, 0.436]
    prof = [(head_r(z) + 0.014, z) for z in zs] + [(0.0, 0.466)]
    cap = lathe(prof, 16, cap_bottom=False)
    for f in cap.faces:
        f.material_index = 0 if f.calc_center_median().x < 0 else 1
    gear.add(cap, [Y, T], smooth=60)
    zr = 0.392
    rb = head_r(zr) + 0.012
    gear.add(lathe([(rb - 0.006, zr - 0.02), (rb + 0.016, zr), (rb - 0.006, zr + 0.02)], 16, cap_bottom=False,
                   cap_top=False), "mat_cloth_red", smooth=60)
    for sx, mat in ((-1, Y), (1, T)):
        horn = tube([(sx * 0.06, 0, 0.42), (sx * 0.145, 0, 0.497), (sx * 0.212, 0, 0.532), (sx * 0.258, -0.01, 0.512),
                     (sx * 0.272, -0.02, 0.474)], [0.078, 0.063, 0.046, 0.031, 0.018], segs=8, ref=(0, 1, 0))
        gear.add(horn, mat, smooth=60)
        gear.add(icosphere(0.026, 1, loc=(sx * 0.268, -0.022, 0.449)), "mat_gold", smooth=80)
    return a


GENERATORS = [villager_farmer, villager_knight, villager_king, villager_jester]
