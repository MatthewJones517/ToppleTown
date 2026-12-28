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
  static const double _degreesToRadians = math.pi / 180;

  /// The solver integrates velocity before position in
  /// [Tuning.solverSubsteps] slices of each fixed step, each this long.
  /// That puts a rock a little lower than the textbook parabola (see
  /// [trajectory]).
  static const double _substepSeconds =
      Tuning.fixedTimestep / Tuning.solverSubsteps;

  /// The solver's low parabola is the textbook one of a rock that left
  /// with this much less upward speed.
  static const double _upwardSpeedShortfall =
      0.5 * Tuning.gravity * Tuning.fixedTimestep / Tuning.solverSubsteps;

  /// Keeps a ground distance that is divided by away from zero (a target
  /// straight above or below the pouch).
  static const double _minGroundDistance = 1e-6;

  /// The default pouch rest position (see [Tuning.slingRestY]).
  static vm.Vector3 get defaultRest =>
      vm.Vector3(Tuning.slingRestX, Tuning.slingRestY, Tuning.slingRestZ);

  /// Unit direction the rock leaves in.
  static vm.Vector3 direction(double yawDeg, double pitchDeg) {
    final yaw = yawDeg * _degreesToRadians;
    final pitch = pitchDeg * _degreesToRadians;
    final levelShare = math.cos(pitch);
    return vm.Vector3(
      math.sin(yaw) * levelShare,
      math.sin(pitch),
      -math.cos(yaw) * levelShare,
    );
  }

  /// Launch speed in m/s for a pull of [power], 0 to 1.
  static double speed(double power) =>
      Tuning.launchSpeedMin +
      (Tuning.launchSpeedMax - Tuning.launchSpeedMin) * power.clamp(0.0, 1.0);

  /// Where the pouch (and the rock in it) sits for [aim]: straight back
  /// from [rest] against the shot direction.
  static vm.Vector3 pouchPosition(vm.Vector3 rest, SlingAim aim) {
    final pullBack =
        direction(aim.yawDeg, aim.pitchDeg) *
        (-Tuning.maxStretch * aim.power.clamp(0.0, 1.0));
    return rest + pullBack;
  }

  /// The velocity the rock leaves with for [aim].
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
      final seconds = i * stepSeconds;
      out[i].setValues(
        start.x + velocity.x * seconds,
        start.y +
            velocity.y * seconds -
            0.5 * Tuning.gravity * seconds * (seconds + _substepSeconds),
        start.z + velocity.z * seconds,
      );
    }
  }

  /// The time a rock leaving [startY] with upward speed [velocityY] takes
  /// to come down to [floorY], on the same slightly low parabola as
  /// [trajectory]. Zero when it starts below the floor going down.
  static double timeToHeight(double startY, double velocityY, double floorY) {
    final upwardSpeed = velocityY - _upwardSpeedShortfall;
    // Solving startY + upwardSpeed * t - gravity * t * t / 2 = floorY for
    // the later of the two times.
    final discriminant =
        upwardSpeed * upwardSpeed + 2 * Tuning.gravity * (startY - floorY);
    if (discriminant <= 0) return 0;
    return math.max(
      0,
      (upwardSpeed + math.sqrt(discriminant)) / Tuning.gravity,
    );
  }

  /// [solve] refines the elevation at most this many times, and stops as
  /// soon as it changes by less than the tolerance (radians).
  static const int _maxPitchIterations = 24;
  static const double _pitchTolerance = 1e-8;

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
    final solution = into ?? AimSolution();
    final origin = rest ?? defaultRest;
    final pull = power.clamp(0.0, 1.0);
    final launchSpeed = speed(pull);
    final launchSpeedSquared = launchSpeed * launchSpeed;
    const gravity = Tuning.gravity;

    final dx = target.x - origin.x;
    final dz = target.z - origin.z;
    var yawDeg = math.atan2(dx, -dz) / _degreesToRadians;
    var isYawLimited = false;
    if (yawDeg.abs() > Tuning.maxYawDeg) {
      yawDeg = yawDeg.clamp(-Tuning.maxYawDeg, Tuning.maxYawDeg);
      isYawLimited = true;
    }
    // The pouch goes straight back along the shot, so the heading from the
    // pouch is the heading from its rest; only the distance and the height
    // of the launch point depend on the elevation, and that is iterated.
    final groundDistanceFromRest = math.sqrt(dx * dx + dz * dz);
    final pullBackDistance = Tuning.maxStretch * pull;
    const minPitch = Tuning.minPitchDeg * _degreesToRadians;
    const maxPitch = Tuning.maxPitchDeg * _degreesToRadians;

    // First guess: straight at the target, and as long in the air as a
    // level shot would be.
    var pitch = math
        .atan2(
          target.y - origin.y,
          math.max(groundDistanceFromRest, _minGroundDistance),
        )
        .clamp(minPitch, maxPitch);
    var flightSeconds = groundDistanceFromRest / launchSpeed;
    var isShort = false;
    var isPitchLimited = false;
    for (var i = 0; i < _maxPitchIterations; i++) {
      // Ground distance and rise from the launch point, which is the pouch
      // pulled back along the current guess.
      final groundDistance = math.max(
        groundDistanceFromRest + pullBackDistance * math.cos(pitch),
        _minGroundDistance,
      );
      final rise =
          target.y -
          (origin.y - pullBackDistance * math.sin(pitch)) +
          _upwardSpeedShortfall * flightSeconds;
      // The textbook launch angle through a point: the arc exists when
      // this is not negative.
      final discriminant =
          launchSpeedSquared * launchSpeedSquared -
          gravity *
              (gravity * groundDistance * groundDistance +
                  2 * rise * launchSpeedSquared);
      double nextPitch;
      if (discriminant >= 0) {
        isShort = false;
        // Of the two arcs through the point, the low one.
        nextPitch = math.atan(
          (launchSpeedSquared - math.sqrt(discriminant)) /
              (gravity * groundDistance),
        );
      } else {
        // Out of reach: the elevation that carries farthest along the
        // sight line, halfway between it and straight up.
        isShort = true;
        nextPitch = math.pi / 4 + math.atan2(rise, groundDistance) / 2;
      }
      isPitchLimited = nextPitch < minPitch || nextPitch > maxPitch;
      nextPitch = nextPitch.clamp(minPitch, maxPitch);
      flightSeconds = groundDistance / (launchSpeed * math.cos(nextPitch));
      final hasConverged = (nextPitch - pitch).abs() < _pitchTolerance;
      pitch = nextPitch;
      if (hasConverged) break;
    }

    final AimReach reach;
    if (isShort) {
      reach = AimReach.short;
    } else if (isPitchLimited || isYawLimited) {
      reach = AimReach.limited;
    } else {
      reach = AimReach.onTarget;
    }
    solution
      ..yawDeg = yawDeg
      ..pitchDeg = pitch / _degreesToRadians
      ..power = pull
      ..reach = reach;
    if (reach == AimReach.onTarget) {
      solution.flightSeconds = flightSeconds;
    } else {
      solution.flightSeconds = timeToHeight(
        origin.y - pullBackDistance * math.sin(pitch),
        launchSpeed * math.sin(pitch),
        floorY,
      );
    }
    return solution;
  }

  /// [aimAt] refines the pull at most this many times, and stops as soon
  /// as it changes by less than the tolerance.
  static const int _maxPowerIterations = 16;
  static const double _powerTolerance = 1e-5;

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
        math.atan2(target.x - origin.x, -(target.z - origin.z)) /
        _degreesToRadians;
    final pitch = pitchDeg * _degreesToRadians;
    final cosPitch = math.cos(pitch);
    // The launch point moves back with the pull, so iterate to a fixed point.
    var power = 0.5;
    for (var i = 0; i < _maxPowerIterations; i++) {
      final aim = SlingAim(yawDeg: yawDeg, pitchDeg: pitchDeg, power: power);
      final launchPoint = pouchPosition(origin, aim);
      final dx = target.x - launchPoint.x;
      final dz = target.z - launchPoint.z;
      final groundDistance = math.sqrt(dx * dx + dz * dz);
      final rise = target.y - launchPoint.y;
      // The textbook speed that carries a rock through a point at a given
      // elevation; there is none when the point is above the line of fire.
      final denominator =
          2 * cosPitch * cosPitch * (groundDistance * math.tan(pitch) - rise);
      if (denominator <= 0) return null;
      final neededSpeed = math.sqrt(
        Tuning.gravity * groundDistance * groundDistance / denominator,
      );
      final nextPower =
          (neededSpeed - Tuning.launchSpeedMin) /
          (Tuning.launchSpeedMax - Tuning.launchSpeedMin);
      final hasConverged = (nextPower - power).abs() < _powerTolerance;
      power = nextPower;
      if (hasConverged) break;
      // Far outside what the sling can do: give up.
      if (power < -0.5 || power > 1.5) return null;
    }
    if (power < 0 || power > 1) return null;
    return SlingAim(yawDeg: yawDeg, pitchDeg: pitchDeg, power: power);
  }
}
