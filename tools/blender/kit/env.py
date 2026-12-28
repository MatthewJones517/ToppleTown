"""Environment props. Ground props have their origin at ground level in the
centre of the base (Blender Z = 0)."""
import random
from math import sin, cos, pi, radians, atan2, exp

import bmesh
from mathutils import Vector, Matrix, noise

from .common import (Asset, new_bmesh, lathe, tube, icosphere, beveled_box, loft, prism, displace, squash_below,
                     clip_below, cut_flat_facet, delete_buried_faces, paint_layer, transform_mesh, bounding_box,
                     combined_bounding_box, shade_smooth, clamp_to_ground)
from .blocks import rounded_rect_profile


def paint_corners(bm, color_at):
    """Paint every face corner. color_at(position, face) -> a grey level or (red, green, blue)."""
    layer = paint_layer(bm)
    for face in bm.faces:
        for loop in face.loops:
            color = color_at(loop.vert.co, face)
            if isinstance(color, (int, float)):
                color = (color, color, color)
            loop[layer] = (color[0], color[1], color[2], 1.0)


def blob(radius, location, scale=(1, 1, 1), detail=2, seed=0.0, noise_amplitude=0.07, noise_frequency=1.3):
    """A lumpy sphere: what tree crowns, bushes and clouds are made of."""
    bm = icosphere(radius, detail, scale=scale)
    displace(bm, radius * noise_amplitude, noise_frequency / radius, seed=seed, center=(0, 0, 0))
    transform_mesh(bm, location=location)
    return bm


# The small props below collect their pieces in a list of "parts" before they are added to the asset.
# One part is (bmesh, material name or list of names, smooth angle).

def scale_to_height(parts, height):
    """Scale all parts together so that their highest point is exactly at height."""
    top_z = max(bounding_box(mesh)[1].z for mesh, _, _ in parts)
    factor = height / top_z
    for mesh, _, _ in parts:
        transform_mesh(mesh, scale=(factor, factor, factor))


def add_parts(node, parts, on_ground=True):
    for mesh, materials, smooth_angle in parts:
        if on_ground:
            clamp_to_ground(mesh)
        node.add(mesh, materials, smooth_angle=smooth_angle)


def center_parts(parts):
    """Move all parts together so that their common bounding box is centred on the origin."""
    lowest, highest = combined_bounding_box([mesh for mesh, _, _ in parts])
    center = (lowest + highest) / 2
    for mesh, _, _ in parts:
        transform_mesh(mesh, location=-center)


# ---------------------------------------------------------------- trees ----
def tree_round():
    asset = Asset("tree_round")
    asset.ao_ground_z, asset.ao_distance, asset.underside_darkening, asset.ao_strength = 0.0, 1.3, 0.40, 0.7
    trunk = lathe([(0.66, 0.0), (0.50, 0.22), (0.42, 0.75), (0.38, 1.45), (0.41, 2.05), (0.30, 2.7)], 10,
                  cap_bottom=False)
    for vert in trunk.verts:
        vert.co.x += 0.07 * sin(vert.co.z * 1.4)
    displace(trunk, 0.03, 1.5, seed=1.0, radial=False)
    for vert in trunk.verts:
        vert.co.z = max(0.0, vert.co.z)
    asset.root.add(trunk, "mat_trunk", smooth_angle=60)
    crown_blobs = [blob(1.75, (0.05, 0.0, 3.28), (1.05, 1.0, 0.92), 3, 1.0),
                   blob(1.12, (-1.22, 0.15, 2.72), (1.0, 1.0, 0.9), 2, 2.0),
                   blob(1.05, (1.18, -0.2, 2.86), (1.0, 1.0, 0.9), 2, 3.0)]
    highlight_blob = blob(0.92, (-0.45, -0.55, 4.02), (1.0, 1.0, 0.85), 2, 4.0)
    delete_buried_faces(crown_blobs + [highlight_blob])
    for crown_blob in crown_blobs:
        asset.root.add(crown_blob, "mat_leaf", smooth_angle=70)
    asset.root.add(highlight_blob, "mat_leaf_light", smooth_angle=70)
    return asset


def tree_tall():
    asset = Asset("tree_tall")
    asset.ao_ground_z, asset.ao_distance, asset.underside_darkening, asset.ao_strength = 0.0, 1.2, 0.45, 0.7
    trunk = lathe([(0.56, 0.0), (0.42, 0.25), (0.36, 1.0), (0.30, 2.0)], 10, cap_bottom=False)
    asset.root.add(trunk, "mat_trunk", smooth_angle=60)
    tiers = [(1.45, 3.0, 1.80), (3.25, 2.6, 1.42), (4.95, 2.55, 1.02)]     # (base z, height, radius), bottom to top
    parts = []
    for tier_index, (base_z, height, radius) in enumerate(tiers):
        profile = [(radius * 0.45, base_z), (radius * 0.93, base_z + 0.06 * height), (radius, base_z + 0.15 * height),
                   (radius * 0.88, base_z + 0.30 * height), (radius * 0.58, base_z + 0.60 * height),
                   (radius * 0.24, base_z + 0.88 * height), (0.0, base_z + height)]

        def wavy_radius(angle, z, profile_radius, tier_index=tier_index):
            return profile_radius * (1 + 0.05 * sin(3 * angle + tier_index * 1.7))

        tier = lathe(profile, 14, modulate_radius=wavy_radius)
        transform_mesh(tier, location=(0.05 * sin(tier_index * 2.0), 0.05 * cos(tier_index * 2.0), 0))
        parts.append(tier)
    delete_buried_faces(parts)
    for tier in parts:
        asset.root.add(tier, "mat_leaf_dark", smooth_angle=60)
    return asset


def tree_blossom():
    asset = Asset("tree_blossom")
    asset.ao_ground_z, asset.ao_distance, asset.underside_darkening, asset.ao_strength = 0.0, 1.0, 0.40, 0.7
    path = [(0, 0, -0.05), (0.03, 0, 0.22), (0.10, 0, 0.7), (-0.08, 0, 1.3), (0.04, 0, 1.9), (0.08, 0, 2.3)]
    trunk = tube(path, [0.46, 0.33, 0.27, 0.23, 0.21, 0.16], segments=9, cap_start=False)
    asset.root.add(clamp_to_ground(trunk), "mat_trunk", smooth_angle=60)
    asset.root.add(tube([(-0.04, 0, 1.25), (-0.45, 0.05, 1.7), (-0.85, 0.1, 2.1)], [0.15, 0.12, 0.09], segments=7),
                   "mat_trunk", smooth_angle=60)
    asset.root.add(tube([(0.0, 0, 1.55), (0.5, -0.05, 1.95), (0.9, -0.1, 2.3)], [0.14, 0.11, 0.08], segments=7),
                   "mat_trunk", smooth_angle=60)
    crown_blobs = [blob(1.18, (0.1, 0.0, 2.80), (1.0, 1.0, 0.92), 3, 5.0),
                   blob(0.86, (-0.98, 0.1, 2.38), (1.0, 1.0, 0.9), 2, 6.0),
                   blob(0.80, (1.02, -0.1, 2.52), (1.0, 1.0, 0.9), 2, 7.0)]
    highlight_blob = blob(0.62, (-0.28, -0.42, 3.42), (1.0, 1.0, 0.9), 2, 8.0)
    delete_buried_faces(crown_blobs + [highlight_blob])
    for crown_blob in crown_blobs:
        asset.root.add(crown_blob, "mat_blossom", smooth_angle=70)
    asset.root.add(highlight_blob, "mat_blossom_light", smooth_angle=70)
    return asset


# --------------------------------------------------------------- bushes ----
def _bush(asset_id, blob_specs, material, accent_material, dots, dot_material, seed):
    """blob_specs: (radius, centre, scale) per blob; the last blob gets accent_material.
    dots: (azimuth, elevation) in degrees of each berry or flower on the surface of the first blob."""
    asset = Asset(asset_id)
    asset.ao_ground_z, asset.ao_distance, asset.underside_darkening, asset.ao_strength = 0.0, 0.5, 0.40, 0.7
    blobs = [blob(radius, location, scale, 2, seed + i) for i, (radius, location, scale) in enumerate(blob_specs)]
    delete_buried_faces(blobs)
    for i, bush_blob in enumerate(blobs):
        clip_below(bush_blob, 0.0)
        asset.root.add(bush_blob, accent_material if i == len(blobs) - 1 else material, smooth_angle=70)
    main_radius, main_center, main_scale = blob_specs[0]
    for (azimuth_degrees, elevation_degrees) in dots:
        direction = Vector((cos(radians(elevation_degrees)) * cos(radians(azimuth_degrees)),
                            cos(radians(elevation_degrees)) * sin(radians(azimuth_degrees)),
                            sin(radians(elevation_degrees))))
        position = Vector(main_center) + Vector((direction.x * main_radius * main_scale[0],
                                                 direction.y * main_radius * main_scale[1],
                                                 direction.z * main_radius * main_scale[2]))
        asset.root.add(icosphere(0.055, 0, location=position), dot_material, smooth_angle=80)
    return asset


def bush_a():
    blob_specs = [(0.62, (0.0, 0.0, 0.52), (1.0, 1.0, 0.95)), (0.44, (-0.55, 0.10, 0.33), (1, 1, 0.9)),
                  (0.42, (0.52, -0.08, 0.32), (1, 1, 0.9)), (0.36, (0.08, -0.42, 0.28), (1, 1, 0.9))]
    dots = [(250, 35), (285, 10), (220, 5), (310, 40), (200, 50), (270, 62)]
    return _bush("bush_a", blob_specs, "mat_leaf", "mat_leaf_light", dots, "mat_berry", 20.0)


def bush_b():
    blob_specs = [(0.72, (0.1, 0.0, 0.62), (1.1, 1.0, 1.0)), (0.55, (-0.72, 0.05, 0.40), (1, 1, 0.9)),
                  (0.50, (0.85, 0.0, 0.36), (1, 1, 0.9)), (0.42, (-0.2, -0.5, 0.33), (1, 1, 0.9)),
                  (0.40, (0.42, -0.42, 0.78), (1, 1, 0.9))]
    dots = [(240, 30), (300, 12), (215, 55), (265, 5)]
    return _bush("bush_b", blob_specs, "mat_leaf_dark", "mat_leaf", dots, "mat_petal_white", 30.0)


# ---------------------------------------------------------- small stuff ----
def grass_tuft():
    asset = Asset("grass_tuft")
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 0.12, 0.5
    rng = random.Random(5)
    parts = []
    blade_count = 13
    for i in range(blade_count):
        angle = 2 * pi * i / blade_count + rng.uniform(-0.2, 0.2)
        ring_radius = 0.02 + 0.075 * (i % 3) / 2
        base = Vector((ring_radius * cos(angle), ring_radius * sin(angle), 0.0))
        height = 0.35 if i == 0 else rng.uniform(0.17, 0.32)
        lean = Vector((cos(angle), sin(angle), 0)) * rng.uniform(0.03, 0.12)
        width = rng.uniform(0.022, 0.032)
        blade = tube([base, base + lean * 0.35 + Vector((0, 0, height * 0.55)), base + lean + Vector((0, 0, height))],
                     [width, width * 0.72, 0.0], segments=3, cap_start=False)
        paint_corners(blade, lambda co, face, height=height: 0.72 + 0.28 * min(1.0, co.z / (height * 0.6)))
        parts.append((blade, "mat_grass", 80))
    scale_to_height(parts, 0.35)
    add_parts(asset.root, parts)
    return asset


def _stem_part(points, radius=0.013):
    return (tube(points, radius, segments=5, cap_start=False), "mat_stem", 70)


def flower_a():
    """Daisy."""
    asset = Asset("flower_a")
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 0.08, 0.5
    parts = [_stem_part([(0, 0, 0), (0.012, 0, 0.14), (-0.008, -0.01, 0.30)])]
    for x_sign, z in ((1, 0.07), (-1, 0.12)):
        leaf = icosphere(1.0, 0, scale=(0.07, 0.028, 0.012))
        transform_mesh(leaf, location=(x_sign * 0.06, 0, z + 0.03), rotation_degrees=(0, -x_sign * 35, x_sign * 15))
        parts.append((leaf, "mat_stem", 70))
    head_matrix = Matrix.Translation((-0.008, -0.02, 0.325)) @ Matrix.Rotation(radians(52), 4, "X")
    center = icosphere(0.042, 1, scale=(1, 1, 0.6))
    center.transform(head_matrix)
    parts.append((center, "mat_flower_center", 70))
    for i in range(8):
        petal = icosphere(1.0, 0, scale=(0.048, 0.024, 0.008))
        transform_mesh(petal, location=(0.072, 0, 0.0))
        transform_mesh(petal, rotation_degrees=(0, 0, 45 * i))
        petal.transform(head_matrix)
        parts.append((petal, "mat_petal_white", 70))
    scale_to_height(parts, 0.40)
    add_parts(asset.root, parts)
    return asset


def flower_b():
    """Tulip."""
    asset = Asset("flower_b")
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 0.08, 0.5
    parts = [_stem_part([(0, 0, 0), (-0.01, 0, 0.14), (0.006, 0, 0.29)])]
    for x_sign in (1, -1):
        leaf = icosphere(1.0, 0, scale=(0.03, 0.012, 0.12))
        transform_mesh(leaf, location=(x_sign * 0.045, 0.0, 0.11), rotation_degrees=(0, x_sign * 24, x_sign * 20))
        parts.append((leaf, "mat_stem", 70))
    cup = lathe([(0.0, 0.0), (0.036, 0.008), (0.058, 0.05), (0.052, 0.092), (0.038, 0.122), (0.027, 0.112),
                 (0.0, 0.07)], 9)
    for vert in cup.verts:
        if vert.co.z > 0.1:
            vert.co.z += 0.014 * cos(3 * atan2(vert.co.y, vert.co.x))
    transform_mesh(cup, location=(0.006, 0, 0.28), rotation_degrees=(8, 6, 0))
    parts.append((cup, "mat_petal_red", 60))
    parts.append((icosphere(0.02, 0, location=(0.008, -0.004, 0.355)), "mat_flower_center", 80))
    scale_to_height(parts, 0.40)
    add_parts(asset.root, parts)
    return asset


def mushroom():
    asset = Asset("mushroom")
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 0.15, 0.6
    parts = []
    stem = lathe([(0.095, 0.0), (0.082, 0.05), (0.066, 0.17), (0.07, 0.27)], 10)
    parts.append((stem, "mat_mushroom_stem", 60))
    cap_profile = [(0.06, 0.262), (0.275, 0.232), (0.302, 0.262), (0.286, 0.335), (0.225, 0.42), (0.125, 0.478),
                   (0.0, 0.5)]
    cap = lathe(cap_profile, 14, cap_bottom=False)
    for face in cap.faces:
        face.material_index = 1 if face.calc_center_median().z < 0.25 else 0
    parts.append((cap, ["mat_mushroom_cap", "mat_mushroom_stem"], 50))

    def cap_surface_at(radial_distance):
        """(z, normal in the profile plane) of the top of the cap at a distance from the axis."""
        upper_profile = cap_profile[2:]
        for (r1, z1), (r0, z0) in zip(upper_profile, upper_profile[1:]):
            if r0 <= radial_distance <= r1:
                fraction = (radial_distance - r0) / (r1 - r0)
                z = z0 + (z1 - z0) * fraction
                normal = Vector((z0 - z1, 0, r1 - r0)).normalized()
                return z, normal
        return 0.5, Vector((0, 0, 1))

    dots = ((265, 0.22, 0.05), (310, 0.14, 0.04), (215, 0.15, 0.036), (350, 0.24, 0.042), (165, 0.25, 0.045),
            (95, 0.20, 0.05), (40, 0.12, 0.034), (275, 0.05, 0.03), (130, 0.10, 0.03))
    for angle_degrees, radial_distance, size in dots:
        z, profile_normal = cap_surface_at(radial_distance)
        cos_angle, sin_angle = cos(radians(angle_degrees)), sin(radians(angle_degrees))
        normal = Vector((profile_normal.x * cos_angle, profile_normal.x * sin_angle, profile_normal.z))
        dot = icosphere(size, 1, scale=(1, 1, 0.42))
        on_cap = Vector((radial_distance * cos_angle, radial_distance * sin_angle, z)) + normal * 0.002
        lie_on_surface = Vector((0, 0, 1)).rotation_difference(normal).to_matrix().to_4x4()
        dot.transform(Matrix.Translation(on_cap) @ lie_on_surface)
        parts.append((dot, "mat_mushroom_dot", 70))
    scale_to_height(parts, 0.50)
    add_parts(asset.root, parts)
    return asset


def _boulder(asset_id, radius, scale, seed, facet_count, sunk_fraction):
    """sunk_fraction: how much of the boulder's height is below the ground."""
    asset = Asset(asset_id)
    asset.ao_ground_z, asset.ao_distance, asset.underside_darkening, asset.ao_strength = 0.0, radius * 0.5, 0.35, 0.65
    rng = random.Random(seed)
    bm = icosphere(radius, 2)
    displace(bm, radius * 0.13, 1.1 / radius, seed=seed, center=(0, 0, 0))
    facet_directions = []
    while len(facet_directions) < facet_count:
        direction = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.3, 1)))
        if 0.2 < direction.length < 1 and all(direction.normalized().dot(other) < 0.4 for other in facet_directions):
            facet_directions.append(direction.normalized())
    for direction in facet_directions:
        cut_flat_facet(bm, direction, radius * rng.uniform(0.80, 0.9))
    transform_mesh(bm, scale=scale)
    transform_mesh(bm, location=(0, 0, radius * scale[2] * (1.0 - sunk_fraction)))
    clip_below(bm, 0.0)
    lowest, highest = bounding_box(bm)
    transform_mesh(bm, location=(-(lowest.x + highest.x) / 2, -(lowest.y + highest.y) / 2, 0))
    top_z = max(vert.co.z for vert in bm.verts)
    for face in bm.faces:
        if face.normal.z > 0.55 and face.calc_center_median().z > top_z * 0.5:
            face.material_index = 1
    asset.root.add(bm, ["mat_rock", "mat_moss"], smooth_angle=28)
    return asset


def boulder_a():
    return _boulder("boulder_a", 1.0, (1.0, 0.85, 0.72), 41.0, 6, 0.28)


def boulder_b():
    return _boulder("boulder_b", 0.68, (1.0, 0.9, 0.85), 57.0, 5, 0.22)


def fence_segment():
    asset = Asset("fence_segment", use_weighted_normals=False)
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 0.25, 0.6
    profile = rounded_rect_profile(0.07, 0.07, 0.018, 1)
    levels = [(0.0, 1.0), (0.80, 1.0), (0.86, 0.80), (0.90, 0.42)]       # (z, profile scale): a pointed top
    post_rings = [[Vector((point.x * scale - 1.0, point.y * scale, z)) for point in profile] for z, scale in levels]
    post = loft(post_rings, cap_start=False)
    asset.root.add(post, "mat_wood_dark", smooth_angle=40)
    # two rails that sag and wobble a little between the posts
    for z, wave_phase in ((0.63, 0.0), (0.33, 1.7)):
        points = []
        for i in range(6):
            fraction = i / 5
            sag = sin(pi * fraction)
            points.append((-1.0 + 2.0 * fraction,
                           0.012 * sag * sin(wave_phase + 5 * fraction),
                           z - 0.025 * sag + 0.012 * sag * sin(wave_phase * 2 + 7 * fraction)))
        rail = tube(points, [0.052, 0.056, 0.05, 0.055, 0.05, 0.052], segments=6, cap_start=False, cap_end=False,
                    squash=0.72, wide_axis=(0, 0, 1))
        for vert in rail.verts:
            vert.co.x = max(-1.0, min(1.0, vert.co.x))
        asset.root.add(rail, "mat_wood_light", smooth_angle=50)
        asset.root.add(icosphere(0.02, 0, scale=(1, 0.6, 1), location=(-1.0, -0.072, z)), "mat_metal", smooth_angle=80)
    asset.notes.append("post only at -X end (centred on x=-1.0); rails end exactly at x=+1.0 inside the next post")
    return asset


def signpost():
    asset = Asset("signpost")
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 0.25, 0.6
    post = tube([(0, 0, 0), (0.012, 0, 0.8), (0.0, 0, 1.56), (0.0, 0, 1.6)], [0.075, 0.066, 0.06, 0.035], segments=8,
                cap_start=False)
    asset.root.add(post, "mat_wood_dark", smooth_angle=50)
    outline = [(-0.42, -0.16), (0.24, -0.16), (0.47, 0.0), (0.24, 0.16), (-0.42, 0.16)]
    board = prism(outline, 0.0, 0.055, cap_bottom=True)
    board_matrix = Matrix.Translation((0.0, -0.062, 1.20)) @ Matrix.Rotation(radians(-4), 4, "Y") \
        @ Matrix.Rotation(radians(90), 4, "X")
    board.transform(board_matrix)
    board.normal_update()
    asset.root.add(board, "mat_wood_light", smooth_angle=30)
    for x in (-0.05, 0.05):
        nail = icosphere(0.018, 0, scale=(1, 0.6, 1), location=(x, -0.12, 1.20 + x * 0.6))
        asset.root.add(nail, "mat_metal", smooth_angle=80)
    return asset


# --------------------------------------------------------------- clouds ----
def _cloud(asset_id, puff_specs, flat_bottom_z, seed):
    asset = Asset(asset_id)
    asset.ao_distance, asset.underside_darkening, asset.ao_strength = 1.6, 0.55, 0.55
    puffs = []
    for i, (x, y, z, radius) in enumerate(puff_specs):
        puff = blob(radius, (x, y, z), (1.0, 0.8, 0.9), 2, seed + i, noise_amplitude=0.05)
        squash_below(puff, flat_bottom_z, 0.18)
        puffs.append(puff)
    delete_buried_faces(puffs)
    parts = [(puff, "mat_cloud", 75) for puff in puffs]
    center_parts(parts)
    add_parts(asset.root, parts, on_ground=False)
    return asset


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
def _hill(asset_id, radius_x, radius_y, height_at, seed, rings=9, segments=32):
    asset = Asset(asset_id)
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength = 0.0, 3.0, 0.5
    bm = new_bmesh()
    noise_offset = Vector((seed, seed * 0.5, 0))

    def surface_point(rho, angle):
        wobble = 1.0 + 0.07 * sin(3 * angle + seed) + 0.04 * sin(5 * angle + seed * 2)
        x, y = radius_x * rho * cos(angle) * wobble, radius_y * rho * sin(angle) * wobble
        z = height_at(x, y, rho)
        if rho < 0.999:
            z += 0.35 * noise.noise(Vector((x * 0.12, y * 0.12, 0)) + noise_offset) * (1 - rho)
        return Vector((x, y, max(z, 0.0) if rho < 0.999 else 0.0))

    summit = bm.verts.new(surface_point(0.0, 0.0))
    ring_verts = [[bm.verts.new(surface_point((k / rings) ** 0.9, 2 * pi * i / segments)) for i in range(segments)]
                  for k in range(1, rings + 1)]
    for i in range(segments):
        j = (i + 1) % segments
        bm.faces.new((summit, ring_verts[0][i], ring_verts[0][j]))
        for k in range(rings - 1):
            bm.faces.new((ring_verts[k][i], ring_verts[k + 1][i], ring_verts[k + 1][j], ring_verts[k][j]))
    lowest, highest = bounding_box(bm)
    transform_mesh(bm, location=(-(lowest.x + highest.x) / 2, -(lowest.y + highest.y) / 2, 0))
    top_z = max(vert.co.z for vert in bm.verts)
    paint_corners(bm, lambda co, face: 0.80 + 0.20 * min(1.0, co.z / (top_z * 0.75)))
    asset.root.add(bm, "mat_hill", smooth_angle=80)
    asset.notes.append("open bottom")
    return asset


def hill_a():
    return _hill("hill_a", 20.0, 12.0, lambda x, y, rho: 8.4 * cos(pi * rho / 2) ** 1.4, 1.0)


def hill_b():
    def height_at(x, y, rho):
        base = 6.6 * cos(pi * rho / 2) ** 1.25
        hump = 3.4 * exp(-(((x - 8.5) ** 2) / 26.0 + (y ** 2) / 18.0)) * (1 - rho ** 2)
        dip = -1.6 * exp(-(((x + 1.0) ** 2) / 20.0 + (y ** 2) / 30.0)) * (1 - rho ** 2)
        return base + hump + dip
    return _hill("hill_b", 21.0, 11.0, height_at, 2.0)


def _mountain_peak(center_x, center_y, base_radius, height, segments, seed, snow_from_ring, depth_scale=0.62):
    """Faceted cone with ridges. Returns bmesh with material 0 rock, 1 snow."""
    bm = new_bmesh()
    rng = random.Random(seed)
    ring_heights = [0.0, 0.22, 0.45, 0.62, 0.76, 0.88]
    ridge_jitter = [rng.uniform(-1, 1) for _ in range(segments)]
    rings = []
    for ring_index, height_fraction in enumerate(ring_heights):
        ring = []
        for i in range(segments):
            angle = 2 * pi * i / segments
            radius = base_radius * (1.0 - height_fraction ** (1 / 1.7))
            radius *= 1.0 + (0.16 * ridge_jitter[i] + 0.07 * rng.uniform(-1, 1)) * (0.4 + 0.6 * (1 - height_fraction))
            z = height * height_fraction
            if ring_index == 0:
                z = 0.0
            elif snow_from_ring is not None and ring_index == snow_from_ring:
                z += height * 0.035 * (1 if i % 2 == 0 else -1)
            else:
                z += height * 0.02 * rng.uniform(-1, 1)
            ring.append(bm.verts.new((center_x + radius * cos(angle), center_y + radius * sin(angle) * depth_scale, z)))
        rings.append(ring)
    summit = bm.verts.new((center_x + base_radius * 0.02, center_y, height))
    for ring_index in range(len(ring_heights) - 1):
        for i in range(segments):
            j = (i + 1) % segments
            ring, next_ring = rings[ring_index], rings[ring_index + 1]
            face = bm.faces.new((ring[i], ring[j], next_ring[j], next_ring[i]))
            if snow_from_ring is not None and ring_index >= snow_from_ring:
                face.material_index = 1
    for i in range(segments):
        j = (i + 1) % segments
        face = bm.faces.new((rings[-1][i], rings[-1][j], summit))
        if snow_from_ring is not None:
            face.material_index = 1
    bm.normal_update()
    return bm


def mountain_far():
    asset = Asset("mountain_far")
    asset.ao_ground_z, asset.ao_distance, asset.ao_strength, asset.underside_darkening = 0.0, 6.0, 0.5, 0.2
    peaks = [_mountain_peak(1.5, 0.0, 23.0, 35.0, 16, 3, 3), _mountain_peak(-16.5, 2.0, 15.0, 22.5, 14, 5, 4),
             _mountain_peak(17.5, 1.5, 14.0, 18.0, 12, 9, None)]
    delete_buried_faces(peaks)
    min_x = min(bounding_box(peak)[0].x for peak in peaks)
    max_x = max(bounding_box(peak)[1].x for peak in peaks)
    width_scale = 60.0 / (max_x - min_x)
    center_x = (min_x + max_x) / 2
    for peak in peaks:
        transform_mesh(peak, location=(-center_x, 0, 0))
        transform_mesh(peak, scale=(width_scale, width_scale, 1.0))
        asset.root.add(peak, ["mat_mountain", "mat_snow"], smooth_angle="flat")
    asset.notes.append("open bottom, flat shaded facets")
    return asset


# ------------------------------------------------------------- windmill ----
def windmill():
    asset = Asset("windmill")
    asset.ao_ground_z, asset.ao_distance, asset.underside_darkening, asset.ao_strength = 0.0, 1.4, 0.25, 0.65
    root = asset.root
    # The tower is eight sided. Turning it half a side puts a flat side, not a corner, at the front.
    flat_side_turn = radians(22.5)
    flat_side_factor = cos(radians(22.5))       # distance to the middle of a flat side / distance to a corner
    root.add(lathe([(1.78, 0.0), (1.78, 0.22), (1.64, 0.92), (1.52, 1.0)], 8, cap_bottom=False, cap_top=False,
                   start_angle_radians=flat_side_turn), "mat_stone", smooth_angle=30)

    def tower_radius_at(z):
        return 1.5 - 0.48 * (z - 1.0) / 4.5

    tower_profile = [(tower_radius_at(1.0), 1.0), (tower_radius_at(2.5), 2.5), (tower_radius_at(4.0), 4.0),
                     (tower_radius_at(5.5), 5.5)]
    root.add(lathe(tower_profile, 8, cap_bottom=False, cap_top=False, start_angle_radians=flat_side_turn),
             "mat_plaster", smooth_angle=30)
    root.add(lathe([(1.0, 5.45), (1.17, 5.5), (1.17, 5.68), (1.0, 5.72)], 8, cap_bottom=False, cap_top=False,
                   start_angle_radians=flat_side_turn), "mat_wood_dark", smooth_angle=30)
    root.add(lathe([(1.36, 5.62), (1.30, 5.74), (0.80, 6.55), (0.0, 7.25)], 8, start_angle_radians=flat_side_turn),
             "mat_roof_red", smooth_angle=30)
    root.add(icosphere(0.14, 1, location=(0, 0, 7.3)), "mat_gold", smooth_angle=80)
    # door, windows
    door = beveled_box((0.78, 0.24, 1.32), 0.04, 1)
    transform_mesh(door, location=(0, -1.56, 0.66))
    root.add(door, "mat_wood_dark", smooth_angle=40)
    root.add(icosphere(0.045, 0, location=(0.24, -1.69, 0.66)), "mat_gold", smooth_angle=80)
    for z, facing_degrees, width in ((3.05, 270, 0.44), (4.15, 315, 0.36), (2.4, 225, 0.36)):
        wall_distance = tower_radius_at(z) * flat_side_factor
        placement = Matrix.Rotation(radians(facing_degrees + 90), 4, "Z")
        window = beveled_box((width, 0.2, width * 1.25), 0.03, 1)
        transform_mesh(window, location=(0, -wall_distance, z))
        window.transform(placement)
        window.normal_update()
        root.add(window, "mat_window", smooth_angle=40)
        sill = beveled_box((width + 0.14, 0.3, 0.08), 0.0, 1)
        transform_mesh(sill, location=(0, -wall_distance - 0.02, z - width * 0.66))
        sill.transform(placement)
        sill.normal_update()
        root.add(sill, "mat_wood_dark", smooth_angle=40)
    # rotor
    hub = Vector((0.0, -1.42, 5.92))
    rotor = asset.add_node("rotor", origin=hub)
    axle = tube([(0, -0.85, 5.92), (0, -1.42, 5.92)], 0.13, segments=8)
    root.add(axle, "mat_wood_dark", smooth_angle=50)
    hub_cap = lathe([(0.24, -0.1), (0.26, 0.06), (0.15, 0.26), (0.0, 0.32)], 10)
    transform_mesh(hub_cap, rotation_degrees=(90, 0, 0))
    transform_mesh(hub_cap, location=hub)
    rotor.add(hub_cap, "mat_wood_dark", smooth_angle=45)
    for blade_index in range(4):
        placement = Matrix.Translation(hub + Vector((0, -0.06, 0))) \
            @ Matrix.Rotation(radians(90 * blade_index + 22), 4, "Y")
        # (size, position, material) of the spar, the sail, its outer edge and the cross bars of one blade
        pieces = [((0.10, 0.08, 3.0), (0.0, 0.0, 1.6), "mat_wood_dark"),
                  ((0.60, 0.03, 2.25), (0.37, 0.0, 1.925), "mat_sail"),
                  ((0.06, 0.06, 2.25), (0.69, 0.0, 1.925), "mat_wood_dark")]
        for z in (0.83, 1.56, 2.29, 3.02):
            pieces.append(((0.72, 0.06, 0.06), (0.36, -0.02, z), "mat_wood_dark"))
        for size, location, material in pieces:
            piece = beveled_box(size, 0.0, 1)
            transform_mesh(piece, location=location)
            piece.transform(placement)
            piece.normal_update()
            rotor.add(piece, material, smooth_angle=40)
    asset.meta["rotor_axis_gltf"] = [0, 0, 1]
    return asset


# ------------------------------------------------------------ platform ----
def platform_cliff():
    asset = Asset("platform_cliff")
    asset.ao_distance, asset.ao_strength, asset.underside_darkening = 0.9, 0.7, 0.35
    asset.ao_ground_z = -3.5
    segments = 48
    top_radius = 4.0
    bm = new_bmesh()
    rim_noise = [noise.noise(Vector((cos(2 * pi * i / segments) * 2.1, sin(2 * pi * i / segments) * 2.1, 0.3)))
                 for i in range(segments)]

    def add_ring(radius_at, z_at):
        verts = []
        for i in range(segments):
            angle = 2 * pi * i / segments
            radius = min(radius_at(i), top_radius)
            verts.append(bm.verts.new((radius * cos(angle), radius * sin(angle), z_at(i))))
        return verts

    def lip_z(i):
        return (-0.30, -0.52, -0.72, -0.46)[i % 4]

    def rock_radius_at(base_radius, amplitude, phase):
        """A function of the segment index: base_radius made uneven by the rim noise, shifted by phase segments."""
        def radius_at(i):
            jitter = 0.012 * ((i * 7 + phase) % 5 - 2)
            return base_radius * (1.0 + amplitude * rim_noise[(i + phase) % segments] + jitter)
        return radius_at

    # From the top edge down: (ring of vertices, material of the band between the ring above and this one).
    rings = [
        (add_ring(lambda i: top_radius, lambda i: 0.0), None),
        (add_ring(lambda i: top_radius, lip_z), "grass"),
        (add_ring(lambda i: 3.70, lambda i: lip_z(i) + 0.03), "grass"),
        (add_ring(rock_radius_at(3.66, 0.05, 0), lambda i: -1.30), "rock"),
        (add_ring(rock_radius_at(3.40, 0.05, 0), lambda i: -1.38), "dark rock"),
        (add_ring(rock_radius_at(3.30, 0.06, 3), lambda i: -2.25), "dark rock"),
        (add_ring(rock_radius_at(3.02, 0.06, 3), lambda i: -2.33), "rock"),
        (add_ring(rock_radius_at(2.86, 0.07, 7), lambda i: -3.15), "rock"),
        (add_ring(rock_radius_at(2.60, 0.07, 7), lambda i: -3.5), "dark rock"),
    ]
    material_index_of = {"grass": 0, "rock": 1, "dark rock": 2}
    center = bm.verts.new((0, 0, 0))
    grass_faces, rock_faces = [], []
    for i in range(segments):
        j = (i + 1) % segments
        face = bm.faces.new((center, rings[0][0][i], rings[0][0][j]))
        face.material_index = 0
        grass_faces.append(face)
    for (ring, _), (next_ring, band_material) in zip(rings, rings[1:]):
        for i in range(segments):
            j = (i + 1) % segments
            face = bm.faces.new((ring[j], ring[i], next_ring[i], next_ring[j]))
            face.material_index = material_index_of[band_material]
            (grass_faces if band_material == "grass" else rock_faces).append(face)
    face = bm.faces.new(rings[-1][0])
    face.material_index = material_index_of["dark rock"]
    rock_faces.append(face)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.normal_update()
    shade_smooth(bm, 30)
    for face in rock_faces:
        face.smooth = False
    asset.root.add(bm, ["mat_grass", "mat_rock", "mat_rock_dark"], smooth_angle=None)
    asset.meta["top_radius"] = top_radius
    asset.notes.append("flat top disc of radius 4.0 at y=0 (48 sided), base at y=-3.5")
    return asset


GENERATORS = [tree_round, tree_tall, tree_blossom, bush_a, bush_b, grass_tuft, flower_a, flower_b, mushroom,
              boulder_a, boulder_b, fence_segment, cloud_a, cloud_b, cloud_c, hill_a, hill_b, mountain_far,
              windmill, platform_cliff, signpost]
