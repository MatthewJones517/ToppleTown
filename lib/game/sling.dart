/// Slingshot math, free of engine types so tests, the headless runner, the
/// live game and the trajectory preview all agree.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
import 'tuning.dart';

/// Where the sling points and how hard it is drawn.
class SlingAim {
  const SlingAim({
    this.yawDeg = 0,
    this.pitchDeg = Tuning.defaultPitchDeg,
    required this.power,
  });

  /// Heading of the shot. 0 is straight downrange (-Z); positive turns the
  /// shot toward +X (screen right).
  final double yawDeg;

  /// Elevation of the shot above the horizon.
  final double pitchDeg;

  /// How far the sling is drawn, 0 to 1.
  final double power;

  @override
  String toString() =>
      'SlingAim(yaw ${yawDeg.toStringAsFixed(1)}, '
      'pitch ${pitchDeg.toStringAsFixed(1)}, '
      'power ${power.toStringAsFixed(2)})';
}

/// How the arc [Sling.solve] found relates to the point it was asked for.
enum AimReach {
  /// The arc passes through the point.
  onTarget,

  /// The pull is too weak: the arc is the one that gets closest.
  short,

  /// The point needs an elevation or a heading outside the sling's limits
  /// (in practice: too hard a pull at something close and low).
  limited,
}

/// What [Sling.solve] works out. Reusable, so aiming allocates nothing.
class AimSolution {
  double yawDeg = 0;
  double pitchDeg = Tuning.defaultPitchDeg;
  double power = 0;
  AimReach reach = AimReach.short;

  /// Seconds from release until the rock is at the aim point, or, when the
  /// arc does not pass through it, until the rock is down on the ground.
  double flightSeconds = 0;

  bool get onTarget => reach == AimReach.onTarget;

  SlingAim get aim =>
      SlingAim(yawDeg: yawDeg, pitchDeg: pitchDeg, power: power);
}

abstract final class Sling {
  static const double _d2r = math.pi / 180;

  /// The default pouch rest position (see [Tuning.slingRestY]).
  static vm.Vector3 get defaultRest =>
      vm.Vector3(Tuning.slingRestX, Tuning.slingRestY, Tuning.slingRestZ);

  /// Unit direction the rock leaves in.
  static vm.Vector3 direction(double yawDeg, double pitchDeg) {
    final yaw = yawDeg * _d2r;
    final pitch = pitchDeg * _d2r;
    final flat = math.cos(pitch);
    return vm.Vector3(
      math.sin(yaw) * flat,
      math.sin(pitch),
      -math.cos(yaw) * flat,
    );
  }

  static double speed(double power) =>
      Tuning.launchSpeedMin +
      (Tuning.launchSpeedMax - Tuning.launchSpeedMin) * power.clamp(0.0, 1.0);

  /// Where the pouch (and the rock in it) sits for [aim]: straight back
  /// from [rest] against the shot direction.
  static vm.Vector3 pouchPosition(vm.Vector3 rest, SlingAim aim) {
    final back =
        direction(aim.yawDeg, aim.pitchDeg) *
        (-Tuning.maxStretch * aim.power.clamp(0.0, 1.0));
    return rest + back;
  }

  static vm.Vector3 velocity(SlingAim aim) =>
      direction(aim.yawDeg, aim.pitchDeg) * speed(aim.power);

  /// Fills [out] with points along the flight that starts at [start] with
  /// [velocity], [stepSeconds] apart. Vectors in [out] are reused.
  ///
  /// The solver integrates velocity before position in
  /// [Tuning.solverSubsteps] slices of each fixed step, which puts a rock a
  /// little lower than the textbook parabola; the extra term reproduces
  /// that (measured: within 2 mm of the real flight after a second).
  static void trajectory(
    vm.Vector3 start,
    vm.Vector3 velocity,
    double stepSeconds,
    List<vm.Vector3> out,
  ) {
    for (var i = 0; i < out.length; i++) {
      final t = i * stepSeconds;
      out[i].setValues(
        start.x + velocity.x * t,
        start.y +
            velocity.y * t -
            0.5 *
                Tuning.gravity *
                t *
                (t + Tuning.fixedTimestep / Tuning.solverSubsteps),
        start.z + velocity.z * t,
      );
    }
  }

  /// The time a rock leaving [startY] with upward speed [velocityY] takes
  /// to come down to [floorY], on the same slightly low parabola as
  /// [trajectory]. Zero when it starts below the floor going down.
  static double timeToHeight(double startY, double velocityY, double floorY) {
    final vy =
        velocityY -
        0.5 * Tuning.gravity * Tuning.fixedTimestep / Tuning.solverSubsteps;
    final under = vy * vy + 2 * Tuning.gravity * (startY - floorY);
    if (under <= 0) return 0;
    return math.max(0, (vy + math.sqrt(under)) / Tuning.gravity);
  }

  /// What the player's aiming does: for a pull of [power], the heading and
  /// the elevation of the low arc that passes through [target], starting
  /// from where the pouch is for that pull.
  ///
  /// A harder pull gives a flatter, faster shot through the same point, a
  /// softer one a lob. When the pull is too weak to get there at all the
  /// result is [AimReach.short] with the elevation that carries farthest
  /// along the line to the target; when the arc would need an elevation
  /// outside [Tuning.minPitchDeg] to [Tuning.maxPitchDeg] or a heading past
  /// [Tuning.maxYawDeg] it is clamped there and the result is
  /// [AimReach.limited] (or short). The answer goes into [into] when given.
  static AimSolution solve(
    vm.Vector3 target,
    double power, {
    vm.Vector3? rest,
    AimSolution? into,
    double floorY = rockRadius,
  }) {
    final out = into ?? AimSolution();
    final origin = rest ?? defaultRest;
    final pull = power.clamp(0.0, 1.0);
    final v = speed(pull);
    final v2 = v * v;
    const g = Tuning.gravity;
    // The solver's parabola is a touch low (see [trajectory]): as if the
    // rock left with this much less upward speed.
    const lowBy = 0.5 * g * Tuning.fixedTimestep / Tuning.solverSubsteps;

    final dx = target.x - origin.x;
    final dz = target.z - origin.z;
    var yaw = math.atan2(dx, -dz) / _d2r;
    var limited = false;
    if (yaw.abs() > Tuning.maxYawDeg) {
      yaw = yaw.clamp(-Tuning.maxYawDeg, Tuning.maxYawDeg);
      limited = true;
    }
    // The pouch goes straight back along the shot, so the heading from the
    // pouch is the heading from its rest; only the distance and the height
    // of the launch point depend on the elevation, and that is iterated.
    final flatRest = math.sqrt(dx * dx + dz * dz);
    final back = Tuning.maxStretch * pull;
    const minPitch = Tuning.minPitchDeg * _d2r;
    const maxPitch = Tuning.maxPitchDeg * _d2r;

    var pitch = math
        .atan2(target.y - origin.y, math.max(flatRest, 1e-6))
        .clamp(minPitch, maxPitch);
    var seconds = flatRest / v;
    var short = false;
    var clamped = false;
    var flat = flatRest;
    for (var i = 0; i < 24; i++) {
      final cosPitch = math.cos(pitch);
      flat = math.max(flatRest + back * cosPitch, 1e-6);
      final rise =
          target.y - (origin.y - back * math.sin(pitch)) + lowBy * seconds;
      final under = v2 * v2 - g * (g * flat * flat + 2 * rise * v2);
      double next;
      if (under >= 0) {
        short = false;
        next = math.atan((v2 - math.sqrt(under)) / (g * flat));
      } else {
        // Out of reach: the elevation that carries farthest along the
        // sight line, halfway between it and straight up.
        short = true;
        next = math.pi / 4 + math.atan2(rise, flat) / 2;
      }
      clamped = next < minPitch || next > maxPitch;
      next = next.clamp(minPitch, maxPitch);
      seconds = flat / (v * math.cos(next));
      final done = (next - pitch).abs() < 1e-8;
      pitch = next;
      if (done) break;
    }

    out
      ..yawDeg = yaw
      ..pitchDeg = pitch / _d2r
      ..power = pull
      ..reach = short
          ? AimReach.short
          : (clamped || limited)
          ? AimReach.limited
          : AimReach.onTarget;
    if (out.reach == AimReach.onTarget) {
      out.flightSeconds = seconds;
    } else {
      out.flightSeconds = timeToHeight(
        origin.y - back * math.sin(pitch),
        v * math.sin(pitch),
        floorY,
      );
    }
    return out;
  }

  /// The aim that sends a rock through [target] at elevation [pitchDeg], or
  /// null when no pull is strong (or weak) enough. A design-time helper for
  /// scripted shots, level tools and tests. (The player's aiming is
  /// [solve]: it takes the pull as given and finds the elevation.)
  static SlingAim? aimAt(
    vm.Vector3 target, {
    double pitchDeg = Tuning.defaultPitchDeg,
    vm.Vector3? rest,
  }) {
    final origin = rest ?? defaultRest;
    final yawDeg =
        math.atan2(target.x - origin.x, -(target.z - origin.z)) / _d2r;
    final pitch = pitchDeg * _d2r;
    final cosPitch = math.cos(pitch);
    // The launch point moves back with the pull, so iterate to a fixed point.
    var power = 0.5;
    for (var i = 0; i < 16; i++) {
      final aim = SlingAim(yawDeg: yawDeg, pitchDeg: pitchDeg, power: power);
      final from = pouchPosition(origin, aim);
      final dx = target.x - from.x;
      final dz = target.z - from.z;
      final flat = math.sqrt(dx * dx + dz * dz);
      final rise = target.y - from.y;
      final denominator =
          2 * cosPitch * cosPitch * (flat * math.tan(pitch) - rise);
      if (denominator <= 0) return null;
      final needed = math.sqrt(Tuning.gravity * flat * flat / denominator);
      final next =
          (needed - Tuning.launchSpeedMin) /
          (Tuning.launchSpeedMax - Tuning.launchSpeedMin);
      final done = (next - power).abs() < 1e-5;
      power = next;
      if (done) break;
      if (power < -0.5 || power > 1.5) return null;
    }
    if (power < 0 || power > 1) return null;
    return SlingAim(yawDeg: yawDeg, pitchDeg: pitchDeg, power: power);
  }
}
