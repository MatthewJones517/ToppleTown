"""Machine verification of exported GLBs: raw GLB parsing (ground truth for
what the engine will read) plus a re-import into a clean Blender scene."""
import json
import math
import struct
from math import sqrt, pi, cos, sin

import bpy
import bmesh
from mathutils import Vector
from mathutils.bvhtree import BVHTree

from .contract import SPECS, TOL
from .common import PALETTE, reset_scene

_COMP = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
_NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read_glb(path):
    with open(path, "rb") as fh:
        data = fh.read()
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    assert magic == b"glTF" and version == 2, "not a GLB 2 file"
    off = 12
    chunks = []
    while off < length:
        clen, ctype = struct.unpack_from("<I4s", data, off)
        chunks.append((ctype, data[off + 8: off + 8 + clen]))
        off += 8 + clen
    return json.loads(chunks[0][1]), (chunks[1][1] if len(chunks) > 1 else b"")


def accessor(j, blob, idx):
    acc = j["accessors"][idx]
    bv = j["bufferViews"][acc["bufferView"]]
    fmt = _COMP[acc["componentType"]]
    n = _NCOMP[acc["type"]]
    size = struct.calcsize(fmt) * n
    stride = bv.get("byteStride") or size
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    out = []
    for i in range(acc["count"]):
        out.append(struct.unpack_from("<%d%s" % (n, fmt), blob, base + i * stride))
    return out


def glb_info(path):
    j, blob = read_glb(path)
    errors = []
    for key in ("extensionsUsed", "extensionsRequired", "animations", "cameras", "skins", "images", "textures"):
        if j.get(key):
            errors.append("GLB contains %s: %s" % (key, j.get(key) if key.startswith("ext") else len(j[key])))
    nodes = j.get("nodes", [])
    roots = j["scenes"][j.get("scene", 0)]["nodes"]
    if len(roots) != 1:
        errors.append("expected exactly one root node, found %d" % len(roots))
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
        for key in ("rotation", "scale", "matrix"):
            if key in n:
                v = n[key]
                ident = {"rotation": [0, 0, 0, 1], "scale": [1, 1, 1]}.get(key)
                if ident is None or any(abs(a - b) > 1e-6 for a, b in zip(v, ident)):
                    errors.append("node %s has a %s" % (n.get("name"), key))

    def world(i):
        t = Vector(nodes[i].get("translation", (0, 0, 0)))
        while i in parent:
            i = parent[i]
            t += Vector(nodes[i].get("translation", (0, 0, 0)))
        return t

    info_nodes = {}
    lo = [1e18] * 3
    hi = [-1e18] * 3
    tris = 0
    mats = []
    color0 = True
    for i, n in enumerate(nodes):
        w = world(i)
        d = {"parent": nodes[parent[i]]["name"] if i in parent else None,
             "local": [round(x, 5) for x in n.get("translation", (0.0, 0.0, 0.0))],
             "world": [round(x, 5) for x in w], "mesh": "mesh" in n}
        if "mesh" in n:
            nlo = [1e18] * 3
            nhi = [-1e18] * 3
            ntris = 0
            nmats = []
            for prim in j["meshes"][n["mesh"]]["primitives"]:
                if prim.get("mode", 4) != 4:
                    errors.append("node %s has a non triangle primitive" % n["name"])
                attrs = prim["attributes"]
                if "NORMAL" not in attrs:
                    errors.append("node %s primitive without NORMAL" % n["name"])
                if "COLOR_0" not in attrs:
                    color0 = False
                for p in accessor(j, blob, attrs["POSITION"]):
                    for k in range(3):
                        v = p[k] + w[k]
                        nlo[k] = min(nlo[k], v)
                        nhi[k] = max(nhi[k], v)
                ntris += j["accessors"][prim["indices"]]["count"] // 3
                if "material" in prim:
                    nmats.append(j["materials"][prim["material"]]["name"])
                else:
                    errors.append("node %s primitive without material" % n["name"])
            d["bbox_min"] = [round(x, 5) for x in nlo]
            d["bbox_max"] = [round(x, 5) for x in nhi]
            d["triangles"] = ntris
            d["materials"] = nmats
            tris += ntris
            for m in nmats:
                if m not in mats:
                    mats.append(m)
            for k in range(3):
                lo[k] = min(lo[k], nlo[k])
                hi[k] = max(hi[k], nhi[k])
        info_nodes[n.get("name", "node%d" % i)] = d
    for m in j.get("materials", []):
        if m["name"] not in PALETTE:
            errors.append("material %s is not in the palette" % m["name"])
        if m.get("doubleSided"):
            errors.append("material %s is double sided" % m["name"])
    return {"root": nodes[roots[0]].get("name"), "nodes": info_nodes, "bbox_min": [round(x, 5) for x in lo],
            "bbox_max": [round(x, 5) for x in hi], "triangles": tris, "materials": mats, "color0": color0,
            "bytes": 0}, errors


def _fib(n):
    ga = pi * (3 - sqrt(5))
    for i in range(n):
        z = 1 - 2 * (i + 0.5) / n
        r = sqrt(max(0.0, 1 - z * z))
        yield Vector((r * cos(i * ga), r * sin(i * ga), z))


def _obj_bvh(ob):
    me = ob.data
    mw = ob.matrix_world
    return BVHTree.FromPolygons([mw @ v.co for v in me.vertices], [list(p.vertices) for p in me.polygons])


def import_glb(path):
    """Import into the current scene; returns the root object."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path, import_shading="NORMALS", merge_vertices=False)
    new = [o for o in bpy.data.objects if o not in before]
    roots = [o for o in new if o.parent is None]
    return roots[0], new


def verify(asset_id, path):
    """Returns (manifest entry, errors, warnings). Leaves the asset imported in a
    clean scene so the caller can render it."""
    spec = SPECS[asset_id]
    info, errors = glb_info(path)
    warnings = []
    reset_scene()
    root, objs = import_glb(path)
    by_name = {o.name: o for o in objs}
    bpy.context.view_layer.update()
    # --- names
    if info["root"] != asset_id or root.name != asset_id:
        errors.append("root node is %r / %r, expected %r" % (info["root"], root.name, asset_id))
    if set(by_name) != set(info["nodes"]):
        errors.append("re-import node names differ: %s vs %s" % (sorted(by_name), sorted(info["nodes"])))
    for o in objs:
        if o.type not in ("MESH", "EMPTY"):
            errors.append("unexpected object type %s (%s)" % (o.type, o.name))
    rl = info["nodes"].get(asset_id, {}).get("local", [0, 0, 0])
    if any(abs(x) > 1e-6 for x in rl):
        errors.append("root is not at identity: %s" % rl)
    for child, par in spec["children"].items():
        if child not in info["nodes"]:
            errors.append("missing required node %r" % child)
            continue
        want = par or asset_id
        if info["nodes"][child]["parent"] != want:
            errors.append("node %r has parent %r, expected %r" % (child, info["nodes"][child]["parent"], want))
    # --- re-import bbox agrees with the raw file
    lo = Vector((1e18,) * 3)
    hi = Vector((-1e18,) * 3)
    used = set()
    for o in objs:
        if o.type != "MESH":
            continue
        for m in o.data.materials:
            used.add(m.name)
        for v in o.data.vertices:
            p = o.matrix_world @ v.co
            g = (p.x, p.z, -p.y)
            for k in range(3):
                lo[k] = min(lo[k], g[k])
                hi[k] = max(hi[k], g[k])
    for k in range(3):
        if abs(lo[k] - info["bbox_min"][k]) > 1e-4 or abs(hi[k] - info["bbox_max"][k]) > 1e-4:
            errors.append("re-import bbox differs from raw GLB bbox")
            break
    if used != set(info["materials"]):
        errors.append("re-import materials differ: %s vs %s" % (sorted(used), sorted(info["materials"])))
    if not info["color0"]:
        errors.append("a primitive has no COLOR_0")
    bmin, bmax = info["bbox_min"], info["bbox_max"]
    size = [bmax[k] - bmin[k] for k in range(3)]
    # --- contract
    if info["triangles"] > spec["budget"]:
        errors.append("triangles %d over budget %d" % (info["triangles"], spec["budget"]))
    if spec["size"]:
        for k in range(3):
            h = spec["size"][k] / 2
            if abs(bmin[k] + h) > TOL or abs(bmax[k] - h) > TOL:
                errors.append("bbox axis %s is [%.4f, %.4f], expected [%.4f, %.4f]" % ("XYZ"[k], bmin[k], bmax[k], -h, h))
    if spec["ground"] and abs(bmin[1]) > 0.005:
        errors.append("ground prop bottom is at y=%.4f, expected 0" % bmin[1])
    if spec["height"] and not (spec["height"][0] <= bmax[1] - (0 if spec["ground"] else bmin[1]) <= spec["height"][1]):
        errors.append("height %.3f outside %s" % (bmax[1] - (0 if spec["ground"] else bmin[1]), spec["height"]))
    if spec["width"] and not (spec["width"][0] <= size[0] <= spec["width"][1]):
        errors.append("width %.3f outside %s" % (size[0], spec["width"]))
    for chk in spec["checks"]:
        if chk == "centered":
            for k in range(3):
                if abs(bmin[k] + bmax[k]) > 0.004:
                    errors.append("origin is not at the bbox centre (axis %s)" % "XYZ"[k])
        elif chk == "villager":
            if abs(bmin[1] + 0.45) > TOL:
                errors.append("soles at y=%.4f, expected -0.45" % bmin[1])
            if not (0.45 - TOL <= bmax[1] <= 0.60 + TOL):
                errors.append("top at y=%.4f, expected 0.45..0.60" % bmax[1])
            rmax = 0.0
            for o in objs:
                if o.type == "MESH":
                    for v in o.data.vertices:
                        p = o.matrix_world @ v.co
                        rmax = max(rmax, sqrt(p.x * p.x + p.y * p.y))
            if rmax > 0.30 + TOL:
                errors.append("footprint radius %.4f exceeds 0.30" % rmax)
            info["footprint_radius"] = round(rmax, 4)
            bb = info["nodes"].get("body", {})
            if bb and abs(bb["bbox_min"][1] + 0.45) > TOL:
                errors.append("body does not reach the soles")
            head = by_name.get("head")
            if head is not None:
                bvh = _obj_bvh(head)
                hc = head.matrix_world @ Vector((0, 0, 0.2))
                for fname in ("face_idle", "face_scared", "face_ko"):
                    fo = by_name.get(fname)
                    if fo is None:
                        continue
                    if any(abs(x) > 1e-6 for x in fo.location):
                        errors.append("%s is not at the head origin" % fname)
                    mn = 1e9
                    rot = fo.matrix_world.to_3x3()
                    for poly in fo.data.polygons:
                        c = fo.matrix_world @ poly.center
                        n = (rot @ poly.normal).normalized()
                        near_c = bvh.find_nearest(c)
                        if n.dot(near_c[1]) < 0.75:
                            continue        # skirt walls dive under the surface on purpose
                        for p in [c] + [fo.matrix_world @ fo.data.vertices[i].co for i in poly.vertices]:
                            near = bvh.find_nearest(p)
                            mn = min(mn, near[3])
                    info.setdefault("face_min_proud_mm", {})[fname] = round(mn * 1000, 2)
                    if mn < 0.004:
                        errors.append("%s sits only %.2f mm proud of the head" % (fname, mn * 1000))
        elif chk == "slingshot":
            n = info["nodes"]
            if all(k in n for k in ("tip_L", "tip_R", "rest")):
                tl, tr_, rs = n["tip_L"]["local"], n["tip_R"]["local"], n["rest"]["local"]
                if not (-0.8 <= tl[0] <= -0.7 and 0.7 <= tr_[0] <= 0.8 and 2.9 <= tl[1] <= 3.1 and 2.9 <= tr_[1] <= 3.1):
                    errors.append("tips are not near x=+-0.75, y=3.0: %s %s" % (tl, tr_))
                if not (rs[2] > 0.05 and abs(rs[0]) < 1e-6):
                    errors.append("rest must be centred and toward +Z: %s" % rs)
                for k in ("tip_L", "tip_R", "rest"):
                    if n[k]["mesh"]:
                        errors.append("%s should be an empty" % k)
        elif chk == "rock":
            o = by_name[asset_id]
            rmax = max((o.matrix_world @ v.co).length for v in o.data.vertices)
            bvh = _obj_bvh(o)
            rmin = 1e9
            for d in _fib(3000):
                hit = bvh.ray_cast(Vector((0, 0, 0)), d)
                rmin = min(rmin, hit[3] if hit[0] is not None else 0.0)
            info["radius_min"] = round(rmin, 4)
            info["radius_max"] = round(rmax, 4)
            if rmax > 0.30 + 1e-4:
                errors.append("rock max radius %.4f exceeds 0.30" % rmax)
            if rmin < 0.24:
                errors.append("rock min radius %.4f below 0.24" % rmin)
        elif chk == "fence":
            if abs(bmax[0] - 1.0) > TOL:
                errors.append("fence +X end at %.4f, expected 1.0" % bmax[0])
            if not (-1.12 <= bmin[0] <= -1.0):
                errors.append("fence -X end at %.4f" % bmin[0])
        elif chk == "platform":
            if abs(bmax[1]) > TOL or abs(bmin[1] + 3.5) > TOL:
                errors.append("platform y range [%.4f, %.4f], expected [-3.5, 0]" % (bmin[1], bmax[1]))
            for k in (0, 2):
                if abs(bmin[k] + 4.0) > TOL or abs(bmax[k] - 4.0) > TOL:
                    errors.append("platform radius is not 4.0 on axis %s" % "XYZ"[k])
            o = by_name[asset_id]
            rtop = [sqrt(v.co.x ** 2 + v.co.y ** 2) for v in o.data.vertices if abs(v.co.z) < 1e-5 and
                    (v.co.x ** 2 + v.co.y ** 2) > 1]
            if not rtop or abs(min(rtop) - 4.0) > TOL or abs(max(rtop) - 4.0) > TOL:
                errors.append("top rim radius is not exactly 4.0")
            rall = max(sqrt(v.co.x ** 2 + v.co.y ** 2) for v in o.data.vertices)
            if rall > 4.0 + TOL:
                errors.append("platform sides exceed the top radius")
    entry = {
        "file": "models/%s.glb" % asset_id,
        "category": spec["cat"],
        "bbox_min": bmin, "bbox_max": bmax,
        "size": [round(s, 5) for s in size],
        "triangles": info["triangles"], "triangle_budget": spec["budget"],
        "materials": info["materials"],
        "root_has_mesh": info["nodes"].get(asset_id, {}).get("mesh", False),
        "nodes": {k: v for k, v in info["nodes"].items() if k != asset_id},
    }
    for k in ("footprint_radius", "face_min_proud_mm", "radius_min", "radius_max"):
        if k in info:
            entry[k] = info[k]
    return entry, errors, warnings, (root, objs)
