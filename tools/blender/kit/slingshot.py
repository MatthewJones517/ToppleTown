"""The hero slingshot and its leather pouch."""
import random
from math import sin, cos, pi, radians, sqrt

import bmesh
import bpy
from mathutils import Vector, Matrix

from .common import (Asset, new_bm, lathe, tube, icosphere, displace, clip_below, skin_mesh, paint_faces, xform,
                     bounds, tri_count, shade)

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


def slingshot(levels=2, fork_budget=2500):
    a = Asset("slingshot")
    a.ao_ground = 0.0
    a.ao_dist = 0.45
    a.ao_strength = 0.65
    root = a.root
    # ---- the carved fork: skeleton -> Skin -> Subdivision
    verts = [(0.0, 0, -0.25), (0.025, 0, 0.40), (-0.02, 0, 0.92), (0.0, 0, 1.32), (0.0, 0, 1.60)]
    radii = [(0.30, 0.27), (0.25, 0.225), (0.215, 0.20), (0.22, 0.20), (0.25, 0.205)]
    edges = [(0, 1), (1, 2), (2, 3), (3, 4)]
    for sx in (-1, 1):
        base = len(verts)
        pts = [(sx * 0.30, 0, 1.92), (sx * 0.535, 0, 2.24), (sx * 0.685, 0, 2.60), (sx * TIP_X, 0, 2.88),
               (sx * TIP_X, 0, 3.10), (sx * (TIP_X + 0.01), 0, 3.36)]
        rr = [(0.18, 0.17), (0.165, 0.155), (0.155, 0.145), (0.15, 0.14), (0.15, 0.14), (0.165, 0.15)]
        verts += pts
        radii += rr
        edges += [(4, base)] + [(base + i, base + i + 1) for i in range(len(pts) - 1)]
    fork = skin_mesh(verts, edges, radii, levels=levels, root=0)
    displace(fork, 0.014, 2.2, seed=4.0, radial=False)
    # saw the prong tops off flat (slightly skewed) and show end grain
    for sx in (-1, 1):
        nrm = Vector((sx * 0.10, -0.06, 1.0)).normalized()
        geom = [g for g in fork.verts[:] + fork.edges[:] + fork.faces[:]]
        res = bmesh.ops.bisect_plane(fork, geom=geom, dist=1e-6, plane_co=(sx * TIP_X, 0, 3.2 - 0.012),
                                     plane_no=nrm, clear_outer=False, clear_inner=False)
        dead = [v for v in fork.verts if (v.co - Vector((sx * TIP_X, 0, 3.2 - 0.012))).dot(nrm) > 1e-5
                and v.co.x * sx > 0.3 and v.co.z > 2.9]
        bmesh.ops.delete(fork, geom=dead, context="VERTS")
        edges_cut = [e for e in fork.edges if e.is_boundary and e.verts[0].co.z > 2.9 and e.verts[0].co.x * sx > 0.3]
        before = set(fork.faces)
        bmesh.ops.holes_fill(fork, edges=edges_cut, sides=0)
        caps = [f for f in fork.faces if f not in before]
        for f in caps:
            f.material_index = 1
        # end grain ring
        if caps:
            r = bmesh.ops.inset_individual(fork, faces=caps, thickness=0.04, depth=0.0)
            paint_faces(fork, caps, 0.8)
    clip_below(fork, 0.0)
    tc = tri_count(fork)
    if tc > fork_budget:
        fork = _decimate(fork, fork_budget / tc)
    fork.normal_update()
    # measure before the fork is merged away
    grip = _section(fork, 0.92, -1, 1)
    tips = {sx: _section(fork, TIP_Z, 0.3 if sx > 0 else -2, 2 if sx > 0 else -0.3) for sx in (-1, 1)}
    a.meta["fork_tris"] = tri_count(fork)
    root.add(fork, ["mat_wood_light", "mat_wood_dark"], smooth=45)
    # ---- rope wrap at the grip
    coils = 7
    pitch = 0.062
    z0 = 0.92 - coils * pitch / 2
    rv, rp = grip[2] - 0.012, grip[2] + 0.034
    prof = []
    for k in range(coils):
        prof.append((rv, z0 + k * pitch))
        prof.append((rp, z0 + (k + 0.5) * pitch))
    prof.append((rv, z0 + coils * pitch))
    rope = lathe(prof, 12, cap_bottom=False, cap_top=False)
    m = Matrix.Translation((grip[0], grip[1], 0.92)) @ Matrix.Rotation(radians(5), 4, "Y") \
        @ Matrix.Translation((0, 0, -0.92))
    root.add(rope, "mat_rope", smooth=75, matrix=m)
    kn = Vector((grip[0] + 0.03, -(grip[2] + 0.045), 0.95))
    root.add(icosphere(0.05, 1, scale=(1.1, 0.8, 0.9), loc=kn), "mat_rope", smooth=70)
    for dx, dz in ((-0.06, -0.20), (0.07, -0.16)):
        tail = tube([kn, kn + Vector((dx * 0.5, -0.02, dz * 0.5)), kn + Vector((dx, 0.0, dz))], [0.02, 0.018, 0.016],
                    segs=5)
        root.add(tail, "mat_rope", smooth=70)
    # ---- leather wraps where the bands attach
    for sx in (-1, 1):
        cx, cy, r = tips[sx]
        rv, rp = r - 0.012, r + 0.03
        prof = [(rv, TIP_Z - 0.125), (rp, TIP_Z - 0.105), (rp, TIP_Z - 0.035), (rp - 0.022, TIP_Z),
                (rp, TIP_Z + 0.035), (rp, TIP_Z + 0.105), (rv, TIP_Z + 0.125)]
        wrap = lathe(prof, 10, cap_bottom=False, cap_top=False)
        for f in wrap.faces:
            f.material_index = 1 if abs(f.calc_center_median().z - TIP_Z) < 0.03 else 0
        xform(wrap, loc=(cx, cy, 0))
        root.add(wrap, ["mat_leather", "mat_leather_dark"], smooth=40)
        a.meta["tip_section_%s" % ("R" if sx > 0 else "L")] = [round(cx, 4), round(cy, 4), round(r, 4)]
    # ---- mound, stones, grass
    rng = random.Random(7)
    mound = lathe([(1.02, 0.0), (0.90, 0.09), (0.66, 0.19), (0.36, 0.26), (0.0, 0.29)], 14, cap_bottom=False)
    displace(mound, 0.05, 1.6, seed=2.0, radial=False)
    for v in mound.verts:
        v.co.z = max(v.co.z, 0.0)
    root.add(mound, "mat_dirt", smooth=60)
    for k, (ang, rad, size) in enumerate(((200, 0.74, 0.20), (255, 0.86, 0.14), (318, 0.72, 0.17), (35, 0.80, 0.19),
                                         (120, 0.78, 0.15))):
        st = icosphere(size, 1, scale=(1.15, 1.0, 0.8))
        displace(st, size * 0.22, 3.0 / size * 0.35, seed=10.0 + k)
        xform(st, loc=(rad * cos(radians(ang)), rad * sin(radians(ang)), size * 0.25), rot=(0, 0, rng.uniform(0, 360)))
        clip_below(st, 0.0)
        root.add(st, "mat_rock", smooth=40)
    for ang, rad in ((228, 0.93), (290, 0.95), (75, 0.9)):
        base = Vector((rad * cos(radians(ang)), rad * sin(radians(ang)), 0.0))
        for b in range(4):
            lean = Vector((rng.uniform(-0.1, 0.1), rng.uniform(-0.1, 0.1), 0))
            h = rng.uniform(0.2, 0.34)
            o = base + Vector((rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06), 0))
            blade = tube([o, o + lean * 0.5 + Vector((0, 0, h * 0.55)), o + lean * 1.6 + Vector((0, 0, h))],
                         [0.03, 0.022, 0.0], segs=3, cap_start=False)
            root.add(blade, "mat_grass", smooth=80)
    # ---- attachment points
    a.empty("tip_L", (-TIP_X, 0.0, TIP_Z))
    a.empty("tip_R", (TIP_X, 0.0, TIP_Z))
    a.empty("rest", (0.0, -0.32, TIP_Z - 0.08))
    return a


def pouch():
    a = Asset("pouch")
    a.ao_dist = 0.2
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
