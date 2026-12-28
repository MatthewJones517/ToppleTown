/// Level 1, First Fling: one wobbly wooden house on flat ground.
library;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';
import 'level_builder.dart';

/// How far downrange of the slingshot the house stands (world z, meters).
const double _houseZ = -20.0;

// Heights above the ground of the things villagers and upper storeys stand
// on. A post is 1.6 m tall, a short post 0.8 m, a plank 0.2 m thick and a
// crate 0.6 m, so every `bottom` below is the top of what the part rests on.
const double _crateTop = 0.6;
const double _upperFloor = 1.8;
const double _atticFloor = 3.6;

LevelSpec firstFling() {
  final level = LevelBuilder();
  final house = level.at(0, 0, _houseZ);

  _buildGroundFloor(house);
  _buildUpperRoom(house);
  _buildAtticAndRoof(house);
  _placeVillagers(house);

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
    focus: vm.Vector3(0, 2.6, _houseZ),
    focusRadius: 5,
  );
}

/// Three posts carry two planks that meet on the middle one, with a crate
/// to stand on in the right-hand bay.
void _buildGroundFloor(LevelBuilder house) {
  for (final postAlong in [-2.2, 0.0, 2.2]) {
    house.put(BlockKind.woodPost, along: postAlong, bottom: 0);
  }
  house.put(BlockKind.woodPlankLong, along: -1.2, bottom: 1.6);
  house.put(BlockKind.woodPlankLong, along: 1.2, bottom: 1.6);
  house.put(BlockKind.woodCube, along: 1.1, bottom: 0);
}

/// One post on each floor plank under a ceiling plank, and a crate on each
/// shoulder of the floor.
void _buildUpperRoom(LevelBuilder house) {
  house.put(BlockKind.woodPost, along: -1.0, bottom: _upperFloor);
  house.put(BlockKind.woodPost, along: 1.0, bottom: _upperFloor);
  house.put(BlockKind.woodPlankLong, along: 0, bottom: 3.4);
  house.put(BlockKind.woodCube, along: -1.9, bottom: _upperFloor);
  house.put(BlockKind.woodCube, along: 1.9, bottom: _upperFloor);
}

void _buildAtticAndRoof(LevelBuilder house) {
  house.put(BlockKind.woodPostShort, along: -0.8, bottom: _atticFloor);
  house.put(BlockKind.woodPostShort, along: 0.8, bottom: _atticFloor);
  house.put(BlockKind.woodPlankLong, along: 0, bottom: 4.4);
  house.put(BlockKind.woodRoof, along: 0, bottom: 4.6);
}

/// One farmer in the left-hand bay, one on the crate in the right-hand bay
/// and one in the upper room.
void _placeVillagers(LevelBuilder house) {
  house.stand(VillagerKind.farmer, along: -1.1, soles: 0);
  house.stand(VillagerKind.farmer, along: 1.1, soles: _crateTop);
  house.stand(VillagerKind.farmer, along: 0, soles: _upperFloor);
}
