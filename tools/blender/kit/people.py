"""Little people: four variants on one chubby base body.

Asset space (Blender): Z up, face toward -Y, origin 0.45 above the soles on the
body axis. Body footprint and headgear stay inside radius 0.30.

Node tree:  <id> (empty) -> body (mesh), head (mesh, origin at the neck pivot)
            head -> face_idle, face_scared, face_ko, headgear
"""
from math import sin, cos, pi, radians, sqrt, atan2

import bmesh
from mathutils import Vector, Matrix

from .common import Asset, new_bmesh, lathe, tube, icosphere, prism, paint_faces, transform_mesh

HEAD_CENTER_Z = 0.238       # height of the head centre
HEAD_HALF_HEIGHT = 0.212    # the head spans z 0.026 .. 0.45
HEAD_RADIUS = 0.218
HEAD_SUPERELLIPSE_EXPONENT = 2.3    # 2 would be an ellipse; a little more is slightly boxy = chunky
NECK_PIVOT = Vector((0.0, 0.0, 0.03))
# Face features are designed on a reference head (radius 0.205, centre 0.25)
# and mapped onto the real head, so the head can be resized in one place.
FACE_SCALE = HEAD_RADIUS / 0.205


def face_to_head(x, z):
    """A point (x, z) designed on the reference head -> the same spot on the real head."""
    return x * FACE_SCALE, HEAD_CENTER_Z + (z - 0.25) * FACE_SCALE


def head_radius_at(z):
    """Radius of the head at height z; 0 above and below the head."""
    relative_height = (z - HEAD_CENTER_Z) / HEAD_HALF_HEIGHT        # -1 at the chin, +1 at the crown
    if abs(relative_height) >= 1.0:
        return 0.0
    superellipse = (1.0 - abs(relative_height) ** HEAD_SUPERELLIPSE_EXPONENT) ** (1.0 / HEAD_SUPERELLIPSE_EXPONENT)
    taper = 1.0 - 0.07 * relative_height        # a little wider at the jaw than at the crown
    return HEAD_RADIUS * superellipse * taper


def head_surface_at(x, z):
    """Point and normal on the analytic head surface in front view coords."""
    radius = head_radius_at(z)
    x = max(-radius * 0.985, min(radius * 0.985, x))
    y = -sqrt(max(radius * radius - x * x, 0.0))
    radius_slope = (head_radius_at(z + 1e-4) - head_radius_at(z - 1e-4)) / 2e-4
    normal = Vector((x, y, -radius * radius_slope)).normalized()
    return Vector((x, y, z)), normal


# ------------------------------------------------------------ 2D shapes ----
class Shape:
    """A flat mesh drawn in front view on the reference head: points (x, z) and faces that index them."""

    def __init__(self):
        self.points = []
        self.faces = []


class Disc(Shape):
    """An ellipse: a centre point with rings of points around it. rotation is in radians."""

    def __init__(self, center_x, center_z, radius_x, radius_z, segments=12, rings=2, rotation=0.0):
        super().__init__()
        self.center = (center_x, center_z)
        self.radius_x, self.radius_z, self.rotation = radius_x, radius_z, rotation
        cos_rotation, sin_rotation = cos(rotation), sin(rotation)
        self.points.append((center_x, center_z))
        for ring in range(1, rings + 1):
            ring_fraction = ring / rings
            for i in range(segments):
                angle = 2 * pi * i / segments
                local_x, local_z = radius_x * ring_fraction * cos(angle), radius_z * ring_fraction * sin(angle)
                self.points.append((center_x + local_x * cos_rotation - local_z * sin_rotation,
                                    center_z + local_x * sin_rotation + local_z * cos_rotation))
        for i in range(segments):
            j = (i + 1) % segments
            self.faces.append((0, 1 + i, 1 + j))
        for ring in range(1, rings):
            inner_start = 1 + (ring - 1) * segments
            outer_start = 1 + ring * segments
            for i in range(segments):
                j = (i + 1) % segments
                self.faces.append((inner_start + i, outer_start + i, outer_start + j, inner_start + j))

    def normalized_distance_squared(self, x, z):
        """0 at the centre of the disc, 1 on its edge, more than 1 outside."""
        dx, dz = x - self.center[0], z - self.center[1]
        cos_rotation, sin_rotation = cos(-self.rotation), sin(-self.rotation)
        local_x, local_z = dx * cos_rotation - dz * sin_rotation, dx * sin_rotation + dz * cos_rotation
        return (local_x / self.radius_x) ** 2 + (local_z / self.radius_z) ** 2

    def domed_height(self, base, dome):
        """A height function: base at the edge of the disc, rising to base + dome at its centre."""
        def height_at(x, z):
            return base + dome * max(0.0, 1.0 - self.normalized_distance_squared(x, z))
        return height_at


class Stroke(Shape):
    """A line of the given width through the points, with round ends."""

    def __init__(self, points, width, cap_segments=3):
        super().__init__()
        path = [Vector((p[0], p[1])) for p in points]
        point_count = len(path)
        half_width = width / 2
        left, right = [], []
        tangents = []
        for i in range(point_count):
            tangent = (path[min(i + 1, point_count - 1)] - path[max(i - 1, 0)]).normalized()
            tangents.append(tangent)
            normal = Vector((-tangent.y, tangent.x))
            self.points.append(tuple(path[i] + normal * half_width))
            left.append(len(self.points) - 1)
            self.points.append(tuple(path[i] - normal * half_width))
            right.append(len(self.points) - 1)
        for i in range(point_count - 1):
            self.faces.append((right[i], right[i + 1], left[i + 1], left[i]))
        # round caps
        tangent = tangents[-1]
        normal = Vector((-tangent.y, tangent.x))
        ring = [right[-1]]
        for k in range(1, cap_segments):
            angle = -pi / 2 + pi * k / cap_segments
            self.points.append(tuple(path[-1] + (tangent * cos(angle) + normal * sin(angle)) * half_width))
            ring.append(len(self.points) - 1)
        ring.append(left[-1])
        self.faces.append(tuple(ring))
        tangent = tangents[0]
        normal = Vector((-tangent.y, tangent.x))
        ring = [left[0]]
        for k in range(1, cap_segments):
            angle = pi / 2 + pi * k / cap_segments
            self.points.append(tuple(path[0] + (tangent * cos(angle) + normal * sin(angle)) * half_width))
            ring.append(len(self.points) - 1)
        ring.append(right[0])
        self.faces.append(tuple(ring))


class Cross(Shape):
    """X shaped eye for the knocked out face."""
    def __init__(self, center_x, center_z, arm_length, arm_half_width, rotation=pi / 4):
        super().__init__()
        long, short = arm_length, arm_half_width
        outline = [(long, -short), (long, short), (short, short), (short, long), (-short, long), (-short, short),
                   (-long, short), (-long, -short), (-short, -short), (-short, -long), (short, -long), (short, -short)]
        cos_rotation, sin_rotation = cos(rotation), sin(rotation)
        self.points.append((center_x, center_z))
        for (x, z) in outline:
            self.points.append((center_x + x * cos_rotation - z * sin_rotation,
                                center_z + x * sin_rotation + z * cos_rotation))
        for i in range(12):
            self.faces.append((0, 1 + i, 1 + (i + 1) % 12))


def emboss_on_head(node, shape, material, height_at, skirt_height_at=None, smooth_angle=40):
    """Project a 2D shape onto the head, lifted off the surface by height_at(x, z), with a skirt wall
    that dives back under the surface so nothing floats.

    skirt_height_at(x, z): where the bottom of the skirt wall ends; by default 7 mm under the head surface."""
    bm = new_bmesh()
    top_verts = []
    shape_index_of = {}
    for i, (x, z) in enumerate(shape.points):
        surface_point, normal = head_surface_at(*face_to_head(x, z))
        vert = bm.verts.new(surface_point + normal * height_at(x, z))
        top_verts.append(vert)
        shape_index_of[vert] = i
    for face in shape.faces:
        bm.faces.new([top_verts[i] for i in face])
    bm.normal_update()
    boundary_edges = [edge for edge in bm.edges if len(edge.link_faces) == 1]
    skirt_verts = {}
    for edge in boundary_edges:
        face = edge.link_faces[0]
        for loop in face.loops:
            if loop.edge == edge:
                start, end = loop.vert, loop.link_loop_next.vert
                break
        for vert in (start, end):
            if vert not in skirt_verts:
                x, z = shape.points[shape_index_of[vert]]
                surface_point, normal = head_surface_at(*face_to_head(x, z))
                skirt_height = skirt_height_at(x, z) if skirt_height_at else -0.007
                skirt_verts[vert] = bm.verts.new(surface_point + normal * skirt_height)
        bm.faces.new((end, start, skirt_verts[start], skirt_verts[end]))
    bm.normal_update()
    node.add(bm, material, smooth_angle=smooth_angle)


def _height_above(parent_height_at, gap, disc=None, dome_height=0.0):
    """A height function that stays gap above another one, with an optional dome over disc."""
    def height_at(x, z):
        height = parent_height_at(x, z) + gap
        if disc is not None and dome_height:
            height += dome_height * max(0.0, 1.0 - disc.normalized_distance_squared(x, z))
        return height
    return height_at


def _just_under(parent_height_at):
    return lambda x, z: parent_height_at(x, z) - 0.002


EYE_X, EYE_Z = 0.080, 0.262     # centre of one eye on the reference head; the other eye is mirrored


def _add_eyes(node, radius_x, radius_z, pupil_radius_x, pupil_radius_z, look=(0.0, 0.0), eye_z=EYE_Z,
              highlights=True):
    """Eye whites, pupils shifted by look (x, z), and the glints on the pupils when highlights is set."""
    for x_sign in (-1, 1):
        white = Disc(x_sign * EYE_X, eye_z, radius_x, radius_z, segments=12, rings=2)
        white_height = white.domed_height(0.0065, 0.0075)
        emboss_on_head(node, white, "mat_eye_white", white_height)
        pupil_center = (x_sign * EYE_X - x_sign * 0.006 + look[0], eye_z - 0.006 + look[1])
        pupil = Disc(pupil_center[0], pupil_center[1], pupil_radius_x, pupil_radius_z, segments=10, rings=1)
        pupil_height = _height_above(white_height, 0.0035, pupil, 0.0025)
        emboss_on_head(node, pupil, "mat_eye_black", pupil_height, _just_under(white_height))
        if highlights:
            pupil_scale = pupil_radius_x / 0.031      # the glints are sized for the pupil of the idle face
            glint = Disc(pupil_center[0] - 0.011 * pupil_scale, pupil_center[1] + 0.014 * pupil_scale,
                         0.0115 * pupil_scale, 0.0115 * pupil_scale, segments=8, rings=1)
            glint_height = _height_above(pupil_height, 0.003)
            emboss_on_head(node, glint, "mat_eye_white", glint_height, _just_under(pupil_height))
            if pupil_scale > 0.7:
                small_glint = Disc(pupil_center[0] + 0.011 * pupil_scale, pupil_center[1] - 0.013 * pupil_scale,
                                   0.0055 * pupil_scale, 0.0055 * pupil_scale, segments=6, rings=1)
                emboss_on_head(node, small_glint, "mat_eye_white", glint_height, _just_under(pupil_height))


def _constant_height(height):
    return lambda x, z: height


def add_face_idle(node):
    _add_eyes(node, 0.050, 0.064, 0.031, 0.038)
    for x_sign in (-1, 1):
        brow = Stroke([(x_sign * 0.048, 0.354), (x_sign * 0.082, 0.360), (x_sign * 0.114, 0.346)], 0.012)
        emboss_on_head(node, brow, "mat_brow", _constant_height(0.0065))
        blush = Disc(x_sign * 0.134, 0.198, 0.027, 0.017, segments=8, rings=1)
        emboss_on_head(node, blush, "mat_blush", _constant_height(0.0055))
    mouth_half_width = 0.044
    mouth_points = []       # a smile: seven points on a parabola
    for i in range(7):
        x = -mouth_half_width + 2 * mouth_half_width * i / 6
        mouth_points.append((x, 0.160 + 0.017 * (x / mouth_half_width) ** 2))
    emboss_on_head(node, Stroke(mouth_points, 0.012), "mat_mouth", _constant_height(0.0065))


def add_face_scared(node):
    _add_eyes(node, 0.057, 0.073, 0.015, 0.018, look=(0.0, 0.006), eye_z=0.268)
    for x_sign in (-1, 1):
        brow = Stroke([(x_sign * 0.038, 0.383), (x_sign * 0.076, 0.375), (x_sign * 0.114, 0.356)], 0.013)
        emboss_on_head(node, brow, "mat_brow", _constant_height(0.0065))
    mouth = Disc(0.0, 0.150, 0.027, 0.032, segments=12, rings=2)
    mouth_height = mouth.domed_height(0.0065, 0.002)
    emboss_on_head(node, mouth, "mat_mouth", mouth_height)
    tongue = Disc(0.0, 0.134, 0.016, 0.010, segments=8, rings=1)
    emboss_on_head(node, tongue, "mat_tongue", _height_above(mouth_height, 0.003), _just_under(mouth_height))


def add_face_ko(node):
    """The knocked out face: crosses for eyes, a wavy mouth and the tongue hanging out."""
    for x_sign in (-1, 1):
        emboss_on_head(node, Cross(x_sign * EYE_X, 0.262, 0.045, 0.0115), "mat_eye_black", _constant_height(0.007))
        brow = Stroke([(x_sign * 0.044, 0.336), (x_sign * 0.080, 0.341), (x_sign * 0.116, 0.328)], 0.013)
        emboss_on_head(node, brow, "mat_brow", _constant_height(0.0065))
    mouth_points = [(-0.052 + 0.104 * i / 12, 0.166 + 0.009 * sin(2 * pi * i / 6)) for i in range(13)]
    mouth = Stroke(mouth_points, 0.011)
    mouth_height = _constant_height(0.0065)
    emboss_on_head(node, mouth, "mat_mouth", mouth_height)
    tongue = Disc(0.026, 0.146, 0.016, 0.023, segments=10, rings=1)
    emboss_on_head(node, tongue, "mat_tongue", _height_above(mouth_height, 0.003), _constant_height(-0.007))


# ------------------------------------------------------------- the body ----
TORSO_PROFILE = [(0.0, -0.385), (0.095, -0.378), (0.160, -0.345), (0.188, -0.285), (0.192, -0.215), (0.180, -0.140),
                 (0.158, -0.075), (0.132, -0.025), (0.108, 0.018), (0.085, 0.050), (0.0, 0.060)]


def torso_radius_at(z):
    """Radius of the torso at height z, read off TORSO_PROFILE; 0 above and below it."""
    for (r0, z0), (r1, z1) in zip(TORSO_PROFILE, TORSO_PROFILE[1:]):
        if z0 <= z <= z1:
            return r0 + (r1 - r0) * (z - z0) / (z1 - z0)
    return 0.0


def add_base_body(node, torso_materials, torso_material_index_at, sleeve, hand, leg, foot, foot_length=1.0,
                  hand_scale=1.0):
    """The body all villagers share: torso, legs, feet, arms and hands.

    torso_material_index_at(centre of a face) -> index into torso_materials.
    sleeve / hand / leg / foot: (left, right) material names (left = -X)."""
    bm = lathe(TORSO_PROFILE, 16)
    for face in bm.faces:
        face.material_index = torso_material_index_at(face.calc_center_median())
    node.add(bm, torso_materials, smooth_angle=50)
    for side, x_sign in enumerate((-1, 1)):
        leg_mesh = lathe([(0.062, -0.435), (0.066, -0.33)], 8, cap_bottom=False, cap_top=False)
        transform_mesh(leg_mesh, location=(x_sign * 0.082, 0.0, 0.0))
        node.add(leg_mesh, leg[side], smooth_angle=50)
        foot_mesh = lathe([(1.0, 0.0), (0.97, 0.28), (0.84, 0.58), (0.58, 0.84), (0.0, 1.0)], 10)
        transform_mesh(foot_mesh, location=(x_sign * 0.086, -0.036, -0.45), rotation_degrees=(0, 0, x_sign * 12),
                       scale=(0.068, 0.098 * foot_length, 0.078))
        node.add(foot_mesh, foot[side], smooth_angle=50)
        arm = tube([(x_sign * 0.135, 0.0, -0.015), (x_sign * 0.203, -0.012, -0.07), (x_sign * 0.228, -0.03, -0.15)],
                   [0.05, 0.046, 0.041], segments=8)
        node.add(arm, sleeve[side], smooth_angle=50)
        hand_mesh = icosphere(0.05 * hand_scale, 1, scale=(0.95, 1.0, 1.1), location=(x_sign * 0.229, -0.035, -0.187))
        node.add(hand_mesh, hand[side], smooth_angle=60)
        thumb = icosphere(0.021 * hand_scale, 0, location=(x_sign * 0.212, -0.078, -0.176))
        node.add(thumb, hand[side], smooth_angle=80)


def add_base_head(node):
    """The bare head with nose and ears. The faces and the headgear are separate nodes."""
    profile = []
    for k in range(11):
        relative_height = -cos(pi * k / 10)
        z = HEAD_CENTER_Z + HEAD_HALF_HEIGHT * relative_height
        profile.append((0.0 if k in (0, 10) else head_radius_at(z), z))
    node.add(lathe(profile, 20), "mat_skin", smooth_angle=60)
    nose_z = face_to_head(0, 0.210)[1]
    nose = icosphere(0.021 * FACE_SCALE, 1, scale=(1.15, 1.0, 0.9),
                     location=(0.0, -head_radius_at(nose_z) + 0.003, nose_z))
    node.add(nose, "mat_skin", smooth_angle=80)
    ear_z = face_to_head(0, 0.245)[1]
    for x_sign in (-1, 1):
        ear = icosphere(0.032 * FACE_SCALE, 0, scale=(0.55, 0.85, 1.0),
                        location=(x_sign * (head_radius_at(ear_z) - 0.002), 0.012, ear_z))
        node.add(ear, "mat_skin", smooth_angle=80)


def _start_villager(asset_id):
    """A new villager with the node tree every villager has, the bare head and the three faces.

    Returns (asset, body node, head node, headgear node); the caller fills in body and headgear."""
    asset = Asset(asset_id, root_is_empty=True)
    asset.ao_distance = 0.13
    asset.ao_strength = 0.62
    body = asset.add_node("body")
    head = asset.add_node("head", origin=NECK_PIVOT)
    add_base_head(head)
    for name, add_face in (("face_idle", add_face_idle), ("face_scared", add_face_scared), ("face_ko", add_face_ko)):
        face_node = asset.add_node(name, parent=head, origin=NECK_PIVOT, casts_ao=False, receives_ao=False)
        add_face(face_node)
    headgear = asset.add_node("headgear", parent=head, origin=NECK_PIVOT)
    asset.meta["head_pivot_blender"] = tuple(NECK_PIVOT)
    return asset, body, head, headgear


def _add_torso_button(node, x, z, radius, material, detail=0, lift=0.0):
    """Small button on the front of the torso."""
    torso_radius = torso_radius_at(z)
    y = -sqrt(max(torso_radius * torso_radius - x * x, 0.0)) - lift
    node.add(icosphere(radius, detail, scale=(1, 0.7, 1), location=(x, y, z)), material, smooth_angle=80)


# --------------------------------------------------------------- farmer ----
def _add_straw_hat(headgear):
    """Straw hat, tilted back a little: crown, red band and a wavy brim with a painted ring."""
    hat_matrix = Matrix.Translation((0.0, 0.012, 0.394)) @ Matrix.Rotation(radians(-10), 4, "X")
    crown = lathe([(0.166, 0.0), (0.160, 0.05), (0.148, 0.095), (0.116, 0.128), (0.06, 0.142), (0.0, 0.145)], 16,
                  cap_bottom=False)
    headgear.add(crown, "mat_straw", smooth_angle=50, matrix=hat_matrix)
    band = lathe([(0.168, 0.002), (0.176, 0.012), (0.170, 0.042), (0.160, 0.050)], 16, cap_bottom=False,
                 cap_top=False)
    headgear.add(band, "mat_cloth_red", smooth_angle=50, matrix=hat_matrix)
    brim = lathe([(0.10, -0.016), (0.245, -0.020), (0.287, -0.002), (0.284, 0.010), (0.245, -0.004), (0.20, -0.006),
                  (0.10, 0.0)], 16, cap_bottom=False, cap_top=False)
    for vert in brim.verts:
        radius = sqrt(vert.co.x ** 2 + vert.co.y ** 2)
        angle = atan2(vert.co.y, vert.co.x)
        vert.co.z += 0.012 * sin(2 * angle + 0.6) * max(0.0, (radius - 0.15) / 0.135)
    brim.normal_update()
    painted_ring_faces = []
    for face in brim.faces:
        center = face.calc_center_median()
        radius = sqrt(center.x ** 2 + center.y ** 2)
        if face.normal.z > 0.3 and 0.2 < radius < 0.26:
            painted_ring_faces.append(face)
    paint_faces(brim, painted_ring_faces, 0.88)
    headgear.add(brim, "mat_straw", smooth_angle=50, matrix=hat_matrix)


def villager_farmer():
    asset, body, head, headgear = _start_villager("villager_farmer")

    def torso_material_index_at(center):
        if center.z < -0.12:
            return 1
        if center.y < 0 and abs(center.x) < 0.07 and center.z < -0.03:
            return 1
        return 0

    add_base_body(body, ["mat_cloth_cream", "mat_cloth_blue"], torso_material_index_at, ("mat_cloth_cream",) * 2,
                  ("mat_skin",) * 2, ("mat_cloth_blue",) * 2, ("mat_shoe",) * 2)
    for x_sign in (-1, 1):
        _add_torso_button(body, x_sign * 0.055, -0.045, 0.017, "mat_gold", 0)
        # overall straps over the shoulders
        x = x_sign * 0.06
        strap_points = []
        for z in (-0.055, -0.02, 0.012, 0.038):
            strap_points.append((x, -sqrt(max(torso_radius_at(z) ** 2 - x * x, 0.0)) - 0.003, z))
        strap_points.append((x, 0.0, 0.056))
        for z in (0.038, 0.012, -0.035, -0.09, -0.14):
            strap_points.append((x, sqrt(max(torso_radius_at(z) ** 2 - x * x, 0.0)) + 0.003, z))
        strap = tube(strap_points, 0.019, segments=4, squash=0.4, wide_axis=(1, 0, 0))
        body.add(strap, "mat_cloth_blue", smooth_angle=60)
    _add_straw_hat(headgear)
    return asset


# --------------------------------------------------------------- knight ----
def helmet_radius_at(z):
    """Outer radius of the knight's helmet at height z: it narrows slightly toward the top."""
    return 0.249 - 0.014 * (z - 0.13) / 0.345


def _add_bucket_helmet(headgear):
    """Bucket helmet with an open face, a dark band around it and two gold rivets."""
    segments = 24
    z_top, z_mid = 0.462, 0.435

    def rim_z(i):
        """Height of the helmet's bottom edge at column i: cut away high around the face, with a step at the cheeks."""
        angle_degrees = 360.0 * i / segments
        degrees_from_front = abs((angle_degrees - 270.0 + 180.0) % 360.0 - 180.0)
        if degrees_from_front <= 46:
            return 0.388
        if degrees_from_front <= 61:
            return 0.262
        return 0.13

    bm = new_bmesh()
    columns = []
    inner_rim = []
    for i in range(segments):
        angle = 2 * pi * i / segments
        bottom_z = rim_z(i)
        column = []
        for k in range(3):
            z = bottom_z + (z_mid - bottom_z) * k / 2
            column.append(bm.verts.new((helmet_radius_at(z) * cos(angle), helmet_radius_at(z) * sin(angle), z)))
        for radius_scale, rise in ((1.0, 0.0), (0.88, 0.028), (0.60, 0.044)):       # rounded crown
            crown_radius = helmet_radius_at(z_top) * radius_scale
            column.append(bm.verts.new((crown_radius * cos(angle), crown_radius * sin(angle), z_top + rise)))
        column_height = len(column)
        columns.append(column)
        inner_radius = max(0.02, head_radius_at(bottom_z) - 0.006)
        inner_rim.append(bm.verts.new((inner_radius * cos(angle), inner_radius * sin(angle), bottom_z)))
    top_vert = bm.verts.new((0, 0, z_top + 0.05))
    for i in range(segments):
        j = (i + 1) % segments
        for k in range(column_height - 1):
            bm.faces.new((columns[i][k], columns[j][k], columns[j][k + 1], columns[i][k + 1]))
        bm.faces.new((columns[i][column_height - 1], columns[j][column_height - 1], top_vert))
        bm.faces.new((columns[j][0], columns[i][0], inner_rim[i], inner_rim[j]))
    bm.normal_update()
    headgear.add(bm, "mat_metal", smooth_angle=42)
    band_profile = [(helmet_radius_at(0.39) + 0.001, 0.388), (helmet_radius_at(0.41) + 0.013, 0.41),
                    (helmet_radius_at(0.43) + 0.001, 0.432)]
    headgear.add(lathe(band_profile, segments, cap_bottom=False, cap_top=False), "mat_metal_dark", smooth_angle=30)
    for degrees in (232, 308):
        angle = radians(degrees)
        rivet_distance = helmet_radius_at(0.41) + 0.012
        rivet = icosphere(0.013, 0, location=(rivet_distance * cos(angle), rivet_distance * sin(angle), 0.41))
        headgear.add(rivet, "mat_gold", smooth_angle=80)


def _add_helmet_crest_and_nasal_bar(headgear):
    """A red crest running front to back and a nasal bar: with them it reads "knight", not "cooking pot"."""
    crest_y, crest_z, crest_radius_y, crest_radius_z = 0.012, 0.492, 0.150, 0.100
    crest_outline = [(crest_y - crest_radius_y, crest_z - 0.03), (crest_y + crest_radius_y, crest_z - 0.03)]
    for k in range(9):
        angle = pi * k / 8
        crest_outline.append((crest_y + crest_radius_y * cos(angle),
                              crest_z + crest_radius_z * sin(angle) * (0.82 + 0.18 * cos(angle))))
    crest = prism(crest_outline, -0.017, 0.017, cap_bottom=True)
    # The outline is drawn as (y, z) and extruded along the prism's z: turn it so the thickness runs along x.
    crest.transform(Matrix(((0, 0, 1, 0), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 0, 1))))
    crest.normal_update()
    headgear.add(crest, "mat_cloth_red", smooth_angle=40)
    bar_y = -(helmet_radius_at(0.39) + 0.004)
    bar = tube([(0, bar_y, 0.415), (0, bar_y - 0.004, 0.34), (0, bar_y + 0.004, 0.275)], [0.019, 0.017, 0.013],
               segments=4, squash=0.45, wide_axis=(1, 0, 0))
    headgear.add(bar, "mat_metal", smooth_angle=40)


def villager_knight():
    asset, body, head, headgear = _start_villager("villager_knight")

    def torso_material_index_at(center):
        if -0.29 < center.z < -0.21:
            return 1
        if center.y < 0 and abs(center.x) < 0.07 and center.z < 0.0:
            return 2
        return 0

    add_base_body(body, ["mat_metal", "mat_leather", "mat_cloth_red"], torso_material_index_at, ("mat_metal",) * 2,
                  ("mat_metal_dark",) * 2, ("mat_metal_dark",) * 2, ("mat_metal_dark",) * 2, hand_scale=1.06)
    for x_sign in (-1, 1):
        shoulder_plate = icosphere(0.068, 1, scale=(1.0, 1.0, 0.8), location=(x_sign * 0.150, 0.0, -0.008))
        body.add(shoulder_plate, "mat_metal", smooth_angle=60)
    _add_torso_button(body, 0.0, -0.09, 0.026, "mat_gold", 0)
    _add_bucket_helmet(headgear)
    _add_helmet_crest_and_nasal_bar(headgear)
    return asset


# ----------------------------------------------------------------- king ----
def _add_cape(body):
    """The cape: a thin closed shell around the back half of the body."""
    cape_rows = [(0.008, 0.130), (-0.10, 0.205), (-0.24, 0.240), (-0.385, 0.262)]
    column_count = 9
    bm = new_bmesh()
    outer, inner = [], []
    for i in range(column_count):
        angle = radians(-8 + 196 * i / (column_count - 1))
        outer_column, inner_column = [], []
        for (z, r) in cape_rows:
            wobble = 1.0 + 0.035 * sin(i * 2.3) * (0.008 - z) / 0.4
            outer_column.append(bm.verts.new((r * wobble * cos(angle), r * wobble * sin(angle), z)))
            inner_column.append(bm.verts.new(((r - 0.02) * wobble * cos(angle), (r - 0.02) * wobble * sin(angle), z)))
        outer.append(outer_column)
        inner.append(inner_column)
    row_count = len(cape_rows)
    last_row, last_column = row_count - 1, column_count - 1
    for i in range(column_count - 1):
        for k in range(row_count - 1):
            bm.faces.new((outer[i][k + 1], outer[i + 1][k + 1], outer[i + 1][k], outer[i][k]))
            bm.faces.new((inner[i][k], inner[i + 1][k], inner[i + 1][k + 1], inner[i][k + 1]))
        # the top and bottom edges join the outer skin to the inner one
        bm.faces.new((outer[i][0], outer[i + 1][0], inner[i + 1][0], inner[i][0]))
        bm.faces.new((outer[i + 1][last_row], outer[i][last_row], inner[i][last_row], inner[i + 1][last_row]))
    # and so do the two side edges
    for k in range(row_count - 1):
        bm.faces.new((outer[0][k], outer[0][k + 1], inner[0][k + 1], inner[0][k]))
        bm.faces.new((outer[last_column][k + 1], outer[last_column][k], inner[last_column][k],
                      inner[last_column][k + 1]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    body.add(bm, "mat_cloth_red", smooth_angle=50)


def _add_crown(headgear):
    """Gold crown with points and balls, a red cap inside, a fur rim and three gems."""
    crown_matrix = Matrix.Translation((0.0, 0.006, 0.392)) @ Matrix.Rotation(radians(-5), 4, "X") \
        @ Matrix.Rotation(radians(5), 4, "Y") @ Matrix.Diagonal((1.05, 1.05, 1.0, 1.0))
    point_count = 12
    bm = new_bmesh()
    outer_bottom, outer_top, inner_bottom, inner_top = [], [], [], []
    for i in range(point_count):
        angle = radians(-90 + 360.0 * i / point_count)
        top_z = 0.128 if i % 2 == 0 else 0.062
        for ring, radius, z in ((outer_bottom, 0.150, 0.0), (outer_top, 0.174, top_z), (inner_bottom, 0.130, 0.0),
                                (inner_top, 0.152, top_z)):
            ring.append(bm.verts.new((radius * cos(angle), radius * sin(angle), z)))
    for i in range(point_count):
        j = (i + 1) % point_count
        bm.faces.new((outer_bottom[i], outer_bottom[j], outer_top[j], outer_top[i]))
        bm.faces.new((inner_bottom[j], inner_bottom[i], inner_top[i], inner_top[j]))
        bm.faces.new((outer_top[i], outer_top[j], inner_top[j], inner_top[i]))
    bm.normal_update()
    headgear.add(bm, "mat_gold", smooth_angle=25, matrix=crown_matrix)
    for i in range(0, point_count, 2):
        angle = radians(-90 + 360.0 * i / point_count)
        ball = icosphere(0.021, 0, location=(0.163 * cos(angle), 0.163 * sin(angle), 0.14))
        headgear.add(ball, "mat_gold", smooth_angle=80, matrix=crown_matrix)
    headgear.add(lathe([(0.146, 0.02), (0.132, 0.075), (0.085, 0.108), (0.0, 0.118)], 12, cap_bottom=False),
                 "mat_cloth_red", smooth_angle=60, matrix=crown_matrix)
    headgear.add(lathe([(0.146, -0.024), (0.174, -0.014), (0.179, 0.012), (0.164, 0.030), (0.148, 0.030)], 12,
                       cap_bottom=False, cap_top=False), "mat_fur", smooth_angle=60, matrix=crown_matrix)
    for degrees, material in ((-90, "mat_gem_red"), (-30, "mat_gem_blue"), (-150, "mat_gem_blue")):
        angle = radians(degrees)
        gem = lathe([(0.0, -0.022), (0.016, 0.0), (0.0, 0.022)], 4)
        transform_mesh(gem, location=(0.168 * cos(angle), 0.168 * sin(angle), 0.066),
                       rotation_degrees=(0, 0, degrees + 90), scale=(1, 0.6, 1))
        headgear.add(gem, material, smooth_angle="flat", matrix=crown_matrix)


def villager_king():
    asset, body, head, headgear = _start_villager("villager_king")

    def torso_material_index_at(center):
        if center.z < -0.29:
            return 1
        if -0.215 < center.z < -0.14:
            return 2
        return 0

    add_base_body(body, ["mat_cloth_purple", "mat_fur", "mat_gold"], torso_material_index_at,
                  ("mat_cloth_purple",) * 2, ("mat_skin",) * 2, ("mat_cloth_purple",) * 2, ("mat_shoe",) * 2)
    # fur collar
    collar_z, collar_radius, fur_radius = 0.008, 0.114, 0.036
    profile = [(collar_radius + fur_radius * cos(radians(degrees)), collar_z + fur_radius * sin(radians(degrees)))
               for degrees in (-150, -90, -30, 30, 90, 150)]
    body.add(lathe(profile, 12, cap_bottom=False, cap_top=False), "mat_fur", smooth_angle=70)
    _add_torso_button(body, 0.0, -0.178, 0.024, "mat_gem_red", 0, lift=0.004)
    _add_cape(body)
    _add_crown(headgear)
    return asset


# --------------------------------------------------------------- jester ----
def villager_jester():
    asset, body, head, headgear = _start_villager("villager_jester")
    teal, yellow = "mat_cloth_teal", "mat_cloth_yellow"
    add_base_body(body, [teal, yellow], lambda center: 0 if center.x < 0 else 1, (yellow, teal), ("mat_skin",) * 2,
                  (yellow, teal), (teal, yellow), foot_length=1.22)

    # zigzag ruff collar: the outer edge alternates between long and short points
    def zigzag_radius(angle, z, radius):
        if radius < 0.12:
            return radius
        point_index = int(round(angle / (2 * pi / 16)))
        return 0.205 if point_index % 2 == 0 else 0.135

    ruff = lathe([(0.088, -0.018), (0.2, -0.010), (0.088, 0.046)], 16, cap_bottom=False, cap_top=False,
                 modulate_radius=zigzag_radius, start_angle_radians=pi / 16 * 0)
    for face in ruff.faces:
        center = face.calc_center_median()
        angle = atan2(center.y, center.x) % (2 * pi)
        face.material_index = int((angle + pi / 16) / (2 * pi / 8)) % 2
    body.add(ruff, ["mat_cloth_red", "mat_fur"], smooth_angle=30)
    _add_torso_button(body, 0.0, -0.07, 0.022, "mat_gold", 0, lift=0.004)
    _add_torso_button(body, 0.0, -0.16, 0.022, "mat_gold", 0, lift=0.004)
    _add_torso_button(body, 0.0, -0.25, 0.022, "mat_gold", 0, lift=0.004)
    # two point cap
    cap_heights = [0.388, 0.412, 0.436]
    profile = [(head_radius_at(z) + 0.014, z) for z in cap_heights] + [(0.0, 0.466)]
    cap = lathe(profile, 16, cap_bottom=False)
    for face in cap.faces:
        face.material_index = 0 if face.calc_center_median().x < 0 else 1
    headgear.add(cap, [yellow, teal], smooth_angle=60)
    rim_z = 0.392
    rim_radius = head_radius_at(rim_z) + 0.012
    rim = lathe([(rim_radius - 0.006, rim_z - 0.02), (rim_radius + 0.016, rim_z), (rim_radius - 0.006, rim_z + 0.02)],
                16, cap_bottom=False, cap_top=False)
    headgear.add(rim, "mat_cloth_red", smooth_angle=60)
    for x_sign, material in ((-1, yellow), (1, teal)):
        horn = tube([(x_sign * 0.06, 0, 0.42), (x_sign * 0.145, 0, 0.497), (x_sign * 0.212, 0, 0.532),
                     (x_sign * 0.258, -0.01, 0.512), (x_sign * 0.272, -0.02, 0.474)],
                    [0.078, 0.063, 0.046, 0.031, 0.018], segments=8, wide_axis=(0, 1, 0))
        headgear.add(horn, material, smooth_angle=60)
        headgear.add(icosphere(0.026, 1, location=(x_sign * 0.268, -0.022, 0.449)), "mat_gold", smooth_angle=80)
    return asset


GENERATORS = [villager_farmer, villager_knight, villager_king, villager_jester]
