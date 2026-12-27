/// Pure-data description of a level. No engine types beyond vector_math.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'catalog.dart';

/// World conventions (meters, +Y up, right-handed):
/// the slingshot base is at the origin, shots travel toward -Z, structures
/// stand roughly at z in [-34, -18] and x in [-8, 8], the ground is the
/// plane y = 0, and the gameplay camera looks toward -Z from the +Z side.
class BlockSpec {
  BlockSpec(this.kind, this.position, {vm.Quaternion? rotation})
    : rotation = rotation ?? vm.Quaternion.identity();

  /// A block whose center is at ([x], [y], [z]), turned by Euler angles in
  /// degrees: [yaw] about +Y first, then [pitch] about +X, then [roll]
  /// about +Z (so roll: 90 stands a plank on its end).
  factory BlockSpec.at(
    BlockKind kind,
    double x,
    double y,
    double z, {
    double yaw = 0,
    double pitch = 0,
    double roll = 0,
  }) {
    const d2r = math.pi / 180;
    final q =
        vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw * d2r) *
        vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), pitch * d2r) *
        vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), roll * d2r);
    return BlockSpec(kind, vm.Vector3(x, y, z), rotation: q);
  }

  final BlockKind kind;

  /// World position of the block's center.
  final vm.Vector3 position;
  final vm.Quaternion rotation;
}

class VillagerSpec {
  VillagerSpec(this.kind, this.position, {this.yawDegrees = 0});

  final VillagerKind kind;

  /// World position of the capsule center (soles are villagerHeight / 2
  /// below).
  final vm.Vector3 position;

  /// 0 faces +Z, toward the slingshot and camera.
  final double yawDegrees;
}

class StaticSpec {
  StaticSpec(this.kind, this.position, {this.yawDegrees = 0});

  final StaticKind kind;
  final vm.Vector3 position;
  final double yawDegrees;
}

class LevelSpec {
  LevelSpec({
    required this.id,
    required this.name,
    required this.blocks,
    required this.villagers,
    this.statics = const [],
    required this.maxShots,
    required this.threeStarShots,
    required this.twoStarShots,
    required this.focus,
    this.focusRadius = 8,
    this.tagline = '',
  }) : assert(threeStarShots <= twoStarShots && twoStarShots <= maxShots);

  final String id;
  final String name;

  /// One short flavor line shown on the level card.
  final String tagline;

  final List<BlockSpec> blocks;
  final List<VillagerSpec> villagers;
  final List<StaticSpec> statics;

  /// Rocks available. Running out with survivors left loses the level.
  final int maxShots;

  /// Clearing in this many shots or fewer earns three stars.
  final int threeStarShots;

  /// Clearing in this many shots or fewer earns two stars.
  final int twoStarShots;

  /// Point the camera frames when it looks at the structure, and the
  /// radius of the sphere around it that should stay in view.
  final vm.Vector3 focus;
  final double focusRadius;
}
