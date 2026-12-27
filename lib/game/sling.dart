/// Slingshot math, free of engine types so tests, the headless runner, the
/// live game and the trajectory preview all agree.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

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

  /// The aim that sends a rock through [target] at elevation [pitchDeg], or
  /// null when no pull is strong (or weak) enough. A design-time helper for
  /// scripted shots and tests; the player never gets this.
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
