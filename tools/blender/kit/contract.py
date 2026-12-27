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

VILLAGER_CHILDREN = {"body": None, "head": None, "face_idle": "head", "face_scared": "head", "face_ko": "head",
                     "headgear": "head"}

SPECS = {}


def _add(asset_id, cat, budget, **kw):
    d = dict(cat=cat, budget=budget, size=None, children={}, ground=False, height=None, width=None, checks=[])
    d.update(kw)
    SPECS[asset_id] = d


for _id, _size in BLOCK_SIZES.items():
    _add(_id, "blocks", 400, size=_size)
for _v in ("farmer", "knight", "king", "jester"):
    _add("villager_" + _v, "people", 3000, children=dict(VILLAGER_CHILDREN), checks=["villager"])
_add("slingshot", "slingshot", 4000, children={"tip_L": None, "tip_R": None, "rest": None}, ground=True,
     height=(3.1, 3.3), checks=["slingshot"])
_add("pouch", "slingshot", 1500, width=(0.45, 0.60), checks=["centered"])
for _r in ("rock_a", "rock_b", "rock_c"):
    _add(_r, "rocks", 400, checks=["rock"])
_add("tree_round", "env_large", 2500, ground=True, height=(4.5, 5.5))
_add("tree_tall", "env_large", 2500, ground=True, height=(7.0, 8.0))
_add("tree_blossom", "env_large", 2500, ground=True, height=(3.6, 4.4))
_add("bush_a", "env_small", 1500, ground=True, height=(1.0, 1.4))
_add("bush_b", "env_small", 1500, ground=True, height=(1.0, 1.4))
_add("grass_tuft", "env_small", 149, ground=True, height=(0.348, 0.352))
_add("flower_a", "env_small", 1500, ground=True, height=(0.398, 0.402))
_add("flower_b", "env_small", 1500, ground=True, height=(0.398, 0.402))
_add("mushroom", "env_small", 1500, ground=True, height=(0.498, 0.502))
_add("boulder_a", "env_small", 1500, ground=True, width=(1.2, 2.0))
_add("boulder_b", "env_small", 1500, ground=True, width=(1.2, 2.0))
_add("fence_segment", "env_small", 1500, ground=True, height=(0.895, 0.905), checks=["fence"])
_add("cloud_a", "env_large", 2500, width=(6.0, 12.0), checks=["centered"])
_add("cloud_b", "env_large", 2500, width=(6.0, 12.0), checks=["centered"])
_add("cloud_c", "env_large", 2500, width=(6.0, 12.0), checks=["centered"])
_add("hill_a", "env_large", 2500, ground=True, width=(37.0, 45.0), height=(7.0, 10.0))
_add("hill_b", "env_large", 2500, ground=True, width=(37.0, 45.0), height=(7.0, 10.0))
_add("mountain_far", "env_large", 2500, ground=True, width=(59.0, 61.0), height=(34.0, 36.0))
_add("windmill", "env_large", 2500, ground=True, height=(8.5, 9.5), children={"rotor": None})
_add("platform_cliff", "env_large", 2500, checks=["platform"])
_add("signpost", "env_small", 1500, ground=True, height=(1.598, 1.602))

CATEGORIES = ["blocks", "people", "slingshot", "rocks", "env_small", "env_large"]
TOL = 0.002
