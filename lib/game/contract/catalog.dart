/// Identity and exact dimensions of every placeable thing in a level.
///
/// The numbers here are the contract between the Blender art kit
/// (tools/blender), the physics colliders (lib/game) and the level data.
/// Sizes are the axis-aligned bounding box in meters, X by Y by Z
/// (width, height, depth), with the origin at the center of the box.
library;

import 'package:vector_math/vector_math.dart' as vm;

/// What a block is made of. Drives physics tuning, sounds and effects.
enum BlockMaterial { wood, stone, glass, tnt }

/// Collider shape family of a block.
enum BlockShape {
  /// A plain box of [BlockKind.size].
  box,

  /// An isosceles triangular prism: flat base down, apex up, ridge along Z,
  /// filling the [BlockKind.size] bounding box.
  roofPrism,
}

/// Every kind of block: its model, its width, height and depth in meters,
/// and what it is made of.
enum BlockKind {
  woodPlankLong('block_wood_plank_long', 2.4, 0.2, 0.6, BlockMaterial.wood),
  woodPlankShort('block_wood_plank_short', 1.2, 0.2, 0.6, BlockMaterial.wood),
  woodPost('block_wood_post', 0.4, 1.6, 0.4, BlockMaterial.wood),
  woodPostShort('block_wood_post_short', 0.4, 0.8, 0.4, BlockMaterial.wood),
  woodCube('block_wood_cube', 0.6, 0.6, 0.6, BlockMaterial.wood),
  woodRoof(
    'block_wood_roof',
    2.4,
    0.8,
    0.6,
    BlockMaterial.wood,
    shape: BlockShape.roofPrism,
  ),
  stoneBlock('block_stone_block', 1.2, 0.6, 0.6, BlockMaterial.stone),
  stoneCube('block_stone_cube', 0.6, 0.6, 0.6, BlockMaterial.stone),
  stoneSlab('block_stone_slab', 2.4, 0.3, 0.6, BlockMaterial.stone),
  stonePillar('block_stone_pillar', 0.5, 1.6, 0.5, BlockMaterial.stone),
  glassPanel('block_glass_panel', 1.2, 1.6, 0.15, BlockMaterial.glass),
  glassCube('block_glass_cube', 0.6, 0.6, 0.6, BlockMaterial.glass),
  tntCrate('block_tnt_crate', 0.6, 0.6, 0.6, BlockMaterial.tnt);

  const BlockKind(
    this.assetId,
    this.width,
    this.height,
    this.depth,
    this.material, {
    this.shape = BlockShape.box,
  });

  /// Base name of the model file under assets/models (plus ".glb").
  final String assetId;
  final double width;
  final double height;
  final double depth;
  final BlockMaterial material;
  final BlockShape shape;

  vm.Vector3 get size => vm.Vector3(width, height, depth);
  vm.Vector3 get halfExtents => vm.Vector3(width / 2, height / 2, depth / 2);
}

/// The little people. Each is a capsule for physics: radius
/// [villagerRadius], total height [villagerHeight], centered on the node
/// origin (which sits [villagerHeight] / 2 above the soles).
enum VillagerKind {
  farmer('villager_farmer'),
  knight('villager_knight'),
  king('villager_king'),
  jester('villager_jester');

  const VillagerKind(this.assetId);

  /// Base name of the model file under assets/models (plus ".glb").
  final String assetId;
}

const double villagerRadius = 0.3;
const double villagerHeight = 0.9;

/// Facial expression of a little person.
enum VillagerFace { idle, scared, knockedOut }

/// Immovable level furniture.
enum StaticKind {
  /// Rock plateau. Flat circular top of radius [platformCliffRadius] at
  /// local y = 0 (the node origin is the center of the top surface); the
  /// rock extends [platformCliffDepth] below.
  platformCliff('platform_cliff');

  const StaticKind(this.assetId);

  /// Base name of the model file under assets/models (plus ".glb").
  final String assetId;
}

const double platformCliffRadius = 4.0;
const double platformCliffDepth = 3.5;

/// Projectile. A ball collider of [rockRadius]; three visual variants
/// rock_a, rock_b, rock_c.
const double rockRadius = 0.28;
const int rockVariantCount = 3;
