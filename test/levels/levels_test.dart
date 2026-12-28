// The four launch levels: that they are what the brief asked for, that
// they are built honestly (nothing floating, nothing interpenetrating,
// everything in the structure zone), that they stand still, and that the
// recorded solutions still clear them within the star thresholds.

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/levels.dart';
import 'package:topple_town/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../support/level_runner.dart';
import 'level_checks.dart';
import 'solutions.dart';

/// What each level was asked to be.
typedef SizeBudget = ({
  int minBlocks,
  int maxBlocks,
  int minVillagers,
  int maxVillagers,
});

const Map<String, SizeBudget> sizeBudgets = {
  'first_fling': (
    minBlocks: 12,
    maxBlocks: 20,
    minVillagers: 2,
    maxVillagers: 4,
  ),
  'tipsy_towers': (
    minBlocks: 25,
    maxBlocks: 40,
    minVillagers: 4,
    maxVillagers: 4,
  ),
  'glasshouse': (
    minBlocks: 35,
    maxBlocks: 55,
    minVillagers: 5,
    maxVillagers: 5,
  ),
  'keep': (minBlocks: 60, maxBlocks: 90, minVillagers: 6, maxVillagers: 7),
};

int countBlocksOf(LevelSpec level, BlockMaterial material) =>
    level.blocks.where((block) => block.kind.material == material).length;

/// How long the player takes over each rock, in seconds. A level at rest
/// still creeps by fractions of a millimetre, which is enough to change how
/// a marginal collapse goes, so what is recorded has to hold at both.
const List<double> pausesInSeconds = [0, 6];

/// How a pause reads in a test's name.
String describePace(double pauseSeconds) =>
    pauseSeconds == 0 ? 'at once' : 'after ${pauseSeconds.round()} s';

/// How one game went, from the first rock to the last one fired.
class PlayedGame {
  PlayedGame(this.shots, this.result, this.summary);

  /// The game a [runner] has just played.
  PlayedGame.of(LevelRunner runner)
    : this(List.of(runner.shots), runner.sim.result, runner.summary());

  final List<ShotReport> shots;

  /// Null when the rocks fired did not finish the level.
  final LevelResult? result;

  /// The runner's account of the game, to show when an expectation fails.
  final String summary;
}

/// Fires [shots] in order, waiting [pauseSeconds] before each.
Future<PlayedGame> play(
  LevelSpec level,
  List<SlingAim> shots, {
  double pauseSeconds = 0,
}) async {
  final runner = await LevelRunner.load(level);
  try {
    for (final shot in shots) {
      if (runner.sim.phase != SimPhase.ready) break;
      if (pauseSeconds > 0) await runner.advance(pauseSeconds);
      await runner.fireAim(shot);
    }
    return PlayedGame.of(runner);
  } finally {
    runner.dispose();
  }
}

/// Plays like someone careful and unimaginative: every rock goes straight
/// at the first villager still standing, at the default elevation when a
/// pull reaches it there and at the first steeper one that does otherwise.
Future<PlayedGame> playMethodically(
  LevelSpec level, {
  double pauseSeconds = 0,
}) async {
  final runner = await LevelRunner.load(level);
  try {
    while (runner.sim.phase == SimPhase.ready) {
      if (pauseSeconds > 0) await runner.advance(pauseSeconds);
      final firstStanding = runner.sim.villagers.firstWhere(
        (villager) => villager.isStanding,
      );
      final aim = _aimAtLowestReachingPitch(firstStanding.position);
      expect(aim.yawDeg.abs(), lessThan(Tuning.maxYawDeg));
      await runner.fireAim(aim);
    }
    return PlayedGame.of(runner);
  } finally {
    runner.dispose();
  }
}

/// An aim through [target] at the default elevation, or at the first
/// steeper one (trying every [pitchStepDeg]) from which a pull reaches it.
/// Fails the test when even the steepest elevation allowed does not.
SlingAim _aimAtLowestReachingPitch(vm.Vector3 target) {
  const pitchStepDeg = 6;
  SlingAim? aim;
  for (
    var pitchDeg = Tuning.defaultPitchDeg;
    aim == null;
    pitchDeg += pitchStepDeg
  ) {
    expect(pitchDeg, lessThanOrEqualTo(Tuning.maxPitchDeg));
    aim = Sling.aimAt(target, pitchDeg: pitchDeg);
  }
  return aim;
}

void main() {
  final levels = Levels.all();

  group('the set', () {
    test('four levels in play order, with their names and taglines', () {
      expect(levels.map((level) => level.id), [
        'first_fling',
        'tipsy_towers',
        'glasshouse',
        'keep',
      ]);
      expect(levels.map((level) => level.name), [
        'First Fling',
        'Tipsy Towers',
        'The Glasshouse',
        'Keep of the Very Tall King',
      ]);
      expect(levels.map((level) => level.tagline), [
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
      expect(kinds.where((kind) => kind == VillagerKind.king), hasLength(1));
      expect(
        levels.last.villagers.map((villager) => villager.kind),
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
      expect(countBlocksOf(first, BlockMaterial.wood), first.blocks.length);
      // Level 2 mixes wood and stone and nothing else.
      final towers = byId['tipsy_towers']!;
      expect(countBlocksOf(towers, BlockMaterial.wood), greaterThan(8));
      expect(countBlocksOf(towers, BlockMaterial.stone), greaterThan(8));
      expect(countBlocksOf(towers, BlockMaterial.glass), 0);
      expect(countBlocksOf(towers, BlockMaterial.tnt), 0);
      // Level 3 is mostly glass, with one or two crates of TNT.
      final glasshouse = byId['glasshouse']!;
      expect(
        countBlocksOf(glasshouse, BlockMaterial.glass),
        greaterThan(glasshouse.blocks.length ~/ 2),
      );
      expect(
        countBlocksOf(glasshouse, BlockMaterial.tnt),
        inInclusiveRange(1, 2),
      );
      // Level 4 stands on a cliff.
      final keep = byId['keep']!;
      expect(keep.statics.map((staticSpec) => staticSpec.kind), [
        StaticKind.platformCliff,
      ]);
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
        final budget = sizeBudgets[level.id]!;
        expect(
          level.blocks.length,
          inInclusiveRange(budget.minBlocks, budget.maxBlocks),
          reason: 'blocks',
        );
        expect(
          level.villagers.length,
          inInclusiveRange(budget.minVillagers, budget.maxVillagers),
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
        expect(report.isStable, isTrue, reason: '$report');
        expect(report.knockouts, isEmpty);
        expect(report.settleInSeconds, lessThan(1.0), reason: '$report');
        expect(runner.sim.villagersRemaining, level.villagers.length);
        expect(runner.sim.blocks.every((block) => block.alive), isTrue);
        runner.dispose();
      });

      for (final pauseSeconds in pausesInSeconds) {
        final pace = describePace(pauseSeconds);
        test('the recorded solution earns three stars, fired $pace', () async {
          final shots = solutions[level.id]!.threeStar;
          // Nothing but turning and pulling: the elevation is the default.
          for (final shot in shots) {
            expect(shot.pitchDeg, Tuning.defaultPitchDeg);
          }
          final game = await play(level, shots, pauseSeconds: pauseSeconds);
          expect(game.result, isNotNull, reason: game.summary);
          expect(game.result!.cleared, isTrue, reason: game.summary);
          expect(
            game.result!.shotsUsed,
            lessThanOrEqualTo(level.threeStarShots),
          );
          expect(game.result!.stars, 3, reason: game.summary);
        });

        test(
          'aiming at each villager in turn clears it, fired $pace',
          () async {
            final game = await playMethodically(
              level,
              pauseSeconds: pauseSeconds,
            );
            expect(game.result, isNotNull, reason: game.summary);
            expect(game.result!.cleared, isTrue, reason: game.summary);
            expect(
              game.shots.length,
              lessThanOrEqualTo(level.villagers.length),
            );
            expect(game.shots.length, lessThanOrEqualTo(level.maxShots));
            // Careful but unimaginative play is not what three stars are for.
            expect(game.result!.stars, lessThan(3), reason: game.summary);
          },
        );
      }

      test('the simulation repeats itself', () async {
        final shots = solutions[level.id]!.threeStar;
        final first = await play(level, shots);
        final second = await play(level, shots);
        expect(second.summary, first.summary);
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
    expect(
      shot.knockouts.where((knockout) => knockout.cause == KnockoutCause.rock),
      isEmpty,
    );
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
      // Whoever stands more than this far left or right of the middle is in
      // an outwork; everyone else is up on the cliff.
      const outworkMinX = 5;
      final leftOutwork = level.villagers
          .where((villager) => villager.position.x < -outworkMinX)
          .toList();
      final rightOutwork = level.villagers
          .where((villager) => villager.position.x > outworkMinX)
          .toList();
      final onCliff = level.villagers
          .where((villager) => villager.position.x.abs() <= outworkMinX)
          .toList();
      expect(leftOutwork, isNotEmpty);
      expect(rightOutwork, isNotEmpty);
      expect(onCliff.length, greaterThanOrEqualTo(4));
      for (final villager in onCliff) {
        expect(villager.position.y, greaterThan(platformCliffDepth));
      }
      // The cliff is 4 m in radius, so this leaves a clear gap around it.
      const minDistanceFromCliffCenter = 5.5;
      final cliffCenter = level.statics.single.position;
      for (final villager in [...leftOutwork, ...rightOutwork]) {
        final dx = villager.position.x - cliffCenter.x;
        final dz = villager.position.z - cliffCenter.z;
        expect(
          dx * dx + dz * dz,
          greaterThan(minDistanceFromCliffCenter * minDistanceFromCliffCenter),
        );
      }
      const minDistanceBetweenOutworks = 10;
      for (final leftVillager in leftOutwork) {
        for (final rightVillager in rightOutwork) {
          expect(
            leftVillager.position.distanceTo(rightVillager.position),
            greaterThan(minDistanceBetweenOutworks),
          );
        }
      }
      expect(level.threeStarShots, greaterThanOrEqualTo(3));
    });

    test('has its king on the highest point', () {
      final king = level.villagers.singleWhere(
        (villager) => villager.kind == VillagerKind.king,
      );
      for (final other in level.villagers) {
        if (other == king) continue;
        expect(king.position.y, greaterThan(other.position.y + 2));
      }
    });

    for (final pauseSeconds in pausesInSeconds) {
      final pace = describePace(pauseSeconds);
      test('falls to the reliable six rocks, fired $pace', () async {
        final shots = solutions[level.id]!.reliable!;
        for (final shot in shots) {
          expect(shot.pitchDeg, Tuning.defaultPitchDeg);
        }
        final game = await play(level, shots, pauseSeconds: pauseSeconds);
        expect(game.result?.cleared, isTrue, reason: game.summary);
        expect(game.result!.shotsUsed, lessThanOrEqualTo(level.twoStarShots));
        expect(game.result!.stars, greaterThanOrEqualTo(2));
      });
    }

    test('falls to the best four rocks found, king and all', () async {
      final best = solutions[level.id]!.best!;
      final game = await play(level, best);
      expect(game.result?.cleared, isTrue, reason: game.summary);
      expect(game.result!.shotsUsed, 4);
      expect(game.result!.stars, 3);
      // The king comes down with his tower, not from a direct hit.
      final kingIndex = level.villagers.indexWhere(
        (villager) => villager.kind == VillagerKind.king,
      );
      final kingsKnockout = game.shots
          .expand((shot) => shot.knockouts)
          .firstWhere((knockout) => knockout.villagerIndex == kingIndex);
      expect(kingsKnockout.cause, isNot(KnockoutCause.rock));
    });
  });
}
