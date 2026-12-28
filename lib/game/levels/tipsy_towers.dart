/// Level 2, Tipsy Towers: two towers that lean until they meet.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

/// Where the middle of the row of towers stands (world x and z, meters).
const double _rowX = 0.4;
const double _rowZ = -24;

/// Which way a tower stands from the middle of the row, as a sign on `along`.
const double _leftSide = -1.0;
const double _rightSide = 1.0;

const int _storeyCount = 4;

/// How far the middle of a tower's ground storey is from the middle of the
/// row.
const double _groundStoreyOffset = 2.4;

/// How far every storey is shifted toward the other tower from the storey
/// below it.
const double _inwardStepPerStorey = 0.4;

/// A storey's two legs stand this far either side of its middle; the stone
/// pillar, which is the outer one, a little farther out still.
const double _legOffset = 0.6;
const double _pillarExtraOffset = 0.05;

/// Pillars and posts are both this tall.
const double _legHeight = 1.6;

/// A storey's legs plus its floor: a 0.3 m stone slab or a 0.2 m plank.
const double _slabStoreyHeight = 1.9;
const double _plankStoreyHeight = 1.8;

/// Heights above the tower tops of the keystone's top and of its seat's.
const double _keystoneTop = 0.6;
const double _keystoneSeatTop = 0.8;

LevelSpec tipsyTowers() {
  final level = LevelBuilder();
  // One facade holds both towers. It is swung a little so the right-hand
  // tower stands farther away than the left-hand one.
  final row = level.at(_rowX, 0, _rowZ, yaw: 16);

  var towerTop = 0.0;
  for (final side in [_leftSide, _rightSide]) {
    towerTop = _buildLeaningTower(row, side);
  }
  _buildKeystone(row, towerTop);
  _placeVillagers(row, towerTop);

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
    focus: vm.Vector3(_rowX, 4.3, _rowZ),
    focusRadius: 6.5,
  );
}

/// Builds the tower on [side] of the row and returns the height of its top.
///
/// Every storey is a stone pillar (outside) and a wooden post (inside)
/// under a floor, and steps a little toward the other tower. Alone, either
/// tower would fall inward; the top slabs meet end to end in the middle and
/// hold each other up.
double _buildLeaningTower(LevelBuilder row, double side) {
  final inward = -side;
  var floor = 0.0;
  for (var storey = 0; storey < _storeyCount; storey++) {
    final center =
        side * _groundStoreyOffset + inward * _inwardStepPerStorey * storey;
    row.put(
      BlockKind.stonePillar,
      along: center - inward * (_legOffset + _pillarExtraOffset),
      bottom: floor,
    );
    row.put(
      BlockKind.woodPost,
      along: center + inward * _legOffset,
      bottom: floor,
    );
    final isBottomOrTopStorey = storey == 0 || storey == _storeyCount - 1;
    if (isBottomOrTopStorey) {
      row.put(BlockKind.stoneSlab, along: center, bottom: floor + _legHeight);
      floor += _slabStoreyHeight;
    } else {
      row.put(
        BlockKind.woodPlankLong,
        along: center,
        bottom: floor + _legHeight,
      );
      floor += _plankStoreyHeight;
    }
  }
  return floor;
}

/// The keystone, sitting right on the join, with a plank for a seat. Its
/// weight is on the inner end of both towers: when one goes, it helps the
/// other follow.
void _buildKeystone(LevelBuilder row, double towerTop) {
  row.put(BlockKind.stoneCube, along: 0, bottom: towerTop);
  row.put(BlockKind.woodPlankShort, along: 0, bottom: towerTop + _keystoneTop);
}

/// A knight on top of each tower, the jester on the keystone's seat and a
/// farmer on the ground between the towers.
void _placeVillagers(LevelBuilder row, double towerTop) {
  row.stand(VillagerKind.knight, along: -1.3, soles: towerTop);
  row.stand(VillagerKind.knight, along: 1.3, soles: towerTop);
  row.stand(VillagerKind.jester, along: 0, soles: towerTop + _keystoneSeatTop);
  row.stand(VillagerKind.farmer, along: 0, soles: 0);
}
