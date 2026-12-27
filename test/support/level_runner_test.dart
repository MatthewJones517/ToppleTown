// The level runner's frames: with more than one physics step in a frame,
// the rules must not hear about a collision until the frame is over, which
// is how the live game runs on a 60 Hz display. Each test sets stepsPerFrame
// itself, so --dart-define=STEPS_PER_FRAME does not change what is checked.

import 'package:flutter_test/flutter_test.dart';
import 'package:slingshot/game/contract/catalog.dart';
import 'package:slingshot/game/contract/level_spec.dart';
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

Future<LevelRunner> _fired(int stepsPerFrame) async {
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
/// `landed` is the step in which the rock touched down, read from the solver:
/// gravity only ever lowers its vertical speed in flight, so the first step
/// that raises it is the bounce. `heard` is the first step after which the
/// rules knew ([SimRock.hasHit] is only ever set by a collision event).
///
/// Frames start at the release, so with two steps to a frame the odd steps
/// open a frame and the even ones close it. [oneStepFrameFirst] plays the
/// first step as a frame of its own, which swaps that around.
Future<({int landed, int heard})> _lobAtGround({
  required int stepsPerFrame,
  bool oneStepFrameFirst = false,
}) async {
  final runner = await _fired(stepsPerFrame);
  final rock = runner.sim.rock!;
  var steps = 0;
  var landed = -1;
  var heard = -1;
  var speedY = rock.body.linearVelocity.y;
  bool look() {
    final now = rock.body.linearVelocity.y;
    if (landed < 0 && now > speedY) landed = steps;
    speedY = now;
    if (heard < 0 && rock.hasHit) heard = steps;
    return heard >= 0 || steps >= 600;
  }

  if (oneStepFrameFirst) {
    await runner.step();
    steps++;
    look();
  }
  await runner.runUntil(() {
    final done = look();
    if (!done) steps++;
    return done;
  });
  runner.dispose();
  expect(landed, greaterThan(1), reason: 'the rock never landed');
  expect(heard, greaterThan(0), reason: 'the rules never heard of the landing');
  return (landed: landed, heard: heard);
}

void main() {
  test('one step per frame: a hit is known right after its step', () async {
    final flight = await _lobAtGround(stepsPerFrame: 1);
    expect(flight.heard, flight.landed);
  });

  test(
    'two steps per frame: a hit is not known until the frame ends',
    () async {
      // The flight is the same in every run, so the one-step run says which
      // step the rock lands in, and from that which runs put that step first
      // in its frame and which put it last.
      final landed = (await _lobAtGround(stepsPerFrame: 1)).landed;

      final opensFrame = await _lobAtGround(
        stepsPerFrame: 2,
        oneStepFrameFirst: landed.isEven,
      );
      expect(opensFrame.landed, landed);
      expect(
        opensFrame.heard,
        landed + 1,
        reason:
            'the hit came in the first step of a frame, so the rules '
            'should have run one more step before hearing of it',
      );

      final closesFrame = await _lobAtGround(
        stepsPerFrame: 2,
        oneStepFrameFirst: landed.isOdd,
      );
      expect(closesFrame.landed, landed);
      expect(closesFrame.heard, landed);
    },
  );

  test('a helper that stops part-way through a frame still delivers', () async {
    final landed = (await _lobAtGround(stepsPerFrame: 1)).landed;
    final runner = await _fired(2);
    final rock = runner.sim.rock!;
    // Stop on the landing step, arranged to be the first step of its frame.
    if (landed.isEven) await runner.step();
    await runner.step(landed.isEven ? landed - 1 : landed);
    expect(rock.hasHit, isTrue);
    runner.dispose();
  });
}
