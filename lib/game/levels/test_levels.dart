/// The gameplay engineer's test levels: plain structures that exercise
/// every rule. They are not in the play order; the rule tests and the dev
/// scenarios load them by name. Positions are block centers in meters and
/// every block starts exactly in contact with what it rests on.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';

/// Three small structures on the ground: a two-storey wooden frame, a
/// stone stack behind a glass pane, and a slab on glass legs.
LevelSpec testMeadow() {
  // How far downrange each of the three structures stands (world z).
  const frameZ = -24.0;
  const stoneStackZ = -26.0;
  const slabTableZ = -22.0;
  final blocks = <BlockSpec>[
    // Wooden frame, ground floor.
    BlockSpec.at(BlockKind.woodPost, -1.0, 0.8, frameZ),
    BlockSpec.at(BlockKind.woodPost, 1.0, 0.8, frameZ),
    BlockSpec.at(BlockKind.woodPlankLong, 0, 1.7, frameZ),
    // Upper floor.
    BlockSpec.at(BlockKind.woodPost, -1.0, 2.6, frameZ),
    BlockSpec.at(BlockKind.woodPost, 1.0, 2.6, frameZ),
    BlockSpec.at(BlockKind.woodPlankLong, 0, 3.5, frameZ),
    BlockSpec.at(BlockKind.woodRoof, 0, 4.0, frameZ),

    // Stone stack with a glass pane in front of it.
    BlockSpec.at(BlockKind.stoneBlock, 5.0, 0.3, stoneStackZ),
    BlockSpec.at(BlockKind.stoneBlock, 5.0, 0.9, stoneStackZ),
    BlockSpec.at(BlockKind.stoneBlock, 5.0, 1.5, stoneStackZ),
    BlockSpec.at(BlockKind.glassPanel, 5.0, 0.8, -24.8),

    // Stone slab on glass legs.
    BlockSpec.at(BlockKind.glassCube, -5.9, 0.3, slabTableZ),
    BlockSpec.at(BlockKind.glassCube, -5.9, 0.9, slabTableZ),
    BlockSpec.at(BlockKind.glassCube, -4.1, 0.3, slabTableZ),
    BlockSpec.at(BlockKind.glassCube, -4.1, 0.9, slabTableZ),
    BlockSpec.at(BlockKind.stoneSlab, -5.0, 1.35, slabTableZ),
  ];
  // One in each storey of the frame, one on the stone stack and one on the
  // slab.
  final villagers = <VillagerSpec>[
    VillagerSpec(VillagerKind.farmer, vm.Vector3(0, 0.45, frameZ)),
    VillagerSpec(VillagerKind.jester, vm.Vector3(0, 2.25, frameZ)),
    VillagerSpec(VillagerKind.knight, vm.Vector3(5.0, 2.25, stoneStackZ)),
    VillagerSpec(VillagerKind.king, vm.Vector3(-5.0, 1.95, slabTableZ)),
  ];
  return LevelSpec(
    id: 'test_meadow',
    name: 'Test Meadow',
    tagline: 'Three little targets on the grass.',
    blocks: blocks,
    villagers: villagers,
    maxShots: 5,
    threeStarShots: 3,
    twoStarShots: 4,
    focus: vm.Vector3(0, 1.8, frameZ),
    focusRadius: 8,
  );
}

/// A stone-and-wood tower on a cliff, a lookout on a crate near the edge
/// and a glass screen.
LevelSpec testCliff() {
  const cliffTop = 3.5;
  const cliffZ = -28.0;
  final blocks = <BlockSpec>[
    // Stone gate.
    BlockSpec.at(BlockKind.stonePillar, -0.95, cliffTop + 0.8, cliffZ),
    BlockSpec.at(BlockKind.stonePillar, 0.95, cliffTop + 0.8, cliffZ),
    BlockSpec.at(BlockKind.stoneSlab, 0, cliffTop + 1.75, cliffZ),
    // Wooden lookout on top of it.
    BlockSpec.at(BlockKind.woodPost, -1.0, cliffTop + 2.7, cliffZ),
    BlockSpec.at(BlockKind.woodPost, 1.0, cliffTop + 2.7, cliffZ),
    BlockSpec.at(BlockKind.woodPlankLong, 0, cliffTop + 3.6, cliffZ),
    BlockSpec.at(BlockKind.woodRoof, 0, cliffTop + 4.1, cliffZ),
    // Crate near the right-hand edge.
    BlockSpec.at(BlockKind.woodCube, 3.0, cliffTop + 0.3, cliffZ),
    // Glass screen on the left, with a stone cube behind it.
    BlockSpec.at(BlockKind.glassPanel, -2.6, cliffTop + 0.8, cliffZ + 0.9),
    BlockSpec.at(BlockKind.stoneCube, -2.6, cliffTop + 0.3, cliffZ),
    BlockSpec.at(BlockKind.glassCube, -2.6, cliffTop + 0.9, cliffZ),
  ];
  final villagers = <VillagerSpec>[
    VillagerSpec(VillagerKind.king, vm.Vector3(0, cliffTop + 0.45, cliffZ)),
    VillagerSpec(VillagerKind.knight, vm.Vector3(0, cliffTop + 2.35, cliffZ)),
    VillagerSpec(VillagerKind.farmer, vm.Vector3(3.0, cliffTop + 1.05, cliffZ)),
    VillagerSpec(
      VillagerKind.jester,
      vm.Vector3(-2.6, cliffTop + 1.65, cliffZ),
    ),
  ];
  return LevelSpec(
    id: 'test_cliff',
    name: 'Test Cliff',
    tagline: 'A lookout tower up on the rock.',
    blocks: blocks,
    villagers: villagers,
    statics: [
      StaticSpec(StaticKind.platformCliff, vm.Vector3(0, cliffTop, cliffZ)),
    ],
    maxShots: 5,
    threeStarShots: 3,
    twoStarShots: 4,
    focus: vm.Vector3(0, cliffTop + 2.0, cliffZ),
    focusRadius: 7,
  );
}

/// A TNT test: two crates under a small wooden deck. Not in [all].
LevelSpec testTnt() {
  const deckZ = -22.0;
  return LevelSpec(
    id: 'test_tnt',
    name: 'Test TNT',
    tagline: 'Do not shake.',
    blocks: [
      BlockSpec.at(BlockKind.tntCrate, -0.9, 0.3, deckZ),
      BlockSpec.at(BlockKind.tntCrate, 0.9, 0.3, deckZ),
      BlockSpec.at(BlockKind.woodPlankLong, 0, 0.7, deckZ),
      BlockSpec.at(BlockKind.glassCube, 0, 1.1, deckZ),
      BlockSpec.at(BlockKind.stoneCube, 3.2, 0.3, deckZ),
    ],
    villagers: [
      VillagerSpec(VillagerKind.jester, vm.Vector3(-0.8, 1.25, deckZ)),
      VillagerSpec(VillagerKind.farmer, vm.Vector3(0.8, 1.25, deckZ)),
      VillagerSpec(VillagerKind.knight, vm.Vector3(3.2, 1.05, deckZ)),
    ],
    maxShots: 3,
    threeStarShots: 1,
    twoStarShots: 2,
    focus: vm.Vector3(0.8, 1.0, deckZ),
    focusRadius: 6,
  );
}

/// A stress level of about [blockCount] blocks for frame-rate checks: a
/// wall of alternating stone and wood courses with glass cubes mixed in.
/// Not in [all].
LevelSpec stress({int blockCount = 150}) {
  const columnCount = 15;
  const columnSpacing = 1.2;
  const courseHeight = 0.6;
  const halfCourseHeight = 0.3;
  const blockDepth = 0.6;
  const wallZ = -24.0;
  final courseCount = (blockCount / columnCount).ceil();
  final blocks = <BlockSpec>[];
  for (var course = 0; course < courseCount; course++) {
    for (var column = 0; column < columnCount; column++) {
      if (blocks.length >= blockCount) break;
      final x = (column - (columnCount - 1) / 2) * columnSpacing;
      final centerHeight = halfCourseHeight + course * courseHeight;
      // Every other column stands one block's depth farther back.
      final rowsBack = column % 2;
      blocks.add(
        BlockSpec.at(
          _stressBlockKind(course: course, column: column),
          x,
          centerHeight,
          wallZ - rowsBack * blockDepth,
        ),
      );
    }
  }
  const villagerCount = 6;
  const villagerSpacing = 2.4;
  // Half a villager's height: positions are centers.
  const villagerCenterAboveSoles = 0.45;
  return LevelSpec(
    id: 'stress',
    name: 'Stress Wall',
    blocks: blocks,
    // A line of villagers along the top of the wall, centered on it: 2.5 is
    // midway between the indices of the third and the fourth.
    villagers: [
      for (var i = 0; i < villagerCount; i++)
        VillagerSpec(
          VillagerKind.values[i % VillagerKind.values.length],
          vm.Vector3(
            (i - 2.5) * villagerSpacing,
            courseCount * courseHeight + villagerCenterAboveSoles,
            wallZ,
          ),
        ),
    ],
    maxShots: 8,
    threeStarShots: 3,
    twoStarShots: 5,
    // The middle of the wall: half its height, between its two rows.
    focus: vm.Vector3(0, courseCount * halfCourseHeight, -24.3),
    focusRadius: 9,
  );
}

/// Even courses are stone; odd ones are wooden crates with a glass cube in
/// every fifth column.
BlockKind _stressBlockKind({required int course, required int column}) {
  if (course.isEven) return BlockKind.stoneBlock;
  final isGlassColumn = column % 5 == 2;
  return isGlassColumn ? BlockKind.glassCube : BlockKind.woodCube;
}
