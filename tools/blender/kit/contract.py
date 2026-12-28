"""The asset contract: ids, categories, triangle budgets, exact sizes and
required child nodes. Sizes and positions are in glTF axes (X, Y up, Z)."""

BLOCK_SIZES = {
    "block_wood_plank_long": (2.4, 0.2, 0.6),
    "block_wood_plank_short": (1.2, 0.2, 0.6),
    "block_wood_post": (0.4, 1.6, 0.4),
    "block_wood_post_short": (0.4, 0.8, 0.4),
    "block_wood_cube": (0.6, 0.6, 0.6),
    "block_stone_block": (1.2, 0.6, 0.6),
    "block_stone_cube": (0.6, 0.6, 0.6),
    "block_stone_slab": (2.4, 0.3, 0.6),
    "block_stone_pillar": (0.5, 1.6, 0.5),
    "block_glass_panel": (1.2, 1.6, 0.15),
    "block_glass_cube": (0.6, 0.6, 0.6),
    "block_wood_roof": (2.4, 0.8, 0.6),
    "block_tnt_crate": (0.6, 0.6, 0.6),
}

# required child node -> the node it must hang under (None = the root)
VILLAGER_CHILDREN = {"body": None, "head": None, "face_idle": "head", "face_scared": "head", "face_ko": "head",
                     "headgear": "head"}

SPECS = {}


def _add_spec(asset_id, category, triangle_budget, **requirements):
    """Register what verify.py demands of one asset. Lengths are metres.

    exact_size: (x, y, z) size of the bounding box, which must also be centred on the origin.
    children: required child node -> the node it must hang under (None = the root).
    on_ground: the lowest point must be at y = 0.
    height_range, width_range: (min, max) allowed height (Y) and width (X).
    checks: names of the extra checks verify.py runs."""
    spec = dict(category=category, triangle_budget=triangle_budget, exact_size=None, children={}, on_ground=False,
                height_range=None, width_range=None, checks=[])
    spec.update(requirements)
    SPECS[asset_id] = spec


for _block_id, _block_size in BLOCK_SIZES.items():
    _add_spec(_block_id, "blocks", 400, exact_size=_block_size)
for _variant in ("farmer", "knight", "king", "jester"):
    _add_spec("villager_" + _variant, "people", 3000, children=dict(VILLAGER_CHILDREN), checks=["villager"])
_add_spec("slingshot", "slingshot", 4000, children={"tip_L": None, "tip_R": None, "rest": None}, on_ground=True,
          height_range=(3.1, 3.3), checks=["slingshot"])
_add_spec("pouch", "slingshot", 1500, width_range=(0.45, 0.60), checks=["centered"])
for _rock_id in ("rock_a", "rock_b", "rock_c"):
    _add_spec(_rock_id, "rocks", 400, checks=["rock"])
_add_spec("tree_round", "env_large", 2500, on_ground=True, height_range=(4.5, 5.5))
_add_spec("tree_tall", "env_large", 2500, on_ground=True, height_range=(7.0, 8.0))
_add_spec("tree_blossom", "env_large", 2500, on_ground=True, height_range=(3.6, 4.4))
_add_spec("bush_a", "env_small", 1500, on_ground=True, height_range=(1.0, 1.4))
_add_spec("bush_b", "env_small", 1500, on_ground=True, height_range=(1.0, 1.4))
_add_spec("grass_tuft", "env_small", 149, on_ground=True, height_range=(0.348, 0.352))
_add_spec("flower_a", "env_small", 1500, on_ground=True, height_range=(0.398, 0.402))
_add_spec("flower_b", "env_small", 1500, on_ground=True, height_range=(0.398, 0.402))
_add_spec("mushroom", "env_small", 1500, on_ground=True, height_range=(0.498, 0.502))
_add_spec("boulder_a", "env_small", 1500, on_ground=True, width_range=(1.2, 2.0))
_add_spec("boulder_b", "env_small", 1500, on_ground=True, width_range=(1.2, 2.0))
_add_spec("fence_segment", "env_small", 1500, on_ground=True, height_range=(0.895, 0.905), checks=["fence"])
_add_spec("cloud_a", "env_large", 2500, width_range=(6.0, 12.0), checks=["centered"])
_add_spec("cloud_b", "env_large", 2500, width_range=(6.0, 12.0), checks=["centered"])
_add_spec("cloud_c", "env_large", 2500, width_range=(6.0, 12.0), checks=["centered"])
_add_spec("hill_a", "env_large", 2500, on_ground=True, width_range=(37.0, 45.0), height_range=(7.0, 10.0))
_add_spec("hill_b", "env_large", 2500, on_ground=True, width_range=(37.0, 45.0), height_range=(7.0, 10.0))
_add_spec("mountain_far", "env_large", 2500, on_ground=True, width_range=(59.0, 61.0), height_range=(34.0, 36.0))
_add_spec("windmill", "env_large", 2500, on_ground=True, height_range=(8.5, 9.5), children={"rotor": None})
_add_spec("platform_cliff", "env_large", 2500, checks=["platform"])
_add_spec("signpost", "env_small", 1500, on_ground=True, height_range=(1.598, 1.602))

CATEGORIES = ["blocks", "people", "slingshot", "rocks", "env_small", "env_large"]
TOLERANCE = 0.002     # metres an exact size or position may be off
