"""Slingshot ammunition: lumpy boulders with a few flat facets. Every surface
point lies between radius 0.24 and 0.30 (the collider is a ball of 0.28)."""
import random
from mathutils import Vector, noise

from .common import Asset, icosphere, cut_flat_facet, paint_faces


def _pick_facet_directions(rng, facet_count):
    """Random unit vectors that are well apart from each other, one per flat facet."""
    directions = []
    tries = 0
    while len(directions) < facet_count and tries < 500:
        tries += 1
        direction = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)))
        if direction.length < 0.2 or direction.length > 1:
            continue
        direction.normalize()
        if all(direction.dot(other) < 0.35 for other in directions):
            directions.append(direction)
    return directions


def _rock(asset_id, seed, facet_count):
    asset = Asset(asset_id)
    rng = random.Random(seed)
    bm = icosphere(1.0, 2)
    noise_offset = Vector((seed * 3.1, seed * 1.7, seed * 0.9))
    # lumps: every vertex of the unit sphere moves to a noisy radius
    for vert in bm.verts:
        direction = vert.co.normalized()
        coarse_noise = noise.noise(direction * 1.6 + noise_offset)
        fine_noise = noise.noise(direction * 3.4 + noise_offset * 2.0)
        radius = 0.277 + 0.017 * coarse_noise + 0.004 * fine_noise
        vert.co = direction * max(0.257, min(0.298, radius))
    facet_directions = _pick_facet_directions(rng, facet_count)
    for direction in facet_directions:
        cut_flat_facet(bm, direction, rng.uniform(0.246, 0.258))
    bm.normal_update()
    facet_faces = set()
    for face in bm.faces:
        for direction in facet_directions:
            if face.normal.dot(direction) > 0.999:
                facet_faces.add(face)
    # mottled paint everywhere except on the facets, which stay clean
    for face in bm.faces:
        if face in facet_faces:
            continue
        center_direction = face.calc_center_median().normalized()
        mottle = noise.noise(center_direction * 4.0 + noise_offset * 1.3)
        paint_faces(bm, [face], 0.86 + 0.07 * max(-1.0, min(1.0, mottle * 2.0)))
    asset.root.add(bm, "mat_rock_ammo", smooth_angle=24)
    asset.ao_strength = 0.5
    return asset


def rock_a():
    return _rock("rock_a", 3, 5)


def rock_b():
    return _rock("rock_b", 8, 4)


def rock_c():
    return _rock("rock_c", 15, 6)


GENERATORS = [rock_a, rock_b, rock_c]
