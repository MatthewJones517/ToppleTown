// The rules of the game, exercised headless through the level runner.

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/contract/scoring.dart';
import 'package:topple_town/game/levels.dart';
import 'package:topple_town/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../support/level_runner.dart';

/// A level of just these blocks and villagers, in front of the slingshot.
LevelSpec tinyLevel(
  List<BlockSpec> blocks,
  List<VillagerSpec> villagers, {
  int maxShots = 3,
}) => LevelSpec(
  id: 'tiny',
  name: 'Tiny',
  blocks: blocks,
  villagers: villagers,
  maxShots: maxShots,
  threeStarShots: 1,
  twoStarShots: 2,
  focus: vm.Vector3(0, 1, -20),
);

VillagerSpec villagerAt(double x, double y, double z) =>
    VillagerSpec(VillagerKind.farmer, vm.Vector3(x, y, z));

/// A villager far off to the side, so a level is not won by accident.
VillagerSpec bystander() => villagerAt(9, 0.45, -32);

int breakdownTotal(LevelResult result) =>
    result.breakdown.fold(0, (total, line) => total + line.points);

/// How fast [rock] is going over the ground. Nothing but gravity acts on a
/// rock in flight (it has no drag until it has hit something), so this only
/// changes when the rock touches something.
double groundSpeed(SimRock rock) {
  final velocity = rock.body.linearVelocity;
  return vm.Vector2(velocity.x, velocity.z).length;
}

/// A rock in flight has touched something when its ground speed changes by
/// more than this from one step to the next (see [groundSpeed]).
const double contactSpeedChange = 1e-3;

/// Steps [runner] after a release until [shouldStop] says so. [shouldStop]
/// is asked after every step, with the number of steps since the release.
///
/// Frames start at the release, so with two steps to a frame the odd steps
/// open a frame and the even ones close it. [oneStepFrameFirst] plays the
/// first step as a frame of its own, which swaps that around. With one step
/// to a frame it changes nothing.
Future<void> watchFlight(
  LevelRunner runner,
  bool Function(int steps) shouldStop, {
  required bool oneStepFrameFirst,
}) async {
  // Five seconds of steps, in case the flight never gets there.
  const maxSteps = 600;
  var steps = 0;
  if (oneStepFrameFirst) {
    await runner.step();
    steps = 1;
  }
  await runner.runUntil(() => shouldStop(steps++) || steps > maxSteps);
}

/// What became of a rock thrown at a pane of glass.
typedef Smash = ({
  /// The step, counted from the release, in which the rock met the pane.
  int contactStep,

  /// The rock's ground speed until then.
  double speedBefore,

  /// Its ground speed, and whether the rules knew of the hit, at the first
  /// look that found the pane gone.
  double speedAfter,
  bool hasHit,
  bool broke,

  /// Where the rock was [stepsWatchedAfterContact] steps after it met the
  /// pane.
  vm.Vector3 positionLater,
});

const int stepsWatchedAfterContact = 12;

/// Throws a rock at a lone glass pane standing at z = -20.
Future<Smash> throwAtPane(
  vm.Vector3 from,
  vm.Vector3 velocity, {
  required int stepsPerFrame,
  bool oneStepFrameFirst = false,
}) async {
  final runner = await LevelRunner.load(
    tinyLevel([BlockSpec.at(BlockKind.glassPanel, 0, 0.8, -20)], [bystander()]),
    stepsPerFrame: stepsPerFrame,
  );
  expect(runner.sim.fire(from, velocity), isTrue);
  final rock = runner.sim.rock!;
  final pane = runner.sim.blocks.single;
  var speedBefore = groundSpeed(rock);
  // -1 and NaN until the contact and the smash have been seen.
  var contactStep = -1;
  var speedAfter = double.nan;
  var hasHit = false;
  vm.Vector3? positionLater;
  await watchFlight(runner, (steps) {
    final speed = groundSpeed(rock);
    if (contactStep < 0) {
      if ((speed - speedBefore).abs() > contactSpeedChange) {
        contactStep = steps;
      } else {
        speedBefore = speed;
      }
    }
    if (speedAfter.isNaN && !pane.alive) {
      speedAfter = speed;
      hasHit = rock.hasHit;
    }
    if (contactStep >= 0 && steps == contactStep + stepsWatchedAfterContact) {
      positionLater = rock.position;
    }
    return positionLater != null;
  }, oneStepFrameFirst: oneStepFrameFirst);
  final broke = !pane.alive;
  runner.dispose();
  expect(positionLater, isNotNull, reason: 'the rock never met the pane');
  return (
    contactStep: contactStep,
    speedBefore: speedBefore,
    speedAfter: speedAfter,
    hasHit: hasHit,
    broke: broke,
    positionLater: positionLater!,
  );
}

/// Fires at a lone villager and says in which step the rock met it and what
/// the knock-out was put down to.
Future<({int contactStep, KnockoutCause? cause, bool hasHit})> hitVillager({
  required int stepsPerFrame,
  bool oneStepFrameFirst = false,
}) async {
  final runner = await LevelRunner.load(
    tinyLevel([], [villagerAt(0, 0.45, -20)]),
    stepsPerFrame: stepsPerFrame,
  );
  final aim = Sling.aimAt(vm.Vector3(0, 0.45, -20), pitchDeg: 12)!;
  expect(
    runner.sim.fire(
      Sling.pouchPosition(Sling.defaultRest, aim),
      Sling.velocity(aim),
      power: aim.power,
    ),
    isTrue,
  );
  final rock = runner.sim.rock!;
  final speedBefore = groundSpeed(rock);
  var contactStep = -1;
  await watchFlight(runner, (steps) {
    final speedChange = (groundSpeed(rock) - speedBefore).abs();
    if (contactStep < 0 && speedChange > contactSpeedChange) {
      contactStep = steps;
    }
    // One step past the contact, so that a frame the contact opened is over
    // and the rules have heard everything.
    return contactStep >= 0 && steps > contactStep;
  }, oneStepFrameFirst: oneStepFrameFirst);
  final knockouts = runner.sim.knockouts;
  final result = (
    contactStep: contactStep,
    cause: knockouts.isEmpty ? null : knockouts.single.cause,
    hasHit: rock.hasHit,
  );
  runner.dispose();
  return result;
}

void main() {
  group('stable start', () {
    for (final level in [...Levels.all(), Levels.testTnt()]) {
      test('${level.id} stands still and hurts nobody', () async {
        final runner = await LevelRunner.load(level);
        final report = await runner.checkStability();
        expect(report.isStable, isTrue, reason: '$report');
        expect(report.knockouts, isEmpty);
        expect(runner.sim.phase, SimPhase.ready);
        expect(runner.sim.villagersRemaining, level.villagers.length);
        runner.dispose();
      });
    }

    test('nothing is hurt or broken while a level settles in', () async {
      // A stone block and a glass cube start in mid-air above a villager and
      // a pane: before the first rock that is scenery, not damage.
      final runner = await LevelRunner.load(
        tinyLevel(
          [
            BlockSpec.at(BlockKind.stoneBlock, 0, 2.5, -20),
            BlockSpec.at(BlockKind.glassCube, 3, 3.0, -20),
          ],
          [villagerAt(0, 0.45, -20)],
        ),
      );
      await runner.advance(3);
      expect(runner.sim.knockouts, isEmpty);
      expect(runner.sim.glassBroken, 0);
      expect(runner.sim.villagersRemaining, 1);
      expect(runner.sim.score, 0);
      runner.dispose();
    });
  });

  test('a direct rock hit knocks a villager out', () async {
    final runner = await LevelRunner.load(
      tinyLevel([], [villagerAt(0, 0.45, -20)]),
    );
    final shot = await runner.fireAt(vm.Vector3(0, 0.45, -20), pitchDeg: 12);
    expect(shot.knockouts, hasLength(1));
    expect(shot.knockouts.single.cause, KnockoutCause.rock);
    expect(shot.knockouts.single.shot, 1);
    expect(shot.won, isTrue);
    expect(runner.events.whereType<VillagerKnockedOut>(), hasLength(1));
    final event = runner.events.whereType<VillagerKnockedOut>().single;
    expect(event.points, Scoring.villagerKnockedOut);
    expect(event.remaining, 0);
    runner.dispose();
  });

  test('a direct rock hit is put down to the rock, '
      'whichever step of a frame it lands in', () async {
    // The flight is the same in every run up to the villager, so the run
    // of one-step frames says which step the rock lands in, and from that
    // which runs put that step first in its frame and which last.
    final oneStepFrames = await hitVillager(stepsPerFrame: 1);
    final hitOpensFrame = await hitVillager(
      stepsPerFrame: 2,
      oneStepFrameFirst: oneStepFrames.contactStep.isEven,
    );
    final hitClosesFrame = await hitVillager(
      stepsPerFrame: 2,
      oneStepFrameFirst: oneStepFrames.contactStep.isOdd,
    );
    final cases = {
      'one step to a frame': oneStepFrames,
      'two steps, the hit opens a frame': hitOpensFrame,
      'two steps, the hit closes a frame': hitClosesFrame,
    };
    for (final MapEntry(key: framing, value: hit) in cases.entries) {
      expect(hit.contactStep, oneStepFrames.contactStep, reason: framing);
      expect(hit.cause, KnockoutCause.rock, reason: framing);
      expect(hit.hasHit, isTrue, reason: framing);
    }
  });

  test('a fall knocks a villager out', () async {
    // A villager on a plank on a single post; the rock takes the post.
    final runner = await LevelRunner.load(
      tinyLevel(
        [
          BlockSpec.at(BlockKind.woodPost, 0, 0.8, -20),
          BlockSpec.at(BlockKind.woodPlankShort, 0, 1.7, -20),
        ],
        [villagerAt(0, 2.25, -20)],
      ),
    );
    final stability = await runner.checkStability();
    expect(stability.isStable, isTrue, reason: '$stability');
    final shot = await runner.fireAt(vm.Vector3(0, 0.7, -20), pitchDeg: 8);
    expect(shot.knockouts, hasLength(1), reason: '$shot');
    expect(shot.knockouts.single.cause, isNot(KnockoutCause.rock));
    expect(shot.won, isTrue);
    runner.dispose();
  });

  test('a structure collapsing onto a villager knocks it out', () async {
    // A villager under a stone slab held up by two posts; the rock takes a
    // post and the slab comes down.
    final runner = await LevelRunner.load(
      tinyLevel(
        [
          BlockSpec.at(BlockKind.woodPost, -1.0, 0.8, -20),
          BlockSpec.at(BlockKind.woodPost, 1.0, 0.8, -20),
          BlockSpec.at(BlockKind.stoneSlab, 0, 1.75, -20),
        ],
        [villagerAt(0, 0.45, -20)],
      ),
    );
    final stability = await runner.checkStability();
    expect(stability.isStable, isTrue, reason: '$stability');
    final shot = await runner.fireAt(vm.Vector3(-1.0, 0.5, -20), pitchDeg: 8);
    expect(shot.knockouts, hasLength(1), reason: '$shot');
    expect(
      shot.knockouts.single.cause,
      anyOf(
        KnockoutCause.crushed,
        KnockoutCause.impact,
        KnockoutCause.jolt,
        KnockoutCause.tipped,
      ),
    );
    runner.dispose();
  });

  test('a villager left lying over is knocked out', () async {
    // A long plank swung into a villager at walking pace: too soft for the
    // impact rules, enough to bowl it over.
    final runner = await LevelRunner.load(
      tinyLevel([], [villagerAt(0, 0.45, -20)]),
    );
    runner.sim.arm();
    final villager = runner.sim.villagers.single;
    villager.body.applyImpulse(
      vm.Vector3(villager.mass * 1.6, 0, 0),
      atWorldPoint: vm.Vector3(0, 0.85, -20),
    );
    await runner.advance(3);
    expect(runner.sim.knockouts, hasLength(1));
    expect(runner.sim.knockouts.single.cause, KnockoutCause.tipped);
    runner.dispose();
  });

  test('a nudge does not knock a villager out', () async {
    final runner = await LevelRunner.load(
      tinyLevel([], [villagerAt(0, 0.45, -20)]),
    );
    runner.sim.arm();
    final villager = runner.sim.villagers.single;
    villager.body.applyImpulse(
      vm.Vector3(villager.mass * 0.5, 0, 0),
      atWorldPoint: vm.Vector3(0, 0.6, -20),
    );
    await runner.advance(3);
    expect(runner.sim.knockouts, isEmpty);
    expect(villager.isStanding, isTrue);
    runner.dispose();
  });

  test('glass breaks, scores and lets the rock through', () async {
    final runner = await LevelRunner.load(
      tinyLevel(
        [BlockSpec.at(BlockKind.glassPanel, 0, 0.8, -20)],
        [bystander()],
      ),
    );
    final shot = await runner.fireAt(vm.Vector3(0, 0.8, -20), pitchDeg: 10);
    expect(shot.blocksBroken, 1);
    expect(runner.sim.glassBroken, 1);
    expect(runner.sim.score, Scoring.glassBroken);
    final event = runner.events.whereType<BlockDestroyed>().single;
    expect(event.material, BlockMaterial.glass);
    expect(event.points, Scoring.glassBroken);
    expect(runner.sim.blocks.single.alive, isFalse);
    expect(shot.phase, SimPhase.ready);
    runner.dispose();
  });

  group('a rock through glass keeps its speed, '
      'whichever step of a frame it lands in', () {
    final aim = Sling.aimAt(vm.Vector3(0, 0.8, -20), pitchDeg: 10)!;
    const tossSpeed = 7.0;
    // Each throw: where from, how fast, and how far the rock may be from
    // where it is with one step to a frame, [stepsWatchedAfterContact]
    // steps on.
    final throws = {
      // The pane leaps away, which is enough to shatter it by itself. The
      // rules see that before the next step whatever the frame, so the
      // flight is the same but for rounding.
      'thrown hard': (
        Sling.pouchPosition(Sling.defaultRest, aim),
        Sling.velocity(aim),
        1e-4,
      ),
      // Too slow to make the pane leap: only the news of the hit breaks it,
      // and when the hit opens a frame the news comes a step late. For that
      // one step the rock moves at what the pane left it instead of at what
      // it is given back, so it ends less than a step of that speed behind.
      'tossed from close by': (
        vm.Vector3(0, 0.9, -19),
        vm.Vector3(0, 0.5, -tossSpeed),
        Tuning.rockThroughGlassKeep * tossSpeed * Tuning.fixedTimestep,
      ),
    };
    // The speeds compared are exact but for the solver's single precision,
    // which is good to a few millionths of a meter a second here. A
    // thousandth is far above that and far below what the rock loses when
    // the smash goes wrong (it comes out at a third of its speed, not at
    // seven tenths).
    const tolerance = 1e-3;

    for (final MapEntry(key: name, value: (from, velocity, allowedDrift))
        in throws.entries) {
      test(name, () async {
        // The flight is the same in every run up to the pane, so the run of
        // one-step frames says which step the rock lands in, and from that
        // which runs put that step first in its frame and which last.
        final oneStepFrames = await throwAtPane(
          from,
          velocity,
          stepsPerFrame: 1,
        );
        final hitOpensFrame = await throwAtPane(
          from,
          velocity,
          stepsPerFrame: 2,
          oneStepFrameFirst: oneStepFrames.contactStep.isEven,
        );
        final hitClosesFrame = await throwAtPane(
          from,
          velocity,
          stepsPerFrame: 2,
          oneStepFrameFirst: oneStepFrames.contactStep.isOdd,
        );
        final cases = {
          'one step to a frame': oneStepFrames,
          'two steps, the hit opens a frame': hitOpensFrame,
          'two steps, the hit closes a frame': hitClosesFrame,
        };
        for (final MapEntry(key: framing, value: smash) in cases.entries) {
          expect(smash.contactStep, oneStepFrames.contactStep, reason: framing);
          expect(smash.broke, isTrue, reason: framing);
          expect(smash.hasHit, isTrue, reason: framing);
          expect(
            smash.speedAfter,
            closeTo(Tuning.rockThroughGlassKeep * smash.speedBefore, tolerance),
            reason: framing,
          );
          expect(
            smash.speedAfter,
            closeTo(oneStepFrames.speedAfter, tolerance),
            reason: framing,
          );
          expect(
            smash.positionLater.distanceTo(oneStepFrames.positionLater),
            lessThan(allowedDrift),
            reason: framing,
          );
        }
      });
    }
  });

  test('TNT explodes, chains and knocks out villagers nearby', () async {
    final runner = await LevelRunner.load(Levels.testTnt());
    final shot = await runner.fireAt(vm.Vector3(-0.9, 0.3, -22), pitchDeg: 10);
    expect(runner.sim.tntDetonated, 2, reason: '$shot');
    expect(shot.knockouts.length, greaterThanOrEqualTo(2));
    expect(
      runner.events.whereType<BlockDestroyed>().where(
        (event) => event.material == BlockMaterial.tnt,
      ),
      hasLength(2),
    );
    runner.dispose();
  });

  group('shot lifecycle', () {
    test(
      'a miss comes back to ready, and running out of rocks loses',
      () async {
        final spec = tinyLevel([], [bystander()], maxShots: 2);
        final runner = await LevelRunner.load(spec);
        expect(runner.sim.phase, SimPhase.ready);

        final first = await runner.fire(yawDeg: -25, pitchDeg: 15, power: 0.5);
        expect(first.wasFired, isTrue);
        expect(first.knockouts, isEmpty);
        expect(first.phase, SimPhase.ready);
        expect(first.secondsToRest, lessThan(8));
        expect(runner.sim.shotsUsed, 1);
        expect(runner.sim.result, isNull);

        final second = await runner.fire(yawDeg: -25, pitchDeg: 15, power: 0.5);
        expect(second.lost, isTrue);
        final result = second.result!;
        expect(result.cleared, isFalse);
        expect(result.stars, 0);
        expect(result.shotsUsed, 2);
        expect(result.shotsAllowed, 2);
        expect(result.villagersDown, 0);
        expect(result.villagersTotal, 1);
        expect(result.score, 0);
        expect(breakdownTotal(result), result.score);

        final third = await runner.fire(yawDeg: 0, pitchDeg: 15, power: 0.5);
        expect(third.wasFired, isFalse);
        expect(runner.sim.shotsUsed, 2);
        runner.dispose();
      },
    );

    test('the level is won as soon as the last villager is out', () async {
      final spec = tinyLevel([], [villagerAt(0, 0.45, -20)], maxShots: 4);
      final runner = await LevelRunner.load(spec);
      final shot = await runner.fireAt(vm.Vector3(0, 0.45, -20), pitchDeg: 12);
      expect(shot.won, isTrue);
      final result = shot.result!;
      expect(result.cleared, isTrue);
      expect(result.stars, 3);
      expect(result.shotsUsed, 1);
      expect(
        result.score,
        Scoring.villagerKnockedOut + Scoring.clearBonus(spec, shotsUsed: 1),
      );
      expect(
        result.score,
        Scoring.villagerKnockedOut +
            Scoring.levelClear +
            3 * Scoring.unusedShot +
            Scoring.holeInOne,
      );
      expect(breakdownTotal(result), result.score);
      // Won well before the usual settle would have ended.
      expect(shot.secondsToRest, lessThan(3));
      runner.dispose();
    });

    test('nothing scores once the result is in', () async {
      // The third rock of this run wins the level while the stone slab it
      // toppled is still on its way down onto the glass.
      final runner = await LevelRunner.load(Levels.testMeadow());
      await runner.fire(yawDeg: 0, pitchDeg: 14, power: 0.6);
      await runner.fire(yawDeg: 11, pitchDeg: 14, power: 0.6);
      final last = await runner.fire(yawDeg: -12, pitchDeg: 14, power: 0.55);
      expect(last.won, isTrue, reason: '$last');
      final sim = runner.sim;
      final result = sim.result!;
      final score = sim.score;
      final events = runner.events.length;
      await runner.advance(4);
      expect(sim.phase, SimPhase.won);
      expect(sim.score, score);
      expect(runner.events.length, events);
      expect(sim.result, same(result));
      expect(breakdownTotal(result), result.score);
      expect(
        result.score,
        score + Scoring.clearBonus(sim.level!, shotsUsed: 3),
      );
      runner.dispose();
    });

    test('survivors look scared only while the rock is in flight', () async {
      final runner = await LevelRunner.load(tinyLevel([], [bystander()]));
      final villager = runner.sim.villagers.single;
      expect(villager.face, VillagerFace.idle);
      const aim = SlingAim(yawDeg: -20, pitchDeg: 15, power: 0.5);
      runner.sim.fire(
        Sling.pouchPosition(Sling.defaultRest, aim),
        Sling.velocity(aim),
      );
      await runner.advance(0.3);
      expect(runner.sim.phase, SimPhase.flying);
      expect(villager.face, VillagerFace.scared);
      await runner.runUntil(() => runner.sim.phase == SimPhase.ready);
      expect(villager.face, VillagerFace.idle);
      runner.dispose();
    });

    test('a spent rock is removed', () async {
      final runner = await LevelRunner.load(tinyLevel([], [bystander()]));
      await runner.fire(yawDeg: 0, pitchDeg: 10, power: 0.3);
      expect(runner.sim.rock, isNull);
      expect(runner.physics.dynamicBodies, hasLength(1));
      runner.dispose();
    });
  });

  group('scoring', () {
    test('the breakdown sums to the score on a multi-shot win', () async {
      final report = await LevelRunner.play(Levels.testMeadow(), const [
        SlingAim(yawDeg: 0, pitchDeg: 14, power: 0.6),
        SlingAim(yawDeg: 11, pitchDeg: 14, power: 0.6),
        SlingAim(yawDeg: -12, pitchDeg: 14, power: 0.55),
        SlingAim(yawDeg: 0, pitchDeg: 14, power: 0.6),
        SlingAim(yawDeg: 11, pitchDeg: 12, power: 0.6),
      ]);
      final result = report.result;
      expect(result, isNotNull, reason: '$report');
      expect(breakdownTotal(result!), result.score, reason: '$report');
      expect(result.shotsUsed, report.shots.length);
      expect(result.villagersDown, lessThanOrEqualTo(result.villagersTotal));
      if (result.cleared) {
        expect(result.stars, inInclusiveRange(1, 3));
        expect(result.villagersDown, result.villagersTotal);
      } else {
        expect(result.stars, 0);
      }
    });

    test('stars follow shots used', () {
      final level = Levels.testMeadow();
      expect(Scoring.stars(level, shotsUsed: 1, cleared: false), 0);
      expect(
        Scoring.stars(level, shotsUsed: level.threeStarShots, cleared: true),
        3,
      );
      expect(
        Scoring.stars(level, shotsUsed: level.twoStarShots, cleared: true),
        2,
      );
      expect(Scoring.stars(level, shotsUsed: level.maxShots, cleared: true), 1);
    });
  });

  test('restart resets everything', () async {
    final spec = Levels.testMeadow();
    final runner = await LevelRunner.load(spec);
    await runner.fire(yawDeg: 0, pitchDeg: 14, power: 0.6);
    await runner.fire(yawDeg: 11, pitchDeg: 14, power: 0.6);
    expect(runner.sim.shotsUsed, 2);
    expect(runner.sim.score, greaterThan(0));

    runner.sim.loadLevel(spec);
    expect(runner.sim.phase, SimPhase.settlingIn);
    await runner.physics.pump();
    await runner.settleIn();

    final sim = runner.sim;
    expect(sim.phase, SimPhase.ready);
    expect(sim.shotsUsed, 0);
    expect(sim.score, 0);
    expect(sim.armed, isFalse);
    expect(sim.result, isNull);
    expect(sim.knockouts, isEmpty);
    expect(sim.glassBroken, 0);
    expect(sim.rock, isNull);
    expect(sim.villagersRemaining, spec.villagers.length);
    expect(sim.standingCount, spec.villagers.length);
    expect(sim.blocks, hasLength(spec.blocks.length));
    for (final block in sim.blocks) {
      expect(block.alive, isTrue);
      expect(block.position.distanceTo(block.spec.position), lessThan(0.02));
    }
    for (final villager in sim.villagers) {
      expect(villager.isStanding, isTrue);
      expect(villager.face, VillagerFace.idle);
    }
    // Only the level's own bodies are left in the world.
    expect(
      runner.physics.dynamicBodies,
      hasLength(spec.blocks.length + spec.villagers.length),
    );
    // And it plays the same as the first time.
    final again = await runner.fire(yawDeg: 0, pitchDeg: 14, power: 0.6);
    expect(again.shotNumber, 1);
    runner.dispose();
  });

  group('slingshot', () {
    test('the preview matches the flight', () async {
      final runner = await LevelRunner.load(tinyLevel([], [bystander()]));
      const aim = SlingAim(yawDeg: 6, pitchDeg: 24, power: 0.7);
      final start = Sling.pouchPosition(Sling.defaultRest, aim);
      final velocity = Sling.velocity(aim);
      final preview = List.generate(11, (_) => vm.Vector3.zero());
      Sling.trajectory(start, velocity, 0.1, preview);
      runner.sim.fire(start, velocity);
      final rock = runner.sim.rock!;
      for (var i = 1; i <= 10; i++) {
        await runner.advance(0.1);
        expect(
          rock.position.distanceTo(preview[i]),
          lessThan(0.005),
          reason: 'after ${i / 10}s',
        );
      }
      runner.dispose();
    });

    test('every part of the target zone is in reach', () {
      for (final z in [-18.0, -26.0, -34.0]) {
        for (final x in [-8.0, 0.0, 8.0]) {
          // On the ground, at the default elevation, with pull to spare.
          final low = Sling.aimAt(vm.Vector3(x, 0.5, z));
          expect(low, isNotNull, reason: 'ground target at $x, $z');
          expect(low!.power, inInclusiveRange(Tuning.cancelPull, 0.85));
          expect(low.yawDeg.abs(), lessThan(Tuning.maxYawDeg));
          // The top of a structure on a platform, at some elevation.
          final high = [20.0, 30.0, 40.0]
              .map((pitch) => Sling.aimAt(vm.Vector3(x, 8, z), pitchDeg: pitch))
              .nonNulls;
          expect(high, isNotEmpty, reason: 'high target at $x, $z');
          // A flat, fast shot and a lob both work somewhere in the zone.
          expect(Sling.aimAt(vm.Vector3(x, 0.5, z), pitchDeg: 40), isNotNull);
        }
      }
      // Near targets do not need full power even for a flat shot.
      final flat = Sling.aimAt(vm.Vector3(0, 1, -18), pitchDeg: 8);
      expect(flat, isNotNull);
      expect(flat!.power, lessThan(0.8));
    });

    test('aimAt lands on the target', () {
      final target = vm.Vector3(5, 3, -27);
      final aim = Sling.aimAt(target, pitchDeg: 25)!;
      final start = Sling.pouchPosition(Sling.defaultRest, aim);
      final velocity = Sling.velocity(aim);
      final groundDistance = vm.Vector3(
        target.x - start.x,
        0,
        target.z - start.z,
      ).length;
      final speedOverGround = vm.Vector3(velocity.x, 0, velocity.z).length;
      final seconds = groundDistance / speedOverGround;
      // On the textbook parabola.
      final heightAtTarget =
          start.y +
          velocity.y * seconds -
          0.5 * Tuning.gravity * seconds * seconds;
      expect(heightAtTarget, closeTo(target.y, 0.02));
    });
  });

  test('a 150 block level steps fast enough for 120 Hz', () async {
    final runner = await LevelRunner.load(Levels.stress());
    expect(runner.sim.blocks, hasLength(150));
    final stopwatch = Stopwatch()..start();
    final shot = await runner.fire(yawDeg: 0, pitchDeg: 12, power: 0.9);
    final steps = shot.secondsToRest / runner.fixedTimestep;
    final millisPerStep = stopwatch.elapsedMicroseconds / 1000 / steps;
    // The budget at 120 Hz is 8.3 ms; leave it to rendering.
    expect(millisPerStep, lessThan(2.0), reason: '$millisPerStep ms per step');
    runner.dispose();
  });
}
