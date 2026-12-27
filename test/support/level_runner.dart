// Headless level runner: load a LevelSpec, check that it stands still, fire
// scripted shots and read what happened. No window, no GPU; runs under
// `flutter test` against the real Rapier solver and the real game rules
// (lib/game/game_sim.dart), so what it reports is what the game will do.
//
// HOW TO USE (level designers start here)
//
//   import '../support/level_runner.dart';
//
//   test('my level', () async {
//     final runner = await LevelRunner.load(myLevel());
//
//     // 1. Does it stand? Runs the level untouched for a few seconds with
//     //    villagers vulnerable, and reports drift, sleep and any knock-out.
//     final stability = await runner.checkStability();
//     print(stability);                 // one readable paragraph
//     expect(stability.stable, isTrue, reason: '$stability');
//
//     // 2. Fire. Yaw 0 is straight downrange, positive is to the right (+X);
//     //    pitch is elevation in degrees; power is the pull, 0 to 1.
//     final shot = await runner.fire(yaw: -3, pitch: 20, power: 0.62);
//     print(shot);                      // knock-outs, blocks moved, time...
//
//     // Or let the runner work out the pull that lands on a point:
//     final second = await runner.fireAt(vm.Vector3(5, 1.5, -26), pitch: 14);
//
//     print(runner.summary());          // the whole game so far
//     runner.dispose();
//   });
//
// One call does all of it and prints as it goes:
//
//   final report = await LevelRunner.play(myLevel(), [
//     const SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.6),
//     const SlingAim(yawDeg: 11, pitchDeg: 14, power: 0.8),
//   ], log: print);
//
// Run one file with:  flutter test test/game/my_level_test.dart
// A level costs a few hundred milliseconds per simulated shot.
//
// Notes
// - Everything is deterministic: the same level and shots give the same
//   report every run on this machine.
// - `fire` returns when the game would let the player shoot again (or has
//   been won or lost), which is also when the next `fire` is allowed.
// - The rock leaves from where the pouch is for that aim, exactly as in the
//   game; the pouch rest position is the art kit's (Sling.defaultRest).
// - For a level to count as stable: nothing drifts sideways more than 2 cm,
//   sinks more than 5 cm or turns more than 2 degrees, nobody is knocked
//   out, and every body is asleep at the end of the check.

import 'dart:math' as math;

import 'package:slingshot/game/contract/hud.dart';
import 'package:slingshot/game/contract/level_spec.dart';
import 'package:slingshot/game/game_sim.dart';
import 'package:slingshot/game/sling.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'headless_physics.dart';

export 'package:slingshot/game/game_sim.dart';
export 'package:slingshot/game/sling.dart';

class StabilityReport {
  StabilityReport({
    required this.levelId,
    required this.seconds,
    required this.settleInSeconds,
    required this.maxDrift,
    required this.maxSink,
    required this.maxTiltDegrees,
    required this.maxSpeed,
    required this.worst,
    required this.knockouts,
    required this.allAsleep,
    required this.driftTolerance,
    required this.sinkTolerance,
    required this.tiltToleranceDegrees,
  });

  final String levelId;

  /// Simulated seconds watched after the level reported ready.
  final double seconds;

  /// How long the level took to report ready after loading.
  final double settleInSeconds;

  /// Farthest any block or villager ended sideways from where the spec put
  /// it.
  final double maxDrift;

  /// Largest vertical change. A resting contact sinks a millimeter or two
  /// under the solver, so the top of a tall stack ends a little low; that is
  /// normal and has its own, looser tolerance.
  final double maxSink;
  final double maxTiltDegrees;

  /// Fastest anything moved during the check.
  final double maxSpeed;

  /// Which body drifted or tilted the most.
  final String worst;
  final List<Knockout> knockouts;
  final bool allAsleep;
  final double driftTolerance;
  final double sinkTolerance;
  final double tiltToleranceDegrees;

  bool get stable =>
      maxDrift <= driftTolerance &&
      maxSink <= sinkTolerance &&
      maxTiltDegrees <= tiltToleranceDegrees &&
      knockouts.isEmpty &&
      allAsleep;

  @override
  String toString() =>
      '[$levelId] ${stable ? 'STABLE' : 'UNSTABLE'}: '
      'ready after ${settleInSeconds.toStringAsFixed(2)}s, then watched '
      '${seconds.toStringAsFixed(1)}s; max sideways drift '
      '${(maxDrift * 1000).toStringAsFixed(1)} mm, max sink '
      '${(maxSink * 1000).toStringAsFixed(1)} mm, max tilt '
      '${maxTiltDegrees.toStringAsFixed(2)} deg (worst: $worst), top speed '
      '${maxSpeed.toStringAsFixed(3)} m/s, '
      '${allAsleep ? 'all asleep' : 'STILL AWAKE'}, '
      '${knockouts.isEmpty ? 'nobody hurt' : 'HURT: ${knockouts.join('; ')}'}';
}

class ShotReport {
  ShotReport({
    required this.shotNumber,
    required this.aim,
    required this.fired,
    required this.knockouts,
    required this.villagersRemaining,
    required this.blocksDisplaced,
    required this.blocksBroken,
    required this.rockHitSomething,
    required this.timeToRest,
    required this.score,
    required this.phase,
    required this.result,
  });

  final int shotNumber;
  final SlingAim aim;

  /// False when the sim refused the shot (not ready, or out of rocks).
  final bool fired;

  /// Knock-outs caused by this shot.
  final List<Knockout> knockouts;
  final int villagersRemaining;

  /// Blocks that ended more than 25 cm from where they were at release.
  final int blocksDisplaced;

  /// Glass shattered plus TNT set off by this shot.
  final int blocksBroken;
  final bool rockHitSomething;

  /// Simulated seconds from release until the game allowed the next shot
  /// (or declared the result).
  final double timeToRest;

  /// Running score after this shot (the final score once [result] is set).
  final int score;
  final SimPhase phase;

  /// Set when this shot ended the level.
  final LevelResult? result;

  bool get won => phase == SimPhase.won;
  bool get lost => phase == SimPhase.lost;

  @override
  String toString() {
    final buffer = StringBuffer()
      ..write('shot $shotNumber $aim: ')
      ..write(fired ? '' : 'NOT FIRED (${phase.name}) ')
      ..write(rockHitSomething ? '' : 'missed everything, ')
      ..write('${knockouts.length} knocked out')
      ..write(
        knockouts.isEmpty
            ? ''
            : ' (${knockouts.map((k) => '#${k.villager} ${k.cause.name}').join(', ')})',
      )
      ..write(', $villagersRemaining left, $blocksDisplaced blocks displaced, ')
      ..write(
        '$blocksBroken broken, rest after ${timeToRest.toStringAsFixed(2)}s, ',
      )
      ..write('score $score, now ${phase.name}');
    final r = result;
    if (r != null) {
      buffer.write(
        ' => ${r.cleared ? 'CLEARED' : 'FAILED'} with ${r.shotsUsed}/${r.shotsAllowed} '
        'rocks, ${r.stars} stars, ${r.score} points',
      );
    }
    return buffer.toString();
  }
}

/// Everything [LevelRunner.play] did.
class LevelReport {
  LevelReport(this.stability, this.shots, this.result);

  final StabilityReport stability;
  final List<ShotReport> shots;

  /// Null when the shots given did not finish the level.
  final LevelResult? result;

  @override
  String toString() => [stability, ...shots].join('\n');
}

class LevelRunner {
  LevelRunner._(this.spec, this.physics, this.sim);

  /// Builds [spec] in a fresh headless world. With [settle] (the default)
  /// it also runs the level until it reports ready.
  static Future<LevelRunner> load(
    LevelSpec spec, {
    int index = 0,
    bool settle = true,
  }) async {
    final physics = HeadlessPhysics();
    final sim = GameSim(root: physics.root, physics: physics.world);
    final runner = LevelRunner._(spec, physics, sim);
    sim.onEvent = runner.events.add;
    sim.loadLevel(spec, index: index);
    await physics.pump();
    if (settle) await runner.settleIn();
    return runner;
  }

  /// Loads [spec], checks stability, fires [shots] in order (stopping when
  /// the level ends) and returns the lot. Disposes the world afterwards.
  static Future<LevelReport> play(
    LevelSpec spec,
    List<SlingAim> shots, {
    void Function(Object line)? log,
  }) async {
    final runner = await LevelRunner.load(spec);
    try {
      final stability = await runner.checkStability();
      log?.call(stability);
      final reports = <ShotReport>[];
      for (final aim in shots) {
        if (runner.sim.phase != SimPhase.ready) break;
        final report = await runner.fireAim(aim);
        log?.call(report);
        reports.add(report);
      }
      return LevelReport(stability, reports, runner.sim.result);
    } finally {
      runner.dispose();
    }
  }

  final LevelSpec spec;
  final HeadlessPhysics physics;
  final GameSim sim;

  /// Every [GameEvent] the sim has emitted, oldest first.
  final List<GameEvent> events = [];
  final List<ShotReport> shots = [];
  double _settleInSeconds = 0;

  double get fixedTimestep => physics.fixedTimestep;

  /// Advances [steps] fixed steps, running the rules before each and
  /// delivering collision events after each, as the live game does.
  Future<void> step([int steps = 1]) async {
    final dt = physics.fixedTimestep;
    for (var i = 0; i < steps; i++) {
      sim.fixedStep(dt);
      physics.step();
      await physics.pump();
    }
  }

  Future<void> advance(double seconds) =>
      step((seconds / physics.fixedTimestep).round());

  /// Steps until [done] is true or [maxSeconds] pass. Returns the simulated
  /// seconds it took.
  Future<double> runUntil(
    bool Function() done, {
    double maxSeconds = 30,
  }) async {
    final start = sim.time;
    while (!done() && sim.time - start < maxSeconds) {
      await step();
    }
    return sim.time - start;
  }

  /// Runs a freshly loaded level until it reports ready.
  Future<double> settleIn() async {
    _settleInSeconds = await runUntil(() => sim.phase != SimPhase.settlingIn);
    return _settleInSeconds;
  }

  /// Watches the untouched level for [seconds] with villagers vulnerable.
  /// Call it right after [load], before any shot.
  Future<StabilityReport> checkStability({
    double seconds = 6,
    double driftTolerance = 0.02,
    double sinkTolerance = 0.05,
    double tiltToleranceDegrees = 2,
  }) async {
    if (sim.phase == SimPhase.settlingIn) await settleIn();
    sim.arm();
    var maxSpeed = 0.0;
    final steps = (seconds / physics.fixedTimestep).round();
    for (var i = 0; i < steps; i++) {
      await step();
      if (i % 6 != 0) continue;
      for (final block in sim.blocks) {
        if (!block.alive || block.body.isSleeping) continue;
        maxSpeed = math.max(maxSpeed, block.body.linearVelocity.length);
      }
      for (final villager in sim.villagers) {
        if (!villager.isStanding || villager.body.isSleeping) continue;
        maxSpeed = math.max(maxSpeed, villager.body.linearVelocity.length);
      }
    }
    var maxDrift = 0.0;
    var maxSink = 0.0;
    var maxTilt = 0.0;
    var worst = 'nothing moved';
    var worstScore = 0.0;
    var allAsleep = true;
    void measure(
      String name,
      vm.Vector3 specPosition,
      vm.Quaternion specRotation,
      vm.Vector3 position,
      vm.Quaternion rotation,
      bool asleep,
    ) {
      final dx = position.x - specPosition.x;
      final dz = position.z - specPosition.z;
      final drift = math.sqrt(dx * dx + dz * dz);
      final sink = (position.y - specPosition.y).abs();
      final dot =
          (specRotation.x * rotation.x +
                  specRotation.y * rotation.y +
                  specRotation.z * rotation.z +
                  specRotation.w * rotation.w)
              .abs()
              .clamp(0.0, 1.0);
      final tilt = 2 * math.acos(dot) * 180 / math.pi;
      maxDrift = math.max(maxDrift, drift);
      maxSink = math.max(maxSink, sink);
      maxTilt = math.max(maxTilt, tilt);
      final score =
          drift / driftTolerance +
          sink / sinkTolerance +
          tilt / tiltToleranceDegrees;
      if (score > worstScore) {
        worstScore = score;
        worst =
            '$name drift ${(drift * 1000).toStringAsFixed(1)} mm, '
            'sink ${(sink * 1000).toStringAsFixed(1)} mm, '
            'tilt ${tilt.toStringAsFixed(2)} deg';
      }
      if (!asleep) allAsleep = false;
    }

    for (final block in sim.blocks) {
      if (!block.alive) {
        maxDrift = double.infinity;
        worst = 'block ${block.index} (${block.kind.name}) was destroyed';
        worstScore = double.infinity;
        continue;
      }
      final (position, rotation) = block.body.readSimulationPose();
      measure(
        'block ${block.index} (${block.kind.name})',
        block.spec.position,
        block.spec.rotation,
        position,
        rotation,
        block.body.isSleeping,
      );
    }
    for (final villager in sim.villagers) {
      if (villager.state == VillagerState.gone) continue;
      final (position, rotation) = villager.body.readSimulationPose();
      final yaw = vm.Quaternion.axisAngle(
        vm.Vector3(0, 1, 0),
        villager.spec.yawDegrees * math.pi / 180,
      );
      measure(
        'villager ${villager.index} (${villager.spec.kind.name})',
        villager.spec.position,
        yaw,
        position,
        rotation,
        villager.body.isSleeping,
      );
    }
    return StabilityReport(
      levelId: spec.id,
      seconds: seconds,
      settleInSeconds: _settleInSeconds,
      maxDrift: maxDrift,
      maxSink: maxSink,
      maxTiltDegrees: maxTilt,
      maxSpeed: maxSpeed,
      worst: worst,
      knockouts: List.of(sim.knockouts),
      allAsleep: allAsleep,
      driftTolerance: driftTolerance,
      sinkTolerance: sinkTolerance,
      tiltToleranceDegrees: tiltToleranceDegrees,
    );
  }

  /// Fires one rock and runs until the next shot is allowed or the level
  /// is decided. [yaw] and [pitch] are degrees, [power] is 0 to 1.
  Future<ShotReport> fire({
    double yaw = 0,
    double pitch = 20,
    required double power,
  }) => fireAim(SlingAim(yawDeg: yaw, pitchDeg: pitch, power: power));

  /// Fires so that the rock's free flight passes through [target].
  /// Throws when no pull reaches it at this [pitch].
  Future<ShotReport> fireAt(vm.Vector3 target, {double pitch = 20}) {
    final aim = Sling.aimAt(target, pitchDeg: pitch);
    if (aim == null) {
      throw ArgumentError('No pull reaches $target at pitch $pitch');
    }
    return fireAim(aim);
  }

  Future<ShotReport> fireAim(SlingAim aim) async {
    if (sim.phase == SimPhase.settlingIn) await settleIn();
    final knockoutsBefore = sim.knockouts.length;
    final brokenBefore = sim.glassBroken + sim.tntDetonated;
    final start = sim.time;
    final fired = sim.fire(
      Sling.pouchPosition(Sling.defaultRest, aim),
      Sling.velocity(aim),
      power: aim.power,
    );
    var hit = false;
    if (fired) {
      final rock = sim.rock;
      await runUntil(() {
        if (rock != null && rock.hasHit) hit = true;
        return sim.phase != SimPhase.flying && sim.phase != SimPhase.settling;
      }, maxSeconds: 40);
    }
    final report = ShotReport(
      shotNumber: sim.shotsUsed,
      aim: aim,
      fired: fired,
      knockouts: sim.knockouts.sublist(knockoutsBefore),
      villagersRemaining: sim.villagersRemaining,
      blocksDisplaced: fired ? sim.countDisplacedBlocks() : 0,
      blocksBroken: sim.glassBroken + sim.tntDetonated - brokenBefore,
      rockHitSomething: hit,
      timeToRest: sim.time - start,
      score: sim.result?.score ?? sim.score,
      phase: sim.phase,
      result: sim.result,
    );
    shots.add(report);
    return report;
  }

  /// The game so far, one line per shot.
  String summary() => [
    '[${spec.id}] ${sim.phase.name}: ${sim.shotsUsed}/${spec.maxShots} rocks, '
        '${sim.villagersRemaining}/${sim.villagersTotal} villagers left, '
        'score ${sim.result?.score ?? sim.score}',
    ...shots.map((shot) => '  $shot'),
  ].join('\n');

  void dispose() {
    sim.dispose();
    physics.dispose();
  }
}
