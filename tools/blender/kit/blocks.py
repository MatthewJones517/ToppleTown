"""Building blocks. Sizes are given in glTF axes (width X, height Y, depth Z);
in Blender that is (X, Z, Y). Origins sit at the bounding box centre and every
bevel goes inward so the bounding box is exact."""
import random
from math import sin, cos, radians

import bmesh
from mathutils import Vector, Matrix

from .common import Asset, new_bmesh, beveled_box, loft, prism, paint_faces


def rounded_rect_profile(half_width, half_height, corner_radius, corner_segments=2, grooves=None,
                         groove_width=0.024, groove_depth=0.013):
    """CCW outline of a rounded rectangle, as 2D points, with optional V grooves cut into its sides.

    grooves: {'bottom'|'right'|'top'|'left': [position along that side, 0..1, ...]}"""
    grooves = grooves or {}
    points = []

    def add_side(start, end, inward, side_name):
        start = Vector(start)
        end = Vector(end)
        inward = Vector(inward)
        points.append(start)
        span = end - start
        direction = span.normalized()
        for fraction in sorted(grooves.get(side_name, [])):
            groove_center = start + span * fraction
            points.append(groove_center - direction * groove_width / 2)
            points.append(groove_center + inward * groove_depth)
            points.append(groove_center + direction * groove_width / 2)
        points.append(end)

    def add_corner_arc(center_x, center_y, start_degrees):
        for k in range(1, corner_segments):
            angle = radians(start_degrees + 90.0 * k / corner_segments)
            points.append(Vector((center_x + corner_radius * cos(angle), center_y + corner_radius * sin(angle))))

    left, right = -half_width, half_width
    bottom, top = -half_height, half_height
    add_side((left + corner_radius, bottom), (right - corner_radius, bottom), (0, 1), "bottom")
    add_corner_arc(right - corner_radius, bottom + corner_radius, -90)
    add_side((right, bottom + corner_radius), (right, top - corner_radius), (-1, 0), "right")
    add_corner_arc(right - corner_radius, top - corner_radius, 0)
    add_side((right - corner_radius, top), (left + corner_radius, top), (0, -1), "top")
    add_corner_arc(left + corner_radius, top - corner_radius, 90)
    add_side((left, top - corner_radius), (left, bottom + corner_radius), (1, 0), "left")
    add_corner_arc(left + corner_radius, bottom + corner_radius, 180)
    return points


# ----------------------------------------------------------------- wood ----
def _wood_block(asset_id, size, grain_axis, grooves, bevel=0.028, groove_width=0.024, groove_depth=0.013):
    """A beam with grooves along the grain and darker end grain on its two ends.

    size: glTF (x, y, z). grain_axis: 'x' = grain along glTF X, 'y' = grain along glTF Y (up).
    grooves: which sides of the cross-section are grooved, see rounded_rect_profile."""
    asset = Asset(asset_id, use_weighted_normals=True)
    size_x, size_y, size_z = size
    # The cross-section is drawn in profile coordinates (u, v) and placed at positions along the grain.
    if grain_axis == "x":
        length, half_width, half_height = size_x, size_z / 2, size_y / 2    # profile u -> Blender Y, v -> Blender Z
        to_blender = lambda u, v, along_grain: Vector((along_grain, u, v))
    else:
        length, half_width, half_height = size_y, size_x / 2, size_z / 2    # profile u -> Blender X, v -> Blender Y
        to_blender = lambda u, v, along_grain: Vector((u, v, along_grain))
    profile = rounded_rect_profile(half_width, half_height, bevel, 2, grooves, groove_width, groove_depth)
    # On the end faces the profile is smaller by the bevel, which chamfers the end edges.
    end_scale_u, end_scale_v = (half_width - bevel) / half_width, (half_height - bevel) / half_height
    half_length = length / 2

    def ring(along_grain, scale_u, scale_v):
        return [to_blender(point.x * scale_u, point.y * scale_v, along_grain) for point in profile]

    # Each end face is split into concentric bands, the growth rings of the end grain.
    outer_growth_ring, inner_growth_ring = 0.66, 0.34
    rings = [ring(-half_length, end_scale_u * inner_growth_ring, end_scale_v * inner_growth_ring),
             ring(-half_length, end_scale_u * outer_growth_ring, end_scale_v * outer_growth_ring),
             ring(-half_length, end_scale_u, end_scale_v),
             ring(-half_length + bevel, 1, 1),
             ring(half_length - bevel, 1, 1),
             ring(half_length, end_scale_u, end_scale_v),
             ring(half_length, end_scale_u * outer_growth_ring, end_scale_v * outer_growth_ring),
             ring(half_length, end_scale_u * inner_growth_ring, end_scale_v * inner_growth_ring)]
    light, dark = 0, 1      # indices into the material list below
    bm = loft(rings, band_material_indices=[dark, dark, light, light, light, dark, dark],
              cap_material_indices=(dark, dark), band_paint=[0.80, None, None, None, None, None, 0.80])
    asset.root.add(bm, ["mat_wood_light", "mat_wood_dark"], smooth_angle=40)
    return asset


_PLANK_GROOVES = {"top": [1 / 3, 2 / 3], "bottom": [1 / 3, 2 / 3]}
_ONE_GROOVE_PER_SIDE = {"top": [0.5], "bottom": [0.5], "left": [0.5], "right": [0.5]}


def wood_plank_long():
    return _wood_block("block_wood_plank_long", (2.4, 0.2, 0.6), "x", _PLANK_GROOVES)


def wood_plank_short():
    return _wood_block("block_wood_plank_short", (1.2, 0.2, 0.6), "x", _PLANK_GROOVES)


def wood_post():
    return _wood_block("block_wood_post", (0.4, 1.6, 0.4), "y", _ONE_GROOVE_PER_SIDE)


def wood_post_short():
    return _wood_block("block_wood_post_short", (0.4, 0.8, 0.4), "y", _ONE_GROOVE_PER_SIDE)


def wood_cube():
    return _wood_block("block_wood_cube", (0.6, 0.6, 0.6), "y", _ONE_GROOVE_PER_SIDE, bevel=0.035, groove_width=0.03,
                       groove_depth=0.016)


# ---------------------------------------------------------------- stone ----
def chip_corners(bm, half_size, rng, count, min_depth=0.07, max_depth=0.13, cut_material_index=1,
                 skew_range=(0.5, 1.3)):
    """Knock off some corners of a box with planes; the cuts only ever remove material.

    half_size: half the box size per axis. count: how many of the 8 corners, picked by rng.
    skew_range: each cut plane faces the corner's diagonal, tilted by a random factor per axis from this range."""
    corners = [(x_sign, y_sign, z_sign) for x_sign in (-1, 1) for y_sign in (-1, 1) for z_sign in (-1, 1)]
    rng.shuffle(corners)
    for signs in corners[:count]:
        corner = Vector((signs[0] * half_size[0], signs[1] * half_size[1], signs[2] * half_size[2]))
        plane_normal = Vector((signs[0] * rng.uniform(*skew_range), signs[1] * rng.uniform(*skew_range),
                               signs[2] * rng.uniform(*skew_range)))
        plane_normal.normalize()
        depth = rng.uniform(min_depth, max_depth)
        cut = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-6,
                                     plane_co=corner - plane_normal * depth, plane_no=plane_normal,
                                     clear_outer=True, clear_inner=False)
        cut_edges = [element for element in cut["geom_cut"] if isinstance(element, bmesh.types.BMEdge)]
        faces_before = set(bm.faces)
        bmesh.ops.holes_fill(bm, edges=cut_edges, sides=0)
        for face in bm.faces:
            if face not in faces_before:
                face.material_index = cut_material_index
    bm.normal_update()


def _stone_block(asset_id, size, seed, chipped_corner_count, bevel=0.04):
    """size: glTF (x, y, z). seed: picks which corners are chipped and how."""
    asset = Asset(asset_id, use_weighted_normals=True)
    rng = random.Random(seed)
    blender_size = (size[0], size[2], size[1])
    bm = beveled_box(blender_size, bevel, 2)
    chip_corners(bm, (blender_size[0] / 2, blender_size[1] / 2, blender_size[2] / 2), rng, chipped_corner_count)
    asset.root.add(bm, ["mat_stone", "mat_stone_dark"], smooth_angle=38)
    return asset


def stone_block():
    return _stone_block("block_stone_block", (1.2, 0.6, 0.6), 11, 3)


def stone_cube():
    return _stone_block("block_stone_cube", (0.6, 0.6, 0.6), 29, 3)


def stone_slab():
    return _stone_block("block_stone_slab", (2.4, 0.3, 0.6), 37, 3, bevel=0.035)


def stone_pillar():
    asset = Asset("block_stone_pillar", use_weighted_normals=True)
    rng = random.Random(51)
    half_width = 0.25
    half_height = 0.8
    profile = rounded_rect_profile(half_width, half_width, 0.04, 2)
    bevel = 0.03
    shaft_scale = (half_width - 0.035) / half_width     # the shaft is a little thinner than the two ends
    end_scale = (half_width - bevel) / half_width
    # (z, profile scale) from the bottom up: bevelled foot, thinner shaft, bevelled head
    levels = [(-half_height, end_scale), (-half_height + bevel, 1), (-half_height + 0.20, 1),
              (-half_height + 0.235, shaft_scale), (half_height - 0.235, shaft_scale), (half_height - 0.20, 1),
              (half_height - bevel, 1), (half_height, end_scale)]
    rings = [[Vector((point.x * scale, point.y * scale, z)) for point in profile] for z, scale in levels]
    bm = loft(rings)
    chip_corners(bm, (half_width, half_width, half_height), rng, 3, 0.05, 0.08, skew_range=(0.85, 1.15))
    asset.root.add(bm, ["mat_stone", "mat_stone_dark"], smooth_angle=38)
    return asset


# ---------------------------------------------------------------- glass ----
# Two diagonal streaks per pane. Each is a quad in pane coordinates: -1..1 across, -1..1 up.
_GLINT_STREAKS = ([(-0.80, 0.25), (-0.52, 0.25), (-0.12, 0.80), (-0.40, 0.80)],
                  [(-0.40, 0.25), (-0.30, 0.25), (0.10, 0.80), (0.00, 0.80)])


def _glint_streaks(pane, outward):
    """Diagonal glint streaks floating just above a pane (still inside the box), one bmesh per streak."""
    center = pane.calc_center_median()
    up = Vector((0, 0, 1)) if abs(outward.z) < 0.5 else Vector((0, 1, 0))
    right = up.cross(outward).normalized()
    half_width = max(abs((vert.co - center).dot(right)) for vert in pane.verts)
    half_height = max(abs((vert.co - center).dot(up)) for vert in pane.verts)
    streaks = []
    for quad in _GLINT_STREAKS:
        streak = new_bmesh()
        corners = [streak.verts.new(center + right * (x * half_width) + up * (y * half_height) + outward * 0.004)
                   for x, y in quad]
        face = streak.faces.new(corners)
        streak.normal_update()
        if face.normal.dot(outward) < 0:
            face.normal_flip()
        streaks.append(streak)
    return streaks


def _glass_block(asset_id, size, frame_width, pane_axes):
    """size: glTF (x, y, z). pane_axes: Blender axes (0, 1, 2) whose two faces get a recessed pane."""
    asset = Asset(asset_id, use_weighted_normals=True)
    blender_size = (size[0], size[2], size[1])
    bm = beveled_box(blender_size, 0.02, 1)
    pane_recess = 0.012
    pane_faces = []
    for face in bm.faces:
        if len(face.verts) != 4:
            continue
        for axis in pane_axes:
            if abs(abs(face.normal[axis]) - 1.0) < 1e-4:
                pane_faces.append(face)
    glint_parts = []
    for face in pane_faces:
        outward = face.normal.copy()
        # Two insets: the first leaves the frame around the pane, the second sinks the pane into it.
        bmesh.ops.inset_individual(bm, faces=[face], thickness=frame_width, depth=0.0, use_even_offset=True)
        sunk = bmesh.ops.inset_individual(bm, faces=[face], thickness=0.018, depth=-pane_recess,
                                          use_even_offset=True)
        for wall_face in sunk["faces"]:
            wall_face.material_index = 1
        glint_parts += _glint_streaks(face, outward)
    bm.normal_update()
    asset.root.add(bm, ["mat_glass", "mat_glass_edge"], smooth_angle=38)
    for glint in glint_parts:
        asset.root.add(glint, "mat_glass_shine", smooth_angle="flat")
    return asset


def glass_panel():
    return _glass_block("block_glass_panel", (1.2, 1.6, 0.15), 0.07, (1,))


def glass_cube():
    return _glass_block("block_glass_cube", (0.6, 0.6, 0.6), 0.055, (0, 1, 2))


# ----------------------------------------------------------------- roof ----
def wood_roof():
    asset = Asset("block_wood_roof", use_weighted_normals=True)
    half_width, half_height, half_depth = 1.2, 0.4, 0.3
    eave_height = 0.06
    ridge_half_width = 0.035
    shingle_rows = 4
    shingle_step = 0.03

    def slope_outline(x_sign):
        """One side of the gable from the eave up to the ridge, stepped like overlapping rows of shingles."""
        eave = Vector((x_sign * half_width, -half_height + eave_height))
        ridge = Vector((x_sign * ridge_half_width, half_height))
        span = ridge - eave
        outward = Vector((span.y, -span.x)).normalized()       # outward for x_sign = +1
        if outward.x * x_sign < 0:
            outward = -outward
        points = [eave]
        for row in range(1, shingle_rows):
            row_start = eave + span * (row / shingle_rows)
            points.append(row_start - outward * shingle_step)
            points.append(row_start)
        points.append(ridge)
        return points

    right_slope = slope_outline(1)
    left_slope = slope_outline(-1)
    gable = [Vector((-half_width, -half_height)), Vector((half_width, -half_height))] + right_slope \
        + list(reversed(left_slope))
    gable_center = Vector((0.0, -half_height + 0.8 / 3))
    bevel = 0.025
    inset_gable = [gable_center + (point - gable_center) * 0.93 for point in gable]
    # The gable outline (x, z) at four depths (y): slightly smaller on the two end faces, which bevels them.
    depths = ((-half_depth, inset_gable), (-half_depth + bevel, gable), (half_depth - bevel, gable),
              (half_depth, inset_gable))
    rings = [[Vector((point.x, y, point.y)) for point in outline] for y, outline in depths]
    bm = loft(rings, band_material_indices=[0, 0, 0], cap_material_indices=(1, 1))
    # material and paint per face: shingle rows on the slopes
    roof_red = 2
    darker_shingle_rows, slope_undersides = [], []
    for face in bm.faces:
        normal = face.normal
        is_gable_end = abs(normal.y) > 0.9
        is_on_a_slope = abs(normal.x) > 0.2
        if is_gable_end:
            continue
        if normal.z > 0.2 and is_on_a_slope:
            face.material_index = roof_red
            row = int((face.calc_center_median().z + half_height) / (2 * half_height) * shingle_rows)
            if row % 2 == 1:
                darker_shingle_rows.append(face)
        elif normal.z < -0.2 and is_on_a_slope:
            face.material_index = roof_red
            slope_undersides.append(face)
        elif normal.z > 0.9:
            face.material_index = roof_red
    paint_faces(bm, darker_shingle_rows, 0.86)
    paint_faces(bm, slope_undersides, 0.62)
    asset.root.add(bm, ["mat_wood_light", "mat_wood_dark", "mat_roof_red"], smooth_angle=38)
    return asset


# ------------------------------------------------------------------ TNT ----
def _letter_t_outline(width, height, stroke):
    return [(-width / 2, height / 2), (-width / 2, height / 2 - stroke), (-stroke / 2, height / 2 - stroke),
            (-stroke / 2, -height / 2), (stroke / 2, -height / 2), (stroke / 2, height / 2 - stroke),
            (width / 2, height / 2 - stroke), (width / 2, height / 2)]


def _letter_n_outline(width, height, stroke, diagonal_height):
    return [(-width / 2, -height / 2), (-width / 2 + stroke, -height / 2),
            (-width / 2 + stroke, height / 2 - diagonal_height), (width / 2 - stroke, -height / 2),
            (width / 2, -height / 2), (width / 2, height / 2), (width / 2 - stroke, height / 2),
            (width / 2 - stroke, -height / 2 + diagonal_height), (-width / 2 + stroke, height / 2),
            (-width / 2, height / 2)]


def _is_counter_clockwise(polygon):
    count = len(polygon)
    doubled_area = sum(polygon[i][0] * polygon[(i + 1) % count][1] - polygon[(i + 1) % count][0] * polygon[i][1]
                       for i in range(count))
    return doubled_area > 0


def tnt_crate():
    asset = Asset("block_tnt_crate", use_weighted_normals=True)
    half_size = 0.3
    band_height = 0.105     # height of the dark bands
    recess = 0.016          # how far the red middle sits inside the box
    corner_cut = 0.03
    outline = rounded_rect_profile(half_size, half_size, corner_cut, 1)          # 8 points
    bevel = 0.025
    end_scale = (half_size - bevel) / half_size
    # two dark bands (top and bottom), each a closed chamfered slab
    for z_sign in (-1, 1):
        z_outer, z_inner = z_sign * half_size, z_sign * (half_size - band_height)
        levels = [(z_inner, 1.0), (z_outer - z_sign * bevel, 1.0), (z_outer, end_scale)]
        rings = [[Vector((point.x * scale, point.y * scale, z)) for point in outline] for z, scale in levels]
        asset.root.add(loft(rings), "mat_tnt_dark", smooth_angle=38)
    # recessed red middle
    middle_half_size = half_size - recess
    middle = prism([(-middle_half_size, -middle_half_size), (middle_half_size, -middle_half_size),
                    (middle_half_size, middle_half_size), (-middle_half_size, middle_half_size)],
                   -(half_size - band_height), half_size - band_height, 0, 0)
    for face in [face for face in middle.faces if abs(face.normal.z) > 0.5]:
        bmesh.ops.delete(middle, geom=[face], context="FACES")
    asset.root.add(middle, "mat_tnt_red", smooth_angle=38)
    # raised lettering on the four sides
    letter_width, letter_height, stroke = 0.135, 0.25, 0.048
    letter_gap = 0.028
    letter_depth = recess - 0.002       # the letters stop just short of the outside of the box
    letters = []
    for x_offset, letter in ((-(letter_width + letter_gap), _letter_t_outline(letter_width, letter_height, stroke)),
                             (0.0, _letter_n_outline(letter_width, letter_height, stroke, 0.10)),
                             (letter_width + letter_gap, _letter_t_outline(letter_width, letter_height, stroke))):
        letters.append([(x + x_offset, y) for x, y in letter])
    for side in range(4):
        for letter in letters:
            # prism wants CCW seen from +Z; the outlines above are CW for T and CCW for N
            ccw_letter = letter if _is_counter_clockwise(letter) else list(reversed(letter))
            letter_bm = prism(ccw_letter, 0.0, letter_depth)
            # local (x right, y up, z out) -> one of the four sides of the crate
            to_crate_side = Matrix.Rotation(radians(90 * side), 4, "Z") \
                @ Matrix.Translation((0, -middle_half_size, 0)) @ Matrix.Rotation(radians(90), 4, "X")
            letter_bm.transform(to_crate_side)
            letter_bm.normal_update()
            asset.root.add(letter_bm, "mat_tnt_text", smooth_angle=38)
    return asset


GENERATORS = [wood_plank_long, wood_plank_short, wood_post, wood_post_short, wood_cube, stone_block, stone_cube,
              stone_slab, stone_pillar, glass_panel, glass_cube, wood_roof, tnt_crate]
