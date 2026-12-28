// How long a shot keeps the slingshot from the player, and that hurrying
// the hand-back never costs a level: with rocks left the game waits only
// for what could still reach a villager; after the last rock it waits for
// everything, so a loss is never called early.

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/camera_fixtures.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/levels.dart';
import 'package:topple_town/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../support/level_runner.dart';

/// One shot of a scripted game.
class _Shot {
  _Shot({
    required this.totalSeconds,
    required this.settlingSeconds,
    required this.phase,
    required this.threatAtEnd,
    required this.movingAtEnd,
    required this.knockouts,
  });

  /// Seconds from letting go to the next rock (or the result).
  final double totalSeconds;

  /// Seconds of that spent waiting after the rock was spent.
  final double settlingSeconds;
  final SimPhase phase;

  /// Whether something within reach of a villager was moving at the end.
  final bool threatAtEnd;

  /// Whether anything at all was.
  final bool movingAtEnd;
  final int knockouts;
}

bool _anythingMoving(GameSim sim) {
  for (final block in sim.blocks) {
    if (!block.alive || block.body.isSleeping) continue;
    if (block.body.linearVelocity.length > Tuning.restLinearSpeed ||
        block.body.angularVelocity.length > Tuning.restAngularSpeed) {
      return true;
    }
  }
  return false;
}

Future<_Shot> _fire(LevelRunner runner, SlingAim aim) async {
  final sim = runner.sim;
  final start = sim.time;
  final knockoutsBefore = sim.knockouts.length;
  // When the rock stopped flying; below zero until it has.
  var rockSpentAt = -1.0;
  expect(
    sim.fire(
      Sling.pouchPosition(Sling.defaultRest, aim),
      Sling.velocity(aim),
      power: aim.power,
    ),
    isTrue,
  );
  await runner.runUntil(() {
    if (rockSpentAt < 0 && sim.phase != SimPhase.flying) {
      rockSpentAt = sim.time;
    }
    return sim.phase != SimPhase.flying && sim.phase != SimPhase.settling;
  }, maxSeconds: 40);
  return _Shot(
    totalSeconds: sim.time - start,
    settlingSeconds: sim.time - rockSpentAt,
    phase: sim.phase,
    threatAtEnd: sim.threatMoving,
    movingAtEnd: _anythingMoving(sim),
    knockouts: sim.knockouts.length - knockoutsBefore,
  );
}

/// An aim that lands on villager [villagerIndex] of [level], lobbed at
/// [pitchDeg] if the sling can reach it that way.
SlingAim _aimAt(LevelSpec level, int villagerIndex, [double pitchDeg = 20]) =>
    Sling.aimAt(level.villagers[villagerIndex].position, pitchDeg: pitchDeg) ??
    Sling.aimAt(level.villagers[villagerIndex].position, pitchDeg: 30) ??
    const SlingAim(power: 0.7);

/// A shot far off to the left of everything.
const SlingAim _wideMiss = SlingAim(yawDeg: -30, pitchDeg: 15, power: 0.5);

/// A wall of wooden cubes on the right of the field and one villager,
/// eleven meters to its left by default.
LevelSpec _wallLevel({double villagerX = -6, int maxShots = 3}) {
  const z = -22.0;
  return LevelSpec(
    id: 'pacing_wall',
    name: 'Pacing Wall',
    blocks: [
      for (var row = 0; row < 8; row++)
        for (var column = 0; column < 4; column++)
          BlockSpec.at(
            BlockKind.woodCube,
            4.1 + column * 0.6,
            0.3 + row * 0.6,
            z,
          ),
    ],
    villagers: [
      VillagerSpec(VillagerKind.farmer, vm.Vector3(villagerX, 0.45, z)),
    ],
    maxShots: maxShots,
    threeStarShots: 1,
    twoStarShots: maxShots < 2 ? maxShots : 2,
    focus: vm.Vector3(0, 2, z),
  );
}

/// Into the foot of the wall, hard.
final SlingAim _atWall = Sling.aimAt(vm.Vector3(5, 1.2, -22), pitchDeg: 8)!;

/// Scripted games on every kind of level: hits, misses, wins and losses.
Map<String, (LevelSpec Function(), List<List<SlingAim>>)> _scriptedGames() {
  final meadow = Levels.testMeadow();
  final cliff = Levels.testCliff();
  final tnt = Levels.testTnt();
  final keep = CameraFixtures.keep();
  final far = CameraFixtures.far();
  return {
    'meadow': (
      Levels.testMeadow,
      [
        const [
          SlingAim(yawDeg: 0, pitchDeg: 14, power: 0.6),
          SlingAim(yawDeg: 11, pitchDeg: 14, power: 0.6),
          SlingAim(yawDeg: -12, pitchDeg: 14, power: 0.55),
        ],
        [
          _aimAt(meadow, 1),
          _aimAt(meadow, 2),
          _aimAt(meadow, 3),
          _aimAt(meadow, 0),
        ],
        const [
          SlingAim(yawDeg: 3, pitchDeg: 30, power: 0.5),
          SlingAim(yawDeg: -3, pitchDeg: 25, power: 0.55),
          SlingAim(yawDeg: 0, pitchDeg: 12, power: 0.9),
          SlingAim(yawDeg: 20, pitchDeg: 12, power: 0.4),
          SlingAim(yawDeg: -20, pitchDeg: 12, power: 0.4),
        ],
      ],
    ),
    'cliff': (
      Levels.testCliff,
      [
        [
          _aimAt(cliff, 0),
          _aimAt(cliff, 2),
          _aimAt(cliff, 3),
          _aimAt(cliff, 1),
        ],
        [
          _aimAt(cliff, 1),
          _aimAt(cliff, 1, 30),
          _aimAt(cliff, 0, 12),
          _aimAt(cliff, 3, 12),
          _aimAt(cliff, 2, 12),
        ],
        const [
          SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.62),
          SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.66),
          SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.7),
          SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.74),
          SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.78),
        ],
      ],
    ),
    'tnt': (
      Levels.testTnt,
      [
        [_aimAt(tnt, 0, 10), _aimAt(tnt, 2, 10), _aimAt(tnt, 1, 10)],
        [_aimAt(tnt, 2, 10), _aimAt(tnt, 0, 25), _aimAt(tnt, 1, 10)],
      ],
    ),
    'stress': (
      Levels.stress,
      [
        const [
          SlingAim(yawDeg: 0, pitchDeg: 12, power: 0.9),
          SlingAim(yawDeg: -8, pitchDeg: 16, power: 0.8),
          SlingAim(yawDeg: 8, pitchDeg: 16, power: 0.8),
          SlingAim(yawDeg: 4, pitchDeg: 10, power: 0.9),
          SlingAim(yawDeg: -4, pitchDeg: 10, power: 0.9),
          SlingAim(yawDeg: 12, pitchDeg: 10, power: 0.9),
          SlingAim(yawDeg: -12, pitchDeg: 10, power: 0.9),
          SlingAim(yawDeg: 0, pitchDeg: 8, power: 1.0),
        ],
      ],
    ),
    'keep': (
      CameraFixtures.keep,
      [
        [
          _aimAt(keep, 1),
          _aimAt(keep, 0, 30),
          _aimAt(keep, 2),
          _aimAt(keep, 3),
          _aimAt(keep, 0, 35),
          _aimAt(keep, 1, 12),
        ],
      ],
    ),
    'far': (
      CameraFixtures.far,
      [
        [for (var i = 0; i < 7; i++) _aimAt(far, i % 5, i < 5 ? 20 : 30)],
      ],
    ),
  };
}

void main() {
  group('with rocks left', () {
    test(
      'a miss hands the slingshot back as soon as the rock is gone',
      () async {
        final runner = await LevelRunner.load(_wallLevel());
        final shot = await _fire(runner, _wideMiss);
        expect(shot.phase, SimPhase.ready);
        expect(shot.knockouts, 0);
        // The rock's short rest and the least settle, with some slack.
        expect(
          shot.settlingSeconds,
          lessThan(Tuning.rockLinger + Tuning.settleMinTime + 0.6),
        );
        runner.dispose();
      },
    );

    test('debris far from every villager does not hold up the next rock', () async {
      final runner = await LevelRunner.load(_wallLevel());
      final shot = await _fire(runner, _atWall);
      expect(shot.phase, SimPhase.ready);
      expect(shot.knockouts, 0);
      expect(shot.threatAtEnd, isFalse);
      expect(
        shot.movingAtEnd,
        isTrue,
        reason:
            'the wall should still be tumbling when the next rock is '
            'offered (settled for ${shot.settlingSeconds.toStringAsFixed(2)} s)',
      );
      expect(shot.settlingSeconds, lessThan(Tuning.settleReloadMaxTime));
      // What falls after the hand-back still happens: the cubes come to
      // rest and nothing has hurt the villager, who was never in reach.
      await runner.runUntil(() => !_anythingMoving(runner.sim));
      expect(runner.sim.standingCount, 1);
      runner.dispose();
    });

    test('debris next to a villager does', () async {
      // The same wall with the villager standing at its foot.
      final runner = await LevelRunner.load(_wallLevel(villagerX: 2.9));
      final shot = await _fire(runner, _atWall);
      final away = await LevelRunner.load(_wallLevel());
      final other = await _fire(away, _atWall);
      // The villager has to come through the shot both times: knocked out,
      // the level is won and nothing below is about the hand-back.
      expect(shot.phase, SimPhase.ready);
      expect(shot.knockouts, 0);
      expect(other.phase, SimPhase.ready);
      expect(other.knockouts, 0);
      // At the cap the rock comes back whatever is still moving.
      if (shot.settlingSeconds < Tuning.settleReloadMaxTime) {
        expect(shot.threatAtEnd, isFalse);
      }
      // Slower to come back than the same shot with the villager away. The
      // wait after the rock is spent is the part the villager decides (the
      // rock's own tumble differs between the two), so that is compared
      // too, by more than the timers' rounding.
      expect(
        shot.settlingSeconds,
        greaterThan(other.settlingSeconds + Tuning.settleCheckInterval),
      );
      expect(shot.totalSeconds, greaterThan(other.totalSeconds));
      runner.dispose();
      away.dispose();
    });
  });

  group('after the last rock', () {
    test('the loss waits for everything to stop, wherever it is', () async {
      // The shot that came back early above, as the only rock.
      final runner = await LevelRunner.load(_wallLevel(maxShots: 1));
      final last = await _fire(runner, _atWall);
      expect(last.phase, SimPhase.lost);
      expect(last.movingAtEnd, isFalse);
      expect(last.threatAtEnd, isFalse);

      final early = await LevelRunner.load(_wallLevel());
      final first = await _fire(early, _atWall);
      expect(last.totalSeconds, greaterThan(first.totalSeconds));
      runner.dispose();
      early.dispose();
    });
  });

  group('scripted games', () {
    for (final MapEntry(key: name, value: (makeLevel, games))
        in _scriptedGames().entries) {
      for (var gameIndex = 0; gameIndex < games.length; gameIndex++) {
        test('$name game ${gameIndex + 1}: never hurried into a wrong result', () async {
          final runner = await LevelRunner.load(makeLevel());
          final sim = runner.sim;
          for (final aim in games[gameIndex]) {
            if (sim.phase != SimPhase.ready) break;
            final shot = await _fire(runner, aim);
            final what =
                '$name game ${gameIndex + 1} shot ${sim.shotsUsed}: '
                '${shot.totalSeconds.toStringAsFixed(2)} s, settled '
                '${shot.settlingSeconds.toStringAsFixed(2)} s, ${shot.phase.name}';
            switch (shot.phase) {
              case SimPhase.ready:
                // Handed back because it was safe, or at the cap.
                expect(
                  shot.settlingSeconds,
                  lessThanOrEqualTo(Tuning.settleReloadMaxTime + 0.05),
                  reason: what,
                );
                if (shot.settlingSeconds < Tuning.settleReloadMaxTime) {
                  expect(shot.threatAtEnd, isFalse, reason: what);
                }
              case SimPhase.lost:
                // Called only once nothing could change it.
                expect(shot.threatAtEnd, isFalse, reason: what);
                if (shot.settlingSeconds < Tuning.settleMaxTime) {
                  expect(shot.movingAtEnd, isFalse, reason: what);
                }
                final standing = [
                  for (final villager in sim.villagers)
                    if (villager.isStanding)
                      (villager, vm.Vector3.copy(villager.position)),
                ];
                expect(standing, isNotEmpty, reason: what);
                await runner.advance(6);
                for (final (villager, positionAtResult) in standing) {
                  expect(
                    villager.position.distanceTo(positionAtResult),
                    lessThan(0.15),
                    reason:
                        '$what: ${villager.spec.kind.name} was still '
                        'going over when the level was called lost',
                  );
                }
              case SimPhase.won:
                expect(sim.villagersRemaining, 0, reason: what);
              default:
                fail('$what: unexpected phase');
            }
          }
          runner.dispose();
        });
      }
    }
  });
}
