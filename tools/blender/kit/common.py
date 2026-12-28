"""Shared helpers for the slingshot art kit. Blender 5.x Python API.

Conventions
-----------
* Everything is authored in Blender axes (Z up, the front of anything with a
  face is -Y). The glTF exporter converts to +Y up, so Blender (x, y, z)
  becomes glTF (x, z, -y).
* "bm" is a bmesh, Blender's editable mesh. Geometry helpers return a fresh
  bmesh that owns a float colour loop layer called "paint" (default white).
  Paint is multiplied into the baked vertex colour at the end, so parts can
  carry hand painted tints (end grain rings).
* An Asset is a tree of Nodes. Each node accumulates parts in asset space and
  becomes one Blender object (one glTF node) on finalize.
* "AO" is ambient occlusion: the soft shadow where surfaces are close together.
"""
import os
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

AO_TINT = (0.46, 0.42, 0.56)           # colour multiplier of a fully occluded corner (cool violet)
UNDERSIDE_TINT = (0.62, 0.64, 0.80)    # colour multiplier of a part that faces straight down

PAINT_LAYER_NAME = "paint"             # hand painted tint, per face corner, while a part is still a bmesh
COLOR_ATTRIBUTE_NAME = "Color"         # the baked result; the glTF exporter writes it as COLOR_0

# A profile or path radius below this is a single point (a pole) instead of a ring of vertices.
_POLE_RADIUS = 1e-7


def _srgb_channel_to_linear(channel):
    """One sRGB channel (0..1) as linear light: the standard sRGB transfer curve."""
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def hex_to_linear(hex_color):
    """"#RRGGBB" in sRGB -> linear (red, green, blue), which is what Blender materials store."""
    digits = hex_color.lstrip("#")
    return tuple(_srgb_channel_to_linear(int(digits[i:i + 2], 16) / 255.0) for i in (0, 2, 4))


def gltf_to_blender(x, y, z):
    """glTF axes (x, y up, z toward camera) -> Blender vector."""
    return Vector((x, -z, y))


def blender_to_gltf(position):
    return (position[0], position[2], -position[1])


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def get_material(name):
    """The Blender material of a palette name, created the first time it is asked for."""
    material = bpy.data.materials.get(name)
    if material is not None:
        return material
    if name not in PALETTE:
        raise KeyError("material %r is not in the palette" % name)
    hex_color, roughness, metallic = PALETTE[name]
    red, green, blue = hex_to_linear(hex_color)
    material = bpy.data.materials.new(name)
    bsdf = None
    for shader_node in material.node_tree.nodes:
        if shader_node.bl_idname == "ShaderNodeBsdfPrincipled":
            bsdf = shader_node
    bsdf.inputs["Base Color"].default_value = (red, green, blue, 1.0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    material.diffuse_color = (red, green, blue, 1.0)
    material.use_backface_culling = True   # exports doubleSided = false
    return material


# --------------------------------------------------------------------------
# bmesh primitives
# --------------------------------------------------------------------------
def new_bmesh():
    """An empty bmesh that already has the paint layer."""
    bm = bmesh.new()
    bm.loops.layers.float_color.new(PAINT_LAYER_NAME)
    return bm


def paint_layer(bm):
    return bm.loops.layers.float_color[PAINT_LAYER_NAME]


def paint_faces(bm, faces, rgb):
    """Tint faces. rgb: (red, green, blue) multipliers, or one number for a grey level."""
    layer = paint_layer(bm)
    if isinstance(rgb, (int, float)):
        rgb = (rgb, rgb, rgb)
    for face in faces:
        for loop in face.loops:
            loop[layer] = (rgb[0], rgb[1], rgb[2], 1.0)


def shade_smooth(bm, sharp_angle_degrees=35.0):
    """Smooth shade, but keep an edge sharp when its two faces meet at more than the given angle."""
    sharp_angle = radians(sharp_angle_degrees)
    for face in bm.faces:
        face.smooth = True
    for edge in bm.edges:
        if len(edge.link_faces) == 2:
            edge.smooth = edge.calc_face_angle(0.0) <= sharp_angle
        else:
            edge.smooth = True


def shade_flat(bm):
    for face in bm.faces:
        face.smooth = False


def set_material_indices(bm, index_of_face):
    """index_of_face(face) -> material index."""
    for face in bm.faces:
        face.material_index = index_of_face(face)


def transform_mesh(bm, location=(0, 0, 0), rotation_degrees=(0, 0, 0), scale=(1, 1, 1)):
    """Scale, then rotate (XYZ euler), then translate."""
    matrix = Matrix.Translation(Vector(location))
    matrix = matrix @ Matrix.Rotation(radians(rotation_degrees[2]), 4, "Z") \
        @ Matrix.Rotation(radians(rotation_degrees[1]), 4, "Y") \
        @ Matrix.Rotation(radians(rotation_degrees[0]), 4, "X")
    matrix = matrix @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    bm.transform(matrix)
    is_mirrored = scale[0] * scale[1] * scale[2] < 0
    if is_mirrored:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])   # mirroring turns every face inside out
    bm.normal_update()
    return bm


def _bridge_rings(bm, rings, segments, cap_first, cap_last):
    """Join each ring of vertices to the next one with quads, and close the two ends.

    A ring with a single vertex is a pole: it joins its neighbour with a fan of triangles."""
    for ring, next_ring in zip(rings, rings[1:]):
        if len(ring) == 1 and len(next_ring) == 1:
            continue
        for i in range(segments):
            j = (i + 1) % segments
            if len(ring) == 1:
                bm.faces.new((ring[0], next_ring[j], next_ring[i]))
            elif len(next_ring) == 1:
                bm.faces.new((ring[i], ring[j], next_ring[0]))
            else:
                bm.faces.new((ring[i], ring[j], next_ring[j], next_ring[i]))
    if cap_first and len(rings[0]) > 1:
        bm.faces.new(list(reversed(rings[0])))
    if cap_last and len(rings[-1]) > 1:
        bm.faces.new(rings[-1])


def lathe(profile, segments=16, cap_bottom=True, cap_top=True, start_angle_radians=0.0, modulate_radius=None):
    """Revolve a profile of (radius, z) points, bottom to top, around Z. Radius 0 makes a pole.

    modulate_radius(angle, z, radius) -> radius lets the radius vary around the turn."""
    bm = new_bmesh()
    rings = []
    for (radius, z) in profile:
        if radius < _POLE_RADIUS:
            rings.append([bm.verts.new((0.0, 0.0, z))])
        else:
            ring = []
            for i in range(segments):
                angle = start_angle_radians + 2 * pi * i / segments
                ring_radius = modulate_radius(angle, z, radius) if modulate_radius else radius
                ring.append(bm.verts.new((ring_radius * cos(angle), ring_radius * sin(angle), z)))
            rings.append(ring)
    _bridge_rings(bm, rings, segments, cap_bottom, cap_top)
    bm.normal_update()
    return bm


def tube(path, radii, segments=8, cap_start=True, cap_end=True, squash=1.0, wide_axis=None):
    """Sweep a circle along a polyline with parallel transport frames (so the tube never twists).

    radii: one number, or one per path point (0 closes the tube to a point).
    squash: below 1 flattens the circle into an ellipse; it keeps its full width along wide_axis.
    wide_axis: also the direction the first vertex of every ring points to."""
    bm = new_bmesh()
    points = [Vector(point) for point in path]
    point_count = len(points)
    if not isinstance(radii, (list, tuple)):
        radii = [radii] * point_count
    tangents = []
    for i in range(point_count):
        previous_point = points[max(i - 1, 0)]
        next_point = points[min(i + 1, point_count - 1)]
        tangents.append((next_point - previous_point).normalized())
    first_tangent = tangents[0]
    if wide_axis is None:
        wide_axis = Vector((0, 1, 0)) if abs(first_tangent.y) < 0.9 else Vector((1, 0, 0))
    wide_axis = Vector(wide_axis)
    # The frame of each ring: "wide" and "thin" are perpendicular to the tangent and to each other.
    wide = (wide_axis - first_tangent * wide_axis.dot(first_tangent)).normalized()
    rings = []
    for i in range(point_count):
        tangent = tangents[i]
        if i > 0:
            turn = tangents[i - 1].rotation_difference(tangent)
            wide = turn @ wide
            wide = (wide - tangent * wide.dot(tangent)).normalized()
        thin = tangent.cross(wide)
        radius = radii[i]
        if radius < _POLE_RADIUS:
            rings.append([bm.verts.new(points[i])])
        else:
            ring = []
            for k in range(segments):
                angle = 2 * pi * k / segments
                ring.append(bm.verts.new(points[i] + (wide * cos(angle) + thin * sin(angle) * squash) * radius))
            rings.append(ring)
    _bridge_rings(bm, rings, segments, cap_start, cap_end)
    bm.normal_update()
    return bm


def beveled_box(size, bevel=0.03, bevel_segments=2):
    """Box centred on the origin with inward bevels (bounding box is exact)."""
    bm = new_bmesh()
    bmesh.ops.create_cube(bm, size=1.0)
    for vert in bm.verts:
        vert.co = Vector((vert.co.x * size[0], vert.co.y * size[1], vert.co.z * size[2]))
    if bevel > 0:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel, offset_type="OFFSET", segments=bevel_segments,
                        profile=0.5, affect="EDGES", clamp_overlap=True)
    bm.normal_update()
    return bm


def loft(rings, cap_start=True, cap_end=True, band_material_indices=None, cap_material_indices=(0, 0),
         band_paint=None, cap_paint=(None, None), recalc_normals=True):
    """Skin a list of point rings (all the same length) with quads.

    Band k is the strip of quads between ring k and ring k + 1. band_material_indices and band_paint
    hold one value per band; cap_material_indices and cap_paint hold (start cap, end cap).
    A paint value is a grey level (see paint_faces); None leaves the faces white."""
    bm = new_bmesh()
    vertex_rings = [[bm.verts.new(Vector(point)) for point in ring] for ring in rings]
    ring_size = len(rings[0])
    for band, (ring, next_ring) in enumerate(zip(vertex_rings, vertex_rings[1:])):
        for i in range(ring_size):
            j = (i + 1) % ring_size
            face = bm.faces.new((ring[i], ring[j], next_ring[j], next_ring[i]))
            if band_material_indices:
                face.material_index = band_material_indices[band]
            if band_paint and band_paint[band] is not None:
                paint_faces(bm, [face], band_paint[band])
    if cap_start:
        face = bm.faces.new(list(reversed(vertex_rings[0])))
        face.material_index = cap_material_indices[0]
        if cap_paint[0] is not None:
            paint_faces(bm, [face], cap_paint[0])
    if cap_end:
        face = bm.faces.new(vertex_rings[-1])
        face.material_index = cap_material_indices[1]
        if cap_paint[1] is not None:
            paint_faces(bm, [face], cap_paint[1])
    if recalc_normals:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.normal_update()
    return bm


def icosphere(radius=1.0, detail=2, scale=(1, 1, 1), location=(0, 0, 0)):
    """Sphere made of triangles. detail 0 = 20 triangles, 1 = 80, 2 = 320, 3 = 1280."""
    bm = new_bmesh()
    bmesh.ops.create_icosphere(bm, subdivisions=detail + 1, radius=radius)
    for vert in bm.verts:
        vert.co = Vector((vert.co.x * scale[0] + location[0], vert.co.y * scale[1] + location[1],
                          vert.co.z * scale[2] + location[2]))
    bm.normal_update()
    return bm


def prism(polygon, z_bottom, z_top, top_material_index=0, side_material_index=0, cap_bottom=False):
    """Extrude a CCW 2D polygon of (x, y) points from z_bottom to z_top. The top n-gon may be concave."""
    bm = new_bmesh()
    bottom_verts = [bm.verts.new((point[0], point[1], z_bottom)) for point in polygon]
    top_verts = [bm.verts.new((point[0], point[1], z_top)) for point in polygon]
    point_count = len(polygon)
    for i in range(point_count):
        j = (i + 1) % point_count
        face = bm.faces.new((bottom_verts[i], bottom_verts[j], top_verts[j], top_verts[i]))
        face.material_index = side_material_index
    face = bm.faces.new(top_verts)
    face.material_index = top_material_index
    if cap_bottom:
        face = bm.faces.new(list(reversed(bottom_verts)))
        face.material_index = side_material_index
    bm.normal_update()
    return bm


def displace(bm, amplitude, frequency, seed=0.0, center=None, radial=True):
    """Deterministic Perlin noise displacement.

    radial: push each vertex along the direction from center; otherwise along its normal."""
    noise_offset = Vector((seed * 13.37, seed * 7.77 + 3.1, seed * 3.33 - 1.7))
    center = Vector(center) if center is not None else Vector((0, 0, 0))
    bm.normal_update()
    moves = []
    for vert in bm.verts:
        noise_value = noise.noise(vert.co * frequency + noise_offset)
        direction = (vert.co - center)
        direction = direction.normalized() if radial and direction.length > 1e-9 else vert.normal
        moves.append(direction * (amplitude * noise_value))
    for vert, move in zip(bm.verts, moves):
        vert.co += move
    bm.normal_update()
    return bm


def cut_flat_facet(bm, direction, distance):
    """Press everything that sticks out past the plane at distance along direction (a unit vector) back onto
    that plane, which leaves a flat facet there."""
    for vert in bm.verts:
        height = vert.co.dot(direction)
        if height > distance:
            vert.co -= direction * (height - distance)


def squash_below(bm, z, factor):
    """Compress everything below height z toward z (flat-ish bottoms)."""
    for vert in bm.verts:
        if vert.co.z < z:
            vert.co.z = z + (vert.co.z - z) * factor


def clip_below(bm, z=0.0, cap=False, cap_material_index=0):
    """Remove everything below the plane Z = z. cap: close the hole the cut leaves."""
    cut = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-6,
                                 plane_co=(0, 0, z), plane_no=(0, 0, 1), clear_inner=True, clear_outer=False)
    if cap:
        cut_edges = [element for element in cut["geom_cut"] if isinstance(element, bmesh.types.BMEdge)]
        faces_before = set(bm.faces)
        bmesh.ops.holes_fill(bm, edges=cut_edges, sides=0)
        for face in bm.faces:
            if face not in faces_before:
                face.material_index = cap_material_index
    bm.normal_update()
    return bm


def clamp_to_ground(bm, ground_z=0.0):
    """Lift every vertex that is below the ground plane onto it."""
    for vert in bm.verts:
        if vert.co.z < ground_z:
            vert.co.z = ground_z
    bm.normal_update()
    return bm


def _bvh_tree(bm):
    """Blender's spatial index of the mesh, for fast ray casts."""
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    return BVHTree.FromBMesh(bm, epsilon=0.0)


# An arbitrary fixed direction for the inside test, deliberately not along an axis or a diagonal.
_INSIDE_TEST_DIRECTION = Vector((0.371, 0.533, 0.761)).normalized()
_MAX_SURFACE_CROSSINGS = 64


def is_point_inside(bvh, point):
    """Whether point is inside the closed surface: a ray from it then leaves through an odd number of faces."""
    crossings = 0
    ray_origin = Vector(point)
    for _ in range(_MAX_SURFACE_CROSSINGS):
        hit = bvh.ray_cast(ray_origin, _INSIDE_TEST_DIRECTION)
        hit_position = hit[0]
        if hit_position is None:
            break
        crossings += 1
        ray_origin = hit_position + _INSIDE_TEST_DIRECTION * 1e-5   # step just past the face that was hit
    return crossings % 2 == 1


def delete_buried_faces(parts):
    """Delete faces of each closed part that lie completely inside another part."""
    trees = [_bvh_tree(part) for part in parts]
    for part_index, part in enumerate(parts):
        buried_faces = []
        is_vertex_inside = {}       # (vertex index, index of the other part) -> bool

        def are_all_corners_inside(face, other_index):
            for vert in face.verts:
                key = (vert.index, other_index)
                if key not in is_vertex_inside:
                    is_vertex_inside[key] = is_point_inside(trees[other_index], vert.co)
                if not is_vertex_inside[key]:
                    return False
            return True

        for face in part.faces:
            for other_index, other_tree in enumerate(trees):
                if other_index == part_index:
                    continue
                if (are_all_corners_inside(face, other_index)
                        and is_point_inside(other_tree, face.calc_center_median())):
                    buried_faces.append(face)
                    break
        if buried_faces:
            bmesh.ops.delete(part, geom=buried_faces, context="FACES")
    return parts


def bounding_box(bm):
    """(lowest corner, highest corner) of the mesh."""
    xs = [vert.co.x for vert in bm.verts]
    ys = [vert.co.y for vert in bm.verts]
    zs = [vert.co.z for vert in bm.verts]
    return Vector((min(xs), min(ys), min(zs))), Vector((max(xs), max(ys), max(zs)))


def combined_bounding_box(meshes):
    """(lowest corner, highest corner) of several meshes together."""
    lowest = Vector((1e9, 1e9, 1e9))
    highest = Vector((-1e9, -1e9, -1e9))
    for bm in meshes:
        mesh_lowest, mesh_highest = bounding_box(bm)
        for axis in range(3):
            lowest[axis] = min(lowest[axis], mesh_lowest[axis])
            highest[axis] = max(highest[axis], mesh_highest[axis])
    return lowest, highest


def count_triangles(bm):
    """Triangles after triangulation: a face with n corners makes n - 2."""
    return sum(len(face.verts) - 2 for face in bm.faces)


def skin_skeleton(points, edges, radii, subdivision_levels=2, root_index=0):
    """Organic branching tubes through the Skin + Subdivision modifiers.

    points and edges are the skeleton; radii holds one number or one (x, y) pair per point."""
    skeleton = bpy.data.meshes.new("_skin")
    skeleton.from_pydata([tuple(point) for point in points], edges, [])
    skeleton_object = bpy.data.objects.new("_skin", skeleton)
    bpy.context.scene.collection.objects.link(skeleton_object)
    skeleton_object.modifiers.new("skin", "SKIN")
    skin_vertices = skeleton.skin_vertices[0].data
    for i, radius in enumerate(radii):
        skin_vertices[i].radius = (radius, radius) if isinstance(radius, (int, float)) else tuple(radius)
        skin_vertices[i].use_root = (i == root_index)
    if subdivision_levels > 0:
        subdivision = skeleton_object.modifiers.new("sub", "SUBSURF")
        subdivision.levels = subdivision_levels
        subdivision.render_levels = subdivision_levels
    depsgraph = bpy.context.evaluated_depsgraph_get()
    skinned = bpy.data.meshes.new_from_object(skeleton_object.evaluated_get(depsgraph))
    bm = new_bmesh()
    bm.from_mesh(skinned)
    bpy.data.objects.remove(skeleton_object)
    bpy.data.meshes.remove(skeleton)
    bpy.data.meshes.remove(skinned)
    bm.normal_update()
    return bm


def _canonical_key(position):
    """A sort key that ignores float noise below 0.00001."""
    return (round(position.x, 5), round(position.y, 5), round(position.z, 5))


def _canonical_face_key(face):
    return (_canonical_key(face.calc_center_median()), _canonical_key(face.normal), len(face.verts))


def merge_into(target, source, material_slot_map=None, matrix=None):
    """Copy source into target in a canonical element order. Some bmesh operators
    (bevel, bisect) return elements in an order that varies from run to run;
    sorting here keeps the exported files byte for byte reproducible.

    material_slot_map[material index in source] -> material index in target."""
    target_paint = paint_layer(target)
    source_paint = source.loops.layers.float_color.get(PAINT_LAYER_NAME)
    copies = {}
    for vert in sorted(source.verts, key=lambda vert: _canonical_key(vert.co)):
        copies[vert] = target.verts.new(matrix @ vert.co if matrix is not None else vert.co)
    for face in sorted(source.faces, key=_canonical_face_key):
        verts = list(face.verts)
        loops = list(face.loops)
        # Start every face at its canonically first corner, so the corner order is reproducible too.
        first = min(range(len(verts)), key=lambda i: _canonical_key(verts[i].co))
        verts = verts[first:] + verts[:first]
        loops = loops[first:] + loops[:first]
        try:
            new_face = target.faces.new([copies[vert] for vert in verts])
        except ValueError:
            continue    # bmesh refuses a face it already has, or a degenerate one: leave it out
        new_face.smooth = face.smooth
        new_face.material_index = material_slot_map[face.material_index] if material_slot_map else face.material_index
        if source_paint is not None:
            for new_loop, loop in zip(new_face.loops, loops):
                new_loop[target_paint] = loop[source_paint]
    for edge in source.edges:
        if not edge.smooth:
            new_edge = target.edges.get((copies[edge.verts[0]], copies[edge.verts[1]]))
            if new_edge is not None:
                new_edge.smooth = False


# --------------------------------------------------------------------------
# Asset tree
# --------------------------------------------------------------------------
class Node:
    """One glTF node of an asset: a mesh that parts are merged into, or an empty (a named point).

    origin: where the node's own origin sits, in asset space.
    casts_ao / receives_ao: whether the node shadows others / is shadowed in the vertex colour bake.
    use_weighted_normals: face area weighted normals, which keep the flat sides of a bevelled block flat."""

    def __init__(self, name, parent=None, origin=(0, 0, 0), is_empty=False, casts_ao=True, receives_ao=True,
                 use_weighted_normals=False):
        self.name = name
        self.parent = parent
        self.origin = Vector(origin)
        self.is_empty = is_empty
        self.casts_ao = casts_ao
        self.receives_ao = receives_ao
        self.use_weighted_normals = use_weighted_normals
        self.geometry = None if is_empty else new_bmesh()
        self.material_names = []

    def material_slot(self, material_name):
        """Index of the material in this node's material list, added to the list when it is new."""
        if material_name not in PALETTE:
            raise KeyError("material %r is not in the palette" % material_name)
        if material_name not in self.material_names:
            self.material_names.append(material_name)
        return self.material_names.index(material_name)

    def add(self, bm, materials, smooth_angle=35.0, matrix=None, free=True):
        """Merge a part into this node.

        materials: one palette name, or a list indexed by face.material_index.
        smooth_angle: smooth shade, with edges sharper than this many degrees kept sharp;
            "flat" for flat shading; None to keep the smooth flags the part already has.
        matrix: transform applied to the part while it is merged.
        free: the part is used up and its bmesh is freed."""
        if isinstance(materials, str):
            materials = [materials]
        if smooth_angle == "flat":
            shade_flat(bm)
        elif smooth_angle is not None:
            bm.normal_update()
            shade_smooth(bm, smooth_angle)
        used_indices = {face.material_index for face in bm.faces}
        slot_map = [self.material_slot(name) if index in used_indices else 0 for index, name in enumerate(materials)]
        merge_into(self.geometry, bm, slot_map, matrix)
        if free:
            bm.free()


class Asset:
    """One model of the kit: a root node named after the asset id, plus child nodes."""

    def __init__(self, asset_id, root_is_empty=False, use_weighted_normals=False):
        self.id = asset_id
        self.root = Node(asset_id, is_empty=root_is_empty, use_weighted_normals=use_weighted_normals)
        self.nodes = [self.root]
        # vertex colour bake settings
        self.ao_strength = 0.60
        self.ao_distance = None             # how far away a surface still occludes; None = automatic from asset size
        self.ao_gain = 2.1
        self.ao_ground_z = None             # Z of a virtual ground plane that occludes; None = no ground
        self.underside_darkening = 0.0      # 0..1 extra darkening of downward facing parts
        self.meta = {}                      # extra data for the manifest
        self.notes = []

    def add_node(self, name, parent=None, origin=(0, 0, 0), **node_options):
        node = Node(name, parent=parent or self.root, origin=origin, **node_options)
        self.nodes.append(node)
        return node

    def add_empty(self, name, position, parent=None):
        return self.add_node(name, parent=parent, origin=position, is_empty=True)


_HEMISPHERE_DIRECTIONS = []


def _hemisphere_directions(count=20):
    """Ray directions over the +Z hemisphere, spread on a golden angle spiral (computed once)."""
    if not _HEMISPHERE_DIRECTIONS:
        golden_angle = pi * (3.0 - sqrt(5.0))
        for i in range(count):
            u = (i + 0.5) / count
            sin_from_pole = sqrt(u)          # cosine weighted
            cos_from_pole = sqrt(1.0 - u)
            turn = i * golden_angle
            _HEMISPHERE_DIRECTIONS.append((sin_from_pole * cos(turn), sin_from_pole * sin(turn), cos_from_pole))
    return _HEMISPHERE_DIRECTIONS


def _tangent_frame(normal):
    """Two unit vectors that are perpendicular to normal and to each other."""
    helper = Vector((1, 0, 0)) if abs(normal.x) < 0.8 else Vector((0, 1, 0))
    tangent = normal.cross(helper).normalized()
    bitangent = normal.cross(tangent)
    return tangent, bitangent


def finalize(asset):
    """Create Blender objects for the asset in the current (empty) scene."""
    objects = _create_objects(asset)
    bpy.context.view_layer.update()
    _apply_weighted_normals(asset, objects)
    bpy.context.view_layer.update()
    bake_colors(asset, objects)
    return objects


def _create_objects(asset):
    """One Blender object per node, parented like the node tree. Returns {node name: object}."""
    scene = bpy.context.scene
    objects = {}
    for node in asset.nodes:
        if node.is_empty:
            obj = bpy.data.objects.new(node.name, None)
            obj.empty_display_size = 0.1
        else:
            bm = node.geometry
            if len(bm.faces) == 0:
                raise RuntimeError("%s: node %s has no geometry" % (asset.id, node.name))
            # Parts were added in asset space; the object's vertices are relative to its own origin.
            bmesh.ops.translate(bm, verts=bm.verts[:], vec=-node.origin)
            bm.normal_update()
            mesh = bpy.data.meshes.new(node.name if node is not asset.root else asset.id)
            bm.to_mesh(mesh)
            bm.free()
            node.geometry = None
            for material_name in node.material_names:
                mesh.materials.append(get_material(material_name))
            obj = bpy.data.objects.new(node.name, mesh)
        scene.collection.objects.link(obj)
        if node.parent is not None:
            obj.parent = objects[node.parent.name]
            obj.location = node.origin - node.parent.origin
        else:
            obj.location = node.origin
        objects[node.name] = obj
    return objects


def _apply_weighted_normals(asset, objects):
    """Bake face weighted normals into the mesh of every hard surface node."""
    for node in asset.nodes:
        if node.is_empty or not node.use_weighted_normals:
            continue
        obj = objects[node.name]
        modifier = obj.modifiers.new("wn", "WEIGHTED_NORMAL")
        modifier.keep_sharp = True
        modifier.weight = 100
        modifier.mode = "FACE_AREA"
        depsgraph = bpy.context.evaluated_depsgraph_get()
        mesh_with_normals = bpy.data.meshes.new_from_object(obj.evaluated_get(depsgraph))
        original_mesh = obj.data
        mesh_name = original_mesh.name
        obj.modifiers.clear()
        obj.data = mesh_with_normals
        bpy.data.meshes.remove(original_mesh)
        mesh_with_normals.name = mesh_name


def bake_colors(asset, objects):
    """Bake soft ambient occlusion (ray cast) times paint into a corner colour
    attribute named Color, which the glTF exporter writes as COLOR_0."""
    occluders, asset_size = _build_occluders(asset, objects)
    ray_length = asset.ao_distance if asset.ao_distance else max(0.05, 0.30 * asset_size)
    for node in asset.nodes:
        if node.is_empty:
            continue
        _bake_node_colors(asset, node, objects[node.name], occluders, ray_length)


def _build_occluders(asset, objects):
    """Returns (a BVH tree of every surface that casts AO, the largest side of the asset's bounding box)."""
    points = []
    polygons = []
    lowest = Vector((1e9, 1e9, 1e9))
    highest = Vector((-1e9, -1e9, -1e9))
    for node in asset.nodes:
        if node.is_empty:
            continue
        obj = objects[node.name]
        to_world = obj.matrix_world
        first_index = len(points)
        for vert in obj.data.vertices:
            point = to_world @ vert.co
            points.append(point)
            for axis in range(3):
                lowest[axis] = min(lowest[axis], point[axis])
                highest[axis] = max(highest[axis], point[axis])
        if node.casts_ao:
            for polygon in obj.data.polygons:
                polygons.append([first_index + i for i in polygon.vertices])
    asset_size = max(highest - lowest)
    if asset.ao_ground_z is not None:
        z = asset.ao_ground_z
        half_size = asset_size * 20
        first_index = len(points)
        points += [Vector((-half_size, -half_size, z)), Vector((half_size, -half_size, z)),
                   Vector((half_size, half_size, z)), Vector((-half_size, half_size, z))]
        polygons.append([first_index, first_index + 1, first_index + 2, first_index + 3])
    return BVHTree.FromPolygons(points, polygons, all_triangles=False, epsilon=0.0), asset_size


def _bake_node_colors(asset, node, obj, occluders, ray_length):
    """Write the Color attribute of one mesh node: paint, darkened by AO and by facing down."""
    mesh = obj.data
    to_world = obj.matrix_world
    rotation = to_world.to_3x3()
    paint = mesh.color_attributes.get(PAINT_LAYER_NAME)
    paint_values = [(1.0, 1.0, 1.0)] * len(mesh.loops)
    if paint is not None:
        paint_values = [tuple(corner.color[:3]) for corner in paint.data]
    occlusion_sums = [0.0] * len(mesh.vertices)     # per vertex: one sample from every face that uses it
    sample_counts = [0] * len(mesh.vertices)
    if node.receives_ao:
        _sample_occlusion(mesh, to_world, rotation, occluders, ray_length, occlusion_sums, sample_counts)
    world_normals = [None] * len(mesh.vertices)
    if asset.underside_darkening > 0:
        for vert in mesh.vertices:
            world_normals[vert.index] = (rotation @ vert.normal).normalized()
    colors = mesh.color_attributes.new(COLOR_ATTRIBUTE_NAME, "FLOAT_COLOR", "CORNER")
    for loop_index, loop in enumerate(mesh.loops):
        vertex_index = loop.vertex_index
        red, green, blue = paint_values[loop_index]
        if node.receives_ao and sample_counts[vertex_index]:
            mean_occlusion = occlusion_sums[vertex_index] / sample_counts[vertex_index]
            shadow = min(1.0, mean_occlusion * asset.ao_gain) * asset.ao_strength
            red *= 1.0 + (AO_TINT[0] - 1.0) * shadow
            green *= 1.0 + (AO_TINT[1] - 1.0) * shadow
            blue *= 1.0 + (AO_TINT[2] - 1.0) * shadow
        if asset.underside_darkening > 0 and node.receives_ao:
            # 0 for a normal that points straight up, 1 for one that points straight down
            facing_down = (1.0 - (0.5 + 0.5 * world_normals[vertex_index].z)) * asset.underside_darkening
            red *= 1.0 + (UNDERSIDE_TINT[0] - 1.0) * facing_down
            green *= 1.0 + (UNDERSIDE_TINT[1] - 1.0) * facing_down
            blue *= 1.0 + (UNDERSIDE_TINT[2] - 1.0) * facing_down
        colors.data[loop_index].color = (min(1.0, red), min(1.0, green), min(1.0, blue), 1.0)
    if paint is not None:
        mesh.color_attributes.remove(paint)
    # Removing an attribute invalidates references to the others, so look Color up again.
    colors = mesh.color_attributes.get(COLOR_ATTRIBUTE_NAME)
    mesh.color_attributes.active_color = colors
    mesh.color_attributes.render_color_index = mesh.color_attributes.find(COLOR_ATTRIBUTE_NAME)
    mesh.update()


def _sample_occlusion(mesh, to_world, rotation, occluders, ray_length, occlusion_sums, sample_counts):
    """For every corner of every face, cast rays over the hemisphere above the face and add how much
    of it is blocked (nearer hits count more) to the corner's vertex."""
    surface_offset = max(1e-4, ray_length * 0.004)
    directions = _hemisphere_directions()
    for polygon in mesh.polygons:
        normal = (rotation @ polygon.normal).normalized()
        center = to_world @ polygon.center
        tangent, bitangent = _tangent_frame(normal)
        for vertex_index in polygon.vertices:
            corner = to_world @ mesh.vertices[vertex_index].co
            # Start a little inside the face and a hair above it, so the rays do not hit the face itself.
            ray_origin = corner + (center - corner) * 0.12 + normal * surface_offset
            blocked = 0.0
            for direction in directions:
                ray_direction = tangent * direction[0] + bitangent * direction[1] + normal * direction[2]
                hit = occluders.ray_cast(ray_origin, ray_direction, ray_length)
                if hit[0] is not None:
                    hit_distance = hit[3]
                    blocked += 1.0 - hit_distance / ray_length
            occlusion_sums[vertex_index] += blocked / len(directions)
            sample_counts[vertex_index] += 1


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
