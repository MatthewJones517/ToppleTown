"""Slingshot ammunition: lumpy boulders with a few flat facets. Every surface
point lies between radius 0.24 and 0.30 (the collider is a ball of 0.28)."""
import random
from mathutils import Vector, noise

from .common import Asset, icosphere, shade, paint_faces


def _rock(asset_id, seed, facets):
    a = Asset(asset_id)
    rng = random.Random(seed)
    bm = icosphere(1.0, 2)
    off = Vector((seed * 3.1, seed * 1.7, seed * 0.9))
    for v in bm.verts:
        d = v.co.normalized()
        n = noise.noise(d * 1.6 + off)
        n2 = noise.noise(d * 3.4 + off * 2.0)
        r = 0.277 + 0.017 * n + 0.004 * n2
        v.co = d * max(0.257, min(0.298, r))
    dirs = []
    tries = 0
    while len(dirs) < facets and tries < 500:
        tries += 1
        d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)))
        if d.length < 0.2 or d.length > 1:
            continue
        d.normalize()
        if all(d.dot(o) < 0.35 for o in dirs):
            dirs.append(d)
    flat_faces = set()
    for d in dirs:
        dist = rng.uniform(0.246, 0.258)
        for v in bm.verts:
            s = v.co.dot(d)
            if s > dist:
                v.co -= d * (s - dist)
    bm.normal_update()
    for f in bm.faces:
        for d in dirs:
            if f.normal.dot(d) > 0.999:
                flat_faces.add(f)
    for f in bm.faces:
        if f in flat_faces:
            continue
        c = f.calc_center_median().normalized()
        mott = noise.noise(c * 4.0 + off * 1.3)
        paint_faces(bm, [f], 0.86 + 0.07 * max(-1.0, min(1.0, mott * 2.0)))
    a.root.add(bm, "mat_rock_ammo", smooth=24)
    a.ao_strength = 0.5
    return a


def rock_a():
    return _rock("rock_a", 3, 5)


def rock_b():
    return _rock("rock_b", 8, 4)


def rock_c():
    return _rock("rock_c", 15, 6)


GENERATORS = [rock_a, rock_b, rock_c]
