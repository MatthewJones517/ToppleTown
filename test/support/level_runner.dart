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
//     expect(stability.isStable, isTrue, reason: '$stability');
//
//     // 2. Fire. Yaw 0 is straight downrange, positive is to the right (+X);
//     //    pitch is elevation in degrees; power is the pull, 0 to 1.
//     final shot = await runner.fire(yawDeg: -3, pitchDeg: 20, power: 0.62);
//     print(shot);                      // knock-outs, blocks moved, time...
//
//     // Or let the runner work out the pull that lands on a point:
//     final second = await runner.fireAt(vm.Vector3(5, 1.5, -26), pitchDeg: 14);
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
// - The game hears about collisions once a frame, not once a physics step.
//   By default the runner plays frames of one step (a 120 Hz display). To
//   run a file as a 60 Hz display would, two steps to a frame:
//     flutter test --dart-define=STEPS_PER_FRAME=2 test/game/my_level_test.dart
//   or pass stepsPerFrame to LevelRunner.load. See [LevelRunner.step].

import 'dart:math' as math;

import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/game_sim.dart';
import 'package:topple_town/game/sling.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'headless_physics.dart';

export 'package:topple_town/game/game_sim.dart';
export 'package:topple_town/game/sling.dart';

class StabilityReport {
  StabilityReport({
    required this.levelId,
    required this.seconds,
    required this.settleInSeconds,
    required this.maxDrift,
    required this.maxSink,
    required this.maxTiltDegrees,
    required this.maxSpeed,
    required this.worstBody,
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
  final String worstBody;
  final List<Knockout> knockouts;
  final bool allAsleep;
  final double driftTolerance;
  final double sinkTolerance;
  final double tiltToleranceDegrees;

  bool get isStable =>
      maxDrift <= driftTolerance &&
      maxSink <= sinkTolerance &&
      maxTiltDegrees <= tiltToleranceDegrees &&
      knockouts.isEmpty &&
      allAsleep;

  @override
  String toString() =>
      '[$levelId] ${isStable ? 'STABLE' : 'UNSTABLE'}: '
      'ready after ${settleInSeconds.toStringAsFixed(2)}s, then watched '
      '${seconds.toStringAsFixed(1)}s; max sideways drift '
      '${(maxDrift * 1000).toStringAsFixed(1)} mm, max sink '
      '${(maxSink * 1000).toStringAsFixed(1)} mm, max tilt '
      '${maxTiltDegrees.toStringAsFixed(2)} deg (worst: $worstBody), top speed '
      '${maxSpeed.toStringAsFixed(3)} m/s, '
      '${allAsleep ? 'all asleep' : 'STILL AWAKE'}, '
      '${knockouts.isEmpty ? 'nobody hurt' : 'HURT: ${knockouts.join('; ')}'}';
}

class ShotReport {
  ShotReport({
    required this.shotNumber,
    required this.aim,
    required this.wasFired,
    required this.knockouts,
    required this.villagersRemaining,
    required this.blocksDisplaced,
    required this.blocksBroken,
    required this.rockHitSomething,
    required this.secondsToRest,
    required this.score,
    required this.phase,
    required this.result,
  });

  final int shotNumber;
  final SlingAim aim;

  /// False when the sim refused the shot (not ready, or out of rocks).
  final bool wasFired;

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
  final double secondsToRest;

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
      ..write(wasFired ? '' : 'NOT FIRED (${phase.name}) ')
      ..write(rockHitSomething ? '' : 'missed everything, ')
      ..write('${knockouts.length} knocked out')
      ..write(
        knockouts.isEmpty
            ? ''
            : ' (${knockouts.map((knockout) => '#${knockout.villagerIndex} ${knockout.cause.name}').join(', ')})',
      )
      ..write(', $villagersRemaining left, $blocksDisplaced blocks displaced, ')
      ..write(
        '$blocksBroken broken, rest after ${secondsToRest.toStringAsFixed(2)}s, ',
      )
      ..write('score $score, now ${phase.name}');
    final levelResult = result;
    if (levelResult != null) {
      buffer.write(
        ' => ${levelResult.cleared ? 'CLEARED' : 'FAILED'} with '
        '${levelResult.shotsUsed}/${levelResult.shotsAllowed} '
        'rocks, ${levelResult.stars} stars, ${levelResult.score} points',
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

/// How far the bodies of a level have moved from where its spec put them:
/// the running maxima that [LevelRunner.checkStability] reports.
class _MovementFromSpec {
  _MovementFromSpec({
    required this.driftTolerance,
    required this.sinkTolerance,
    required this.tiltToleranceDegrees,
  });

  final double driftTolerance;
  final double sinkTolerance;
  final double tiltToleranceDegrees;

  double maxDrift = 0.0;
  double maxSink = 0.0;
  double maxTiltDegrees = 0.0;
  bool allAsleep = true;

  /// Which body moved the most, and by how much.
  String worstBody = 'nothing moved';

  /// How badly the [worstBody] moved: its drift, sink and tilt, each as a
  /// fraction of its tolerance, added up.
  double _worstSeverity = 0.0;

  /// Takes in one body: where the spec put it and where it is now.
  void measure({
    required String name,
    required vm.Vector3 specPosition,
    required vm.Quaternion specRotation,
    required vm.Vector3 position,
    required vm.Quaternion rotation,
    required bool isAsleep,
  }) {
    final dx = position.x - specPosition.x;
    final dz = position.z - specPosition.z;
    final drift = math.sqrt(dx * dx + dz * dz);
    final sink = (position.y - specPosition.y).abs();
    final tiltDegrees = _turnBetweenDegrees(specRotation, rotation);
    maxDrift = math.max(maxDrift, drift);
    maxSink = math.max(maxSink, sink);
    maxTiltDegrees = math.max(maxTiltDegrees, tiltDegrees);
    final severity =
        drift / driftTolerance +
        sink / sinkTolerance +
        tiltDegrees / tiltToleranceDegrees;
    if (severity > _worstSeverity) {
      _worstSeverity = severity;
      worstBody =
          '$name drift ${(drift * 1000).toStringAsFixed(1)} mm, '
          'sink ${(sink * 1000).toStringAsFixed(1)} mm, '
          'tilt ${tiltDegrees.toStringAsFixed(2)} deg';
    }
    if (!isAsleep) allAsleep = false;
  }

  /// Takes in a body that no longer exists: nothing can have moved more.
  void recordDestroyed(String name) {
    maxDrift = double.infinity;
    worstBody = '$name was destroyed';
    _worstSeverity = double.infinity;
  }

  /// The angle of the single turn that takes [from] to [to], in degrees.
  static double _turnBetweenDegrees(vm.Quaternion from, vm.Quaternion to) {
    // The dot product of two rotations is the cosine of half the angle
    // between them. Its sign means nothing (q and -q are the same turn), and
    // rounding can push it a hair past 1, where acos has no answer.
    final cosHalfAngle =
        (from.x * to.x + from.y * to.y + from.z * to.z + from.w * to.w)
            .abs()
            .clamp(0.0, 1.0);
    return 2 * math.acos(cosHalfAngle) * 180 / math.pi;
  }
}

class LevelRunner {
  LevelRunner._(this.spec, this.physics, this.sim, this.stepsPerFrame);

  /// [checkStability] reads the speeds of the bodies on one step in this
  /// many.
  static const int _stepsBetweenSpeedSamples = 6;

  /// What [stepsPerFrame] is when a test does not say: one, unless the run
  /// was started with `--dart-define=STEPS_PER_FRAME=2`, which puts a whole
  /// test file on a 60 Hz display without editing it.
  static const int defaultStepsPerFrame = int.fromEnvironment(
    'STEPS_PER_FRAME',
    defaultValue: 1,
  );

  /// Builds [spec] in a fresh headless world. With [settle] (the default)
  /// it also runs the level until it reports ready. [stepsPerFrame] is how
  /// many physics steps make one frame; see [step].
  static Future<LevelRunner> load(
    LevelSpec spec, {
    int index = 0,
    bool settle = true,
    int stepsPerFrame = defaultStepsPerFrame,
  }) async {
    if (stepsPerFrame < 1) {
      throw ArgumentError.value(stepsPerFrame, 'stepsPerFrame', 'must be >= 1');
    }
    final physics = HeadlessPhysics();
    final sim = GameSim(root: physics.root, physics: physics.world);
    final runner = LevelRunner._(spec, physics, sim, stepsPerFrame);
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
    int stepsPerFrame = defaultStepsPerFrame,
  }) async {
    final runner = await LevelRunner.load(spec, stepsPerFrame: stepsPerFrame);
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

  /// Physics steps in one frame. The live game steps physics 120 times a
  /// second, so this is 1 for a display at 120 Hz or faster and 2 at 60 Hz.
  final int stepsPerFrame;

  /// Steps taken in the frame that is still open (0 between frames).
  int _stepsThisFrame = 0;

  /// Every [GameEvent] the sim has emitted, oldest first.
  final List<GameEvent> events = [];
  final List<ShotReport> shots = [];
  double _settleInSeconds = 0;

  double get fixedTimestep => physics.fixedTimestep;

  /// One physics step: the rules, then the solver. Returns true when that
  /// step was the last of its frame, which is when the caller has to
  /// deliver the collision events with `await physics.pump()`.
  ///
  /// This is not async on purpose. Collision events travel on streams, and
  /// any await, even of something already finished, lets some of them
  /// through. The steps of one frame have to run with no await between
  /// them, as they do in the engine's loop.
  bool _stepOnce() {
    sim.fixedStep(physics.fixedTimestep);
    physics.step();
    if (++_stepsThisFrame < stepsPerFrame) return false;
    _stepsThisFrame = 0;
    return true;
  }

  /// Delivers the collision events of a frame that was left part-way.
  ///
  /// Every helper that steps ends with this, so none of them hands back a
  /// sim that has not heard about its last step: the caller's own await
  /// would let an unknown part of those events through, a state the live
  /// game is never in. The part-way frame simply counts as a short one (the
  /// live game has those too, whenever a frame owes fewer steps), and the
  /// next step starts a new frame. With one step per frame no frame is ever
  /// left part-way and this does nothing.
  Future<void> _endFrame() async {
    if (_stepsThisFrame == 0) return;
    _stepsThisFrame = 0;
    await physics.pump();
  }

  /// Advances [steps] fixed steps in frames of [stepsPerFrame].
  ///
  /// Every step runs the rules and then the solver, as in the live game.
  /// Collision events reach the rules only after the last step of a frame:
  /// the live game runs all the steps a frame owes back to back and the
  /// events arrive afterwards. So with two steps per frame the rules run
  /// the second step without knowing what the first one hit. With one step
  /// per frame (the default) events arrive after every step.
  ///
  /// The last frame is cut short when [steps] does not fill it (see
  /// [_endFrame]), so stepping one step per call gives one-step frames
  /// whatever [stepsPerFrame] is. Use [runUntil] to look at the sim after
  /// each step of whole frames.
  Future<void> step([int steps = 1]) async {
    for (var i = 0; i < steps; i++) {
      if (_stepOnce()) await physics.pump();
    }
    await _endFrame();
  }

  Future<void> advance(double seconds) =>
      step((seconds / physics.fixedTimestep).round());

  /// Steps until [done] is true or [maxSeconds] pass. Returns the simulated
  /// seconds it took.
  ///
  /// [done] is asked after every step. After a step that did not end its
  /// frame it sees the sim as the rules will see it on the next step: moved
  /// on, but not yet told about that step's collisions.
  Future<double> runUntil(
    bool Function() done, {
    double maxSeconds = 30,
  }) async {
    final start = sim.time;
    while (!done() && sim.time - start < maxSeconds) {
      if (_stepOnce()) await physics.pump();
    }
    await _endFrame();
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
      // Speeds and sleep come straight from the solver, so sampling them in
      // the middle of a frame is fine.
      if (_stepOnce()) await physics.pump();
      if (i % _stepsBetweenSpeedSamples != 0) continue;
      maxSpeed = math.max(maxSpeed, _fastestAwakeBodySpeed());
    }
    // The knock-outs reported below come from collision events.
    await _endFrame();

    final movement = _MovementFromSpec(
      driftTolerance: driftTolerance,
      sinkTolerance: sinkTolerance,
      tiltToleranceDegrees: tiltToleranceDegrees,
    );
    _measureBlocks(movement);
    _measureVillagers(movement);
    return StabilityReport(
      levelId: spec.id,
      seconds: seconds,
      settleInSeconds: _settleInSeconds,
      maxDrift: movement.maxDrift,
      maxSink: movement.maxSink,
      maxTiltDegrees: movement.maxTiltDegrees,
      maxSpeed: maxSpeed,
      worstBody: movement.worstBody,
      knockouts: List.of(sim.knockouts),
      allAsleep: movement.allAsleep,
      driftTolerance: driftTolerance,
      sinkTolerance: sinkTolerance,
      tiltToleranceDegrees: tiltToleranceDegrees,
    );
  }

  /// The speed of the fastest block or villager that is in play and awake
  /// (zero when everything sleeps).
  double _fastestAwakeBodySpeed() {
    var fastest = 0.0;
    for (final block in sim.blocks) {
      if (!block.alive || block.body.isSleeping) continue;
      fastest = math.max(fastest, block.body.linearVelocity.length);
    }
    for (final villager in sim.villagers) {
      if (!villager.isStanding || villager.body.isSleeping) continue;
      fastest = math.max(fastest, villager.body.linearVelocity.length);
    }
    return fastest;
  }

  void _measureBlocks(_MovementFromSpec movement) {
    for (final block in sim.blocks) {
      final name = 'block ${block.index} (${block.kind.name})';
      if (!block.alive) {
        movement.recordDestroyed(name);
        continue;
      }
      final (position, rotation) = block.body.readSimulationPose();
      movement.measure(
        name: name,
        specPosition: block.spec.position,
        specRotation: block.spec.rotation,
        position: position,
        rotation: rotation,
        isAsleep: block.body.isSleeping,
      );
    }
  }

  void _measureVillagers(_MovementFromSpec movement) {
    for (final villager in sim.villagers) {
      if (villager.state == VillagerState.gone) continue;
      final (position, rotation) = villager.body.readSimulationPose();
      // A villager's spec gives only the way it faces: a turn about +Y.
      final specRotation = vm.Quaternion.axisAngle(
        vm.Vector3(0, 1, 0),
        villager.spec.yawDegrees * math.pi / 180,
      );
      movement.measure(
        name: 'villager ${villager.index} (${villager.spec.kind.name})',
        specPosition: villager.spec.position,
        specRotation: specRotation,
        position: position,
        rotation: rotation,
        isAsleep: villager.body.isSleeping,
      );
    }
  }

  /// Fires one rock and runs until the next shot is allowed or the level
  /// is decided. [yaw] and [pitch] are degrees, [power] is 0 to 1.
  Future<ShotReport> fire({
    double yawDeg = 0,
    double pitchDeg = 20,
    required double power,
  }) => fireAim(SlingAim(yawDeg: yawDeg, pitchDeg: pitchDeg, power: power));

  /// Fires so that the rock's free flight passes through [target].
  /// Throws when no pull reaches it at this [pitch].
  Future<ShotReport> fireAt(vm.Vector3 target, {double pitchDeg = 20}) {
    final aim = Sling.aimAt(target, pitchDeg: pitchDeg);
    if (aim == null) {
      throw ArgumentError('No pull reaches $target at pitch $pitchDeg');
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
    var rockHitSomething = false;
    if (fired) {
      final rock = sim.rock;
      await runUntil(() {
        if (rock != null && rock.hasHit) rockHitSomething = true;
        final isShotStillPlayingOut =
            sim.phase == SimPhase.flying || sim.phase == SimPhase.settling;
        return !isShotStillPlayingOut;
      }, maxSeconds: 40);
      // runUntil may have delivered the last step's events after it last
      // asked, when that step left a frame part-way.
      if (rock != null && rock.hasHit) rockHitSomething = true;
    }
    final report = ShotReport(
      shotNumber: sim.shotsUsed,
      aim: aim,
      wasFired: fired,
      knockouts: sim.knockouts.sublist(knockoutsBefore),
      villagersRemaining: sim.villagersRemaining,
      blocksDisplaced: fired ? sim.countDisplacedBlocks() : 0,
      blocksBroken: sim.glassBroken + sim.tntDetonated - brokenBefore,
      rockHitSomething: rockHitSomething,
      secondsToRest: sim.time - start,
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
