"""Shared helpers for the slingshot art kit. Blender 5.x Python API.

Conventions
-----------
* Everything is authored in Blender axes (Z up, the front of anything with a
  face is -Y). The glTF exporter converts to +Y up, so Blender (x, y, z)
  becomes glTF (x, z, -y).
* Geometry helpers return a fresh bmesh that owns a float colour loop layer
  called "paint" (default white). Paint is multiplied into the baked vertex
  colour at the end, so parts can carry hand painted tints (end grain rings).
* An Asset is a tree of Nodes. Each node accumulates parts in asset space and
  becomes one Blender object (one glTF node) on finalize.
"""
import math
import os
import random
from math import sin, cos, pi, radians, sqrt

import bpy
import bmesh
from mathutils import Vector, Matrix, noise
from mathutils.bvhtree import BVHTree

# --------------------------------------------------------------------------
# Palette: material name -> (sRGB hex, roughness, metallic). Names are a
# contract with the game code; never rename, only add.
# --------------------------------------------------------------------------
PALETTE = {
    # building blocks
    "mat_wood_light": ("#E3A85F", 0.75, 0.0),
    "mat_wood_dark": ("#A9642F", 0.80, 0.0),
    "mat_stone": ("#A9B6C6", 0.85, 0.0),
    "mat_stone_dark": ("#74859B", 0.90, 0.0),
    "mat_glass": ("#8FE3CB", 0.12, 0.0),
    "mat_glass_edge": ("#C6F8E8", 0.10, 0.0),
    "mat_glass_shine": ("#F4FFFB", 0.05, 0.0),
    "mat_tnt_red": ("#E5392D", 0.60, 0.0),
    "mat_tnt_dark": ("#8F1F1C", 0.65, 0.0),
    "mat_tnt_text": ("#FFE9A6", 0.60, 0.0),
    "mat_roof_red": ("#D2553F", 0.70, 0.0),
    # little people
    "mat_skin": ("#FFCDA0", 0.60, 0.0),
    "mat_eye_white": ("#FFFFFF", 0.30, 0.0),
    "mat_eye_black": ("#1E1A28", 0.25, 0.0),
    "mat_brow": ("#4B2E22", 0.60, 0.0),
    "mat_mouth": ("#6A1D2B", 0.50, 0.0),
    "mat_tongue": ("#FF7183", 0.45, 0.0),
    "mat_blush": ("#FF9A8F", 0.60, 0.0),
    "mat_cloth_blue": ("#3F7FD9", 0.70, 0.0),
    "mat_cloth_red": ("#D9362F", 0.70, 0.0),
    "mat_cloth_purple": ("#7B48C4", 0.70, 0.0),
    "mat_cloth_teal": ("#22B5AD", 0.70, 0.0),
    "mat_cloth_yellow": ("#FFC53A", 0.70, 0.0),
    "mat_cloth_cream": ("#F5E7C9", 0.75, 0.0),
    "mat_fur": ("#FFF7EC", 0.90, 0.0),
    "mat_straw": ("#EDCB5C", 0.85, 0.0),
    "mat_shoe": ("#5C3B29", 0.65, 0.0),
    "mat_metal": ("#BCC8D4", 0.35, 0.90),
    "mat_metal_dark": ("#6D7887", 0.40, 0.90),
    "mat_gold": ("#FFC640", 0.30, 1.00),
    "mat_gem_red": ("#E9284C", 0.15, 0.0),
    "mat_gem_blue": ("#2F8CFF", 0.15, 0.0),
    # slingshot
    "mat_rope": ("#DDBD80", 0.90, 0.0),
    "mat_leather": ("#B06A3C", 0.70, 0.0),
    "mat_leather_dark": ("#7A4426", 0.70, 0.0),
    "mat_dirt": ("#93694A", 0.95, 0.0),
    "mat_rock_ammo": ("#857A70", 0.85, 0.0),
    # environment
    "mat_trunk": ("#8B5A3A", 0.85, 0.0),
    "mat_leaf": ("#5DC04B", 0.80, 0.0),
    "mat_leaf_light": ("#93DB5C", 0.80, 0.0),
    "mat_leaf_dark": ("#2F9150", 0.80, 0.0),
    "mat_blossom": ("#FF9DC3", 0.80, 0.0),
    "mat_blossom_light": ("#FFCBDF", 0.80, 0.0),
    "mat_grass": ("#7DCC4B", 0.90, 0.0),
    "mat_rock": ("#B3A38C", 0.90, 0.0),
    "mat_rock_dark": ("#8E7C69", 0.90, 0.0),
    "mat_moss": ("#70B041", 0.90, 0.0),
    "mat_cloud": ("#FFFFFF", 0.95, 0.0),
    "mat_hill": ("#9CD975", 0.95, 0.0),
    "mat_mountain": ("#8EA2D2", 0.95, 0.0),
    "mat_snow": ("#F7FBFF", 0.80, 0.0),
    "mat_stem": ("#4FA93E", 0.80, 0.0),
    "mat_petal_white": ("#FFFFFF", 0.70, 0.0),
    "mat_petal_red": ("#FF5B5F", 0.70, 0.0),
    "mat_flower_center": ("#FFC93E", 0.70, 0.0),
    "mat_mushroom_cap": ("#E6382F", 0.55, 0.0),
    "mat_mushroom_stem": ("#F6EAD3", 0.80, 0.0),
    "mat_mushroom_dot": ("#FFFFFF", 0.60, 0.0),
    "mat_berry": ("#E9284C", 0.40, 0.0),
    "mat_plaster": ("#F4EAD7", 0.90, 0.0),
    "mat_sail": ("#F8F0DE", 0.85, 0.0),
    "mat_window": ("#3C4B67", 0.30, 0.0),
}

AO_TINT = (0.46, 0.42, 0.56)      # occluded colour multiplier (cool violet)
SKY_TINT = (0.62, 0.64, 0.80)     # colour multiplier for downward facing parts


def _lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def hex_to_linear(h):
    h = h.lstrip("#")
    return tuple(_lin(int(h[i:i + 2], 16) / 255.0) for i in (0, 2, 4))


def G(x, y, z):
    """glTF axes (x, y up, z toward camera) -> Blender vector."""
    return Vector((x, -z, y))


def to_gltf(v):
    return (v[0], v[2], -v[1])


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def get_material(name):
    m = bpy.data.materials.get(name)
    if m is not None:
        return m
    if name not in PALETTE:
        raise KeyError("material %r is not in the palette" % name)
    hexc, rough, metal = PALETTE[name]
    lin = hex_to_linear(hexc)
    m = bpy.data.materials.new(name)
    bsdf = None
    for n in m.node_tree.nodes:
        if n.bl_idname == "ShaderNodeBsdfPrincipled":
            bsdf = n
    bsdf.inputs["Base Color"].default_value = (lin[0], lin[1], lin[2], 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    m.diffuse_color = (lin[0], lin[1], lin[2], 1.0)
    m.use_backface_culling = True   # exports doubleSided = false
    return m


# --------------------------------------------------------------------------
# bmesh primitives
# --------------------------------------------------------------------------
def new_bm():
    bm = bmesh.new()
    bm.loops.layers.float_color.new("paint")
    return bm


def paint_layer(bm):
    return bm.loops.layers.float_color["paint"]


def paint_faces(bm, faces, rgb):
    lay = paint_layer(bm)
    if isinstance(rgb, (int, float)):
        rgb = (rgb, rgb, rgb)
    for f in faces:
        for l in f.loops:
            l[lay] = (rgb[0], rgb[1], rgb[2], 1.0)


def shade(bm, angle=35.0):
    """Smooth shade with sharp edges above the given dihedral angle."""
    lim = radians(angle)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2:
            e.smooth = e.calc_face_angle(0.0) <= lim
        else:
            e.smooth = True


def shade_flat(bm):
    for f in bm.faces:
        f.smooth = False


def set_mat(bm, fn):
    """fn(face) -> material index."""
    for f in bm.faces:
        f.material_index = fn(f)


def xform(bm, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    """Scale, then rotate (XYZ euler, degrees), then translate."""
    m = Matrix.Translation(Vector(loc))
    m = m @ Matrix.Rotation(radians(rot[2]), 4, "Z") @ Matrix.Rotation(radians(rot[1]), 4, "Y") \
        @ Matrix.Rotation(radians(rot[0]), 4, "X")
    m = m @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    bm.transform(m)
    neg = scale[0] * scale[1] * scale[2] < 0
    if neg:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
    bm.normal_update()
    return bm


def lathe(profile, segs=16, cap_bottom=True, cap_top=True, phase=0.0, rfunc=None):
    """Revolve (r, z) profile (bottom to top) around Z. r == 0 makes a pole.
    rfunc(angle, z, r) -> r allows per angle modulation."""
    bm = new_bm()
    rings = []
    for (r, z) in profile:
        if r < 1e-7:
            rings.append([bm.verts.new((0.0, 0.0, z))])
        else:
            ring = []
            for i in range(segs):
                a = phase + 2 * pi * i / segs
                rr = rfunc(a, z, r) if rfunc else r
                ring.append(bm.verts.new((rr * cos(a), rr * sin(a), z)))
            rings.append(ring)
    for a, b in zip(rings, rings[1:]):
        if len(a) == 1 and len(b) == 1:
            continue
        for i in range(segs):
            j = (i + 1) % segs
            if len(a) == 1:
                bm.faces.new((a[0], b[j], b[i]))
            elif len(b) == 1:
                bm.faces.new((a[i], a[j], b[0]))
            else:
                bm.faces.new((a[i], a[j], b[j], b[i]))
    if cap_bottom and len(rings[0]) > 1:
        bm.faces.new(list(reversed(rings[0])))
    if cap_top and len(rings[-1]) > 1:
        bm.faces.new(rings[-1])
    bm.normal_update()
    return bm


def tube(path, radii, segs=8, cap_start=True, cap_end=True, squash=1.0, ref=None):
    """Sweep a circle along a polyline with parallel transport frames."""
    bm = new_bm()
    pts = [Vector(p) for p in path]
    n = len(pts)
    if not isinstance(radii, (list, tuple)):
        radii = [radii] * n
    tans = []
    for i in range(n):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, n - 1)]
        tans.append((b - a).normalized())
    t0 = tans[0]
    if ref is None:
        ref = Vector((0, 1, 0)) if abs(t0.y) < 0.9 else Vector((1, 0, 0))
    ref = Vector(ref)
    u = (ref - t0 * ref.dot(t0)).normalized()
    rings = []
    for i in range(n):
        t = tans[i]
        if i > 0:
            q = tans[i - 1].rotation_difference(t)
            u = q @ u
            u = (u - t * u.dot(t)).normalized()
        v = t.cross(u)
        r = radii[i]
        if r < 1e-7:
            rings.append([bm.verts.new(pts[i])])
        else:
            rings.append([bm.verts.new(pts[i] + (u * cos(2 * pi * k / segs) + v * sin(2 * pi * k / segs) * squash) * r)
                          for k in range(segs)])
    for a, b in zip(rings, rings[1:]):
        if len(a) == 1 and len(b) == 1:
            continue
        for i in range(segs):
            j = (i + 1) % segs
            if len(a) == 1:
                bm.faces.new((a[0], b[j], b[i]))
            elif len(b) == 1:
                bm.faces.new((a[i], a[j], b[0]))
            else:
                bm.faces.new((a[i], a[j], b[j], b[i]))
    if cap_start and len(rings[0]) > 1:
        bm.faces.new(list(reversed(rings[0])))
    if cap_end and len(rings[-1]) > 1:
        bm.faces.new(rings[-1])
    bm.normal_update()
    return bm


def rbox(size, bevel=0.03, segs=2):
    """Box centred on the origin with inward bevels (bounding box is exact)."""
    bm = new_bm()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
    if bevel > 0:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel, offset_type="OFFSET", segments=segs,
                        profile=0.5, affect="EDGES", clamp_overlap=True)
    bm.normal_update()
    return bm


def loft(loops, cap_start=True, cap_end=True, band_mats=None, cap_mats=(0, 0), band_paint=None,
         cap_paint=(None, None), recalc=True):
    """Skin a list of point loops (all the same length) with quads."""
    bm = new_bm()
    lay = paint_layer(bm)
    rings = [[bm.verts.new(Vector(p)) for p in loop] for loop in loops]
    n = len(loops[0])
    for k, (a, b) in enumerate(zip(rings, rings[1:])):
        for i in range(n):
            j = (i + 1) % n
            f = bm.faces.new((a[i], a[j], b[j], b[i]))
            if band_mats:
                f.material_index = band_mats[k]
            if band_paint and band_paint[k] is not None:
                c = band_paint[k]
                for l in f.loops:
                    l[lay] = (c, c, c, 1.0)
    if cap_start:
        f = bm.faces.new(list(reversed(rings[0])))
        f.material_index = cap_mats[0]
        if cap_paint[0] is not None:
            paint_faces(bm, [f], cap_paint[0])
    if cap_end:
        f = bm.faces.new(rings[-1])
        f.material_index = cap_mats[1]
        if cap_paint[1] is not None:
            paint_faces(bm, [f], cap_paint[1])
    if recalc:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.normal_update()
    return bm


def icosphere(radius=1.0, level=2, scale=(1, 1, 1), loc=(0, 0, 0)):
    """level 0 = 20 tris, 1 = 80, 2 = 320, 3 = 1280."""
    bm = new_bm()
    bmesh.ops.create_icosphere(bm, subdivisions=level + 1, radius=radius)
    for v in bm.verts:
        v.co = Vector((v.co.x * scale[0] + loc[0], v.co.y * scale[1] + loc[1], v.co.z * scale[2] + loc[2]))
    bm.normal_update()
    return bm


def prism(poly2d, z0, z1, mat_top=0, mat_side=0, bottom=False):
    """Extrude a CCW 2D polygon (x, y) from z0 to z1. Top n-gon may be concave."""
    bm = new_bm()
    lo = [bm.verts.new((p[0], p[1], z0)) for p in poly2d]
    hi = [bm.verts.new((p[0], p[1], z1)) for p in poly2d]
    n = len(poly2d)
    for i in range(n):
        j = (i + 1) % n
        f = bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
        f.material_index = mat_side
    f = bm.faces.new(hi)
    f.material_index = mat_top
    if bottom:
        f = bm.faces.new(list(reversed(lo)))
        f.material_index = mat_side
    bm.normal_update()
    return bm


def displace(bm, amp, freq, seed=0.0, center=None, radial=True):
    """Deterministic Perlin displacement. radial: along the direction from center."""
    off = Vector((seed * 13.37, seed * 7.77 + 3.1, seed * 3.33 - 1.7))
    c = Vector(center) if center is not None else Vector((0, 0, 0))
    bm.normal_update()
    moves = []
    for v in bm.verts:
        n = noise.noise(v.co * freq + off)
        d = (v.co - c)
        d = d.normalized() if radial and d.length > 1e-9 else v.normal
        moves.append(d * (amp * n))
    for v, m in zip(bm.verts, moves):
        v.co += m
    bm.normal_update()
    return bm


def squash_below(bm, z, factor):
    """Compress everything below height z toward z (flat-ish bottoms)."""
    for v in bm.verts:
        if v.co.z < z:
            v.co.z = z + (v.co.z - z) * factor


def clip_below(bm, z=0.0, cap=False, mat=0):
    """Remove everything below the plane Z = z."""
    res = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-6,
                                 plane_co=(0, 0, z), plane_no=(0, 0, 1), clear_inner=True, clear_outer=False)
    if cap:
        edges = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
        before = set(bm.faces)
        bmesh.ops.holes_fill(bm, edges=edges, sides=0)
        for f in bm.faces:
            if f not in before:
                f.material_index = mat
    bm.normal_update()
    return bm


def floor_clamp(bm, z=0.0):
    """Nothing below the ground plane."""
    for v in bm.verts:
        if v.co.z < z:
            v.co.z = z
    bm.normal_update()
    return bm


def bm_bvh(bm):
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    return BVHTree.FromBMesh(bm, epsilon=0.0)


_INSIDE_DIR = Vector((0.371, 0.533, 0.761)).normalized()


def point_inside(bvh, p):
    count = 0
    o = Vector(p)
    for _ in range(64):
        hit = bvh.ray_cast(o, _INSIDE_DIR)
        if hit[0] is None:
            break
        count += 1
        o = hit[0] + _INSIDE_DIR * 1e-5
    return count % 2 == 1


def cull_interior(parts):
    """Delete faces of each closed part that lie completely inside another part."""
    bvhs = [bm_bvh(bm) for bm in parts]
    for i, bm in enumerate(parts):
        dead = []
        inside_cache = {}
        for f in bm.faces:
            pts = [v for v in f.verts]
            for j, bvh in enumerate(bvhs):
                if j == i:
                    continue
                ok = True
                for v in pts:
                    key = (v.index, j)
                    if key not in inside_cache:
                        inside_cache[key] = point_inside(bvh, v.co)
                    if not inside_cache[key]:
                        ok = False
                        break
                if ok and point_inside(bvh, f.calc_center_median()):
                    dead.append(f)
                    break
        if dead:
            bmesh.ops.delete(bm, geom=dead, context="FACES")
    return parts


def bounds(bm):
    xs = [v.co.x for v in bm.verts]
    ys = [v.co.y for v in bm.verts]
    zs = [v.co.z for v in bm.verts]
    return Vector((min(xs), min(ys), min(zs))), Vector((max(xs), max(ys), max(zs)))


def tri_count(bm):
    return sum(len(f.verts) - 2 for f in bm.faces)


def skin_mesh(verts, edges, radii, levels=2, root=0):
    """Organic branching tubes through the Skin + Subdivision modifiers."""
    me = bpy.data.meshes.new("_skin")
    me.from_pydata([tuple(v) for v in verts], edges, [])
    ob = bpy.data.objects.new("_skin", me)
    bpy.context.scene.collection.objects.link(ob)
    ob.modifiers.new("skin", "SKIN")
    sv = me.skin_vertices[0].data
    for i, r in enumerate(radii):
        sv[i].radius = (r, r) if isinstance(r, (int, float)) else tuple(r)
        sv[i].use_root = (i == root)
    if levels > 0:
        sub = ob.modifiers.new("sub", "SUBSURF")
        sub.levels = levels
        sub.render_levels = levels
    dg = bpy.context.evaluated_depsgraph_get()
    me2 = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
    bm = new_bm()
    bm.from_mesh(me2)
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    bpy.data.meshes.remove(me2)
    bm.normal_update()
    return bm


def _ckey(co):
    return (round(co.x, 5), round(co.y, 5), round(co.z, 5))


def merge_into(dst, src, slot_map=None, matrix=None):
    """Copy src into dst in a canonical element order. Some bmesh operators
    (bevel, bisect) return elements in an order that varies from run to run;
    sorting here keeps the exported files byte for byte reproducible."""
    dl = paint_layer(dst)
    sl = src.loops.layers.float_color.get("paint")
    vmap = {}
    for v in sorted(src.verts, key=lambda v: _ckey(v.co)):
        vmap[v] = dst.verts.new(matrix @ v.co if matrix is not None else v.co)
    for f in sorted(src.faces, key=lambda f: (_ckey(f.calc_center_median()), _ckey(f.normal), len(f.verts))):
        vs = list(f.verts)
        ls = list(f.loops)
        k = min(range(len(vs)), key=lambda i: _ckey(vs[i].co))
        vs = vs[k:] + vs[:k]
        ls = ls[k:] + ls[:k]
        try:
            nf = dst.faces.new([vmap[v] for v in vs])
        except ValueError:
            continue
        nf.smooth = f.smooth
        nf.material_index = slot_map[f.material_index] if slot_map else f.material_index
        if sl is not None:
            for ln, lo in zip(nf.loops, ls):
                ln[dl] = lo[sl]
    for e in src.edges:
        if not e.smooth:
            ne = dst.edges.get((vmap[e.verts[0]], vmap[e.verts[1]]))
            if ne is not None:
                ne.smooth = False


# --------------------------------------------------------------------------
# Asset tree
# --------------------------------------------------------------------------
class Node:
    def __init__(self, name, parent=None, origin=(0, 0, 0), empty=False, ao_cast=True, ao_recv=True,
                 weighted=False):
        self.name = name
        self.parent = parent
        self.origin = Vector(origin)
        self.empty = empty
        self.ao_cast = ao_cast
        self.ao_recv = ao_recv
        self.weighted = weighted
        self.bm = None if empty else new_bm()
        self.mats = []

    def slot(self, mat):
        if mat not in PALETTE:
            raise KeyError("material %r is not in the palette" % mat)
        if mat not in self.mats:
            self.mats.append(mat)
        return self.mats.index(mat)

    def add(self, bm, mats, smooth=35.0, matrix=None, free=True):
        """Merge a part. mats: one name, or a list indexed by face.material_index.
        smooth: dihedral limit in degrees, 'flat', or None to keep flags."""
        if isinstance(mats, str):
            mats = [mats]
        if smooth == "flat":
            shade_flat(bm)
        elif smooth is not None:
            bm.normal_update()
            shade(bm, smooth)
        used = {f.material_index for f in bm.faces}
        slot_map = [self.slot(m) if i in used else 0 for i, m in enumerate(mats)]
        merge_into(self.bm, bm, slot_map, matrix)
        if free:
            bm.free()


class Asset:
    def __init__(self, asset_id, root_empty=False, weighted=False):
        self.id = asset_id
        self.root = Node(asset_id, empty=root_empty, weighted=weighted)
        self.nodes = [self.root]
        # vertex colour bake settings
        self.ao_strength = 0.60
        self.ao_dist = None        # None = automatic from asset size
        self.ao_gain = 2.1
        self.ao_ground = None      # Z of a virtual ground plane that occludes
        self.sky = 0.0             # 0..1 extra darkening of downward facing parts
        self.meta = {}             # extra data for the manifest
        self.notes = []

    def node(self, name, parent=None, origin=(0, 0, 0), **kw):
        n = Node(name, parent=parent or self.root, origin=origin, **kw)
        self.nodes.append(n)
        return n

    def empty(self, name, pos, parent=None):
        return self.node(name, parent=parent, origin=pos, empty=True)


_HEMI = []


def _hemi_dirs(k=20):
    if not _HEMI:
        ga = pi * (3.0 - sqrt(5.0))
        for i in range(k):
            u = (i + 0.5) / k
            st = sqrt(u)          # cosine weighted
            ct = sqrt(1.0 - u)
            ph = i * ga
            _HEMI.append((st * cos(ph), st * sin(ph), ct))
    return _HEMI


def _basis(n):
    a = Vector((1, 0, 0)) if abs(n.x) < 0.8 else Vector((0, 1, 0))
    t = n.cross(a).normalized()
    b = n.cross(t)
    return t, b


def finalize(asset):
    """Create Blender objects for the asset in the current (empty) scene."""
    scene = bpy.context.scene
    objs = {}
    for node in asset.nodes:
        if node.empty:
            ob = bpy.data.objects.new(node.name, None)
            ob.empty_display_size = 0.1
        else:
            bm = node.bm
            if len(bm.faces) == 0:
                raise RuntimeError("%s: node %s has no geometry" % (asset.id, node.name))
            bmesh.ops.translate(bm, verts=bm.verts[:], vec=-node.origin)
            bm.normal_update()
            me = bpy.data.meshes.new(node.name if node is not asset.root else asset.id)
            bm.to_mesh(me)
            bm.free()
            node.bm = None
            for m in node.mats:
                me.materials.append(get_material(m))
            ob = bpy.data.objects.new(node.name, me)
        scene.collection.objects.link(ob)
        if node.parent is not None:
            ob.parent = objs[node.parent.name]
            ob.location = node.origin - node.parent.origin
        else:
            ob.location = node.origin
        objs[node.name] = ob
    bpy.context.view_layer.update()
    # face weighted normals for hard surface nodes
    for node in asset.nodes:
        if node.empty or not node.weighted:
            continue
        ob = objs[node.name]
        md = ob.modifiers.new("wn", "WEIGHTED_NORMAL")
        md.keep_sharp = True
        md.weight = 100
        md.mode = "FACE_AREA"
        dg = bpy.context.evaluated_depsgraph_get()
        me2 = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
        old = ob.data
        name = old.name
        ob.modifiers.clear()
        ob.data = me2
        bpy.data.meshes.remove(old)
        me2.name = name
    bpy.context.view_layer.update()
    bake_colors(asset, objs)
    return objs


def bake_colors(asset, objs):
    """Bake soft ambient occlusion (ray cast) times paint into a corner colour
    attribute named Color, which the glTF exporter writes as COLOR_0."""
    verts = []
    polys = []
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for node in asset.nodes:
        if node.empty:
            continue
        ob = objs[node.name]
        mw = ob.matrix_world
        base = len(verts)
        for v in ob.data.vertices:
            p = mw @ v.co
            verts.append(p)
            for k in range(3):
                lo[k] = min(lo[k], p[k])
                hi[k] = max(hi[k], p[k])
        if node.ao_cast:
            for p in ob.data.polygons:
                polys.append([base + i for i in p.vertices])
    size = max(hi - lo)
    if asset.ao_ground is not None:
        g = asset.ao_ground
        s = size * 20
        base = len(verts)
        verts += [Vector((-s, -s, g)), Vector((s, -s, g)), Vector((s, s, g)), Vector((-s, s, g))]
        polys.append([base, base + 1, base + 2, base + 3])
    bvh = BVHTree.FromPolygons(verts, polys, all_triangles=False, epsilon=0.0)
    dist = asset.ao_dist if asset.ao_dist else max(0.05, 0.30 * size)
    eps = max(1e-4, dist * 0.004)
    dirs = _hemi_dirs()
    kn = len(dirs)
    for node in asset.nodes:
        if node.empty:
            continue
        ob = objs[node.name]
        me = ob.data
        mw = ob.matrix_world
        rot = mw.to_3x3()
        paint = me.color_attributes.get("paint")
        nloops = len(me.loops)
        pvals = [(1.0, 1.0, 1.0)] * nloops
        if paint is not None:
            pvals = [tuple(d.color[:3]) for d in paint.data]
        occ_sum = [0.0] * len(me.vertices)
        occ_cnt = [0] * len(me.vertices)
        vnorm = [None] * len(me.vertices)
        if node.ao_recv:
            for poly in me.polygons:
                n = (rot @ poly.normal).normalized()
                c = mw @ poly.center
                t, b = _basis(n)
                for vi in poly.vertices:
                    p = mw @ me.vertices[vi].co
                    o = p + (c - p) * 0.12 + n * eps
                    acc = 0.0
                    for d in dirs:
                        dv = t * d[0] + b * d[1] + n * d[2]
                        hit = bvh.ray_cast(o, dv, dist)
                        if hit[0] is not None:
                            acc += 1.0 - hit[3] / dist
                    occ_sum[vi] += acc / kn
                    occ_cnt[vi] += 1
        if asset.sky > 0:
            for v in me.vertices:
                vnorm[v.index] = (rot @ v.normal).normalized()
        col = me.color_attributes.new("Color", "FLOAT_COLOR", "CORNER")
        for li, loop in enumerate(me.loops):
            vi = loop.vertex_index
            r, g, b_ = pvals[li]
            if node.ao_recv and occ_cnt[vi]:
                o = min(1.0, (occ_sum[vi] / occ_cnt[vi]) * asset.ao_gain) * asset.ao_strength
                r *= 1.0 + (AO_TINT[0] - 1.0) * o
                g *= 1.0 + (AO_TINT[1] - 1.0) * o
                b_ *= 1.0 + (AO_TINT[2] - 1.0) * o
            if asset.sky > 0 and node.ao_recv:
                s = (1.0 - (0.5 + 0.5 * vnorm[vi].z)) * asset.sky
                r *= 1.0 + (SKY_TINT[0] - 1.0) * s
                g *= 1.0 + (SKY_TINT[1] - 1.0) * s
                b_ *= 1.0 + (SKY_TINT[2] - 1.0) * s
            col.data[li].color = (min(1.0, r), min(1.0, g), min(1.0, b_), 1.0)
        if paint is not None:
            me.color_attributes.remove(paint)
        col = me.color_attributes.get("Color")
        me.color_attributes.active_color = col
        me.color_attributes.render_color_index = me.color_attributes.find("Color")
        me.update()


def export_glb(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", export_yup=True, export_apply=True,
        export_animations=False, export_cameras=False, export_lights=False,
        export_skins=False, export_morph=False, export_extras=False,
        export_normals=True, export_tangents=False, export_texcoords=False,
        export_materials="EXPORT", export_image_format="NONE",
        export_vertex_color="ACTIVE", export_all_vertex_colors=False,
        export_draco_mesh_compression_enable=False, export_meshopt_compression_enable=False,
        use_selection=False)
