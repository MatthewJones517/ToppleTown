/// Level 2, Tipsy Towers: two tall towers joined by a plank.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

LevelSpec tipsyTowers({int variant = 0}) {
  final level = LevelBuilder();
  final row = level.at(0.4, 0, -24, yaw: 16);
  const w = -2.4;
  const s = 2.4;
  if (variant == 0) {
    // Vertical towers, strong outer legs, weak inner legs.
    row.put(BlockKind.stonePillar, w - 0.95, 0, 0);
    row.put(BlockKind.woodPost, w + 1.0, 0, 0);
    row.put(BlockKind.stoneSlab, w, 1.6, 0);
    row.put(BlockKind.stonePillar, w - 0.7, 1.9, 0);
    row.put(BlockKind.woodPost, w + 0.7, 1.9, 0);
    row.put(BlockKind.woodPlankLong, w, 3.5, 0);
    row.put(BlockKind.woodPost, w - 0.7, 3.7, 0);
    row.put(BlockKind.woodPost, w + 0.7, 3.7, 0);
    row.put(BlockKind.woodPlankLong, w, 5.3, 0);
    row.put(BlockKind.stoneBlock, w - 0.6, 5.5, 0);
    row.put(BlockKind.stoneBlock, w + 0.6, 5.5, 0);

    row.put(BlockKind.woodPost, s - 1.0, 0, 0);
    row.put(BlockKind.stonePillar, s + 0.95, 0, 0);
    row.put(BlockKind.stoneSlab, s, 1.6, 0);
    row.put(BlockKind.woodPost, s - 0.7, 1.9, 0);
    row.put(BlockKind.stonePillar, s + 0.7, 1.9, 0);
    row.put(BlockKind.stoneSlab, s, 3.5, 0);
    row.put(BlockKind.woodPost, s - 0.8, 3.8, 0);
    row.put(BlockKind.woodPost, s + 0.8, 3.8, 0);
    row.put(BlockKind.woodPlankLong, s, 5.4, 0);
    row.put(BlockKind.woodRoof, s, 5.6, 0);

    row.put(BlockKind.woodPlankLong, 0, 1.9, 0);
    row.stand(VillagerKind.knight, w, 6.1, 0);
    row.stand(VillagerKind.knight, s, 3.8, 0);
    row.stand(VillagerKind.farmer, 0, 2.1, 0);
    row.stand(VillagerKind.farmer, 0, 0, 0);
  } else if (variant >= 3) {
    // An arch of two towers that lean until their top slabs meet.
    final storeys = variant == 3 ? 3 : 4;
    final d = 1.2 / (storeys - 1);
    final half = variant == 3 ? 0.4 : 0.6;
    var top = 0.0;
    for (final side in [-1.0, 1.0]) {
      final c = side * 2.4;
      final inner = -side;
      var floor = 0.0;
      for (var storey = 0; storey < storeys; storey++) {
        final center = c + inner * d * storey;
        row.put(BlockKind.stonePillar, center - inner * (half + 0.05), floor, 0);
        row.put(BlockKind.woodPost, center + inner * half, floor, 0);
        if (storey == 0 || storey == storeys - 1) {
          row.put(BlockKind.stoneSlab, center, floor + 1.6, 0);
          floor += 1.9;
        } else {
          row.put(BlockKind.woodPlankLong, center, floor + 1.6, 0);
          floor += 1.8;
        }
      }
      top = floor;
    }
    row.put(BlockKind.woodPlankLong, 0, top, 0);
    row.stand(VillagerKind.jester, 0, top + 0.2, 0);
    row.stand(VillagerKind.knight, -1.7, top, 0);
    row.stand(VillagerKind.knight, 1.7, top, 0);
    row.stand(VillagerKind.farmer, 0, 0, 0);
  } else {
    // Leaning towers: each storey steps toward the other tower.
    final d = variant == 1 ? 0.35 : 0.45;
    for (final side in [-1.0, 1.0]) {
      final c = side * 2.6;
      // side -1: left tower, inner direction +u.
      final inner = -side;
      var floor = 0.0;
      for (var storey = 0; storey < 3; storey++) {
        final center = c + inner * d * storey;
        row.put(BlockKind.stonePillar, center - inner * 0.9, floor, 0);
        row.put(BlockKind.woodPost, center + inner * 0.95, floor, 0);
        if (storey.isEven) {
          row.put(BlockKind.stoneSlab, center, floor + 1.6, 0);
          floor += 1.9;
        } else {
          row.put(BlockKind.woodPlankLong, center, floor + 1.6, 0);
          floor += 1.8;
        }
      }
    }
    // tops at 5.6; inner top edges at +-(2.6 - 2d - 1.2)
    row.put(BlockKind.woodPlankLong, 0, 5.6, 0);
    row.stand(VillagerKind.jester, 0, 5.8, 0);
    row.stand(VillagerKind.knight, -2.6 + 2 * d - 0.5, 5.6, 0);
    row.stand(VillagerKind.knight, 2.6 - 2 * d + 0.5, 5.6, 0);
    row.stand(VillagerKind.farmer, 0, 0, 0);
  }

  return LevelSpec(
    id: variant == 0 ? 'tipsy_towers' : 'tipsy_towers_$variant',
    name: 'Tipsy Towers',
    tagline: 'Two towers, one bad idea.',
    blocks: level.blocks,
    villagers: level.villagers,
    maxShots: 6,
    threeStarShots: 2,
    twoStarShots: 4,
    focus: vm.Vector3(0.4, 3.2, -24),
    focusRadius: 7,
  );
}
