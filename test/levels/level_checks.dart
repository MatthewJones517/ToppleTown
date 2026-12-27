// Geometry checks on a LevelSpec: no physics, just the arithmetic a level
// has to get right before the solver ever sees it. Every block must rest
// on something, nothing may interpenetrate, and everything must stand in
// the structure zone.

import 'dart:math' as math;

import 'package:slingshot/game/contract/catalog.dart';
import 'package:slingshot/game/contract/level_spec.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// The structure zone of the world conventions (lib/game/contract).
const double zoneMinX = -8;
const double zoneMaxX = 8;
const double zoneMinZ = -34;
const double zoneMaxZ = -18;

/// An oriented box: a block, or a villager's bounding box.
class Obb {
  Obb(this.name, this.center, vm.Quaternion rotation, this.half)
    : axes = [
        rotation.asRotationMatrix().getColumn(0),
        rotation.asRotationMatrix().getColumn(1),
        rotation.asRotationMatrix().getColumn(2),
      ];

  final String name;
  final vm.Vector3 center;
  final vm.Vector3 half;
  final List<vm.Vector3> axes;

  /// How far the box reaches from its center along unit [direction].
  double reach(vm.Vector3 direction) =>
      axes[0].dot(direction).abs() * half.x +
      axes[1].dot(direction).abs() * half.y +
      axes[2].dot(direction).abs() * half.z;

  static final vm.Vector3 _x = vm.Vector3(1, 0, 0);
  static final vm.Vector3 _y = vm.Vector3(0, 1, 0);
  static final vm.Vector3 _z = vm.Vector3(0, 0, 1);

  double get bottom => center.y - reach(_y);
  double get top => center.y + reach(_y);
  double get minX => center.x - reach(_x);
  double get maxX => center.x + reach(_x);
  double get minZ => center.z - reach(_z);
  double get maxZ => center.z + reach(_z);

  Obb lowered(double by) =>
      Obb._(name, vm.Vector3(center.x, center.y - by, center.z), half, axes);

  Obb._(this.name, this.center, this.half, this.axes);

  /// How deep this box and [other] overlap (separating axis test): zero or
  /// less when they are apart or only touching.
  double penetration(Obb other) {
    final delta = other.center - center;
    var least = double.infinity;
    void test(vm.Vector3 axis) {
      final length = axis.length;
      if (length < 1e-6) return;
      final unit = axis / length;
      final overlap = reach(unit) + other.reach(unit) - delta.dot(unit).abs();
      least = math.min(least, overlap);
    }

    for (final a in axes) {
      test(a);
    }
    for (final b in other.axes) {
      test(b);
    }
    for (final a in axes) {
      for (final b in other.axes) {
        test(a.cross(b));
      }
    }
    return least;
  }
}

List<Obb> blockBoxes(LevelSpec level) => [
  for (var i = 0; i < level.blocks.length; i++)
    Obb(
      'block $i (${level.blocks[i].kind.name})',
      level.blocks[i].position,
      level.blocks[i].rotation,
      level.blocks[i].kind.halfExtents,
    ),
];

/// Villagers as upright boxes a little slimmer than the capsule, so a
/// villager standing right beside a block is not called an overlap.
List<Obb> villagerBoxes(LevelSpec level, {double halfWidth = 0.27}) => [
  for (var i = 0; i < level.villagers.length; i++)
    Obb(
      'villager $i (${level.villagers[i].kind.name})',
      level.villagers[i].position,
      vm.Quaternion.identity(),
      vm.Vector3(halfWidth, villagerHeight / 2, halfWidth),
    ),
];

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
  for (final static in level.statics) {
    // The cliff is a cylinder; nothing may dip below its top inside it.
    for (final box in boxes) {
      final dx = box.center.x - static.position.x;
      final dz = box.center.z - static.position.z;
      final inside = math.sqrt(dx * dx + dz * dz) < platformCliffRadius;
      if (inside &&
          box.bottom < static.position.y - tolerance &&
          box.top > static.position.y - platformCliffDepth) {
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
  final feet = villagerBoxes(level, halfWidth: 0.15);
  final problems = <String>[];
  for (final box in [...blocks, ...feet]) {
    final bottom = box.bottom;
    if (bottom.abs() < 1e-6) continue;
    var supported = false;
    for (final static in level.statics) {
      final dx = box.center.x - static.position.x;
      final dz = box.center.z - static.position.z;
      if ((bottom - static.position.y).abs() < 1e-6 &&
          math.sqrt(dx * dx + dz * dz) < platformCliffRadius) {
        supported = true;
      }
    }
    final probe = box.lowered(bearing);
    for (final other in blocks) {
      if (supported) break;
      if (identical(other, box)) continue;
      if ((other.top - bottom).abs() > 1e-6) continue;
      // Lowered by the bearing, it must sink that deep into its support:
      // true only when at least that much of it is over the support.
      if (probe.penetration(other) > bearing - 1e-6) supported = true;
    }
    if (!supported) {
      problems.add(
        '${box.name} floats: nothing under its bottom at '
        'y = ${bottom.toStringAsFixed(4)}',
      );
    }
  }
  return problems;
}

/// Everything that is not wholly inside the structure zone.
List<String> findOutOfZone(LevelSpec level) {
  final problems = <String>[];
  for (final box in [...blockBoxes(level), ...villagerBoxes(level)]) {
    if (box.minX < zoneMinX ||
        box.maxX > zoneMaxX ||
        box.minZ < zoneMinZ ||
        box.maxZ > zoneMaxZ ||
        box.bottom < -1e-6) {
      problems.add(
        '${box.name} at ${box.center} is outside the structure zone',
      );
    }
  }
  for (final static in level.statics) {
    final p = static.position;
    if (p.x - platformCliffRadius < zoneMinX ||
        p.x + platformCliffRadius > zoneMaxX ||
        p.z - platformCliffRadius < zoneMinZ ||
        p.z + platformCliffRadius > zoneMaxZ) {
      problems.add('${static.kind.name} at $p is outside the structure zone');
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
