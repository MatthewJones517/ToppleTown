/// Level 3, The Glasshouse: a long glass pavilion with stone corners.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

LevelSpec glasshouse() {
  const z = -25.0;
  final level = LevelBuilder();
  final hall = level.at(0, 0, z);

  // Four bays in a row. The corners are stone, the three columns between
  // them are stacked glass cubes, and stone slabs make the roof.
  for (final u in [-4.8, 4.8]) {
    hall.put(BlockKind.stoneBlock, u, 0, 0, roll: 90);
    hall.put(BlockKind.stoneCube, u, 1.2, 0);
  }
  for (final u in [-2.4, 0.0, 2.4]) {
    for (final bottom in [0.0, 0.6, 1.2]) {
      hall.put(BlockKind.glassCube, u, bottom, 0);
    }
  }
  for (final u in [-3.6, -1.2, 1.2, 3.6]) {
    hall.put(BlockKind.stoneSlab, u, 1.8, 0);
  }

  // The lantern over the middle: glass legs, a slab and a wooden gable.
  for (final u in [-0.9, 0.9]) {
    hall.put(BlockKind.glassCube, u, 2.1, 0);
    hall.put(BlockKind.glassCube, u, 2.7, 0);
  }
  hall.put(BlockKind.stoneSlab, 0, 3.3, 0);
  hall.put(BlockKind.woodRoof, 0, 3.6, 0);

  // Roof terrace on the right, with glass lamps; a crate of fireworks and
  // a glass stack on the left.
  hall.put(BlockKind.glassCube, 2.8, 2.1, 0);
  hall.put(BlockKind.glassCube, 4.4, 2.1, 0);
  hall.put(BlockKind.tntCrate, -4.5, 2.1, 0);
  hall.put(BlockKind.glassCube, -3.0, 2.1, 0);
  hall.put(BlockKind.glassCube, -3.0, 2.7, 0);

  // Glass screens in front of and behind every bay.
  for (final u in [-3.6, -1.2, 1.2, 3.6]) {
    hall.put(BlockKind.glassPanel, u, 0, 0.7);
    hall.put(BlockKind.glassPanel, u, 0, -0.7);
  }

  // More fireworks, stored indoors.
  hall.put(BlockKind.tntCrate, 1.2, 0, 0);

  hall.stand(VillagerKind.farmer, -3.6, 0, 0);
  hall.stand(VillagerKind.farmer, -1.2, 0, 0);
  hall.stand(VillagerKind.knight, 3.6, 0, 0);
  hall.stand(VillagerKind.jester, 0, 2.1, 0);
  hall.stand(VillagerKind.farmer, 3.6, 2.1, 0);

  return LevelSpec(
    id: 'glasshouse',
    name: 'The Glasshouse',
    tagline: 'Whatever you do, throw stones.',
    blocks: level.blocks,
    villagers: level.villagers,
    maxShots: 7,
    threeStarShots: 2,
    twoStarShots: 4,
    focus: vm.Vector3(0, 1.8, z),
    focusRadius: 7,
  );
}
