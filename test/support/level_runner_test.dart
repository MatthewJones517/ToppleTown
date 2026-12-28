// The level runner's frames: with more than one physics step in a frame,
// the rules must not hear about a collision until the frame is over, which
// is how the live game runs on a 60 Hz display. Each test sets stepsPerFrame
// itself, so --dart-define=STEPS_PER_FRAME does not change what is checked.

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'level_runner.dart';

/// Open ground, with one villager far off to the side so the level is live.
LevelSpec _field() => LevelSpec(
  id: 'field',
  name: 'Field',
  blocks: const [],
  villagers: [VillagerSpec(VillagerKind.farmer, vm.Vector3(9, 0.45, -32))],
  maxShots: 3,
  threeStarShots: 1,
  twoStarShots: 2,
  focus: vm.Vector3(0, 1, -20),
);

const SlingAim _lob = SlingAim(yawDeg: 0, pitchDeg: 10, power: 0.4);

/// How many steps [_lobAtGround] watches the rock for before giving up.
const int _maxStepsWatched = 600;

/// A runner on the open field with [_lob] just released, straight through
/// the sim so that no step has run yet.
Future<LevelRunner> _loadFieldAndFireLob(int stepsPerFrame) async {
  final runner = await LevelRunner.load(_field(), stepsPerFrame: stepsPerFrame);
  expect(
    runner.sim.fire(
      Sling.pouchPosition(Sling.defaultRest, _lob),
      Sling.velocity(_lob),
      power: _lob.power,
    ),
    isTrue,
  );
  return runner;
}

/// Lobs a rock at the ground and counts steps from the release.
///
/// `landedStep` is the step in which the rock touched down, read from the
/// solver: gravity only ever lowers its vertical speed in flight, so the
/// first step that raises it is the bounce. `heardStep` is the first step
/// after which the rules knew ([SimRock.hasHit] is only ever set by a
/// collision event).
///
/// Frames start at the release, so with two steps to a frame the odd steps
/// open a frame and the even ones close it. [oneStepFrameFirst] plays the
/// first step as a frame of its own, which swaps that around.
Future<({int landedStep, int heardStep})> _lobAtGround({
  required int stepsPerFrame,
  bool oneStepFrameFirst = false,
}) async {
  final runner = await _loadFieldAndFireLob(stepsPerFrame);
  final rock = runner.sim.rock!;
  const notYet = -1;
  var stepsTaken = 0;
  var landedStep = notYet;
  var heardStep = notYet;
  var previousSpeedY = rock.body.linearVelocity.y;

  // Looks at the rock after a step. Returns true when there is nothing
  // left to wait for.
  bool noteWhatTheStepDid() {
    final speedY = rock.body.linearVelocity.y;
    final bounced = speedY > previousSpeedY;
    if (landedStep == notYet && bounced) landedStep = stepsTaken;
    previousSpeedY = speedY;
    if (heardStep == notYet && rock.hasHit) heardStep = stepsTaken;
    return heardStep != notYet || stepsTaken >= _maxStepsWatched;
  }

  if (oneStepFrameFirst) {
    await runner.step();
    stepsTaken++;
    noteWhatTheStepDid();
  }
  // runUntil asks before its first step too, so the count goes up only
  // when it is about to take another one.
  await runner.runUntil(() {
    final isDone = noteWhatTheStepDid();
    if (!isDone) stepsTaken++;
    return isDone;
  });
  runner.dispose();
  expect(landedStep, greaterThan(1), reason: 'the rock never landed');
  expect(
    heardStep,
    greaterThan(0),
    reason: 'the rules never heard of the landing',
  );
  return (landedStep: landedStep, heardStep: heardStep);
}

void main() {
  test('one step per frame: a hit is known right after its step', () async {
    final flight = await _lobAtGround(stepsPerFrame: 1);
    expect(flight.heardStep, flight.landedStep);
  });

  test(
    'two steps per frame: a hit is not known until the frame ends',
    () async {
      // The flight is the same in every run, so the one-step run says which
      // step the rock lands in, and from that which runs put that step first
      // in its frame and which put it last.
      final landedStep = (await _lobAtGround(stepsPerFrame: 1)).landedStep;

      final opensFrame = await _lobAtGround(
        stepsPerFrame: 2,
        oneStepFrameFirst: landedStep.isEven,
      );
      expect(opensFrame.landedStep, landedStep);
      expect(
        opensFrame.heardStep,
        landedStep + 1,
        reason:
            'the hit came in the first step of a frame, so the rules '
            'should have run one more step before hearing of it',
      );

      final closesFrame = await _lobAtGround(
        stepsPerFrame: 2,
        oneStepFrameFirst: landedStep.isOdd,
      );
      expect(closesFrame.landedStep, landedStep);
      expect(closesFrame.heardStep, landedStep);
    },
  );

  test('a helper that stops part-way through a frame still delivers', () async {
    final landedStep = (await _lobAtGround(stepsPerFrame: 1)).landedStep;
    final runner = await _loadFieldAndFireLob(2);
    final rock = runner.sim.rock!;
    // Stop on the landing step, arranged to be the first step of its frame.
    if (landedStep.isEven) await runner.step();
    await runner.step(landedStep.isEven ? landedStep - 1 : landedStep);
    expect(rock.hasHit, isTrue);
    runner.dispose();
  });
}
