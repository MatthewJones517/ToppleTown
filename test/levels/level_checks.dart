// Geometry checks on a LevelSpec: no physics, just the arithmetic a level
// has to get right before the solver ever sees it. Every block must rest
// on something, nothing may interpenetrate, and everything must stand in
// the structure zone.

import 'dart:math' as math;

import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// The structure zone of the world conventions (lib/game/contract).
const double zoneMinX = -8;
const double zoneMaxX = 8;
const double zoneMinZ = -34;
const double zoneMaxZ = -18;

/// Two heights closer than this (in meters) are the same height: a face
/// that close to another one is resting on it.
const double _sameHeightTolerance = 1e-6;

/// Half the width of the box that stands for a villager in the overlap
/// checks: a little slimmer than the capsule, so a villager standing right
/// beside a block is not called an overlap.
const double _villagerBodyHalfWidth = 0.27;

/// Half the width of the box that stands for a villager's feet when
/// looking for what it stands on.
const double _villagerFeetHalfWidth = 0.15;

/// An oriented box: a block, or a villager's bounding box.
class OrientedBox {
  OrientedBox(this.name, this.center, vm.Quaternion rotation, this.halfExtents)
    : axes = [
        rotation.asRotationMatrix().getColumn(0),
        rotation.asRotationMatrix().getColumn(1),
        rotation.asRotationMatrix().getColumn(2),
      ];

  OrientedBox._(this.name, this.center, this.halfExtents, this.axes);

  /// What the box is, for the problem reports.
  final String name;
  final vm.Vector3 center;
  final vm.Vector3 halfExtents;

  /// The world directions of the box's own x, y and z axes.
  final List<vm.Vector3> axes;

  /// How far the box reaches from its center along unit [direction].
  double reach(vm.Vector3 direction) =>
      axes[0].dot(direction).abs() * halfExtents.x +
      axes[1].dot(direction).abs() * halfExtents.y +
      axes[2].dot(direction).abs() * halfExtents.z;

  static final vm.Vector3 _worldX = vm.Vector3(1, 0, 0);
  static final vm.Vector3 _worldY = vm.Vector3(0, 1, 0);
  static final vm.Vector3 _worldZ = vm.Vector3(0, 0, 1);

  double get bottom => center.y - reach(_worldY);
  double get top => center.y + reach(_worldY);
  double get minX => center.x - reach(_worldX);
  double get maxX => center.x + reach(_worldX);
  double get minZ => center.z - reach(_worldZ);
  double get maxZ => center.z + reach(_worldZ);

  /// The same box, [distance] meters lower.
  OrientedBox lowered(double distance) => OrientedBox._(
    name,
    vm.Vector3(center.x, center.y - distance, center.z),
    halfExtents,
    axes,
  );

  /// How deep this box and [other] overlap (separating axis test): zero or
  /// less when they are apart or only touching.
  double penetration(OrientedBox other) {
    final centerToCenter = other.center - center;
    var leastOverlap = double.infinity;

    // Two boxes are apart when some axis separates them, so the overlap
    // that counts is the smallest one over all the axes that could.
    void measureOverlapAlong(vm.Vector3 axis) {
      final length = axis.length;
      // The cross product of two parallel edges: not a direction at all.
      const degenerateAxisLength = 1e-6;
      if (length < degenerateAxisLength) return;
      final unit = axis / length;
      final overlap =
          reach(unit) + other.reach(unit) - centerToCenter.dot(unit).abs();
      leastOverlap = math.min(leastOverlap, overlap);
    }

    for (final axis in axes) {
      measureOverlapAlong(axis);
    }
    for (final otherAxis in other.axes) {
      measureOverlapAlong(otherAxis);
    }
    for (final axis in axes) {
      for (final otherAxis in other.axes) {
        measureOverlapAlong(axis.cross(otherAxis));
      }
    }
    return leastOverlap;
  }
}

List<OrientedBox> blockBoxes(LevelSpec level) => [
  for (var i = 0; i < level.blocks.length; i++)
    OrientedBox(
      'block $i (${level.blocks[i].kind.name})',
      level.blocks[i].position,
      level.blocks[i].rotation,
      level.blocks[i].kind.halfExtents,
    ),
];

/// Villagers as upright boxes, [halfWidth] to each side.
List<OrientedBox> villagerBoxes(
  LevelSpec level, {
  double halfWidth = _villagerBodyHalfWidth,
}) => [
  for (var i = 0; i < level.villagers.length; i++)
    OrientedBox(
      'villager $i (${level.villagers[i].kind.name})',
      level.villagers[i].position,
      vm.Quaternion.identity(),
      vm.Vector3(halfWidth, villagerHeight / 2, halfWidth),
    ),
];

/// Whether the center of [box] is over the flat top of [cliff] (the cliff
/// is a cylinder, so this is a distance from its axis).
bool _isOverCliff(OrientedBox box, StaticSpec cliff) {
  final dx = box.center.x - cliff.position.x;
  final dz = box.center.z - cliff.position.z;
  return math.sqrt(dx * dx + dz * dz) < platformCliffRadius;
}

/// Every pair of things that interpenetrate by more than [tolerance].
List<String> findOverlaps(LevelSpec level, {double tolerance = 1e-3}) {
  final boxes = [...blockBoxes(level), ...villagerBoxes(level)];
  final problems = <String>[];
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      final depth = boxes[i].penetration(boxes[j]);
      if (depth > tolerance) {
        problems.add(
          '${boxes[i].name} and ${boxes[j].name} overlap by '
          '${(depth * 1000).toStringAsFixed(1)} mm',
        );
      }
    }
  }
  for (final cliff in level.statics) {
    final cliffTop = cliff.position.y;
    final cliffFoot = cliffTop - platformCliffDepth;
    for (final box in boxes) {
      final dipsBelowTop = box.bottom < cliffTop - tolerance;
      final reachesAboveFoot = box.top > cliffFoot;
      if (_isOverCliff(box, cliff) && dipsBelowTop && reachesAboveFoot) {
        problems.add('${box.name} is sunk into the cliff');
      }
    }
  }
  return problems;
}

/// Every block or villager whose underside touches nothing: not the
/// ground, not a cliff top, not the top face of a block with at least
/// [bearing] meters of it underneath.
List<String> findUnsupported(LevelSpec level, {double bearing = 0.04}) {
  final blocks = blockBoxes(level);
  final feet = villagerBoxes(level, halfWidth: _villagerFeetHalfWidth);
  final problems = <String>[];
  for (final box in [...blocks, ...feet]) {
    final isSupported =
        _restsOnGround(box) ||
        _restsOnCliffTop(box, level.statics) ||
        _restsOnBlock(box, blocks, bearing);
    if (!isSupported) {
      problems.add(
        '${box.name} floats: nothing under its bottom at '
        'y = ${box.bottom.toStringAsFixed(4)}',
      );
    }
  }
  return problems;
}

bool _restsOnGround(OrientedBox box) => box.bottom.abs() < _sameHeightTolerance;

bool _restsOnCliffTop(OrientedBox box, List<StaticSpec> cliffs) {
  for (final cliff in cliffs) {
    final isAtCliffTop =
        (box.bottom - cliff.position.y).abs() < _sameHeightTolerance;
    if (isAtCliffTop && _isOverCliff(box, cliff)) return true;
  }
  return false;
}

/// Whether [box] stands on the top face of one of [blocks] with at least
/// [bearing] meters of itself over that block.
bool _restsOnBlock(OrientedBox box, List<OrientedBox> blocks, double bearing) {
  final bottom = box.bottom;
  final probe = box.lowered(bearing);
  for (final other in blocks) {
    if (identical(other, box)) continue;
    final isAwayFromTopOfOther =
        (other.top - bottom).abs() > _sameHeightTolerance;
    if (isAwayFromTopOfOther) continue;
    // Lowered by the bearing, it must sink that deep into its support:
    // true only when at least that much of it is over the support.
    if (probe.penetration(other) > bearing - _sameHeightTolerance) return true;
  }
  return false;
}

/// Everything that is not wholly inside the structure zone.
List<String> findOutOfZone(LevelSpec level) {
  final problems = <String>[];
  for (final box in [...blockBoxes(level), ...villagerBoxes(level)]) {
    final isBelowGround = box.bottom < -_sameHeightTolerance;
    if (box.minX < zoneMinX ||
        box.maxX > zoneMaxX ||
        box.minZ < zoneMinZ ||
        box.maxZ > zoneMaxZ ||
        isBelowGround) {
      problems.add(
        '${box.name} at ${box.center} is outside the structure zone',
      );
    }
  }
  for (final cliff in level.statics) {
    final position = cliff.position;
    if (position.x - platformCliffRadius < zoneMinX ||
        position.x + platformCliffRadius > zoneMaxX ||
        position.z - platformCliffRadius < zoneMinZ ||
        position.z + platformCliffRadius > zoneMaxZ) {
      problems.add(
        '${cliff.kind.name} at $position is outside the structure zone',
      );
    }
  }
  return problems;
}

/// Everything whose center is outside the level's focus sphere (the part
/// of the world the camera promises to keep in view).
List<String> findOutOfFocus(LevelSpec level) {
  final problems = <String>[];
  for (final box in [...blockBoxes(level), ...villagerBoxes(level)]) {
    final distance = box.center.distanceTo(level.focus);
    if (distance > level.focusRadius) {
      problems.add(
        '${box.name} is ${distance.toStringAsFixed(2)} m from the focus, '
        'outside the radius of ${level.focusRadius}',
      );
    }
  }
  return problems;
}
