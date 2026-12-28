"""Machine verification of exported GLBs: raw GLB parsing (ground truth for
what the engine will read) plus a re-import into a clean Blender scene.

Positions and sizes are checked in glTF axes (X, Y up, Z), as the contract states them."""
import json
import struct
from math import sqrt, pi, cos, sin

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

from .contract import SPECS, TOLERANCE
from .common import PALETTE, reset_scene

# glTF accessor componentType -> struct format character, and accessor type -> number of components
_COMPONENT_FORMAT = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
_COMPONENT_COUNT = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
_TRIANGLES_MODE = 4     # glTF primitive mode, and what a primitive that names no mode is
_AXIS_NAMES = "XYZ"
_FACE_NODE_NAMES = ("face_idle", "face_scared", "face_ko")


def read_glb(path):
    """Returns (the glTF JSON as a dict, the binary buffer) of a .glb file."""
    with open(path, "rb") as fh:
        data = fh.read()
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    assert magic == b"glTF" and version == 2, "not a GLB 2 file"
    offset = 12     # after the 12 byte file header come the chunks, each with an 8 byte header of its own
    chunks = []
    while offset < length:
        chunk_length, chunk_type = struct.unpack_from("<I4s", data, offset)
        chunks.append((chunk_type, data[offset + 8: offset + 8 + chunk_length]))
        offset += 8 + chunk_length
    return json.loads(chunks[0][1]), (chunks[1][1] if len(chunks) > 1 else b"")


def read_accessor(gltf, buffer, accessor_index):
    """The elements of one glTF accessor, each as a tuple of numbers."""
    accessor = gltf["accessors"][accessor_index]
    buffer_view = gltf["bufferViews"][accessor["bufferView"]]
    component_format = _COMPONENT_FORMAT[accessor["componentType"]]
    component_count = _COMPONENT_COUNT[accessor["type"]]
    element_size = struct.calcsize(component_format) * component_count
    stride = buffer_view.get("byteStride") or element_size
    start = buffer_view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    elements = []
    for i in range(accessor["count"]):
        elements.append(struct.unpack_from("<%d%s" % (component_count, component_format), buffer, start + i * stride))
    return elements


def _transform_errors(node):
    """A node may only be moved: an error for each rotation, scale or matrix it has that is not the identity."""
    errors = []
    for key in ("rotation", "scale", "matrix"):
        if key in node:
            identity = {"rotation": [0, 0, 0, 1], "scale": [1, 1, 1]}.get(key)      # no matrix is accepted
            if identity is None or any(abs(a - b) > 1e-6 for a, b in zip(node[key], identity)):
                errors.append("node %s has a %s" % (node.get("name"), key))
    return errors


def _inspect_mesh(gltf, buffer, node, world_translation, errors):
    """Reads the mesh of one node and appends what is wrong with it to errors.

    Returns (lowest corner, highest corner, triangle count, material names, whether all primitives have COLOR_0);
    the corners are in world space."""
    lowest = [1e18] * 3
    highest = [-1e18] * 3
    triangle_count = 0
    material_names = []
    has_color0 = True
    for primitive in gltf["meshes"][node["mesh"]]["primitives"]:
        if primitive.get("mode", _TRIANGLES_MODE) != _TRIANGLES_MODE:
            errors.append("node %s has a non triangle primitive" % node["name"])
        attributes = primitive["attributes"]
        if "NORMAL" not in attributes:
            errors.append("node %s primitive without NORMAL" % node["name"])
        if "COLOR_0" not in attributes:
            has_color0 = False
        for position in read_accessor(gltf, buffer, attributes["POSITION"]):
            for axis in range(3):
                coordinate = position[axis] + world_translation[axis]
                lowest[axis] = min(lowest[axis], coordinate)
                highest[axis] = max(highest[axis], coordinate)
        triangle_count += gltf["accessors"][primitive["indices"]]["count"] // 3
        if "material" in primitive:
            material_names.append(gltf["materials"][primitive["material"]]["name"])
        else:
            errors.append("node %s primitive without material" % node["name"])
    return lowest, highest, triangle_count, material_names, has_color0


def inspect_glb(path):
    """Read a .glb straight from its bytes. Returns (info, errors).

    info: the root name, a dict per node, the bounding box, the triangle count and the materials.
    errors: everything in the file that the engine is not meant to get."""
    gltf, buffer = read_glb(path)
    errors = []
    for key in ("extensionsUsed", "extensionsRequired", "animations", "cameras", "skins", "images", "textures"):
        if gltf.get(key):
            errors.append("GLB contains %s: %s" % (key, gltf.get(key) if key.startswith("ext") else len(gltf[key])))
    nodes = gltf.get("nodes", [])
    root_indices = gltf["scenes"][gltf.get("scene", 0)]["nodes"]
    if len(root_indices) != 1:
        errors.append("expected exactly one root node, found %d" % len(root_indices))
    parent_of = {}      # node index -> index of its parent
    for index, node in enumerate(nodes):
        for child_index in node.get("children", []):
            parent_of[child_index] = index
        errors += _transform_errors(node)

    def world_translation_of(index):
        translation = Vector(nodes[index].get("translation", (0, 0, 0)))
        while index in parent_of:
            index = parent_of[index]
            translation += Vector(nodes[index].get("translation", (0, 0, 0)))
        return translation

    node_infos = {}
    lowest = [1e18] * 3
    highest = [-1e18] * 3
    triangle_count = 0
    material_names = []
    all_have_color0 = True
    for index, node in enumerate(nodes):
        world_translation = world_translation_of(index)
        node_info = {"parent": nodes[parent_of[index]]["name"] if index in parent_of else None,
                     "local": [round(x, 5) for x in node.get("translation", (0.0, 0.0, 0.0))],
                     "world": [round(x, 5) for x in world_translation], "mesh": "mesh" in node}
        if "mesh" in node:
            node_lowest, node_highest, node_triangle_count, node_material_names, has_color0 = _inspect_mesh(
                gltf, buffer, node, world_translation, errors)
            all_have_color0 = all_have_color0 and has_color0
            node_info["bbox_min"] = [round(x, 5) for x in node_lowest]
            node_info["bbox_max"] = [round(x, 5) for x in node_highest]
            node_info["triangles"] = node_triangle_count
            node_info["materials"] = node_material_names
            triangle_count += node_triangle_count
            for name in node_material_names:
                if name not in material_names:
                    material_names.append(name)
            for axis in range(3):
                lowest[axis] = min(lowest[axis], node_lowest[axis])
                highest[axis] = max(highest[axis], node_highest[axis])
        node_infos[node.get("name", "node%d" % index)] = node_info
    for material in gltf.get("materials", []):
        if material["name"] not in PALETTE:
            errors.append("material %s is not in the palette" % material["name"])
        if material.get("doubleSided"):
            errors.append("material %s is double sided" % material["name"])
    info = {"root": nodes[root_indices[0]].get("name"), "nodes": node_infos,
            "bbox_min": [round(x, 5) for x in lowest], "bbox_max": [round(x, 5) for x in highest],
            "triangles": triangle_count, "materials": material_names, "color0": all_have_color0, "bytes": 0}
    return info, errors


def _sphere_directions(count):
    """Unit vectors spread evenly over the whole sphere (a Fibonacci spiral)."""
    golden_angle = pi * (3 - sqrt(5))
    for i in range(count):
        z = 1 - 2 * (i + 0.5) / count
        ring_radius = sqrt(max(0.0, 1 - z * z))
        yield Vector((ring_radius * cos(i * golden_angle), ring_radius * sin(i * golden_angle), z))


def _object_bvh_tree(obj):
    """Blender's spatial index of the object's mesh in world space, for ray casts and nearest point queries."""
    mesh = obj.data
    to_world = obj.matrix_world
    return BVHTree.FromPolygons([to_world @ vert.co for vert in mesh.vertices],
                                [list(polygon.vertices) for polygon in mesh.polygons])


def import_glb(path):
    """Import into the current scene. Returns (the root object, all imported objects)."""
    objects_before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path, import_shading="NORMALS", merge_vertices=False)
    imported = [obj for obj in bpy.data.objects if obj not in objects_before]
    roots = [obj for obj in imported if obj.parent is None]
    return roots[0], imported


# --------------------------------------------------------------------------
# The checks. Each appends a line to errors for everything that breaks the contract.
# info is what inspect_glb read from the file; objects is the same file imported into Blender.
# --------------------------------------------------------------------------
def _check_node_tree(asset_id, spec, info, root, objects, errors):
    """Node names, object types, the root at the origin and the required children under the right parents."""
    objects_by_name = {obj.name: obj for obj in objects}
    if info["root"] != asset_id or root.name != asset_id:
        errors.append("root node is %r / %r, expected %r" % (info["root"], root.name, asset_id))
    if set(objects_by_name) != set(info["nodes"]):
        errors.append("re-import node names differ: %s vs %s" % (sorted(objects_by_name), sorted(info["nodes"])))
    for obj in objects:
        if obj.type not in ("MESH", "EMPTY"):
            errors.append("unexpected object type %s (%s)" % (obj.type, obj.name))
    root_translation = info["nodes"].get(asset_id, {}).get("local", [0, 0, 0])
    if any(abs(x) > 1e-6 for x in root_translation):
        errors.append("root is not at identity: %s" % root_translation)
    for child_name, required_parent in spec["children"].items():
        if child_name not in info["nodes"]:
            errors.append("missing required node %r" % child_name)
            continue
        expected_parent = required_parent or asset_id
        actual_parent = info["nodes"][child_name]["parent"]
        if actual_parent != expected_parent:
            errors.append("node %r has parent %r, expected %r" % (child_name, actual_parent, expected_parent))


def _check_reimport_matches_file(info, objects, errors):
    """What Blender imports must have the bounding box and the materials that the raw file has."""
    lowest = Vector((1e18,) * 3)
    highest = Vector((-1e18,) * 3)
    used_material_names = set()
    for obj in objects:
        if obj.type != "MESH":
            continue
        for material in obj.data.materials:
            used_material_names.add(material.name)
        for vert in obj.data.vertices:
            position = obj.matrix_world @ vert.co
            gltf_position = (position.x, position.z, -position.y)
            for axis in range(3):
                lowest[axis] = min(lowest[axis], gltf_position[axis])
                highest[axis] = max(highest[axis], gltf_position[axis])
    for axis in range(3):
        if abs(lowest[axis] - info["bbox_min"][axis]) > 1e-4 or abs(highest[axis] - info["bbox_max"][axis]) > 1e-4:
            errors.append("re-import bbox differs from raw GLB bbox")
            break
    if used_material_names != set(info["materials"]):
        errors.append("re-import materials differ: %s vs %s" % (sorted(used_material_names), sorted(info["materials"])))


def _check_budget_and_size(spec, info, errors):
    """The triangle budget and the sizes every kind of asset can be given in the contract."""
    bbox_min, bbox_max = info["bbox_min"], info["bbox_max"]
    if info["triangles"] > spec["triangle_budget"]:
        errors.append("triangles %d over budget %d" % (info["triangles"], spec["triangle_budget"]))
    if spec["exact_size"]:
        for axis in range(3):
            half_size = spec["exact_size"][axis] / 2
            if abs(bbox_min[axis] + half_size) > TOLERANCE or abs(bbox_max[axis] - half_size) > TOLERANCE:
                errors.append("bbox axis %s is [%.4f, %.4f], expected [%.4f, %.4f]"
                              % (_AXIS_NAMES[axis], bbox_min[axis], bbox_max[axis], -half_size, half_size))
    if spec["on_ground"] and abs(bbox_min[1]) > 0.005:
        errors.append("ground prop bottom is at y=%.4f, expected 0" % bbox_min[1])
    # A ground prop is as high as its top; anything else is measured from its lowest point.
    height = bbox_max[1] - (0 if spec["on_ground"] else bbox_min[1])
    if spec["height_range"] and not (spec["height_range"][0] <= height <= spec["height_range"][1]):
        errors.append("height %.3f outside %s" % (height, spec["height_range"]))
    width = bbox_max[0] - bbox_min[0]
    if spec["width_range"] and not (spec["width_range"][0] <= width <= spec["width_range"][1]):
        errors.append("width %.3f outside %s" % (width, spec["width_range"]))


def _check_centered(asset_id, info, objects, errors):
    for axis in range(3):
        if abs(info["bbox_min"][axis] + info["bbox_max"][axis]) > 0.004:
            errors.append("origin is not at the bbox centre (axis %s)" % _AXIS_NAMES[axis])


def _check_villager(asset_id, info, objects, errors):
    """Origin 0.45 above the soles, top between 0.45 and 0.60, everything within 0.30 of the body axis,
    and every face standing proud of the head."""
    bbox_min, bbox_max = info["bbox_min"], info["bbox_max"]
    objects_by_name = {obj.name: obj for obj in objects}
    if abs(bbox_min[1] + 0.45) > TOLERANCE:
        errors.append("soles at y=%.4f, expected -0.45" % bbox_min[1])
    if not (0.45 - TOLERANCE <= bbox_max[1] <= 0.60 + TOLERANCE):
        errors.append("top at y=%.4f, expected 0.45..0.60" % bbox_max[1])
    footprint_radius = 0.0
    for obj in objects:
        if obj.type == "MESH":
            for vert in obj.data.vertices:
                position = obj.matrix_world @ vert.co
                footprint_radius = max(footprint_radius, sqrt(position.x * position.x + position.y * position.y))
    if footprint_radius > 0.30 + TOLERANCE:
        errors.append("footprint radius %.4f exceeds 0.30" % footprint_radius)
    info["footprint_radius"] = round(footprint_radius, 4)
    body_info = info["nodes"].get("body", {})
    if body_info and abs(body_info["bbox_min"][1] + 0.45) > TOLERANCE:
        errors.append("body does not reach the soles")
    head = objects_by_name.get("head")
    if head is None:
        return
    head_tree = _object_bvh_tree(head)
    for face_name in _FACE_NODE_NAMES:
        face = objects_by_name.get(face_name)
        if face is None:
            continue
        if any(abs(x) > 1e-6 for x in face.location):
            errors.append("%s is not at the head origin" % face_name)
        min_proud = _min_distance_proud_of_head(face, head_tree)
        info.setdefault("face_min_proud_mm", {})[face_name] = round(min_proud * 1000, 2)
        if min_proud < 0.004:
            errors.append("%s sits only %.2f mm proud of the head" % (face_name, min_proud * 1000))


def _min_distance_proud_of_head(face, head_tree):
    """The smallest distance (metres) between the head surface and the outward facing polygons of a face node."""
    min_distance = 1e9
    rotation = face.matrix_world.to_3x3()
    for polygon in face.data.polygons:
        center = face.matrix_world @ polygon.center
        normal = (rotation @ polygon.normal).normalized()
        head_normal = head_tree.find_nearest(center)[1]
        if normal.dot(head_normal) < 0.75:
            continue        # skirt walls dive under the surface on purpose
        corners = [face.matrix_world @ face.data.vertices[i].co for i in polygon.vertices]
        for point in [center] + corners:
            distance = head_tree.find_nearest(point)[3]
            min_distance = min(min_distance, distance)
    return min_distance


def _check_slingshot(asset_id, info, objects, errors):
    """The three attachment points: two prong tips and the pouch rest, all empties."""
    nodes = info["nodes"]
    attachment_names = ("tip_L", "tip_R", "rest")
    if not all(name in nodes for name in attachment_names):
        return      # a missing node is already reported as a missing required node
    left_tip, right_tip, rest = nodes["tip_L"]["local"], nodes["tip_R"]["local"], nodes["rest"]["local"]
    if not (-0.8 <= left_tip[0] <= -0.7 and 0.7 <= right_tip[0] <= 0.8 and 2.9 <= left_tip[1] <= 3.1
            and 2.9 <= right_tip[1] <= 3.1):
        errors.append("tips are not near x=+-0.75, y=3.0: %s %s" % (left_tip, right_tip))
    if not (rest[2] > 0.05 and abs(rest[0]) < 1e-6):
        errors.append("rest must be centred and toward +Z: %s" % rest)
    for name in attachment_names:
        if nodes[name]["mesh"]:
            errors.append("%s should be an empty" % name)


def _check_rock(asset_id, info, objects, errors):
    """Every surface point must lie between radius 0.24 and 0.30 (the collider is a ball)."""
    rock = {obj.name: obj for obj in objects}[asset_id]
    max_radius = max((rock.matrix_world @ vert.co).length for vert in rock.data.vertices)
    tree = _object_bvh_tree(rock)
    min_radius = 1e9
    for direction in _sphere_directions(3000):
        hit = tree.ray_cast(Vector((0, 0, 0)), direction)
        hit_position, hit_distance = hit[0], hit[3]
        min_radius = min(min_radius, hit_distance if hit_position is not None else 0.0)
    info["radius_min"] = round(min_radius, 4)
    info["radius_max"] = round(max_radius, 4)
    if max_radius > 0.30 + 1e-4:
        errors.append("rock max radius %.4f exceeds 0.30" % max_radius)
    if min_radius < 0.24:
        errors.append("rock min radius %.4f below 0.24" % min_radius)


def _check_fence(asset_id, info, objects, errors):
    """Segments chain along X: the rails must end exactly at x = 1.0, where the next post stands."""
    bbox_min, bbox_max = info["bbox_min"], info["bbox_max"]
    if abs(bbox_max[0] - 1.0) > TOLERANCE:
        errors.append("fence +X end at %.4f, expected 1.0" % bbox_max[0])
    if not (-1.12 <= bbox_min[0] <= -1.0):
        errors.append("fence -X end at %.4f" % bbox_min[0])


def _check_platform(asset_id, info, objects, errors):
    """A flat top disc of radius 4.0 at y = 0, a base at y = -3.5, and sides that stay inside the top."""
    bbox_min, bbox_max = info["bbox_min"], info["bbox_max"]
    if abs(bbox_max[1]) > TOLERANCE or abs(bbox_min[1] + 3.5) > TOLERANCE:
        errors.append("platform y range [%.4f, %.4f], expected [-3.5, 0]" % (bbox_min[1], bbox_max[1]))
    for axis in (0, 2):
        if abs(bbox_min[axis] + 4.0) > TOLERANCE or abs(bbox_max[axis] - 4.0) > TOLERANCE:
            errors.append("platform radius is not 4.0 on axis %s" % _AXIS_NAMES[axis])
    platform = {obj.name: obj for obj in objects}[asset_id]
    # In Blender the top is at z = 0. The centre vertex of the top is left out: only the rim counts.
    top_rim_radii = [sqrt(vert.co.x ** 2 + vert.co.y ** 2) for vert in platform.data.vertices
                     if abs(vert.co.z) < 1e-5 and (vert.co.x ** 2 + vert.co.y ** 2) > 1]
    if not top_rim_radii or abs(min(top_rim_radii) - 4.0) > TOLERANCE or abs(max(top_rim_radii) - 4.0) > TOLERANCE:
        errors.append("top rim radius is not exactly 4.0")
    widest_radius = max(sqrt(vert.co.x ** 2 + vert.co.y ** 2) for vert in platform.data.vertices)
    if widest_radius > 4.0 + TOLERANCE:
        errors.append("platform sides exceed the top radius")


# The names that a spec's "checks" list in contract.py may hold.
_EXTRA_CHECKS = {
    "centered": _check_centered,
    "villager": _check_villager,
    "slingshot": _check_slingshot,
    "rock": _check_rock,
    "fence": _check_fence,
    "platform": _check_platform,
}


def verify(asset_id, path):
    """Check the exported .glb of one asset against its contract.

    Returns (manifest entry, errors, (root object, imported objects)). Leaves the asset imported in a
    clean scene so the caller can render it."""
    spec = SPECS[asset_id]
    info, errors = inspect_glb(path)
    reset_scene()
    root, objects = import_glb(path)
    bpy.context.view_layer.update()
    _check_node_tree(asset_id, spec, info, root, objects, errors)
    _check_reimport_matches_file(info, objects, errors)
    if not info["color0"]:
        errors.append("a primitive has no COLOR_0")
    _check_budget_and_size(spec, info, errors)
    for check_name in spec["checks"]:
        extra_check = _EXTRA_CHECKS.get(check_name)
        if extra_check is not None:
            extra_check(asset_id, info, objects, errors)
    bbox_min, bbox_max = info["bbox_min"], info["bbox_max"]
    size = [bbox_max[axis] - bbox_min[axis] for axis in range(3)]
    entry = {
        "file": "models/%s.glb" % asset_id,
        "category": spec["category"],
        "bbox_min": bbox_min, "bbox_max": bbox_max,
        "size": [round(extent, 5) for extent in size],
        "triangles": info["triangles"], "triangle_budget": spec["triangle_budget"],
        "materials": info["materials"],
        "root_has_mesh": info["nodes"].get(asset_id, {}).get("mesh", False),
        "nodes": {name: node_info for name, node_info in info["nodes"].items() if name != asset_id},
    }
    # measurements that only some of the extra checks make
    for key in ("footprint_radius", "face_min_proud_mm", "radius_min", "radius_max"):
        if key in info:
            entry[key] = info[key]
    return entry, errors, (root, objects)
