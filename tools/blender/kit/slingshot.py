"""The hero slingshot and its leather pouch."""
import random
from math import sin, cos, pi, radians, sqrt, degrees

import bmesh
import bpy
from mathutils import Vector, Matrix

from .common import (Asset, new_bm, lathe, tube, icosphere, displace, clip_below, skin_mesh, paint_faces, xform,
                     bounds, tri_count, shade, floor_clamp)

TIP_X, TIP_Z = 0.75, 3.0


def _decimate(bm, ratio):
    me = bpy.data.meshes.new("_dec")
    bm.to_mesh(me)
    ob = bpy.data.objects.new("_dec", me)
    bpy.context.scene.collection.objects.link(ob)
    md = ob.modifiers.new("d", "DECIMATE")
    md.ratio = ratio
    dg = bpy.context.evaluated_depsgraph_get()
    me2 = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
    out = new_bm()
    out.from_mesh(me2)
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    bpy.data.meshes.remove(me2)
    bm.free()
    out.normal_update()
    return out


def _section(bm, z, xmin, xmax, tol=0.07):
    """Centre and radius of the fork cross section near height z."""
    pts = [v.co for v in bm.verts if abs(v.co.z - z) < tol and xmin <= v.co.x <= xmax]
    cx = sum(p.x for p in pts) / len(pts)
    cy = sum(p.y for p in pts) / len(pts)
    r = max(sqrt((p.x - cx) ** 2 + (p.y - cy) ** 2) for p in pts)
    return cx, cy, r


def _whittle(bm, limbs, rng, count):
    """Knife cut flats: lens shaped facets shaved along the limbs."""
    for _ in range(count):
        p0, p1, r = rng.choice(limbs)
        p0, p1 = Vector(p0), Vector(p1)
        t = rng.uniform(0.1, 0.9)
        c = p0 + (p1 - p0) * t
        tan = (p1 - p0).normalized()
        d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)))
        d = d - tan * d.dot(tan)
        if d.length < 0.2:
            continue
        d.normalize()
        depth = r * rng.uniform(0.84, 0.92)
        reach = r * rng.uniform(1.4, 2.6)
        for v in bm.verts:
            w = v.co - c
            s_ = w.dot(tan)
            if abs(s_) > reach:
                continue
            lim = depth + r * 0.30 * (s_ / reach) ** 2
            h = w.dot(d)
            if h > lim and w.length < reach * 1.5:
                v.co -= d * (h - lim)
    bm.normal_update()


def slingshot(levels=2, fork_budget=2200):
    a = Asset("slingshot")
    a.ao_ground = 0.0
    a.ao_dist = 0.45
    a.ao_strength = 0.68
    root = a.root
    rng = random.Random(7)
    # ---- the carved fork: skeleton -> Skin -> Subdivision
    verts = [(0.0, 0, -0.25), (0.035, 0, 0.42), (-0.03, 0, 0.95), (0.0, 0, 1.36), (0.0, 0, 1.64)]
    radii = [(0.37, 0.34), (0.305, 0.275), (0.265, 0.24), (0.27, 0.24), (0.31, 0.25)]
    edges = [(0, 1), (1, 2), (2, 3), (3, 4)]
    limbs = [((0.03, 0, 0.6), (-0.02, 0, 0.75), 0.28), ((0.0, 0, 1.15), (0.0, 0, 1.45), 0.27)]
    for sx in (-1, 1):
        base = len(verts)
        xt = TIP_X + 0.016
        pts = [(sx * 0.335, 0, 1.98), (sx * 0.585, 0, 2.28), (sx * 0.725, 0, 2.62), (sx * xt, 0, 2.88),
               (sx * xt, 0, 3.10), (sx * (xt + 0.012), 0, 3.40)]
        rr = [(0.215, 0.20), (0.195, 0.18), (0.18, 0.165), (0.172, 0.16), (0.172, 0.16), (0.19, 0.172)]
        verts += pts
        radii += rr
        edges += [(4, base)] + [(base + i, base + i + 1) for i in range(len(pts) - 1)]
        limbs += [(pts[1], pts[2], 0.185), (pts[2], pts[3], 0.17), (pts[1], pts[3], 0.18)]
    fork = skin_mesh(verts, edges, radii, levels=levels, root=0)
    displace(fork, 0.016, 2.0, seed=4.0, radial=False)
    _whittle(fork, limbs, rng, 20)
    # saw the prong tops off flat (slightly skewed, different heights) and show end grain
    for sx, ztop in ((-1, 3.2), (1, 3.15)):
        co = Vector((sx * TIP_X, 0, ztop - 0.012))
        nrm = Vector((sx * 0.16, -0.10 * sx, 1.0)).normalized()
        bmesh.ops.bisect_plane(fork, geom=fork.verts[:] + fork.edges[:] + fork.faces[:], dist=1e-6, plane_co=co,
                               plane_no=nrm, clear_outer=False, clear_inner=False)
        dead = [v for v in fork.verts if (v.co - co).dot(nrm) > 1e-5 and v.co.x * sx > 0.3 and v.co.z > 2.9]
        bmesh.ops.delete(fork, geom=dead, context="VERTS")
        edges_cut = [e for e in fork.edges if e.is_boundary and e.verts[0].co.z > 2.9 and e.verts[0].co.x * sx > 0.3]
        before = set(fork.faces)
        bmesh.ops.holes_fill(fork, edges=edges_cut, sides=0)
        caps = [f for f in fork.faces if f not in before]
        for f in caps:
            f.material_index = 1
        if caps:
            bmesh.ops.inset_individual(fork, faces=caps, thickness=0.05, depth=0.0)
            paint_faces(fork, caps, 0.78)
    clip_below(fork, 0.0)
    tc = tri_count(fork)
    print("slingshot fork triangles before decimate:", tc)
    a.meta["fork_tris_before_decimate"] = tc
    if tc > fork_budget:
        fork = _decimate(fork, fork_budget / tc)
    floor_clamp(fork)
    zmax = max(v.co.z for v in fork.verts)
    for v in fork.verts:                       # keep the taller prong at exactly 3.2
        if v.co.z > 3.19:
            v.co.z = min(v.co.z, 3.2)
    # subtle grain streaks painted along the limbs
    lay = fork.loops.layers.float_color["paint"]
    from mathutils import noise as _noise
    for f in fork.faces:
        for l in f.loops:
            if f.material_index == 1:
                continue
            p = l.vert.co
            g = _noise.noise(Vector((p.x * 5.0 + p.z * 0.9, p.y * 5.0, p.z * 0.7)))
            c = 0.93 + 0.07 * max(-1.0, min(1.0, g * 2.0))
            l[lay] = (c, c * 0.985, c * 0.96, 1.0)
    grip = _section(fork, 1.02, -1, 1)
    low = [_section(fork, z, -1, 1) for z in (0.1, 0.36, 0.62)]
    tips = {sx: _section(fork, TIP_Z, 0.3 if sx > 0 else -2, 2 if sx > 0 else -0.3) for sx in (-1, 1)}
    a.meta["fork_tris"] = tri_count(fork)
    root.add(fork, ["mat_wood_light", "mat_wood_dark"], smooth=44)
    # ---- bark left on the foot of the handle, jagged upper edge
    segs = 14
    bark = new_bm()
    brings = []
    spec = [(low[0], 0.0, 0.05), (low[1], 0.36, 0.045), (low[2], 0.60, 0.038), (low[2], 0.60, -0.02)]
    for k, ((cx, cy, r), z, pad) in enumerate(spec):
        ring = []
        for i in range(segs):
            ang = 2 * pi * i / segs
            rr_ = r + pad + (0.018 * sin(i * 2.9 + k) if pad > 0 else 0.0)
            zz = z
            if k >= 2:
                zz += 0.09 if i % 2 == 0 else -0.06
                zz += 0.03 * sin(i * 1.7)
            ring.append(bark.verts.new((cx + rr_ * cos(ang), cy + rr_ * sin(ang), zz)))
        brings.append(ring)
    for r0, r1 in zip(brings, brings[1:]):
        for i in range(segs):
            j = (i + 1) % segs
            bark.faces.new((r0[i], r0[j], r1[j], r1[i]))
    bark.normal_update()
    paint_faces(bark, [f for f in bark.faces if f.index % 3 == 0], 0.86)
    root.add(bark, "mat_wood_dark", smooth=32)
    # ---- rope wrap at the grip
    coils = 6
    pitch = 0.075
    zc = 1.02
    z0 = zc - coils * pitch / 2
    rv, rp = grip[2] - 0.015, grip[2] + 0.045
    prof = []
    for k in range(coils):
        prof.append((rv, z0 + k * pitch))
        prof.append((rp, z0 + (k + 0.5) * pitch))
    prof.append((rv, z0 + coils * pitch))
    rope = lathe(prof, 10, cap_bottom=False, cap_top=False)
    m = Matrix.Translation((grip[0], grip[1], zc)) @ Matrix.Rotation(radians(6), 4, "Y") \
        @ Matrix.Rotation(radians(-3), 4, "X") @ Matrix.Translation((0, 0, -zc))
    root.add(rope, "mat_rope", smooth=75, matrix=m)
    kn = Vector((grip[0] + 0.04, -(grip[2] + 0.06), zc + 0.03))
    root.add(icosphere(0.062, 1, scale=(1.15, 0.8, 0.9), loc=kn), "mat_rope", smooth=70)
    for dx, dz in ((-0.09, -0.26), (0.09, -0.20)):
        tail = tube([kn, kn + Vector((dx * 0.5, -0.03, dz * 0.5)), kn + Vector((dx, -0.01, dz))],
                    [0.026, 0.023, 0.02], segs=5)
        root.add(tail, "mat_rope", smooth=70)
    # ---- leather wraps where the bands attach, tied off with cord
    for sx in (-1, 1):
        cx, cy, r = tips[sx]
        rv, rp = r - 0.015, r + 0.032
        prof = [(rv, TIP_Z - 0.215), (rp, TIP_Z - 0.195), (rp + 0.004, TIP_Z - 0.05), (rp - 0.026, TIP_Z),
                (rp + 0.004, TIP_Z + 0.05), (rp, TIP_Z + 0.095), (rv, TIP_Z + 0.11)]
        wrap = lathe(prof, 10, cap_bottom=False, cap_top=False)
        for f in wrap.faces:
            f.material_index = 1 if abs(f.calc_center_median().z - TIP_Z) < 0.035 else 0
        xform(wrap, loc=(cx, cy, 0))
        root.add(wrap, ["mat_leather", "mat_leather_dark"], smooth=40)
        for zr in (TIP_Z - 0.15, TIP_Z + 0.07):
            cord = lathe([(rp - 0.004, zr - 0.02), (rp + 0.02, zr), (rp - 0.004, zr + 0.02)], 10, cap_bottom=False,
                         cap_top=False)
            xform(cord, loc=(cx, cy, 0))
            root.add(cord, "mat_rope", smooth=70)
        a.meta["tip_section_%s" % ("R" if sx > 0 else "L")] = [round(cx, 4), round(cy, 4), round(r, 4)]
    # ---- mound, stones, grass
    def mr(ang, z, r):
        return r * (1.0 + 0.10 * sin(2 * ang + 0.7) + 0.06 * sin(5 * ang + 2.0))

    mound = lathe([(1.08, 0.0), (0.97, 0.10), (0.74, 0.22), (0.46, 0.31), (0.0, 0.35)], 18, cap_bottom=False, rfunc=mr)
    displace(mound, 0.04, 1.6, seed=2.0, radial=False)
    floor_clamp(mound)
    root.add(mound, "mat_dirt", smooth=60)
    for k, (ang, rad, size) in enumerate(((198, 0.80, 0.23), (250, 0.95, 0.15), (322, 0.80, 0.19), (30, 0.86, 0.21),
                                         (118, 0.84, 0.16), (282, 0.62, 0.11))):
        st = icosphere(size, 1, scale=(1.15, 1.0, 0.8))
        displace(st, size * 0.22, 1.05 / size, seed=10.0 + k)
        xform(st, loc=(rad * cos(radians(ang)), rad * sin(radians(ang)), size * 0.3), rot=(0, 0, rng.uniform(0, 360)))
        clip_below(st, 0.0)
        root.add(st, "mat_rock", smooth=40)
    for ang, rad in ((224, 1.0), (300, 1.02), (78, 0.98), (160, 1.0), (350, 1.02)):
        base = Vector((rad * cos(radians(ang)), rad * sin(radians(ang)), 0.0))
        for b in range(3):
            lean = Vector((rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12), 0))
            h = rng.uniform(0.22, 0.38)
            o = base + Vector((rng.uniform(-0.07, 0.07), rng.uniform(-0.07, 0.07), 0))
            blade = tube([o, o + lean * 0.5 + Vector((0, 0, h * 0.55)), o + lean * 1.6 + Vector((0, 0, h))],
                         [0.034, 0.025, 0.0], segs=3, cap_start=False)
            root.add(floor_clamp(blade), "mat_grass", smooth=80)
    # ---- attachment points
    a.empty("tip_L", (-TIP_X, 0.0, TIP_Z))
    a.empty("tip_R", (TIP_X, 0.0, TIP_Z))
    a.empty("rest", (0.0, -0.32, TIP_Z - 0.08))
    return a


def pouch():
    a = Asset("pouch")
    a.ao_dist = 0.2
    a.ao_strength = 0.35
    R, T = 0.30, 0.028
    th_max, ph_max = radians(46), radians(40)
    nu, nv = 12, 6

    def P(r, u, v):
        th = u * th_max
        ph = v * ph_max * sqrt(max(0.0, 1.0 - 0.70 * u ** 4))
        return Vector((r * sin(th) * cos(ph), -r * cos(th) * cos(ph), r * sin(ph)))

    bm = new_bm()
    inner = [[bm.verts.new(P(R, -1 + 2 * i / nu, -1 + 2 * j / nv)) for j in range(nv + 1)] for i in range(nu + 1)]
    outer = [[bm.verts.new(P(R + T, -1 + 2 * i / nu, -1 + 2 * j / nv)) for j in range(nv + 1)] for i in range(nu + 1)]
    for i in range(nu):
        for j in range(nv):
            u = -1 + 2 * (i + 0.5) / nu
            v = -1 + 2 * (j + 0.5) / nv
            patch = 1 if (abs(u) < 0.42 and abs(v) < 0.68) else 0
            f = bm.faces.new((inner[i][j], inner[i + 1][j], inner[i + 1][j + 1], inner[i][j + 1]))
            f.material_index = patch
            f = bm.faces.new((outer[i][j], outer[i][j + 1], outer[i + 1][j + 1], outer[i + 1][j]))
            f.material_index = patch
    for i in range(nu):
        for j in (0, nv):
            f = bm.faces.new((inner[i][j], inner[i + 1][j], outer[i + 1][j], outer[i][j]))
            f.material_index = 1
    for j in range(nv):
        for i in (0, nu):
            f = bm.faces.new((inner[i][j], inner[i][j + 1], outer[i][j + 1], outer[i][j]))
            f.material_index = 1
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    parts = [(bm, ["mat_leather", "mat_leather_dark"], 50)]
    # cord stitches along the top and bottom hems
    for j, sv in ((0, -1), (nv, 1)):
        for i in range(1, nu, 1):
            u = -1 + 2 * i / nu
            p = P(R + T + 0.004, u, sv * 0.86)
            st = icosphere(0.011, 0, scale=(1.6, 1.0, 0.7), loc=(0, 0, 0))
            xform(st, loc=p, rot=(0, 0, degrees(u * th_max)))
            parts.append((st, ["mat_rope"], 80))
    for sx in (-1, 1):
        th = sx * (th_max + radians(4.5))
        c = Vector(((R + T / 2) * sin(th), -(R + T / 2) * cos(th), 0.0))
        ring = lathe([(0.030 + 0.011 * cos(t), 0.011 * sin(t)) for t in (radians(d) for d in range(-180, 181, 60))], 10,
                     cap_bottom=False, cap_top=False)
        xform(ring, loc=c, rot=(90, 0, -sx * 40))
        parts.append((ring, ["mat_metal"], 70))
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for p, _, _ in parts:
        l, h = bounds(p)
        for k in range(3):
            lo[k] = min(lo[k], l[k])
            hi[k] = max(hi[k], h[k])
    cen = (lo + hi) / 2
    for p, mats, sm in parts:
        xform(p, loc=-cen)
        a.root.add(p, mats, smooth=sm)
    # where the centre of a rock sits when it is cradled (sphere centre of the shell)
    a.meta["rock_seat_gltf"] = [round(-cen.x, 4), round(-cen.z, 4), round(cen.y, 4)]
    a.meta["inner_radius"] = R
    return a


GENERATORS = [slingshot, pouch]
