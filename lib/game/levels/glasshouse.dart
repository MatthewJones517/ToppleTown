/// Level 3, The Glasshouse: a glass hall between two stone-cornered wings.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

LevelSpec glasshouse() {
  const z = -25.0;
  final level = LevelBuilder();
  final row = level.at(0, 0, z);

  // The hall: two bays on three columns of stacked glass cubes, roofed
  // with stone slabs that meet on the middle column.
  for (final u in [-2.4, 0.0, 2.4]) {
    for (final bottom in [0.0, 0.6, 1.2]) {
      row.put(BlockKind.glassCube, u, bottom, 0);
    }
  }
  row.put(BlockKind.stoneSlab, -1.2, 1.8, 0);
  row.put(BlockKind.stoneSlab, 1.2, 1.8, 0);

  // The lantern on top of it: glass legs, a slab and a wooden gable.
  for (final u in [-0.9, 0.9]) {
    row.put(BlockKind.glassCube, u, 2.1, 0);
    row.put(BlockKind.glassCube, u, 2.7, 0);
  }
  row.put(BlockKind.stoneSlab, 0, 3.3, 0);
  row.put(BlockKind.woodRoof, 0, 3.6, 0);

  // Two wings with stone corners, each a slab on two pillars.
  for (final side in [-1.0, 1.0]) {
    row.put(BlockKind.stonePillar, side * 4.15, 0, 0);
    row.put(BlockKind.stonePillar, side * 6.05, 0, 0);
    row.put(BlockKind.stoneSlab, side * 5.1, 1.6, 0);
  }
  // The left wing has a gable on glass feet.
  row.put(BlockKind.glassCube, -5.9, 1.9, 0);
  row.put(BlockKind.glassCube, -4.3, 1.9, 0);
  row.put(BlockKind.woodRoof, -5.1, 2.5, 0);
  // The right wing keeps the fireworks on its roof, behind a glass lamp.
  row.put(BlockKind.tntCrate, 4.3, 1.9, 0);
  row.put(BlockKind.glassCube, 5.3, 1.9, 0);
  row.put(BlockKind.glassCube, 5.9, 1.9, 0);
  row.put(BlockKind.glassCube, 5.6, 2.5, 0);

  // Glass screens in front of and behind every room.
  for (final u in [-5.1, -1.2, 1.2, 5.1]) {
    row.put(BlockKind.glassPanel, u, 0, 0.7);
    row.put(BlockKind.glassPanel, u, 0, -0.7);
  }

  // More fireworks in a glass kiosk between the hall and the left wing.
  row.put(BlockKind.tntCrate, -3.3, 0, 0);
  row.put(BlockKind.glassPanel, -3.3, 0, 0.7);
  row.put(BlockKind.glassPanel, -3.3, 0, -0.7);

  row.stand(VillagerKind.farmer, -5.1, 0, 0);
  row.stand(VillagerKind.farmer, -1.2, 0, 0);
  row.stand(VillagerKind.farmer, 1.2, 0, 0);
  row.stand(VillagerKind.knight, 5.1, 0, 0);
  row.stand(VillagerKind.jester, 0, 2.1, 0);

  return LevelSpec(
    id: 'glasshouse',
    name: 'The Glasshouse',
    tagline: 'Whatever you do, throw stones.',
    blocks: level.blocks,
    villagers: level.villagers,
    // From the search: no single rock clears it (1830 tried on a grid);
    // one rock at each crate of fireworks does. A player who aims at each
    // villager in turn needs five; sloppy play needs five (median of 200
    // games), seven at the 80th percentile.
    maxShots: 8,
    threeStarShots: 2,
    twoStarShots: 4,
    focus: vm.Vector3(0, 2.0, z),
    focusRadius: 7.5,
  );
}
