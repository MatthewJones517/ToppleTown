// Constant-path loaders for every model in the art kit.
//
// The paths are spelled out one by one on purpose: the engine's build reads
// loadScene calls with constant paths to work out which shader variants the
// app needs, so a path assembled at run time would be invisible to it.
import 'package:flutter_scene/scene.dart';

/// Loads one kit model by asset id (the file's base name under assets/models).
typedef KitLoader = Future<Node> Function();

/// Every model of the art kit, by asset id.
final Map<String, KitLoader> kitLoaders = {
  'block_wood_plank_long': () =>
      loadScene('assets/models/block_wood_plank_long.glb'),
  'block_wood_plank_short': () =>
      loadScene('assets/models/block_wood_plank_short.glb'),
  'block_wood_post': () => loadScene('assets/models/block_wood_post.glb'),
  'block_wood_post_short': () =>
      loadScene('assets/models/block_wood_post_short.glb'),
  'block_wood_cube': () => loadScene('assets/models/block_wood_cube.glb'),
  'block_stone_block': () => loadScene('assets/models/block_stone_block.glb'),
  'block_stone_cube': () => loadScene('assets/models/block_stone_cube.glb'),
  'block_stone_slab': () => loadScene('assets/models/block_stone_slab.glb'),
  'block_stone_pillar': () => loadScene('assets/models/block_stone_pillar.glb'),
  'block_glass_panel': () => loadScene('assets/models/block_glass_panel.glb'),
  'block_glass_cube': () => loadScene('assets/models/block_glass_cube.glb'),
  'block_wood_roof': () => loadScene('assets/models/block_wood_roof.glb'),
  'block_tnt_crate': () => loadScene('assets/models/block_tnt_crate.glb'),
  'villager_farmer': () => loadScene('assets/models/villager_farmer.glb'),
  'villager_knight': () => loadScene('assets/models/villager_knight.glb'),
  'villager_king': () => loadScene('assets/models/villager_king.glb'),
  'villager_jester': () => loadScene('assets/models/villager_jester.glb'),
  'slingshot': () => loadScene('assets/models/slingshot.glb'),
  'pouch': () => loadScene('assets/models/pouch.glb'),
  'rock_a': () => loadScene('assets/models/rock_a.glb'),
  'rock_b': () => loadScene('assets/models/rock_b.glb'),
  'rock_c': () => loadScene('assets/models/rock_c.glb'),
  'tree_round': () => loadScene('assets/models/tree_round.glb'),
  'tree_tall': () => loadScene('assets/models/tree_tall.glb'),
  'tree_blossom': () => loadScene('assets/models/tree_blossom.glb'),
  'bush_a': () => loadScene('assets/models/bush_a.glb'),
  'bush_b': () => loadScene('assets/models/bush_b.glb'),
  'grass_tuft': () => loadScene('assets/models/grass_tuft.glb'),
  'flower_a': () => loadScene('assets/models/flower_a.glb'),
  'flower_b': () => loadScene('assets/models/flower_b.glb'),
  'mushroom': () => loadScene('assets/models/mushroom.glb'),
  'boulder_a': () => loadScene('assets/models/boulder_a.glb'),
  'boulder_b': () => loadScene('assets/models/boulder_b.glb'),
  'fence_segment': () => loadScene('assets/models/fence_segment.glb'),
  'cloud_a': () => loadScene('assets/models/cloud_a.glb'),
  'cloud_b': () => loadScene('assets/models/cloud_b.glb'),
  'cloud_c': () => loadScene('assets/models/cloud_c.glb'),
  'hill_a': () => loadScene('assets/models/hill_a.glb'),
  'hill_b': () => loadScene('assets/models/hill_b.glb'),
  'mountain_far': () => loadScene('assets/models/mountain_far.glb'),
  'windmill': () => loadScene('assets/models/windmill.glb'),
  'platform_cliff': () => loadScene('assets/models/platform_cliff.glb'),
  'signpost': () => loadScene('assets/models/signpost.glb'),
};
