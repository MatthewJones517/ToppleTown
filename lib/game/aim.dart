/// Point and pull: the rules that turn a press and a drag into an aim point
/// and a pull. Plain math over the simulation's own lists, so it runs in
/// tests and costs nothing per frame (no engine queries, no allocation).
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
import 'contract/level_spec.dart';
import 'game_sim.dart';
import 'tuning.dart';

/// How far the pointer has to travel down the screen for a full pull.
///
/// The pull is measured from the press. A full pull is
/// [Tuning.pullFullFraction] of the view height when there is that much
/// room between the press and the bottom edge, and all the room there is
/// when there is less, so full power never asks for travel past the edge.
/// Only in the last sliver above the edge (where a full pull would be
/// shorter than [Tuning.pullMinFraction]) the pull is measured from the top
/// of that sliver instead of from the press.
abstract final class PullRule {
  /// The screen height (y, growing downward) the pull is measured from.
  static double anchorY(double pressY, double viewHeight) {
    final topOfLastSliver =
        viewHeight * (1 - Tuning.pullEdgeFraction - Tuning.pullMinFraction);
    return math.min(pressY, topOfLastSliver);
  }

  /// Pointer travel below [anchorY] that gives full power.
  static double fullDistance(double pressY, double viewHeight) {
    final roomBelowAnchor =
        viewHeight * (1 - Tuning.pullEdgeFraction) -
        anchorY(pressY, viewHeight);
    return math.min(viewHeight * Tuning.pullFullFraction, roomBelowAnchor);
  }

  /// The pull, 0 to 1, with the pointer at [pointerY] after a press at
  /// [pressY]. Dragging up past the press is no pull.
  static double power(double pressY, double pointerY, double viewHeight) {
    if (viewHeight <= 0) return 0;
    final fullPull = fullDistance(pressY, viewHeight);
    if (fullPull <= 0) return 0;
    final pulled = pointerY - anchorY(pressY, viewHeight);
    return (pulled / fullPull).clamp(0.0, 1.0);
  }

  /// Where the pointer has to be for [power] after a press at [pressY]
  /// (for scripted input).
  static double pointerYFor(double pressY, double power, double viewHeight) =>
      anchorY(pressY, viewHeight) +
      power.clamp(0.0, 1.0) * fullDistance(pressY, viewHeight);
}

/// Distances along a ray to the shapes the game is made of. The ray starts
/// at (ox, oy, oz) and runs along the unit vector (dx, dy, dz); a miss is
/// [double.infinity]. It is all done on plain numbers so that a pick
/// allocates nothing.
///
/// A transform is the column-major 4x4 storage of a rotation and a
/// translation, as the scene keeps them: entries 0 to 2, 4 to 6 and 8 to
/// 10 are the directions of the shape's own X, Y and Z axes, and entries
/// 12 to 14 are where its center is.
abstract final class RayMath {
  /// A ray whose direction has less than this along an axis counts as
  /// running across it (parallel to the faces that axis goes through).
  static const double _parallelTolerance = 1e-9;

  /// The same for a squared length.
  static const double _parallelToleranceSquared = 1e-12;

  /// A box of half sizes [halfX], [halfY], [halfZ] placed by [transform].
  static double box(
    List<double> transform,
    double halfX,
    double halfY,
    double halfZ,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
  ) {
    // The ray's origin as seen from the center of the box.
    final px = ox - transform[12];
    final py = oy - transform[13];
    final pz = oz - transform[14];
    // The box is where three slabs cross, one for each pair of faces. The
    // ray is inside it from the last slab it enters to the first it leaves.
    var entry = 0.0;
    var exit = double.infinity;
    for (var axis = 0; axis < 3; axis++) {
      final column = axis * 4;
      final originAlongAxis =
          px * transform[column] +
          py * transform[column + 1] +
          pz * transform[column + 2];
      final directionAlongAxis =
          dx * transform[column] +
          dy * transform[column + 1] +
          dz * transform[column + 2];
      final half = axis == 0 ? halfX : (axis == 1 ? halfY : halfZ);
      if (directionAlongAxis.abs() < _parallelTolerance) {
        // Running along the slab: inside it all the way, or never.
        if (originAlongAxis.abs() > half) return double.infinity;
        continue;
      }
      var slabEntry = (-half - originAlongAxis) / directionAlongAxis;
      var slabExit = (half - originAlongAxis) / directionAlongAxis;
      if (slabEntry > slabExit) {
        final swap = slabEntry;
        slabEntry = slabExit;
        slabExit = swap;
      }
      if (slabEntry > entry) entry = slabEntry;
      if (slabExit < exit) exit = slabExit;
      if (entry > exit) return double.infinity;
    }
    return entry;
  }

  /// A sphere of [radius] at (cx, cy, cz).
  static double sphere(
    double cx,
    double cy,
    double cz,
    double radius,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
  ) {
    final px = ox - cx;
    final py = oy - cy;
    final pz = oz - cz;
    // The ray is on the sphere where t * t + 2 * b * t + c = 0.
    final b = px * dx + py * dy + pz * dz;
    final c = px * px + py * py + pz * pz - radius * radius;
    final discriminant = b * b - c;
    if (discriminant < 0) return double.infinity;
    final nearCrossing = -b - math.sqrt(discriminant);
    if (nearCrossing >= 0) return nearCrossing;
    // The near crossing is behind the origin: a ray that starts inside the
    // sphere hits it at once, one that starts past it never does.
    final startsInside = c <= 0;
    return startsInside ? 0 : double.infinity;
  }

  /// A capsule of [radius] around the segment that runs [halfHeight] each
  /// way along the local Y axis of [transform].
  static double capsule(
    List<double> transform,
    double radius,
    double halfHeight,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
  ) {
    final axisX = transform[4];
    final axisY = transform[5];
    final axisZ = transform[6];
    final px = ox - transform[12];
    final py = oy - transform[13];
    final pz = oz - transform[14];
    final directionAlongAxis = dx * axisX + dy * axisY + dz * axisZ;
    final originAlongAxis = px * axisX + py * axisY + pz * axisZ;
    // The side: the ray with its part along the axis taken out, against a
    // circle of the capsule's radius.
    final acrossDx = dx - directionAlongAxis * axisX;
    final acrossDy = dy - directionAlongAxis * axisY;
    final acrossDz = dz - directionAlongAxis * axisZ;
    final acrossPx = px - originAlongAxis * axisX;
    final acrossPy = py - originAlongAxis * axisY;
    final acrossPz = pz - originAlongAxis * axisZ;
    // The ray is on the side where a * t * t + 2 * b * t + c = 0.
    final a = acrossDx * acrossDx + acrossDy * acrossDy + acrossDz * acrossDz;
    var nearest = double.infinity;
    if (a > _parallelToleranceSquared) {
      final b = acrossPx * acrossDx + acrossPy * acrossDy + acrossPz * acrossDz;
      final c =
          acrossPx * acrossPx +
          acrossPy * acrossPy +
          acrossPz * acrossPz -
          radius * radius;
      final discriminant = b * b - a * c;
      if (discriminant >= 0) {
        final t = (-b - math.sqrt(discriminant)) / a;
        final isBetweenTheEnds =
            (originAlongAxis + directionAlongAxis * t).abs() <= halfHeight;
        if (t >= 0 && isBetweenTheEnds) nearest = t;
      }
    }
    // The two round ends.
    for (final end in const [-1.0, 1.0]) {
      final t = sphere(
        transform[12] + axisX * halfHeight * end,
        transform[13] + axisY * halfHeight * end,
        transform[14] + axisZ * halfHeight * end,
        radius,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
      );
      if (t < nearest) nearest = t;
    }
    return nearest;
  }

  /// An upright drum: its flat top of [radius] is centered on (cx, topY,
  /// cz) and it goes [depth] down from there.
  static double drum(
    double cx,
    double topY,
    double cz,
    double radius,
    double depth,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
  ) {
    var nearest = double.infinity;
    // The top, for a ray coming down onto it from above.
    if (dy < -_parallelTolerance && oy > topY) {
      final t = (topY - oy) / dy;
      final x = ox + dx * t - cx;
      final z = oz + dz * t - cz;
      if (x * x + z * z <= radius * radius) nearest = t;
    }
    // The side: seen from above, the ray against a circle.
    final px = ox - cx;
    final pz = oz - cz;
    final a = dx * dx + dz * dz;
    if (a > _parallelToleranceSquared) {
      final b = px * dx + pz * dz;
      final c = px * px + pz * pz - radius * radius;
      final discriminant = b * b - a * c;
      if (discriminant >= 0) {
        final t = (-b - math.sqrt(discriminant)) / a;
        final y = oy + dy * t;
        if (t >= 0 && t < nearest && y <= topY && y >= topY - depth) {
          nearest = t;
        }
      }
    }
    return nearest;
  }

  /// How close the ray passes to the segment that runs [halfHeight] each
  /// way along the local Y axis of [transform]. Puts the nearest point of
  /// the segment into [onSegment] and returns the distance along the ray of
  /// the ray's nearest point (the miss distance is from there to
  /// [onSegment]).
  static double nearestToAxis(
    List<double> transform,
    double halfHeight,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
    vm.Vector3 onSegment,
  ) {
    final axisX = transform[4];
    final axisY = transform[5];
    final axisZ = transform[6];
    final px = ox - transform[12];
    final py = oy - transform[13];
    final pz = oz - transform[14];
    final directionAlongAxis = dx * axisX + dy * axisY + dz * axisZ;
    final originAlongAxis = px * axisX + py * axisY + pz * axisZ;
    // How far along the ray the middle of the segment is.
    final centerAlongRay = -(px * dx + py * dy + pz * dz);
    final denominator = 1 - directionAlongAxis * directionAlongAxis;
    // Parameters of the nearest points on the two lines, then the one on
    // the axis is clamped to the segment and the ray's is redone for it.
    var alongAxis = denominator < _parallelTolerance
        ? 0.0
        : (originAlongAxis - directionAlongAxis * -centerAlongRay) /
              denominator;
    alongAxis = alongAxis.clamp(-halfHeight, halfHeight);
    onSegment.setValues(
      transform[12] + axisX * alongAxis,
      transform[13] + axisY * alongAxis,
      transform[14] + axisZ * alongAxis,
    );
    return math.max(0, centerAlongRay + directionAlongAxis * alongAxis);
  }
}

/// What is under the pointer.
enum AimPickKind { nothing, block, villager, cliff, ground, air }

/// Finds the point of the level under a ray from the camera: the block,
/// villager, cliff or ground that was pressed, or, when the ray meets
/// none of them, the point on the upright plane through the level's focus
/// that faces the slingshot.
class AimPicker {
  /// Where the pick landed (valid when [pick] returned true).
  final vm.Vector3 point = vm.Vector3.zero();
  AimPickKind kind = AimPickKind.nothing;

  /// Villager that was picked (an index into [GameSim.villagers]), or -1.
  int villagerIndex = -1;

  // The pick in the making. These only become [point], [kind] and
  // [villagerIndex] when the pick turns out to be a place to aim at. They are
  // fields, not locals, so that the steps of [pick] can share them without
  // allocating.
  final vm.Vector3 _candidatePoint = vm.Vector3.zero();
  AimPickKind _candidateKind = AimPickKind.nothing;
  int _candidateVillager = -1;

  /// Distance along the ray to the nearest thing it hits.
  double _hitDistance = double.infinity;

  /// True when that nearest thing is the flat top of a cliff.
  bool _isHitOnCliffTop = false;

  /// Scratch for the point of a villager's axis nearest the ray.
  final vm.Vector3 _nearestOnVillagerAxis = vm.Vector3.zero();

  static const double _villagerAxisHalfLength =
      villagerHeight / 2 - villagerRadius;

  /// A press that just misses a villager counts as a press on it only when
  /// the villager is at least this far in front of whatever the ray hits.
  static const double _nearMissClearance = 0.2;

  /// How close to a cliff's top surface a hit has to be to count as on it.
  static const double _cliffTopTolerance = 1e-4;

  /// A ray whose direction has less than this of its length going the
  /// needed way (down to the ground, in toward the plane) never arrives.
  static const double _parallelTolerance = 1e-6;

  /// The slingshot counts as standing on the level's focus when it is
  /// closer to it than this.
  static const double _coincidentDistance = 1e-6;

  /// Casts the ray from [origin] along [direction] (unit length) at [sim]'s
  /// level. [rest] is where the pouch rests. Returns false, leaving [point]
  /// alone, when what is under the ray is no place to aim at: closer than
  /// [Tuning.aimMinRange] downrange of the slingshot, or behind it.
  bool pick(
    GameSim sim,
    vm.Vector3 rest,
    vm.Vector3 origin,
    vm.Vector3 direction,
  ) {
    final level = sim.level;
    if (level == null) return false;
    _candidateKind = AimPickKind.nothing;
    _candidateVillager = -1;
    _hitDistance = double.infinity;
    _isHitOnCliffTop = false;

    _hitNearestBlock(sim.blocks, origin, direction);
    _hitNearestCliff(level.statics, origin, direction);
    if (_candidateKind != AimPickKind.nothing) {
      _putCandidateWhereRayHit(origin, direction);
    }
    _pickVillager(sim.villagers, origin, direction);
    if (_candidateKind == AimPickKind.nothing) {
      _pickGround(level, origin, direction);
    }
    if (_candidateKind == AimPickKind.nothing) {
      final isFacingStructure = _pickAirOverFocus(
        level,
        rest,
        origin,
        direction,
      );
      if (!isFacingStructure) return false;
    }

    if (rest.z - _candidatePoint.z < Tuning.aimMinRange) return false;
    point.setFrom(_candidatePoint);
    kind = _candidateKind;
    villagerIndex = _candidateKind == AimPickKind.villager
        ? _candidateVillager
        : -1;
    return true;
  }

  void _hitNearestBlock(
    List<SimBlock> blocks,
    vm.Vector3 origin,
    vm.Vector3 direction,
  ) {
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (!block.alive) continue;
      final blockKind = block.kind;
      final distance = RayMath.box(
        block.node.localTransform.storage,
        blockKind.width / 2,
        blockKind.height / 2,
        blockKind.depth / 2,
        origin.x,
        origin.y,
        origin.z,
        direction.x,
        direction.y,
        direction.z,
      );
      if (distance < _hitDistance) {
        _hitDistance = distance;
        _candidateKind = AimPickKind.block;
      }
    }
  }

  void _hitNearestCliff(
    List<StaticSpec> statics,
    vm.Vector3 origin,
    vm.Vector3 direction,
  ) {
    for (final static in statics) {
      switch (static.kind) {
        case StaticKind.platformCliff:
          final top = static.position;
          final distance = RayMath.drum(
            top.x,
            top.y,
            top.z,
            platformCliffRadius,
            platformCliffDepth,
            origin.x,
            origin.y,
            origin.z,
            direction.x,
            direction.y,
            direction.z,
          );
          if (distance < _hitDistance) {
            _hitDistance = distance;
            _candidateKind = AimPickKind.cliff;
            final hitY = origin.y + direction.y * distance;
            _isHitOnCliffTop = (hitY - top.y).abs() < _cliffTopTolerance;
          }
      }
    }
  }

  void _putCandidateWhereRayHit(vm.Vector3 origin, vm.Vector3 direction) {
    _candidatePoint.setValues(
      origin.x + direction.x * _hitDistance,
      origin.y + direction.y * _hitDistance,
      origin.z + direction.z * _hitDistance,
    );
    // On the flat top of a cliff the rock comes to rest with its middle
    // a radius up.
    if (_candidateKind == AimPickKind.cliff && _isHitOnCliffTop) {
      _candidatePoint.y += rockRadius;
    }
  }

  /// Villagers, with some slack: a press that just misses a standing one,
  /// with nothing in front of it, is a press on it.
  void _pickVillager(
    List<SimVillager> villagers,
    vm.Vector3 origin,
    vm.Vector3 direction,
  ) {
    final ox = origin.x, oy = origin.y, oz = origin.z;
    final dx = direction.x, dy = direction.y, dz = direction.z;
    var hasDirectHit = false;
    var smallestMiss = double.infinity;
    for (var i = 0; i < villagers.length; i++) {
      final candidate = villagers[i];
      if (candidate.state == VillagerState.gone) continue;
      final transform = candidate.node.localTransform.storage;
      final directHitDistance = RayMath.capsule(
        transform,
        villagerRadius,
        _villagerAxisHalfLength,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
      );
      final nearestAlongRay = RayMath.nearestToAxis(
        transform,
        _villagerAxisHalfLength,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
        _nearestOnVillagerAxis,
      );
      if (directHitDistance.isFinite) {
        if (directHitDistance >= _hitDistance) continue;
        _hitDistance = directHitDistance;
        hasDirectHit = true;
      } else {
        // A near miss never beats a direct hit, and only a villager that
        // is still standing gets the slack.
        if (hasDirectHit || !candidate.isStanding) continue;
        final missX = ox + dx * nearestAlongRay - _nearestOnVillagerAxis.x;
        final missY = oy + dy * nearestAlongRay - _nearestOnVillagerAxis.y;
        final missZ = oz + dz * nearestAlongRay - _nearestOnVillagerAxis.z;
        final miss = math.sqrt(missX * missX + missY * missY + missZ * missZ);
        if (miss > villagerRadius + Tuning.aimVillagerSnap ||
            miss >= smallestMiss ||
            nearestAlongRay > _hitDistance - _nearMissClearance) {
          continue;
        }
        smallestMiss = miss;
      }
      _candidateKind = AimPickKind.villager;
      _candidateVillager = i;
      // The middle of the body at the height that was pressed, so the rock
      // meets it squarely instead of grazing its near side.
      _candidatePoint.setFrom(_nearestOnVillagerAxis);
    }
  }

  /// The ground, while it is part of the field: no farther past the
  /// level's focus sphere than [Tuning.aimFarMargin].
  void _pickGround(LevelSpec level, vm.Vector3 origin, vm.Vector3 direction) {
    final isGoingDownFromAbove =
        direction.y < -_parallelTolerance && origin.y > 0;
    if (!isGoingDownFromAbove) return;
    final farthestZ = level.focus.z - level.focusRadius - Tuning.aimFarMargin;
    final distance = -origin.y / direction.y;
    final z = origin.z + direction.z * distance;
    if (z >= farthestZ) {
      _candidatePoint.setValues(
        origin.x + direction.x * distance,
        rockRadius,
        z,
      );
      _candidateKind = AimPickKind.ground;
    }
  }

  /// The upright plane through the level's focus, facing the slingshot:
  /// what a press on the sky or on the far meadow means. Returns false when
  /// the ray never meets that plane from the slingshot's side.
  bool _pickAirOverFocus(
    LevelSpec level,
    vm.Vector3 rest,
    vm.Vector3 origin,
    vm.Vector3 direction,
  ) {
    final focus = level.focus;
    // The plane's normal: level, from the focus toward the slingshot.
    var normalX = rest.x - focus.x;
    var normalZ = rest.z - focus.z;
    final length = math.sqrt(normalX * normalX + normalZ * normalZ);
    if (length < _coincidentDistance) return false;
    normalX /= length;
    normalZ /= length;
    // Negative while the ray heads into the plane's face.
    final closing = direction.x * normalX + direction.z * normalZ;
    if (closing > -_parallelTolerance) return false;
    final distance =
        ((focus.x - origin.x) * normalX + (focus.z - origin.z) * normalZ) /
        closing;
    if (distance <= 0) return false;
    _candidatePoint.setValues(
      origin.x + direction.x * distance,
      math.max(rockRadius, origin.y + direction.y * distance),
      origin.z + direction.z * distance,
    );
    _candidateKind = AimPickKind.air;
    return true;
  }
}
