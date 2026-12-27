/// Point and pull: the rules that turn a press and a drag into an aim point
/// and a pull. Plain math over the simulation's own lists, so it runs in
/// tests and costs nothing per frame (no engine queries, no allocation).
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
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
    final lowest =
        viewHeight * (1 - Tuning.pullEdgeFraction - Tuning.pullMinFraction);
    return math.min(pressY, lowest);
  }

  /// Pointer travel below [anchorY] that gives full power.
  static double fullDistance(double pressY, double viewHeight) {
    final room =
        viewHeight * (1 - Tuning.pullEdgeFraction) -
        anchorY(pressY, viewHeight);
    return math.min(viewHeight * Tuning.pullFullFraction, room);
  }

  /// The pull, 0 to 1, with the pointer at [pointerY] after a press at
  /// [pressY]. Dragging up past the press is no pull.
  static double power(double pressY, double pointerY, double viewHeight) {
    if (viewHeight <= 0) return 0;
    final full = fullDistance(pressY, viewHeight);
    if (full <= 0) return 0;
    return ((pointerY - anchorY(pressY, viewHeight)) / full).clamp(0.0, 1.0);
  }

  /// Where the pointer has to be for [power] after a press at [pressY]
  /// (for scripted input).
  static double pointerYFor(double pressY, double power, double viewHeight) =>
      anchorY(pressY, viewHeight) +
      power.clamp(0.0, 1.0) * fullDistance(pressY, viewHeight);
}

/// Distances along a ray to the shapes the game is made of. The ray starts
/// at (ox, oy, oz) and runs along the unit vector (dx, dy, dz); a miss is
/// [double.infinity]. Transforms are column-major 4x4 storage holding a
/// rotation and a translation, as the scene keeps them.
abstract final class RayMath {
  /// A box of half sizes [hx], [hy], [hz] placed by [m].
  static double box(
    List<double> m,
    double hx,
    double hy,
    double hz,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
  ) {
    final px = ox - m[12], py = oy - m[13], pz = oz - m[14];
    var near = 0.0;
    var far = double.infinity;
    for (var axis = 0; axis < 3; axis++) {
      final c = axis * 4;
      final o = px * m[c] + py * m[c + 1] + pz * m[c + 2];
      final d = dx * m[c] + dy * m[c + 1] + dz * m[c + 2];
      final half = axis == 0 ? hx : (axis == 1 ? hy : hz);
      if (d.abs() < 1e-9) {
        if (o.abs() > half) return double.infinity;
        continue;
      }
      var a = (-half - o) / d;
      var b = (half - o) / d;
      if (a > b) {
        final swap = a;
        a = b;
        b = swap;
      }
      if (a > near) near = a;
      if (b < far) far = b;
      if (near > far) return double.infinity;
    }
    return near;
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
    final px = ox - cx, py = oy - cy, pz = oz - cz;
    final b = px * dx + py * dy + pz * dz;
    final c = px * px + py * py + pz * pz - radius * radius;
    final under = b * b - c;
    if (under < 0) return double.infinity;
    final t = -b - math.sqrt(under);
    return t >= 0 ? t : (c <= 0 ? 0 : double.infinity);
  }

  /// A capsule of [radius] around the segment that runs [halfHeight] each
  /// way along the local Y axis of [m].
  static double capsule(
    List<double> m,
    double radius,
    double halfHeight,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
  ) {
    final ax = m[4], ay = m[5], az = m[6];
    final px = ox - m[12], py = oy - m[13], pz = oz - m[14];
    final along = dx * ax + dy * ay + dz * az;
    final start = px * ax + py * ay + pz * az;
    // The side: the ray with its part along the axis taken out.
    final rx = dx - along * ax, ry = dy - along * ay, rz = dz - along * az;
    final qx = px - start * ax, qy = py - start * ay, qz = pz - start * az;
    final a = rx * rx + ry * ry + rz * rz;
    var best = double.infinity;
    if (a > 1e-12) {
      final b = qx * rx + qy * ry + qz * rz;
      final c = qx * qx + qy * qy + qz * qz - radius * radius;
      final under = b * b - a * c;
      if (under >= 0) {
        final t = (-b - math.sqrt(under)) / a;
        if (t >= 0 && (start + along * t).abs() <= halfHeight) best = t;
      }
    }
    for (final end in const [-1.0, 1.0]) {
      final t = sphere(
        m[12] + ax * halfHeight * end,
        m[13] + ay * halfHeight * end,
        m[14] + az * halfHeight * end,
        radius,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
      );
      if (t < best) best = t;
    }
    return best;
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
    var best = double.infinity;
    // The top.
    if (dy < -1e-9 && oy > topY) {
      final t = (topY - oy) / dy;
      final x = ox + dx * t - cx, z = oz + dz * t - cz;
      if (x * x + z * z <= radius * radius) best = t;
    }
    // The side.
    final px = ox - cx, pz = oz - cz;
    final a = dx * dx + dz * dz;
    if (a > 1e-12) {
      final b = px * dx + pz * dz;
      final c = px * px + pz * pz - radius * radius;
      final under = b * b - a * c;
      if (under >= 0) {
        final t = (-b - math.sqrt(under)) / a;
        final y = oy + dy * t;
        if (t >= 0 && t < best && y <= topY && y >= topY - depth) best = t;
      }
    }
    return best;
  }

  /// How close the ray passes to the segment that runs [halfHeight] each
  /// way along the local Y axis of [m]. Puts the nearest point of the
  /// segment into [onSegment] and returns the distance along the ray of
  /// the ray's nearest point (the miss distance is from there to
  /// [onSegment]).
  static double nearestToAxis(
    List<double> m,
    double halfHeight,
    double ox,
    double oy,
    double oz,
    double dx,
    double dy,
    double dz,
    vm.Vector3 onSegment,
  ) {
    final ax = m[4], ay = m[5], az = m[6];
    final px = ox - m[12], py = oy - m[13], pz = oz - m[14];
    final along = dx * ax + dy * ay + dz * az;
    final start = px * ax + py * ay + pz * az;
    final toward = -(px * dx + py * dy + pz * dz);
    final den = 1 - along * along;
    // Parameters of the nearest points on the two lines, then the one on
    // the axis is clamped to the segment and the ray's is redone for it.
    var s = den < 1e-9 ? 0.0 : (start - along * -toward) / den;
    s = s.clamp(-halfHeight, halfHeight);
    onSegment.setValues(m[12] + ax * s, m[13] + ay * s, m[14] + az * s);
    return math.max(0, toward + along * s);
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

  /// Villager that was picked, or -1.
  int villager = -1;

  final vm.Vector3 _near = vm.Vector3.zero();
  final vm.Vector3 _picked = vm.Vector3.zero();

  static const double _capsuleHalf = villagerHeight / 2 - villagerRadius;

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
    final spec = sim.level;
    if (spec == null) return false;
    final ox = origin.x, oy = origin.y, oz = origin.z;
    final dx = direction.x, dy = direction.y, dz = direction.z;
    var best = double.infinity;
    var found = AimPickKind.nothing;
    var who = -1;
    var top = false;

    final blocks = sim.blocks;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (!block.alive) continue;
      final kind = block.kind;
      final t = RayMath.box(
        block.node.localTransform.storage,
        kind.width / 2,
        kind.height / 2,
        kind.depth / 2,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
      );
      if (t < best) {
        best = t;
        found = AimPickKind.block;
      }
    }
    for (final static in spec.statics) {
      switch (static.kind) {
        case StaticKind.platformCliff:
          final at = static.position;
          final t = RayMath.drum(
            at.x,
            at.y,
            at.z,
            platformCliffRadius,
            platformCliffDepth,
            ox,
            oy,
            oz,
            dx,
            dy,
            dz,
          );
          if (t < best) {
            best = t;
            found = AimPickKind.cliff;
            top = (oy + dy * t - at.y).abs() < 1e-4;
          }
      }
    }
    final p = _picked;
    if (found != AimPickKind.nothing) {
      p.setValues(ox + dx * best, oy + dy * best, oz + dz * best);
      // On the flat top of a cliff the rock comes to rest with its middle
      // a radius up.
      if (found == AimPickKind.cliff && top) p.y += rockRadius;
    }

    // Villagers, with some slack: a press that just misses a standing one,
    // with nothing in front of it, is a press on it.
    final villagers = sim.villagers;
    var direct = false;
    var nearestMiss = double.infinity;
    for (var i = 0; i < villagers.length; i++) {
      final villager = villagers[i];
      if (villager.state == VillagerState.gone) continue;
      final m = villager.node.localTransform.storage;
      final hit = RayMath.capsule(
        m,
        villagerRadius,
        _capsuleHalf,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
      );
      final along = RayMath.nearestToAxis(
        m,
        _capsuleHalf,
        ox,
        oy,
        oz,
        dx,
        dy,
        dz,
        _near,
      );
      if (hit.isFinite) {
        if (hit >= best) continue;
        best = hit;
        direct = true;
      } else {
        if (direct || !villager.isStanding) continue;
        final mx = ox + dx * along - _near.x;
        final my = oy + dy * along - _near.y;
        final mz = oz + dz * along - _near.z;
        final miss = math.sqrt(mx * mx + my * my + mz * mz);
        if (miss > villagerRadius + Tuning.aimVillagerSnap ||
            miss >= nearestMiss ||
            along > best - 0.2) {
          continue;
        }
        nearestMiss = miss;
      }
      found = AimPickKind.villager;
      who = i;
      // The middle of the body at the height that was pressed, so the rock
      // meets it squarely instead of grazing its near side.
      p.setFrom(_near);
    }

    if (found == AimPickKind.nothing) {
      final focus = spec.focus;
      // The ground, while it is part of the field.
      final far = focus.z - spec.focusRadius - Tuning.aimFarMargin;
      if (dy < -1e-6 && oy > 0) {
        final t = -oy / dy;
        final z = oz + dz * t;
        if (z >= far) {
          p.setValues(ox + dx * t, rockRadius, z);
          found = AimPickKind.ground;
        }
      }
      if (found == AimPickKind.nothing) {
        // The upright plane through the focus, facing the slingshot.
        var nx = rest.x - focus.x;
        var nz = rest.z - focus.z;
        final length = math.sqrt(nx * nx + nz * nz);
        if (length < 1e-6) return false;
        nx /= length;
        nz /= length;
        final closing = dx * nx + dz * nz;
        if (closing > -1e-6) return false;
        final t = ((focus.x - ox) * nx + (focus.z - oz) * nz) / closing;
        if (t <= 0) return false;
        p.setValues(
          ox + dx * t,
          math.max(rockRadius, oy + dy * t),
          oz + dz * t,
        );
        found = AimPickKind.air;
      }
    }

    if (rest.z - p.z < Tuning.aimMinRange) return false;
    point.setFrom(p);
    kind = found;
    villager = found == AimPickKind.villager ? who : -1;
    return true;
  }
}
