/// Level 3, The Glasshouse: a glass hall between two stone-cornered wings.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

/// How far downrange of the slingshot the row stands (world z, meters).
const double _rowZ = -25.0;

/// Which wing, as a sign on `along`.
const double _leftWing = -1.0;
const double _rightWing = 1.0;

// Heights above the ground of the two roofs that carry something. A glass
// cube and a crate of fireworks are 0.6 m tall, a pillar 1.6 m and a slab
// 0.3 m thick, so every `bottom` below is the top of what the part rests on.
const double _hallRoofTop = 2.1;
const double _wingRoofTop = 1.9;

/// How far in front of and behind the row the glass screens stand.
const double _screenOffset = 0.7;

LevelSpec glasshouse() {
  final level = LevelBuilder();
  final row = level.at(0, 0, _rowZ);

  _buildHall(row);
  _buildLantern(row);
  _buildWings(row);
  _buildLeftWingGable(row);
  _buildRightWingFireworks(row);
  _buildScreens(row);
  _buildFireworksKiosk(row);
  _placeVillagers(row);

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
    focus: vm.Vector3(0, 2.0, _rowZ),
    focusRadius: 7.5,
  );
}

/// The hall: two bays on three columns of stacked glass cubes, roofed with
/// stone slabs that meet on the middle column.
void _buildHall(LevelBuilder row) {
  for (final columnAlong in [-2.4, 0.0, 2.4]) {
    for (final cubeBottom in [0.0, 0.6, 1.2]) {
      row.put(BlockKind.glassCube, along: columnAlong, bottom: cubeBottom);
    }
  }
  row.put(BlockKind.stoneSlab, along: -1.2, bottom: 1.8);
  row.put(BlockKind.stoneSlab, along: 1.2, bottom: 1.8);
}

/// The lantern on top of the hall: glass legs, a slab and a wooden gable.
void _buildLantern(LevelBuilder row) {
  for (final legAlong in [-0.9, 0.9]) {
    row.put(BlockKind.glassCube, along: legAlong, bottom: _hallRoofTop);
    row.put(BlockKind.glassCube, along: legAlong, bottom: 2.7);
  }
  row.put(BlockKind.stoneSlab, along: 0, bottom: 3.3);
  row.put(BlockKind.woodRoof, along: 0, bottom: 3.6);
}

/// Two wings with stone corners, each a slab on two pillars.
void _buildWings(LevelBuilder row) {
  for (final side in [_leftWing, _rightWing]) {
    row.put(BlockKind.stonePillar, along: side * 4.15, bottom: 0);
    row.put(BlockKind.stonePillar, along: side * 6.05, bottom: 0);
    row.put(BlockKind.stoneSlab, along: side * 5.1, bottom: 1.6);
  }
}

/// The left wing has a gable on glass feet.
void _buildLeftWingGable(LevelBuilder row) {
  row.put(BlockKind.glassCube, along: -5.9, bottom: _wingRoofTop);
  row.put(BlockKind.glassCube, along: -4.3, bottom: _wingRoofTop);
  row.put(BlockKind.woodRoof, along: -5.1, bottom: 2.5);
}

/// The right wing keeps the fireworks on its roof, behind a glass lamp.
void _buildRightWingFireworks(LevelBuilder row) {
  row.put(BlockKind.tntCrate, along: 4.3, bottom: _wingRoofTop);
  row.put(BlockKind.glassCube, along: 5.3, bottom: _wingRoofTop);
  row.put(BlockKind.glassCube, along: 5.9, bottom: _wingRoofTop);
  row.put(BlockKind.glassCube, along: 5.6, bottom: 2.5);
}

/// Glass screens in front of and behind every room.
void _buildScreens(LevelBuilder row) {
  for (final roomAlong in [-5.1, -1.2, 1.2, 5.1]) {
    row.put(
      BlockKind.glassPanel,
      along: roomAlong,
      bottom: 0,
      towardCamera: _screenOffset,
    );
    row.put(
      BlockKind.glassPanel,
      along: roomAlong,
      bottom: 0,
      towardCamera: -_screenOffset,
    );
  }
}

/// More fireworks in a glass kiosk between the hall and the left wing.
void _buildFireworksKiosk(LevelBuilder row) {
  row.put(BlockKind.tntCrate, along: -3.3, bottom: 0);
  row.put(
    BlockKind.glassPanel,
    along: -3.3,
    bottom: 0,
    towardCamera: _screenOffset,
  );
  row.put(
    BlockKind.glassPanel,
    along: -3.3,
    bottom: 0,
    towardCamera: -_screenOffset,
  );
}

/// Someone in every room on the ground, and the jester in the lantern.
void _placeVillagers(LevelBuilder row) {
  row.stand(VillagerKind.farmer, along: -5.1, soles: 0);
  row.stand(VillagerKind.farmer, along: -1.2, soles: 0);
  row.stand(VillagerKind.farmer, along: 1.2, soles: 0);
  row.stand(VillagerKind.knight, along: 5.1, soles: 0);
  row.stand(VillagerKind.jester, along: 0, soles: _hallRoofTop);
}
