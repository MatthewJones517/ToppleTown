// The four launch levels: that they are what the brief asked for, that
// they are built honestly (nothing floating, nothing interpenetrating,
// everything in the structure zone), that they stand still, and that the
// recorded solutions still clear them within the star thresholds.

import 'package:flutter_test/flutter_test.dart';
import 'package:slingshot/game/contract/catalog.dart';
import 'package:slingshot/game/contract/hud.dart';
import 'package:slingshot/game/contract/level_spec.dart';
import 'package:slingshot/game/levels.dart';
import 'package:slingshot/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../support/level_runner.dart';
import 'level_checks.dart';
import 'solutions.dart';

/// What each level was asked to be: (blocks at least, blocks at most,
/// villagers at least, villagers at most).
const Map<String, (int, int, int, int)> budgets = {
  'first_fling': (12, 20, 2, 4),
  'tipsy_towers': (25, 40, 4, 4),
  'glasshouse': (35, 55, 5, 5),
  'keep': (60, 90, 6, 7),
};

int count(LevelSpec level, BlockMaterial material) =>
    level.blocks.where((b) => b.kind.material == material).length;

/// How long the player takes over each rock, in seconds. A level at rest
/// still creeps by fractions of a millimetre, which is enough to change how
/// a marginal collapse goes, so what is recorded has to hold at both.
const List<double> pauses = [0, 6];

class Game {
  Game(this.shots, this.result, this.text);
  final List<ShotReport> shots;
  final LevelResult? result;
  final String text;
}

/// Fires [shots] in order, waiting [pause] seconds before each.
Future<Game> play(
  LevelSpec level,
  List<SlingAim> shots, {
  double pause = 0,
}) async {
  final runner = await LevelRunner.load(level);
  try {
    for (final shot in shots) {
      if (runner.sim.phase != SimPhase.ready) break;
      if (pause > 0) await runner.advance(pause);
      await runner.fireAim(shot);
    }
    return Game(List.of(runner.shots), runner.sim.result, runner.summary());
  } finally {
    runner.dispose();
  }
}

/// Plays like someone careful and unimaginative: every rock goes straight
/// at the first villager still standing, at the default elevation when a
/// pull reaches it there and at the first steeper one that does otherwise.
Future<Game> playMethodically(LevelSpec level, {double pause = 0}) async {
  final runner = await LevelRunner.load(level);
  try {
    while (runner.sim.phase == SimPhase.ready) {
      if (pause > 0) await runner.advance(pause);
      final target = runner.sim.villagers
          .firstWhere((v) => v.isStanding)
          .position;
      SlingAim? aim;
      for (var pitch = Tuning.defaultPitchDeg; aim == null; pitch += 6) {
        expect(pitch, lessThanOrEqualTo(Tuning.maxPitchDeg));
        aim = Sling.aimAt(target, pitchDeg: pitch);
      }
      expect(aim.yawDeg.abs(), lessThan(Tuning.maxYawDeg));
      await runner.fireAim(aim);
    }
    return Game(List.of(runner.shots), runner.sim.result, runner.summary());
  } finally {
    runner.dispose();
  }
}

void main() {
  final levels = Levels.all();

  group('the set', () {
    test('four levels in play order, with their names and taglines', () {
      expect(levels.map((l) => l.id), [
        'first_fling',
        'tipsy_towers',
        'glasshouse',
        'keep',
      ]);
      expect(levels.map((l) => l.name), [
        'First Fling',
        'Tipsy Towers',
        'The Glasshouse',
        'Keep of the Very Tall King',
      ]);
      expect(levels.map((l) => l.tagline), [
        'A wobbly welcome.',
        'Two towers, one bad idea.',
        'Whatever you do, throw stones.',
        'Long live the king. Briefly.',
      ]);
      for (final level in levels) {
        expect(Levels.byId(level.id)?.name, level.name);
      }
    });

    test('every villager kind appears, and there is exactly one king', () {
      final kinds = [
        for (final level in levels)
          for (final villager in level.villagers) villager.kind,
      ];
      expect(kinds.toSet(), VillagerKind.values.toSet());
      expect(kinds.where((k) => k == VillagerKind.king), hasLength(1));
      expect(
        levels.last.villagers.map((v) => v.kind),
        contains(VillagerKind.king),
      );
    });

    test('rocks and star thresholds grow with the levels', () {
      for (final level in levels) {
        expect(level.threeStarShots, greaterThanOrEqualTo(1));
        expect(level.threeStarShots, lessThan(level.twoStarShots));
        expect(level.twoStarShots, lessThan(level.maxShots));
        // One rock per villager is always enough to be allowed to finish.
        expect(
          level.maxShots,
          greaterThanOrEqualTo(level.villagers.length),
          reason: level.id,
        );
      }
      for (var i = 1; i < levels.length; i++) {
        expect(
          levels[i].maxShots,
          greaterThan(levels[i - 1].maxShots),
          reason: levels[i].id,
        );
        expect(
          levels[i].threeStarShots,
          greaterThanOrEqualTo(levels[i - 1].threeStarShots),
        );
        expect(
          levels[i].blocks.length,
          greaterThan(levels[i - 1].blocks.length),
        );
      }
      expect(levels.first.threeStarShots, 1);
      expect(levels.last.threeStarShots, greaterThanOrEqualTo(3));
    });

    test('materials follow the brief', () {
      final byId = {for (final level in levels) level.id: level};
      // Level 1 is all wood.
      final first = byId['first_fling']!;
      expect(count(first, BlockMaterial.wood), first.blocks.length);
      // Level 2 mixes wood and stone and nothing else.
      final towers = byId['tipsy_towers']!;
      expect(count(towers, BlockMaterial.wood), greaterThan(8));
      expect(count(towers, BlockMaterial.stone), greaterThan(8));
      expect(count(towers, BlockMaterial.glass), 0);
      expect(count(towers, BlockMaterial.tnt), 0);
      // Level 3 is mostly glass, with one or two crates of TNT.
      final glass = byId['glasshouse']!;
      expect(
        count(glass, BlockMaterial.glass),
        greaterThan(glass.blocks.length ~/ 2),
      );
      expect(count(glass, BlockMaterial.tnt), inInclusiveRange(1, 2));
      // Level 4 stands on a cliff.
      final keep = byId['keep']!;
      expect(keep.statics.map((s) => s.kind), [StaticKind.platformCliff]);
      expect(keep.statics.single.position.y, platformCliffDepth);
    });
  });

  group('the geometry checks notice', () {
    LevelSpec withBlocks(List<BlockSpec> blocks) => LevelSpec(
      id: 'check',
      name: 'Check',
      tagline: '',
      blocks: blocks,
      villagers: const [],
      maxShots: 3,
      threeStarShots: 1,
      twoStarShots: 2,
      focus: vm.Vector3(0, 1, -24),
      focusRadius: 4,
    );

    test('a block that floats', () {
      final resting = withBlocks([
        BlockSpec.at(BlockKind.woodCube, 0, 0.3, -24),
        BlockSpec.at(BlockKind.woodCube, 0, 0.9, -24),
      ]);
      expect(findUnsupported(resting), isEmpty);
      final hovering = withBlocks([
        BlockSpec.at(BlockKind.woodCube, 0, 0.3, -24),
        BlockSpec.at(BlockKind.woodCube, 0, 0.95, -24),
      ]);
      expect(findUnsupported(hovering), hasLength(1));
      final beside = withBlocks([
        BlockSpec.at(BlockKind.woodCube, 0, 0.3, -24),
        BlockSpec.at(BlockKind.woodCube, 0.62, 0.9, -24),
      ]);
      expect(findUnsupported(beside), hasLength(1));
    });

    test('two blocks in the same place', () {
      final level = withBlocks([
        BlockSpec.at(BlockKind.woodCube, 0, 0.3, -24),
        BlockSpec.at(BlockKind.woodCube, 0.5, 0.3, -24),
        BlockSpec.at(BlockKind.woodCube, 1.1, 0.3, -24),
      ]);
      // The first two share 10 cm; the second and third only touch.
      expect(findOverlaps(level), hasLength(1));
    });

    test('a block outside the zone or the frame', () {
      final level = withBlocks([
        BlockSpec.at(BlockKind.woodCube, 7.9, 0.3, -24),
        BlockSpec.at(BlockKind.woodCube, 0, 0.3, -17.9),
      ]);
      expect(findOutOfZone(level), hasLength(2));
      expect(findOutOfFocus(level), hasLength(2));
    });
  });

  for (final level in levels) {
    group(level.id, () {
      test('has the size the brief asked for', () {
        final (minBlocks, maxBlocks, minVillagers, maxVillagers) =
            budgets[level.id]!;
        expect(
          level.blocks.length,
          inInclusiveRange(minBlocks, maxBlocks),
          reason: 'blocks',
        );
        expect(
          level.villagers.length,
          inInclusiveRange(minVillagers, maxVillagers),
          reason: 'villagers',
        );
        // Whatever the budget, far below what the engine was measured at.
        expect(level.blocks.length, lessThan(120));
      });

      test('everything stands inside the structure zone', () {
        expect(findOutOfZone(level), isEmpty);
      });

      test('everything is inside the sphere the camera frames', () {
        expect(findOutOfFocus(level), isEmpty);
      });

      test('nothing interpenetrates', () {
        expect(findOverlaps(level), isEmpty);
      });

      test('nothing floats', () {
        expect(findUnsupported(level), isEmpty);
      });

      test('stands still for twenty seconds and hurts nobody', () async {
        final runner = await LevelRunner.load(level);
        // Tighter sideways than the runner's default: nothing may creep.
        final report = await runner.checkStability(
          seconds: 20,
          driftTolerance: 0.01,
          tiltToleranceDegrees: 1,
        );
        expect(report.stable, isTrue, reason: '$report');
        expect(report.knockouts, isEmpty);
        expect(report.settleInSeconds, lessThan(1.0), reason: '$report');
        expect(runner.sim.villagersRemaining, level.villagers.length);
        expect(runner.sim.blocks.every((b) => b.alive), isTrue);
        runner.dispose();
      });

      for (final pause in pauses) {
        final pace = pause == 0 ? 'at once' : 'after ${pause.round()} s';
        test('the recorded solution earns three stars, fired $pace', () async {
          final shots = solutions[level.id]!.threeStar;
          // Nothing but turning and pulling: the elevation is the default.
          for (final shot in shots) {
            expect(shot.pitchDeg, Tuning.defaultPitchDeg);
          }
          final game = await play(level, shots, pause: pause);
          expect(game.result, isNotNull, reason: game.text);
          expect(game.result!.cleared, isTrue, reason: game.text);
          expect(
            game.result!.shotsUsed,
            lessThanOrEqualTo(level.threeStarShots),
          );
          expect(game.result!.stars, 3, reason: game.text);
        });

        test(
          'aiming at each villager in turn clears it, fired $pace',
          () async {
            final game = await playMethodically(level, pause: pause);
            expect(game.result, isNotNull, reason: game.text);
            expect(game.result!.cleared, isTrue, reason: game.text);
            expect(
              game.shots.length,
              lessThanOrEqualTo(level.villagers.length),
            );
            expect(game.shots.length, lessThanOrEqualTo(level.maxShots));
            // Careful but unimaginative play is not what three stars are for.
            expect(game.result!.stars, lessThan(3), reason: game.text);
          },
        );
      }

      test('the simulation repeats itself', () async {
        final shots = solutions[level.id]!.threeStar;
        final first = await play(level, shots);
        final second = await play(level, shots);
        expect(second.text, first.text);
      });
    });
  }

  test('the first level falls to one good rock', () async {
    final level = Levels.firstFling();
    final game = await play(level, solutions[level.id]!.threeStar);
    expect(game.shots, hasLength(1));
    expect(game.shots.single.knockouts, hasLength(level.villagers.length));
    expect(game.result!.stars, 3);
  });

  test('one rock on a tower brings both towers down', () async {
    final level = Levels.tipsyTowers();
    final game = await play(level, solutions[level.id]!.threeStar);
    expect(game.shots, hasLength(1));
    final shot = game.shots.single;
    expect(shot.knockouts, hasLength(4));
    // Nobody up there was hit by the rock: they came down with the towers.
    expect(shot.knockouts.where((k) => k.cause == KoCause.rock), isEmpty);
    // Both towers went: most of the level's blocks ended somewhere else.
    expect(shot.blocksDisplaced, greaterThan(level.blocks.length * 3 ~/ 4));
  });

  test('the fireworks in the glasshouse go off and break glass', () async {
    final level = Levels.theGlasshouse();
    final runner = await LevelRunner.load(level);
    for (final aim in solutions[level.id]!.threeStar) {
      await runner.fireAim(aim);
    }
    expect(runner.sim.tntDetonated, 2);
    expect(runner.sim.glassBroken, greaterThan(10));
    expect(runner.sim.phase, SimPhase.won);
    runner.dispose();
  });

  group('the keep', () {
    final level = Levels.keepOfTheVeryTallKing();

    test('is three groups, each needing a rock of its own', () {
      // The search found no single rock that knocks out more than three of
      // the seven (1886 tried on a grid) and no clearance in three rocks
      // (24587 sequences tried). The layout is why: a hut and a lookout on
      // the ground, well apart, and everyone else 3.5 m above them.
      final left = level.villagers.where((v) => v.position.x < -5).toList();
      final right = level.villagers.where((v) => v.position.x > 5).toList();
      final rock = level.villagers
          .where((v) => v.position.x.abs() <= 5)
          .toList();
      expect(left, isNotEmpty);
      expect(right, isNotEmpty);
      expect(rock.length, greaterThanOrEqualTo(4));
      for (final villager in rock) {
        expect(villager.position.y, greaterThan(platformCliffDepth));
      }
      final cliff = level.statics.single.position;
      for (final villager in [...left, ...right]) {
        final dx = villager.position.x - cliff.x;
        final dz = villager.position.z - cliff.z;
        expect(dx * dx + dz * dz, greaterThan(5.5 * 5.5));
      }
      for (final a in left) {
        for (final b in right) {
          expect(a.position.distanceTo(b.position), greaterThan(10));
        }
      }
      expect(level.threeStarShots, greaterThanOrEqualTo(3));
    });

    test('has its king on the highest point', () {
      final king = level.villagers.singleWhere(
        (v) => v.kind == VillagerKind.king,
      );
      for (final other in level.villagers) {
        if (other == king) continue;
        expect(king.position.y, greaterThan(other.position.y + 2));
      }
    });

    for (final pause in pauses) {
      final pace = pause == 0 ? 'at once' : 'after ${pause.round()} s';
      test('falls to the reliable six rocks, fired $pace', () async {
        final shots = solutions[level.id]!.reliable!;
        for (final shot in shots) {
          expect(shot.pitchDeg, Tuning.defaultPitchDeg);
        }
        final game = await play(level, shots, pause: pause);
        expect(game.result?.cleared, isTrue, reason: game.text);
        expect(game.result!.shotsUsed, lessThanOrEqualTo(level.twoStarShots));
        expect(game.result!.stars, greaterThanOrEqualTo(2));
      });
    }

    test('falls to the best four rocks found, king and all', () async {
      final best = solutions[level.id]!.best!;
      final game = await play(level, best);
      expect(game.result?.cleared, isTrue, reason: game.text);
      expect(game.result!.shotsUsed, 4);
      expect(game.result!.stars, 3);
      // The king comes down with his tower, not from a direct hit.
      final king = level.villagers.indexWhere(
        (v) => v.kind == VillagerKind.king,
      );
      final fall = game.shots
          .expand((shot) => shot.knockouts)
          .firstWhere((k) => k.villager == king);
      expect(fall.cause, isNot(KoCause.rock));
    });
  });
}
