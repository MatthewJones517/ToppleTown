/// Level 1, First Fling: one wobbly wooden house on flat ground.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

LevelSpec firstFling() {
  const z = -20.0;
  final level = LevelBuilder();
  final house = level.at(0, 0, z);

  // Ground floor: three posts carry two planks that meet on the middle one.
  for (final u in [-2.2, 0.0, 2.2]) {
    house.put(BlockKind.woodPost, u, 0, 0);
  }
  house.put(BlockKind.woodPlankLong, -1.2, 1.6, 0);
  house.put(BlockKind.woodPlankLong, 1.2, 1.6, 0);
  // A crate to stand on in the right-hand bay.
  house.put(BlockKind.woodCube, 1.1, 0, 0);

  // Upper room, one post on each plank, and a crate on each shoulder.
  house.put(BlockKind.woodPost, -1.0, 1.8, 0);
  house.put(BlockKind.woodPost, 1.0, 1.8, 0);
  house.put(BlockKind.woodPlankLong, 0, 3.4, 0);
  house.put(BlockKind.woodCube, -1.9, 1.8, 0);
  house.put(BlockKind.woodCube, 1.9, 1.8, 0);

  // Attic and roof.
  house.put(BlockKind.woodPostShort, -0.8, 3.6, 0);
  house.put(BlockKind.woodPostShort, 0.8, 3.6, 0);
  house.put(BlockKind.woodPlankLong, 0, 4.4, 0);
  house.put(BlockKind.woodRoof, 0, 4.6, 0);

  house.stand(VillagerKind.farmer, -1.1, 0, 0);
  house.stand(VillagerKind.farmer, 1.1, 0.6, 0);
  house.stand(VillagerKind.farmer, 0, 1.8, 0);

  return LevelSpec(
    id: 'first_fling',
    name: 'First Fling',
    tagline: 'A wobbly welcome.',
    blocks: level.blocks,
    villagers: level.villagers,
    // From tools/levels/level_search.dart: one rock in ten on a grid over
    // the house clears it; a player who aims at each villager in turn needs
    // three; sloppy play needs three (median of 200 games), four at the
    // 90th percentile.
    maxShots: 4,
    threeStarShots: 1,
    twoStarShots: 2,
    focus: vm.Vector3(0, 2.6, z),
    focusRadius: 5,
  );
}
