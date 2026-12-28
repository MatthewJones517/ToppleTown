/// Pure-data description of a level. No engine types beyond vector_math.
///
/// World conventions (meters, +Y up, right-handed):
/// the slingshot base is at the origin, shots travel toward -Z, structures
/// stand roughly at z in [-34, -18] and x in [-8, 8], the ground is the
/// plane y = 0, and the gameplay camera looks toward -Z from the +Z side.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'catalog.dart';

/// One block of a level: which kind, where its center is and how it is
/// turned.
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
    const degreesToRadians = math.pi / 180;
    final rotation =
        vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw * degreesToRadians) *
        vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), pitch * degreesToRadians) *
        vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), roll * degreesToRadians);
    return BlockSpec(kind, vm.Vector3(x, y, z), rotation: rotation);
  }

  final BlockKind kind;

  /// World position of the block's center.
  final vm.Vector3 position;
  final vm.Quaternion rotation;
}

/// One villager of a level: which kind, where it stands and which way it
/// faces.
class VillagerSpec {
  VillagerSpec(this.kind, this.position, {this.yawDegrees = 0});

  final VillagerKind kind;

  /// World position of the capsule center (soles are villagerHeight / 2
  /// below).
  final vm.Vector3 position;

  /// 0 faces +Z, toward the slingshot and camera.
  final double yawDegrees;
}

/// One piece of immovable level furniture (see [StaticKind]).
class StaticSpec {
  StaticSpec(this.kind, this.position, {this.yawDegrees = 0});

  final StaticKind kind;

  /// World position of the node origin (for a cliff, the center of its
  /// flat top).
  final vm.Vector3 position;

  /// A turn about the upright (+Y) axis.
  final double yawDegrees;
}

/// A whole level: what stands in it, how many rocks the player gets and
/// where the camera looks.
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
