/// Level 4, Keep of the Very Tall King: a castle on a rock, two outworks.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

/// The rock the castle stands on: the height of its flat top above the
/// ground, and how far downrange of the slingshot its middle is (world z).
const double _rockTop = platformCliffDepth;
const double _rockZ = -27.5;

// The castle's three rows, front to back: how far each stands toward the
// camera from the middle of the rock.
const double _curtainWallTowardCamera = 1.2;
const double _kingsTowerTowardCamera = -0.5;
const double _backRowTowardCamera = -1.9;

/// The top of the curtain wall's two courses of stone, above the rock.
const double _curtainWallTop = 1.2;

LevelSpec keepOfTheVeryTallKing() {
  final level = LevelBuilder();
  level.at(0, 0, _rockZ).cliff(along: 0, top: _rockTop, towardCamera: 0);

  final keep = level.at(0, _rockTop, _rockZ);
  _buildCurtainWall(keep);
  _buildKingsTower(keep);
  _buildBackRow(keep);
  _placeCastleVillagers(keep);

  // The outworks stand on the ground either side of the rock, each turned
  // to face the slingshot.
  _buildGuardHut(level.at(-6.6, 0, -23.2, yaw: 16));
  _buildLookout(level.at(6.6, 0, -23.2, yaw: -16));

  return LevelSpec(
    id: 'keep',
    name: 'Keep of the Very Tall King',
    tagline: 'Long live the king. Briefly.',
    blocks: level.blocks,
    villagers: level.villagers,
    statics: level.statics,
    // From the search: the three groups are too far apart for one rock to
    // reach two of them, and the best sequence found takes four rocks (one
    // of them lobbed at 30 degrees, and it needs luck); five at the default
    // elevation, six without luck. A player who aims at each villager in
    // turn needs seven; sloppy play needs nine (median of 200 games),
    // eleven at the 80th percentile.
    maxShots: 12,
    threeStarShots: 6,
    twoStarShots: 8,
    focus: vm.Vector3(0, 5.4, -26),
    focusRadius: 10,
  );
}

/// Curtain wall along the front of the rock, with a gate in the middle.
void _buildCurtainWall(LevelBuilder keep) {
  const towardCamera = _curtainWallTowardCamera;
  for (final stoneAlong in [-3.0, -1.8, 1.8, 3.0]) {
    keep.put(
      BlockKind.stoneBlock,
      along: stoneAlong,
      bottom: 0,
      towardCamera: towardCamera,
    );
    keep.put(
      BlockKind.stoneBlock,
      along: stoneAlong,
      bottom: 0.6,
      towardCamera: towardCamera,
    );
  }
  keep.put(
    BlockKind.stonePillar,
    along: -0.95,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: 0.95,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneSlab,
    along: 0,
    bottom: 1.6,
    towardCamera: towardCamera,
  );
  // Merlons on the left; on the right, the jester's diving board, held
  // down by one stone and sticking out over the drop.
  keep.put(
    BlockKind.stoneCube,
    along: -3.3,
    bottom: _curtainWallTop,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneCube,
    along: -2.1,
    bottom: _curtainWallTop,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneCube,
    along: 1.5,
    bottom: _curtainWallTop,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPlankLong,
    along: 3.4,
    bottom: _curtainWallTop,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneCube,
    along: 2.5,
    bottom: 1.4,
    towardCamera: towardCamera,
  );
}

/// The king's tower: two stone storeys, a wooden one, and a spindly top.
void _buildKingsTower(LevelBuilder keep) {
  const towardCamera = _kingsTowerTowardCamera;
  keep.put(
    BlockKind.stonePillar,
    along: -0.95,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: 0.95,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneSlab,
    along: 0,
    bottom: 1.6,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: -0.7,
    bottom: 1.9,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: 0.7,
    bottom: 1.9,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneSlab,
    along: 0,
    bottom: 3.5,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPost,
    along: -0.8,
    bottom: 3.8,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPost,
    along: 0.8,
    bottom: 3.8,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPlankLong,
    along: 0,
    bottom: 5.4,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPost,
    along: -0.4,
    bottom: 5.6,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPost,
    along: 0.4,
    bottom: 5.6,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPlankShort,
    along: 0,
    bottom: 7.2,
    towardCamera: towardCamera,
  );
  // Buttress stones against its feet, and two crates behind the wall.
  keep.put(
    BlockKind.stoneCube,
    along: -1.5,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneCube,
    along: 1.5,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(BlockKind.woodCube, along: 2.6, bottom: 0, towardCamera: 0.2);
  keep.put(BlockKind.woodCube, along: 2.6, bottom: 0.6, towardCamera: 0.2);
}

/// A roofed guard tower at the back left and a store at the back right.
void _buildBackRow(LevelBuilder keep) {
  const towardCamera = _backRowTowardCamera;
  keep.put(
    BlockKind.stonePillar,
    along: -2.95,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: -1.05,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneSlab,
    along: -2.0,
    bottom: 1.6,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPost,
    along: -2.8,
    bottom: 1.9,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPost,
    along: -1.2,
    bottom: 1.9,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodPlankLong,
    along: -2.0,
    bottom: 3.5,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodRoof,
    along: -2.0,
    bottom: 3.7,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: 1.05,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stonePillar,
    along: 2.95,
    bottom: 0,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.stoneSlab,
    along: 2.0,
    bottom: 1.6,
    towardCamera: towardCamera,
  );
  keep.put(
    BlockKind.woodRoof,
    along: 2.0,
    bottom: 1.9,
    towardCamera: towardCamera,
  );
}

/// The king on top of his tower, the jester out on the diving board, a
/// knight in the gate and another in the guard tower.
void _placeCastleVillagers(LevelBuilder keep) {
  keep.stand(
    VillagerKind.king,
    along: 0,
    soles: 7.4,
    towardCamera: _kingsTowerTowardCamera,
  );
  keep.stand(
    VillagerKind.jester,
    along: 4.3,
    soles: 1.4,
    towardCamera: _curtainWallTowardCamera,
  );
  keep.stand(
    VillagerKind.knight,
    along: 0,
    soles: 0,
    towardCamera: _curtainWallTowardCamera,
  );
  keep.stand(
    VillagerKind.knight,
    along: -2.0,
    soles: 1.9,
    towardCamera: _backRowTowardCamera,
  );
}

/// Left outwork: a stone guard hut with a wooden loft, crates beside it
/// and a farmer inside.
void _buildGuardHut(LevelBuilder hut) {
  hut.put(BlockKind.stonePillar, along: -0.95, bottom: 0);
  hut.put(BlockKind.stonePillar, along: 0.95, bottom: 0);
  hut.put(BlockKind.stoneSlab, along: 0, bottom: 1.6);
  hut.put(BlockKind.woodPostShort, along: -0.8, bottom: 1.9);
  hut.put(BlockKind.woodPostShort, along: 0.8, bottom: 1.9);
  hut.put(BlockKind.woodPlankLong, along: 0, bottom: 2.7);
  hut.put(BlockKind.woodRoof, along: 0, bottom: 2.9);
  hut.put(BlockKind.woodCube, along: 1.8, bottom: 0);
  hut.put(BlockKind.woodCube, along: 1.8, bottom: 0.6);
  hut.put(BlockKind.woodCube, along: 2.4, bottom: 0);
  hut.stand(VillagerKind.farmer, along: 0, soles: 0);
}

/// Right outwork: a wooden lookout scaffold with a knight on top, a farmer
/// underneath and a pile of stone beside it.
void _buildLookout(LevelBuilder lookout) {
  lookout.put(BlockKind.woodPost, along: -1.0, bottom: 0);
  lookout.put(BlockKind.woodPost, along: 1.0, bottom: 0);
  lookout.put(BlockKind.woodPlankLong, along: 0, bottom: 1.6);
  lookout.put(BlockKind.woodPost, along: -0.8, bottom: 1.8);
  lookout.put(BlockKind.woodPost, along: 0.8, bottom: 1.8);
  lookout.put(BlockKind.woodPlankLong, along: 0, bottom: 3.4);
  lookout.put(BlockKind.woodCube, along: -0.9, bottom: 3.6);
  lookout.put(BlockKind.woodCube, along: 0.9, bottom: 3.6);
  lookout.put(BlockKind.stoneBlock, along: -2.0, bottom: 0);
  lookout.put(BlockKind.stoneCube, along: -2.0, bottom: 0.6);
  lookout.stand(VillagerKind.knight, along: 0, soles: 3.6);
  lookout.stand(VillagerKind.farmer, along: 0, soles: 0);
}
