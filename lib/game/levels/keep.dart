/// Level 4, Keep of the Very Tall King: a castle on a rock, two outworks.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

LevelSpec keepOfTheVeryTallKing() {
  const top = platformCliffDepth;
  const z = -27.5;
  final level = LevelBuilder();
  level.at(0, 0, z).cliff(0, top, 0);
  final keep = level.at(0, top, z);

  // Curtain wall along the front of the rock, with a gate in the middle.
  const wall = 1.2;
  for (final u in [-3.0, -1.8, 1.8, 3.0]) {
    keep.put(BlockKind.stoneBlock, u, 0, wall);
    keep.put(BlockKind.stoneBlock, u, 0.6, wall);
  }
  keep.put(BlockKind.stonePillar, -0.95, 0, wall);
  keep.put(BlockKind.stonePillar, 0.95, 0, wall);
  keep.put(BlockKind.stoneSlab, 0, 1.6, wall);
  // Merlons on the left; on the right, the jester's diving board, held
  // down by one stone and sticking out over the drop.
  keep.put(BlockKind.stoneCube, -3.3, 1.2, wall);
  keep.put(BlockKind.stoneCube, -2.1, 1.2, wall);
  keep.put(BlockKind.stoneCube, 1.5, 1.2, wall);
  keep.put(BlockKind.woodPlankLong, 3.4, 1.2, wall);
  keep.put(BlockKind.stoneCube, 2.5, 1.4, wall);

  // The king's tower: two stone storeys, a wooden one, and a spindly top.
  const tower = -0.5;
  keep.put(BlockKind.stonePillar, -0.95, 0, tower);
  keep.put(BlockKind.stonePillar, 0.95, 0, tower);
  keep.put(BlockKind.stoneSlab, 0, 1.6, tower);
  keep.put(BlockKind.stonePillar, -0.7, 1.9, tower);
  keep.put(BlockKind.stonePillar, 0.7, 1.9, tower);
  keep.put(BlockKind.stoneSlab, 0, 3.5, tower);
  keep.put(BlockKind.woodPost, -0.8, 3.8, tower);
  keep.put(BlockKind.woodPost, 0.8, 3.8, tower);
  keep.put(BlockKind.woodPlankLong, 0, 5.4, tower);
  keep.put(BlockKind.woodPost, -0.4, 5.6, tower);
  keep.put(BlockKind.woodPost, 0.4, 5.6, tower);
  keep.put(BlockKind.woodPlankShort, 0, 7.2, tower);
  // Buttress stones against its feet, and two crates behind the wall.
  keep.put(BlockKind.stoneCube, -1.5, 0, tower);
  keep.put(BlockKind.stoneCube, 1.5, 0, tower);
  keep.put(BlockKind.woodCube, 2.6, 0, 0.2);
  keep.put(BlockKind.woodCube, 2.6, 0.6, 0.2);

  // A roofed guard tower at the back left and a store at the back right.
  const back = -1.9;
  keep.put(BlockKind.stonePillar, -2.95, 0, back);
  keep.put(BlockKind.stonePillar, -1.05, 0, back);
  keep.put(BlockKind.stoneSlab, -2.0, 1.6, back);
  keep.put(BlockKind.woodPost, -2.8, 1.9, back);
  keep.put(BlockKind.woodPost, -1.2, 1.9, back);
  keep.put(BlockKind.woodPlankLong, -2.0, 3.5, back);
  keep.put(BlockKind.woodRoof, -2.0, 3.7, back);
  keep.put(BlockKind.stonePillar, 1.05, 0, back);
  keep.put(BlockKind.stonePillar, 2.95, 0, back);
  keep.put(BlockKind.stoneSlab, 2.0, 1.6, back);
  keep.put(BlockKind.woodRoof, 2.0, 1.9, back);

  keep.stand(VillagerKind.king, 0, 7.4, tower);
  keep.stand(VillagerKind.jester, 4.3, 1.4, wall);
  keep.stand(VillagerKind.knight, 0, 0, wall);
  keep.stand(VillagerKind.knight, -2.0, 1.9, back);

  // Left outwork: a stone guard hut with a wooden loft.
  final hut = level.at(-6.6, 0, -23.2, yaw: 16);
  hut.put(BlockKind.stonePillar, -0.95, 0, 0);
  hut.put(BlockKind.stonePillar, 0.95, 0, 0);
  hut.put(BlockKind.stoneSlab, 0, 1.6, 0);
  hut.put(BlockKind.woodPostShort, -0.8, 1.9, 0);
  hut.put(BlockKind.woodPostShort, 0.8, 1.9, 0);
  hut.put(BlockKind.woodPlankLong, 0, 2.7, 0);
  hut.put(BlockKind.woodRoof, 0, 2.9, 0);
  hut.put(BlockKind.woodCube, 1.8, 0, 0);
  hut.put(BlockKind.woodCube, 1.8, 0.6, 0);
  hut.put(BlockKind.woodCube, 2.4, 0, 0);
  hut.stand(VillagerKind.farmer, 0, 0, 0);

  // Right outwork: a wooden lookout scaffold.
  final lookout = level.at(6.6, 0, -23.2, yaw: -16);
  lookout.put(BlockKind.woodPost, -1.0, 0, 0);
  lookout.put(BlockKind.woodPost, 1.0, 0, 0);
  lookout.put(BlockKind.woodPlankLong, 0, 1.6, 0);
  lookout.put(BlockKind.woodPost, -0.8, 1.8, 0);
  lookout.put(BlockKind.woodPost, 0.8, 1.8, 0);
  lookout.put(BlockKind.woodPlankLong, 0, 3.4, 0);
  lookout.put(BlockKind.woodCube, -0.9, 3.6, 0);
  lookout.put(BlockKind.woodCube, 0.9, 3.6, 0);
  lookout.put(BlockKind.stoneBlock, -2.0, 0, 0);
  lookout.put(BlockKind.stoneCube, -2.0, 0.6, 0);
  lookout.stand(VillagerKind.knight, 0, 3.6, 0);
  lookout.stand(VillagerKind.farmer, 0, 0, 0);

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
    threeStarShots: 5,
    twoStarShots: 7,
    focus: vm.Vector3(0, 5.4, -26),
    focusRadius: 10,
  );
}
