"""The hero slingshot and its leather pouch."""
import random
from math import sin, cos, pi, radians, sqrt, degrees

import bmesh
import bpy
from mathutils import Vector, Matrix, noise

from .common import (Asset, new_bmesh, lathe, tube, icosphere, displace, clip_below, skin_skeleton, paint_layer,
                     paint_faces, transform_mesh, combined_bounding_box, count_triangles, clamp_to_ground)

TIP_X, TIP_Z = 0.75, 3.0    # where the elastic bands attach: the prongs are at x = -TIP_X and +TIP_X
GRIP_Z = 1.02               # middle of the rope wrap on the handle

# indices into the fork's material list
_FORK_WOOD, _FORK_END_GRAIN = 0, 1


def _decimate(bm, ratio):
    """Reduce the triangle count to about ratio (0..1) of what it is, through the Decimate modifier.

    Frees bm and returns a new bmesh."""
    mesh = bpy.data.meshes.new("_dec")
    bm.to_mesh(mesh)
    obj = bpy.data.objects.new("_dec", mesh)
    bpy.context.scene.collection.objects.link(obj)
    modifier = obj.modifiers.new("d", "DECIMATE")
    modifier.ratio = ratio
    depsgraph = bpy.context.evaluated_depsgraph_get()
    decimated_mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(depsgraph))
    decimated = new_bmesh()
    decimated.from_mesh(decimated_mesh)
    bpy.data.objects.remove(obj)
    bpy.data.meshes.remove(mesh)
    bpy.data.meshes.remove(decimated_mesh)
    bm.free()
    decimated.normal_update()
    return decimated


def _cross_section(bm, z, min_x, max_x, z_tolerance=0.07):
    """(centre x, centre y, radius) of the fork's cross section near height z, between min_x and max_x."""
    points = [vert.co for vert in bm.verts if abs(vert.co.z - z) < z_tolerance and min_x <= vert.co.x <= max_x]
    center_x = sum(point.x for point in points) / len(points)
    center_y = sum(point.y for point in points) / len(points)
    radius = max(sqrt((point.x - center_x) ** 2 + (point.y - center_y) ** 2) for point in points)
    return center_x, center_y, radius


def _whittle_flats(bm, limbs, rng, count):
    """Knife cut flats: lens shaped facets shaved along the limbs. A limb is (start, end, radius)."""
    for _ in range(count):
        start, end, radius = rng.choice(limbs)
        start, end = Vector(start), Vector(end)
        fraction = rng.uniform(0.1, 0.9)
        cut_center = start + (end - start) * fraction
        axis = (end - start).normalized()
        # the knife comes from a random side, square to the limb
        direction = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)))
        direction = direction - axis * direction.dot(axis)
        if direction.length < 0.2:
            continue
        direction.normalize()
        depth = radius * rng.uniform(0.84, 0.92)
        reach = radius * rng.uniform(1.4, 2.6)
        for vert in bm.verts:
            offset = vert.co - cut_center
            along = offset.dot(axis)
            if abs(along) > reach:
                continue
            limit = depth + radius * 0.30 * (along / reach) ** 2     # deepest in the middle of the cut
            height = offset.dot(direction)
            if height > limit and offset.length < reach * 1.5:
                vert.co -= direction * (height - limit)
    bm.normal_update()


def _fork_skeleton():
    """The centre lines of the fork, for skin_skeleton, and the limbs that get knife cuts.

    Returns (points, edges, radii, limbs). A limb is (start, end, radius)."""
    # the handle, from under the ground up to where the two prongs branch off
    points = [(0.0, 0, -0.25), (0.035, 0, 0.42), (-0.03, 0, 0.95), (0.0, 0, 1.36), (0.0, 0, 1.64)]
    radii = [(0.37, 0.34), (0.305, 0.275), (0.265, 0.24), (0.27, 0.24), (0.31, 0.25)]
    edges = [(0, 1), (1, 2), (2, 3), (3, 4)]
    limbs = [((0.03, 0, 0.6), (-0.02, 0, 0.75), 0.28), ((0.0, 0, 1.15), (0.0, 0, 1.45), 0.27)]
    branch_index = 4
    for x_sign in (-1, 1):
        first_index = len(points)
        prong_x = TIP_X + 0.016
        prong_points = [(x_sign * 0.335, 0, 1.98), (x_sign * 0.585, 0, 2.28), (x_sign * 0.725, 0, 2.62),
                        (x_sign * prong_x, 0, 2.88), (x_sign * prong_x, 0, 3.10), (x_sign * (prong_x + 0.012), 0, 3.40)]
        prong_radii = [(0.215, 0.20), (0.195, 0.18), (0.18, 0.165), (0.172, 0.16), (0.172, 0.16), (0.19, 0.172)]
        points += prong_points
        radii += prong_radii
        edges += [(branch_index, first_index)]
        edges += [(first_index + i, first_index + i + 1) for i in range(len(prong_points) - 1)]
        limbs += [(prong_points[1], prong_points[2], 0.185), (prong_points[2], prong_points[3], 0.17),
                  (prong_points[1], prong_points[3], 0.18)]
    return points, edges, radii, limbs


def _saw_prong_tops(fork):
    """Saw the prong tops off flat (slightly skewed, at different heights) and show end grain there."""
    for x_sign, top_z in ((-1, 3.2), (1, 3.15)):
        plane_point = Vector((x_sign * TIP_X, 0, top_z - 0.012))
        plane_normal = Vector((x_sign * 0.16, -0.10 * x_sign, 1.0)).normalized()
        bmesh.ops.bisect_plane(fork, geom=fork.verts[:] + fork.edges[:] + fork.faces[:], dist=1e-6,
                               plane_co=plane_point, plane_no=plane_normal, clear_outer=False, clear_inner=False)

        def is_near_this_prong_top(position):
            return position.x * x_sign > 0.3 and position.z > 2.9

        verts_above_cut = [vert for vert in fork.verts
                           if (vert.co - plane_point).dot(plane_normal) > 1e-5 and is_near_this_prong_top(vert.co)]
        bmesh.ops.delete(fork, geom=verts_above_cut, context="VERTS")
        cut_edges = [edge for edge in fork.edges if edge.is_boundary and is_near_this_prong_top(edge.verts[0].co)]
        faces_before = set(fork.faces)
        bmesh.ops.holes_fill(fork, edges=cut_edges, sides=0)
        end_grain_faces = [face for face in fork.faces if face not in faces_before]
        for face in end_grain_faces:
            face.material_index = _FORK_END_GRAIN
        if end_grain_faces:
            bmesh.ops.inset_individual(fork, faces=end_grain_faces, thickness=0.05, depth=0.0)
            paint_faces(fork, end_grain_faces, 0.78)


def _paint_wood_grain(fork):
    """Subtle grain streaks painted along the limbs; the end grain keeps its own paint."""
    layer = paint_layer(fork)
    for face in fork.faces:
        for loop in face.loops:
            if face.material_index == _FORK_END_GRAIN:
                continue
            position = loop.vert.co
            streak = noise.noise(Vector((position.x * 5.0 + position.z * 0.9, position.y * 5.0, position.z * 0.7)))
            brightness = 0.93 + 0.07 * max(-1.0, min(1.0, streak * 2.0))
            loop[layer] = (brightness, brightness * 0.985, brightness * 0.96, 1.0)


def _carve_fork(asset, rng, subdivision_levels, triangle_budget):
    """The carved fork: skeleton -> Skin -> Subdivision, then knife cuts, sawn off tops and painted grain."""
    points, edges, radii, limbs = _fork_skeleton()
    fork = skin_skeleton(points, edges, radii, subdivision_levels=subdivision_levels, root_index=0)
    displace(fork, 0.016, 2.0, seed=4.0, radial=False)
    _whittle_flats(fork, limbs, rng, 20)
    _saw_prong_tops(fork)
    clip_below(fork, 0.0)
    triangle_count = count_triangles(fork)
    asset.meta["fork_tris_before_decimate"] = triangle_count
    if triangle_count > triangle_budget:
        fork = _decimate(fork, triangle_budget / triangle_count)
    clamp_to_ground(fork)
    for vert in fork.verts:                       # keep the taller prong at exactly 3.2
        if vert.co.z > 3.19:
            vert.co.z = min(vert.co.z, 3.2)
    _paint_wood_grain(fork)
    return fork


def _add_bark(root, foot_sections):
    """Bark left on the foot of the handle, with a jagged upper edge.

    foot_sections: cross sections of the fork at three heights near the ground, lowest first."""
    segments = 14
    bark = new_bmesh()
    # (cross section the ring hugs, z, how far it stands off the wood); the last ring turns the edge back into the wood
    ring_specs = [(foot_sections[0], 0.0, 0.05), (foot_sections[1], 0.36, 0.045), (foot_sections[2], 0.60, 0.038),
                  (foot_sections[2], 0.60, -0.02)]
    rings = []
    for ring_index, ((center_x, center_y, radius), z, padding) in enumerate(ring_specs):
        ring = []
        for i in range(segments):
            angle = 2 * pi * i / segments
            ring_radius = radius + padding + (0.018 * sin(i * 2.9 + ring_index) if padding > 0 else 0.0)
            ring_z = z
            if ring_index >= 2:     # the two top rings zigzag: that is the jagged edge
                ring_z += 0.09 if i % 2 == 0 else -0.06
                ring_z += 0.03 * sin(i * 1.7)
            ring.append(bark.verts.new((center_x + ring_radius * cos(angle), center_y + ring_radius * sin(angle),
                                        ring_z)))
        rings.append(ring)
    for ring, next_ring in zip(rings, rings[1:]):
        for i in range(segments):
            j = (i + 1) % segments
            bark.faces.new((ring[i], ring[j], next_ring[j], next_ring[i]))
    bark.normal_update()
    paint_faces(bark, [face for face in bark.faces if face.index % 3 == 0], 0.86)
    root.add(bark, "mat_wood_dark", smooth_angle=32)


def _add_rope_wrap(root, grip_section):
    """Rope wound around the grip, with a knot and two loose ends. grip_section: the fork's cross section there."""
    grip_x, grip_y, grip_radius = grip_section
    coils = 6
    pitch = 0.075       # height of one coil
    bottom_z = GRIP_Z - coils * pitch / 2
    valley_radius, peak_radius = grip_radius - 0.015, grip_radius + 0.045
    profile = []
    for coil in range(coils):
        profile.append((valley_radius, bottom_z + coil * pitch))
        profile.append((peak_radius, bottom_z + (coil + 0.5) * pitch))
    profile.append((valley_radius, bottom_z + coils * pitch))
    rope = lathe(profile, 10, cap_bottom=False, cap_top=False)
    # tilt the coils a little about the middle of the wrap
    tilt = Matrix.Translation((grip_x, grip_y, GRIP_Z)) @ Matrix.Rotation(radians(6), 4, "Y") \
        @ Matrix.Rotation(radians(-3), 4, "X") @ Matrix.Translation((0, 0, -GRIP_Z))
    root.add(rope, "mat_rope", smooth_angle=75, matrix=tilt)
    knot = Vector((grip_x + 0.04, -(grip_radius + 0.06), GRIP_Z + 0.03))
    root.add(icosphere(0.062, 1, scale=(1.15, 0.8, 0.9), location=knot), "mat_rope", smooth_angle=70)
    for dx, dz in ((-0.09, -0.26), (0.09, -0.20)):
        loose_end = tube([knot, knot + Vector((dx * 0.5, -0.03, dz * 0.5)), knot + Vector((dx, -0.01, dz))],
                         [0.026, 0.023, 0.02], segments=5)
        root.add(loose_end, "mat_rope", smooth_angle=70)


def _add_leather_wraps(asset, tip_sections):
    """Leather wraps where the bands attach, tied off with cord, one on each prong.

    tip_sections: {x sign of the prong: the fork's cross section at TIP_Z}."""
    root = asset.root
    for x_sign in (-1, 1):
        center_x, center_y, radius = tip_sections[x_sign]
        inner_radius, outer_radius = radius - 0.015, radius + 0.032
        profile = [(inner_radius, TIP_Z - 0.215), (outer_radius, TIP_Z - 0.195), (outer_radius + 0.004, TIP_Z - 0.05),
                   (outer_radius - 0.026, TIP_Z), (outer_radius + 0.004, TIP_Z + 0.05), (outer_radius, TIP_Z + 0.095),
                   (inner_radius, TIP_Z + 0.11)]
        wrap = lathe(profile, 10, cap_bottom=False, cap_top=False)
        for face in wrap.faces:
            is_in_band_groove = abs(face.calc_center_median().z - TIP_Z) < 0.035
            face.material_index = 1 if is_in_band_groove else 0
        transform_mesh(wrap, location=(center_x, center_y, 0))
        root.add(wrap, ["mat_leather", "mat_leather_dark"], smooth_angle=40)
        for cord_z in (TIP_Z - 0.15, TIP_Z + 0.07):
            cord = lathe([(outer_radius - 0.004, cord_z - 0.02), (outer_radius + 0.02, cord_z),
                          (outer_radius - 0.004, cord_z + 0.02)], 10, cap_bottom=False, cap_top=False)
            transform_mesh(cord, location=(center_x, center_y, 0))
            root.add(cord, "mat_rope", smooth_angle=70)
        asset.meta["tip_section_%s" % ("R" if x_sign > 0 else "L")] = [round(center_x, 4), round(center_y, 4),
                                                                       round(radius, 4)]


def _add_mound(root, rng):
    """The mound of dirt the fork is stuck in, with stones and tufts of grass around it."""
    def lumpy_radius(angle, z, radius):
        return radius * (1.0 + 0.10 * sin(2 * angle + 0.7) + 0.06 * sin(5 * angle + 2.0))

    mound = lathe([(1.08, 0.0), (0.97, 0.10), (0.74, 0.22), (0.46, 0.31), (0.0, 0.35)], 18, cap_bottom=False,
                  modulate_radius=lumpy_radius)
    displace(mound, 0.04, 1.6, seed=2.0, radial=False)
    clamp_to_ground(mound)
    root.add(mound, "mat_dirt", smooth_angle=60)
    # (direction from the fork in degrees, distance from it, size) of each stone
    stones = ((198, 0.80, 0.23), (250, 0.95, 0.15), (322, 0.80, 0.19), (30, 0.86, 0.21), (118, 0.84, 0.16),
              (282, 0.62, 0.11))
    for stone_index, (angle_degrees, distance, size) in enumerate(stones):
        stone = icosphere(size, 1, scale=(1.15, 1.0, 0.8))
        displace(stone, size * 0.22, 1.05 / size, seed=10.0 + stone_index)
        half_sunk = (distance * cos(radians(angle_degrees)), distance * sin(radians(angle_degrees)), size * 0.3)
        transform_mesh(stone, location=half_sunk, rotation_degrees=(0, 0, rng.uniform(0, 360)))
        clip_below(stone, 0.0)
        root.add(stone, "mat_rock", smooth_angle=40)
    # (direction, distance) of each tuft of three blades of grass
    for angle_degrees, distance in ((224, 1.0), (300, 1.02), (78, 0.98), (160, 1.0), (350, 1.02)):
        tuft_center = Vector((distance * cos(radians(angle_degrees)), distance * sin(radians(angle_degrees)), 0.0))
        for _ in range(3):
            lean = Vector((rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12), 0))
            height = rng.uniform(0.22, 0.38)
            base = tuft_center + Vector((rng.uniform(-0.07, 0.07), rng.uniform(-0.07, 0.07), 0))
            blade = tube([base, base + lean * 0.5 + Vector((0, 0, height * 0.55)),
                          base + lean * 1.6 + Vector((0, 0, height))], [0.034, 0.025, 0.0], segments=3, cap_start=False)
            root.add(clamp_to_ground(blade), "mat_grass", smooth_angle=80)


def slingshot(subdivision_levels=2, fork_triangle_budget=2200):
    asset = Asset("slingshot")
    asset.ao_ground_z = 0.0
    asset.ao_distance = 0.45
    asset.ao_strength = 0.68
    root = asset.root
    # One random stream runs through the whole model, so the order of the steps below is part of its shape.
    rng = random.Random(7)
    fork = _carve_fork(asset, rng, subdivision_levels, fork_triangle_budget)
    # Measure the finished fork where the other parts have to fit around it.
    grip_section = _cross_section(fork, GRIP_Z, -1, 1)
    foot_sections = [_cross_section(fork, z, -1, 1) for z in (0.1, 0.36, 0.62)]
    tip_sections = {x_sign: _cross_section(fork, TIP_Z, 0.3 if x_sign > 0 else -2, 2 if x_sign > 0 else -0.3)
                    for x_sign in (-1, 1)}
    asset.meta["fork_tris"] = count_triangles(fork)
    root.add(fork, ["mat_wood_light", "mat_wood_dark"], smooth_angle=44)
    _add_bark(root, foot_sections)
    _add_rope_wrap(root, grip_section)
    _add_leather_wraps(asset, tip_sections)
    _add_mound(root, rng)
    # attachment points: the two band ends, and where the pouch rests
    asset.add_empty("tip_L", (-TIP_X, 0.0, TIP_Z))
    asset.add_empty("tip_R", (TIP_X, 0.0, TIP_Z))
    asset.add_empty("rest", (0.0, -0.32, TIP_Z - 0.08))
    return asset


def pouch():
    asset = Asset("pouch")
    asset.ao_distance = 0.2
    asset.ao_strength = 0.35
    inner_radius, thickness = 0.30, 0.028
    # The pouch is a patch of a spherical shell around the rock.
    # u runs -1..1 from one end to the other (around the rock), v runs -1..1 from the bottom hem to the top hem.
    max_azimuth, max_elevation = radians(46), radians(40)
    u_steps, v_steps = 12, 6
    leather, dark_leather = 0, 1    # indices into the material list of the shell

    def shell_point(radius, u, v):
        azimuth = u * max_azimuth
        elevation = v * max_elevation * sqrt(max(0.0, 1.0 - 0.70 * u ** 4))     # the patch narrows toward its two ends
        return Vector((radius * sin(azimuth) * cos(elevation), -radius * cos(azimuth) * cos(elevation),
                       radius * sin(elevation)))

    bm = new_bmesh()

    def add_grid(radius):
        return [[bm.verts.new(shell_point(radius, -1 + 2 * i / u_steps, -1 + 2 * j / v_steps))
                 for j in range(v_steps + 1)] for i in range(u_steps + 1)]

    inner = add_grid(inner_radius)
    outer = add_grid(inner_radius + thickness)
    for i in range(u_steps):
        for j in range(v_steps):
            u = -1 + 2 * (i + 0.5) / u_steps
            v = -1 + 2 * (j + 0.5) / v_steps
            is_center_patch = abs(u) < 0.42 and abs(v) < 0.68
            material_index = dark_leather if is_center_patch else leather
            face = bm.faces.new((inner[i][j], inner[i + 1][j], inner[i + 1][j + 1], inner[i][j + 1]))
            face.material_index = material_index
            face = bm.faces.new((outer[i][j], outer[i][j + 1], outer[i + 1][j + 1], outer[i + 1][j]))
            face.material_index = material_index
    # the four edges join the inner skin to the outer one
    for i in range(u_steps):
        for j in (0, v_steps):
            face = bm.faces.new((inner[i][j], inner[i + 1][j], outer[i + 1][j], outer[i][j]))
            face.material_index = dark_leather
    for j in range(v_steps):
        for i in (0, u_steps):
            face = bm.faces.new((inner[i][j], inner[i][j + 1], outer[i][j + 1], outer[i][j]))
            face.material_index = dark_leather
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    parts = [(bm, ["mat_leather", "mat_leather_dark"], 50)]     # (bmesh, materials, smooth angle)
    # cord stitches along the top and bottom hems
    for v_sign in (-1, 1):
        for i in range(1, u_steps, 1):
            u = -1 + 2 * i / u_steps
            stitch_position = shell_point(inner_radius + thickness + 0.004, u, v_sign * 0.86)
            stitch = icosphere(0.011, 0, scale=(1.6, 1.0, 0.7))
            transform_mesh(stitch, location=stitch_position, rotation_degrees=(0, 0, degrees(u * max_azimuth)))
            parts.append((stitch, ["mat_rope"], 80))
    # a metal ring at each end
    for x_sign in (-1, 1):
        azimuth = x_sign * (max_azimuth + radians(4.5))
        ring_center = Vector(((inner_radius + thickness / 2) * sin(azimuth),
                              -(inner_radius + thickness / 2) * cos(azimuth), 0.0))
        ring = lathe([(0.030 + 0.011 * cos(radians(d)), 0.011 * sin(radians(d))) for d in range(-180, 181, 60)], 10,
                     cap_bottom=False, cap_top=False)
        transform_mesh(ring, location=ring_center, rotation_degrees=(90, 0, -x_sign * 40))
        parts.append((ring, ["mat_metal"], 70))
    # put the origin at the centre of the bounding box
    lowest, highest = combined_bounding_box([mesh for mesh, _, _ in parts])
    center = (lowest + highest) / 2
    for mesh, materials, smooth_angle in parts:
        transform_mesh(mesh, location=-center)
        asset.root.add(mesh, materials, smooth_angle=smooth_angle)
    # where the centre of a rock sits when it is cradled (sphere centre of the shell)
    asset.meta["rock_seat_gltf"] = [round(-center.x, 4), round(-center.z, 4), round(center.y, 4)]
    asset.meta["inner_radius"] = inner_radius
    return asset


GENERATORS = [slingshot, pouch]
