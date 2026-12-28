/// Off-menu levels for looking at the cameras on shapes the two test levels
/// do not have: a tall keep on the cliff platform, a low structure close to
/// the slingshot, and a wide one at the far end of the range.
///
/// They are not in the level registry and never reach the level select
/// screen. A dev scenario that names one gets it appended to the game's
/// levels (see SlingshotGame):
///
///   topple_town.exe --scenario=play:keep:@0:@3 --capture-dir=...
///   topple_town.exe --scenario=play:near:@1
///   topple_town.exe --scenario=play:far:@4
library;

import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
import 'contract/level_spec.dart';

abstract final class CameraFixtures {
  static List<LevelSpec> all() => [keep(), near(), far()];

  /// The fixture a scenario string names as its level, if any.
  static LevelSpec? forScenario(String scenario) {
    final parts = scenario.split(':');
    if (parts.length < 2 || (parts[0] != 'play' && parts[0] != 'level')) {
      return null;
    }
    final wanted = parts[1];
    for (final level in all()) {
      if (level.id == wanted || level.id == 'test_$wanted') return level;
    }
    return null;
  }

  /// A three-storey keep on the cliff platform at z = -28 with villagers on
  /// two of its floors, and two more on low plinths on the grass to either
  /// side. Ten meters from the grass to the roof ridge.
  static LevelSpec keep() {
    const cliffTop = platformCliffDepth;
    const z = -28.0;
    return LevelSpec(
      id: 'test_keep',
      name: 'Fixture Keep',
      tagline: 'A tall keep on the rock, and two on the grass.',
      blocks: [
        // Stone ground floor.
        BlockSpec.at(BlockKind.stonePillar, -0.95, cliffTop + 0.8, z),
        BlockSpec.at(BlockKind.stonePillar, 0.95, cliffTop + 0.8, z),
        BlockSpec.at(BlockKind.stoneSlab, 0, cliffTop + 1.75, z),
        // Stone first floor.
        BlockSpec.at(BlockKind.stonePillar, -0.95, cliffTop + 2.7, z),
        BlockSpec.at(BlockKind.stonePillar, 0.95, cliffTop + 2.7, z),
        BlockSpec.at(BlockKind.stoneSlab, 0, cliffTop + 3.65, z),
        // Wooden lookout.
        BlockSpec.at(BlockKind.woodPost, -1.0, cliffTop + 4.6, z),
        BlockSpec.at(BlockKind.woodPost, 1.0, cliffTop + 4.6, z),
        BlockSpec.at(BlockKind.woodPlankLong, 0, cliffTop + 5.5, z),
        BlockSpec.at(BlockKind.woodRoof, 0, cliffTop + 6.0, z),
        // Plinths on the grass.
        BlockSpec.at(BlockKind.stoneBlock, -7.0, 0.3, -26),
        BlockSpec.at(BlockKind.stoneBlock, 7.0, 0.3, -26),
      ],
      villagers: [
        VillagerSpec(VillagerKind.king, vm.Vector3(0, cliffTop + 4.25, z)),
        VillagerSpec(VillagerKind.knight, vm.Vector3(0, cliffTop + 0.45, z)),
        VillagerSpec(VillagerKind.farmer, vm.Vector3(-7.0, 1.05, -26)),
        VillagerSpec(VillagerKind.jester, vm.Vector3(7.0, 1.05, -26)),
      ],
      statics: [
        StaticSpec(StaticKind.platformCliff, vm.Vector3(0, cliffTop, z)),
      ],
      maxShots: 6,
      threeStarShots: 3,
      twoStarShots: 4,
      focus: vm.Vector3(0, cliffTop + 1.5, -27.5),
      focusRadius: 9,
    );
  }

  /// Three low targets in a row, as close as structures get (z = -18).
  static LevelSpec near() {
    const z = -18.0;
    return LevelSpec(
      id: 'test_near',
      name: 'Fixture Near',
      tagline: 'Low and close.',
      blocks: [
        BlockSpec.at(BlockKind.stoneBlock, -3.5, 0.3, z),
        BlockSpec.at(BlockKind.stoneBlock, -3.5, 0.9, z),
        BlockSpec.at(BlockKind.glassCube, -0.9, 0.3, z),
        BlockSpec.at(BlockKind.glassCube, 0.9, 0.3, z),
        BlockSpec.at(BlockKind.woodPlankLong, 0, 0.7, z),
        BlockSpec.at(BlockKind.woodCube, 3.5, 0.3, z),
      ],
      villagers: [
        VillagerSpec(VillagerKind.knight, vm.Vector3(-3.5, 1.65, z)),
        VillagerSpec(VillagerKind.jester, vm.Vector3(0, 1.25, z)),
        VillagerSpec(VillagerKind.farmer, vm.Vector3(3.5, 1.05, z)),
      ],
      maxShots: 4,
      threeStarShots: 2,
      twoStarShots: 3,
      focus: vm.Vector3(0, 0.9, z),
      focusRadius: 5,
    );
  }

  /// Five small towers spread across the whole width at the far end of the
  /// range (z = -34, x from -8 to 8), the middle one a storey taller.
  static LevelSpec far() {
    const z = -34.0;
    final blocks = <BlockSpec>[];
    final villagers = <VillagerSpec>[];
    const kinds = VillagerKind.values;
    const towerCount = 5;
    const middleTower = 2;
    for (var tower = 0; tower < towerCount; tower++) {
      final x = (tower - middleTower) * 4.0;
      blocks
        ..add(BlockSpec.at(BlockKind.woodPost, x - 1.0, 0.8, z))
        ..add(BlockSpec.at(BlockKind.woodPost, x + 1.0, 0.8, z))
        ..add(BlockSpec.at(BlockKind.woodPlankLong, x, 1.7, z));
      var topFloorHeight = 1.8;
      if (tower == middleTower) {
        blocks
          ..add(BlockSpec.at(BlockKind.woodPost, x - 1.0, 2.6, z))
          ..add(BlockSpec.at(BlockKind.woodPost, x + 1.0, 2.6, z))
          ..add(BlockSpec.at(BlockKind.woodPlankLong, x, 3.5, z));
        topFloorHeight = 3.6;
      }
      villagers.add(
        VillagerSpec(
          kinds[tower % kinds.length],
          vm.Vector3(x, topFloorHeight + 0.45, z),
        ),
      );
    }
    return LevelSpec(
      id: 'test_far',
      name: 'Fixture Far',
      tagline: 'Wide and a long way off.',
      blocks: blocks,
      villagers: villagers,
      maxShots: 7,
      threeStarShots: 4,
      twoStarShots: 5,
      focus: vm.Vector3(0, 1.8, z),
      focusRadius: 10,
    );
  }
}
