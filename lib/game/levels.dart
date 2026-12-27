/// The level registry.
///
/// The two levels here are plain test levels that exercise every rule; the
/// level designer replaces or extends [Levels.all]. Positions are block
/// centers in meters and every block starts exactly in contact with what it
/// rests on (no gaps, no overlaps), which is what keeps a level still.
library;

import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
import 'contract/level_spec.dart';

abstract final class Levels {
  /// All levels in play order.
  static List<LevelSpec> all() => [testMeadow(), testCliff()];

  /// Looks a level up by [LevelSpec.id] in [levels] (default [all]).
  static LevelSpec? byId(String id, [List<LevelSpec>? levels]) {
    for (final level in levels ?? all()) {
      if (level.id == id) return level;
    }
    return null;
  }

  /// Three small structures on the ground: a two-storey wooden frame, a
  /// stone stack behind a glass pane, and a slab on glass legs.
  static LevelSpec testMeadow() {
    const z = -24.0;
    final blocks = <BlockSpec>[
      // Wooden frame, ground floor.
      BlockSpec.at(BlockKind.woodPost, -1.0, 0.8, z),
      BlockSpec.at(BlockKind.woodPost, 1.0, 0.8, z),
      BlockSpec.at(BlockKind.woodPlankLong, 0, 1.7, z),
      // Upper floor.
      BlockSpec.at(BlockKind.woodPost, -1.0, 2.6, z),
      BlockSpec.at(BlockKind.woodPost, 1.0, 2.6, z),
      BlockSpec.at(BlockKind.woodPlankLong, 0, 3.5, z),
      BlockSpec.at(BlockKind.woodRoof, 0, 4.0, z),

      // Stone stack with a glass pane in front of it.
      BlockSpec.at(BlockKind.stoneBlock, 5.0, 0.3, -26),
      BlockSpec.at(BlockKind.stoneBlock, 5.0, 0.9, -26),
      BlockSpec.at(BlockKind.stoneBlock, 5.0, 1.5, -26),
      BlockSpec.at(BlockKind.glassPanel, 5.0, 0.8, -24.8),

      // Stone slab on glass legs.
      BlockSpec.at(BlockKind.glassCube, -5.9, 0.3, -22),
      BlockSpec.at(BlockKind.glassCube, -5.9, 0.9, -22),
      BlockSpec.at(BlockKind.glassCube, -4.1, 0.3, -22),
      BlockSpec.at(BlockKind.glassCube, -4.1, 0.9, -22),
      BlockSpec.at(BlockKind.stoneSlab, -5.0, 1.35, -22),
    ];
    final villagers = <VillagerSpec>[
      VillagerSpec(VillagerKind.farmer, vm.Vector3(0, 0.45, z)),
      VillagerSpec(VillagerKind.jester, vm.Vector3(0, 2.25, z)),
      VillagerSpec(VillagerKind.knight, vm.Vector3(5.0, 2.25, -26)),
      VillagerSpec(VillagerKind.king, vm.Vector3(-5.0, 1.95, -22)),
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
      focus: vm.Vector3(0, 1.8, -24),
      focusRadius: 8,
    );
  }

  /// A stone-and-wood tower on a cliff, a lookout on a crate near the edge
  /// and a glass screen.
  static LevelSpec testCliff() {
    const top = 3.5;
    const z = -28.0;
    final blocks = <BlockSpec>[
      // Stone gate.
      BlockSpec.at(BlockKind.stonePillar, -0.95, top + 0.8, z),
      BlockSpec.at(BlockKind.stonePillar, 0.95, top + 0.8, z),
      BlockSpec.at(BlockKind.stoneSlab, 0, top + 1.75, z),
      // Wooden lookout on top of it.
      BlockSpec.at(BlockKind.woodPost, -1.0, top + 2.7, z),
      BlockSpec.at(BlockKind.woodPost, 1.0, top + 2.7, z),
      BlockSpec.at(BlockKind.woodPlankLong, 0, top + 3.6, z),
      BlockSpec.at(BlockKind.woodRoof, 0, top + 4.1, z),
      // Crate near the right-hand edge.
      BlockSpec.at(BlockKind.woodCube, 3.0, top + 0.3, z),
      // Glass screen on the left, with a stone cube behind it.
      BlockSpec.at(BlockKind.glassPanel, -2.6, top + 0.8, z + 0.9),
      BlockSpec.at(BlockKind.stoneCube, -2.6, top + 0.3, z),
      BlockSpec.at(BlockKind.glassCube, -2.6, top + 0.9, z),
    ];
    final villagers = <VillagerSpec>[
      VillagerSpec(VillagerKind.king, vm.Vector3(0, top + 0.45, z)),
      VillagerSpec(VillagerKind.knight, vm.Vector3(0, top + 2.35, z)),
      VillagerSpec(VillagerKind.farmer, vm.Vector3(3.0, top + 1.05, z)),
      VillagerSpec(VillagerKind.jester, vm.Vector3(-2.6, top + 1.65, z)),
    ];
    return LevelSpec(
      id: 'test_cliff',
      name: 'Test Cliff',
      tagline: 'A lookout tower up on the rock.',
      blocks: blocks,
      villagers: villagers,
      statics: [StaticSpec(StaticKind.platformCliff, vm.Vector3(0, top, z))],
      maxShots: 5,
      threeStarShots: 3,
      twoStarShots: 4,
      focus: vm.Vector3(0, top + 2.0, z),
      focusRadius: 7,
    );
  }

  /// A TNT test: two crates under a small wooden deck. Not in [all].
  static LevelSpec testTnt() {
    const z = -22.0;
    return LevelSpec(
      id: 'test_tnt',
      name: 'Test TNT',
      tagline: 'Do not shake.',
      blocks: [
        BlockSpec.at(BlockKind.tntCrate, -0.9, 0.3, z),
        BlockSpec.at(BlockKind.tntCrate, 0.9, 0.3, z),
        BlockSpec.at(BlockKind.woodPlankLong, 0, 0.7, z),
        BlockSpec.at(BlockKind.glassCube, 0, 1.1, z),
        BlockSpec.at(BlockKind.stoneCube, 3.2, 0.3, z),
      ],
      villagers: [
        VillagerSpec(VillagerKind.jester, vm.Vector3(-0.8, 1.25, z)),
        VillagerSpec(VillagerKind.farmer, vm.Vector3(0.8, 1.25, z)),
        VillagerSpec(VillagerKind.knight, vm.Vector3(3.2, 1.05, z)),
      ],
      maxShots: 3,
      threeStarShots: 1,
      twoStarShots: 2,
      focus: vm.Vector3(0.8, 1.0, z),
      focusRadius: 6,
    );
  }

  /// A stress level of about [blockCount] blocks for frame-rate checks: a
  /// wall of alternating stone and wood courses with glass cubes mixed in.
  /// Not in [all].
  static LevelSpec stress({int blockCount = 150}) {
    const columns = 15;
    final rows = (blockCount / columns).ceil();
    final blocks = <BlockSpec>[];
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        if (blocks.length >= blockCount) break;
        final x = (column - (columns - 1) / 2) * 1.2;
        final layer = column % 2;
        final kind = row.isEven
            ? BlockKind.stoneBlock
            : (column % 5 == 2 ? BlockKind.glassCube : BlockKind.woodCube);
        blocks.add(BlockSpec.at(kind, x, 0.3 + row * 0.6, -24.0 - layer * 0.6));
      }
    }
    return LevelSpec(
      id: 'stress',
      name: 'Stress Wall',
      blocks: blocks,
      villagers: [
        for (var i = 0; i < 6; i++)
          VillagerSpec(
            VillagerKind.values[i % VillagerKind.values.length],
            vm.Vector3((i - 2.5) * 2.4, rows * 0.6 + 0.45, -24.0),
          ),
      ],
      maxShots: 8,
      threeStarShots: 3,
      twoStarShots: 5,
      focus: vm.Vector3(0, rows * 0.3, -24.3),
      focusRadius: 9,
    );
  }
}
