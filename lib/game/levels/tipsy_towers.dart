/// Level 2, Tipsy Towers: two towers that lean until they meet.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

LevelSpec tipsyTowers() {
  final level = LevelBuilder();
  // One facade holds both towers. It is swung a little so the right-hand
  // tower stands farther away than the left-hand one.
  final row = level.at(0.4, 0, -24, yaw: 16);

  // Each tower is four storeys of a stone pillar (outside) and a wooden
  // post (inside) under a floor, and every storey steps 0.4 m toward the
  // other tower. Alone, either tower would fall inward; the top slabs meet
  // end to end in the middle and hold each other up.
  const storeys = 4;
  const step = 0.4;
  const legs = 0.6;
  var top = 0.0;
  for (final side in [-1.0, 1.0]) {
    final inward = -side;
    var floor = 0.0;
    for (var storey = 0; storey < storeys; storey++) {
      final center = side * 2.4 + inward * step * storey;
      row.put(BlockKind.stonePillar, center - inward * (legs + 0.05), floor, 0);
      row.put(BlockKind.woodPost, center + inward * legs, floor, 0);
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
  // The keystone, sitting right on the join, with a plank for a seat. Its
  // weight is on the inner end of both towers: when one goes, it helps the
  // other follow.
  row.put(BlockKind.stoneCube, 0, top, 0);
  row.put(BlockKind.woodPlankShort, 0, top + 0.6, 0);

  row.stand(VillagerKind.knight, -1.3, top, 0);
  row.stand(VillagerKind.knight, 1.3, top, 0);
  row.stand(VillagerKind.jester, 0, top + 0.8, 0);
  row.stand(VillagerKind.farmer, 0, 0, 0);

  return LevelSpec(
    id: 'tipsy_towers',
    name: 'Tipsy Towers',
    tagline: 'Two towers, one bad idea.',
    blocks: level.blocks,
    villagers: level.villagers,
    // From the search: a rock low on an outer pillar brings both towers
    // down (one grid rock in ten clears the level); sloppy play needs four
    // (median of 200 games), five at the 80th percentile.
    maxShots: 6,
    threeStarShots: 1,
    twoStarShots: 3,
    focus: vm.Vector3(0.4, 4.3, -24),
    focusRadius: 6.5,
  );
}
