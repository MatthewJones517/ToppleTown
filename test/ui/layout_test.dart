// Every screen at every supported window size. A layout overflow is a
// Flutter error, and any Flutter error fails the test.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slingshot/game/contract/catalog.dart';
import 'package:slingshot/game/contract/hud.dart';
import 'package:slingshot/ui/app.dart';
import 'package:slingshot/ui/dev/fake_game_controller.dart';
import 'package:slingshot/ui/keys.dart';
import 'package:slingshot/ui/theme.dart';

import 'support.dart';

const sizes = [Size(1280, 720), Size(2560, 1440), Size(900, 700)];

/// Awkward content: lots of levels, long names, long score lines.
final List<LevelInfo> crowdedLevels = [
  for (var i = 0; i < 9; i++)
    LevelInfo(
      index: i,
      id: 'crowded_$i',
      name: i.isEven
          ? 'The Extraordinarily Precarious Pavilion of Level ${i + 1}'
          : 'Hut',
      tagline: 'A tagline that goes on rather longer than any sensible tagline should.',
      maxShots: i == 4 ? 12 : 3 + i % 4,
      threeStarShots: 1,
      twoStarShots: 2,
      villagerCount: i == 4 ? 14 : 2 + i,
    ),
];

void main() {
  setUpAll(loadUiFonts);

  for (final size in sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    for (final crowded in [false, true]) {
      final levels = crowded ? crowdedLevels : kFakeLevels;
      final suffix = crowded ? ' with awkward content' : '';
      FakeGameController newGame() => FakeGameController(levels: levels);

      testWidgets('$label loading and menus$suffix', (tester) async {
        final game = newGame()..setLoading(0.4);
        final progress = MemoryProgressStore({
          levels[0].id: const LevelProgress(
            bestScore: 1234567,
            bestStars: 3,
            cleared: true,
          ),
        });
        await pumpGame(tester, game, size: size, progress: progress);
        await run(tester, const Duration(milliseconds: 500));
        expectNoFlutterErrors(tester, 'loading at $label');

        game.finishLoading();
        await run(tester);
        expectNoFlutterErrors(tester, 'main menu at $label');
        // The Play button and the mute toggle are fully inside the window.
        final window = Offset.zero & size;
        for (final k in [UiKeys.playButton, UiKeys.muteButton]) {
          final rect = tester.getRect(find.byKey(k));
          expect(window.contains(rect.topLeft), isTrue, reason: '$k $rect');
          expect(window.contains(rect.bottomRight), isTrue, reason: '$k $rect');
        }

        await tester.tap(find.byKey(UiKeys.playButton));
        await run(tester);
        expectNoFlutterErrors(tester, 'level select at $label');
        expect(find.byKey(UiKeys.levelCard(0)), findsOneWidget);
      });

      testWidgets('$label playing$suffix', (tester) async {
        final game = newGame();
        await pumpGame(tester, game, size: size);
        final window = Offset.zero & size;
        for (var index = 0; index < levels.length; index += 4) {
          game.beginLevel(index, phase: GamePhase.intro);
          await run(tester, const Duration(seconds: 1));
          expectNoFlutterErrors(tester, 'intro $index at $label');
          final card = tester.getRect(find.byKey(UiKeys.introCard));
          expect(
            card.left,
            greaterThanOrEqualTo(0),
            reason: 'intro card $card',
          );
          expect(
            card.right,
            lessThanOrEqualTo(size.width),
            reason: 'intro card $card',
          );

          game.update((s) => s.copyWith(phase: GamePhase.aiming));
          await run(tester, const Duration(seconds: 1));
          game.update((s) => s.copyWith(pull: 1, score: 123456, shotsUsed: 1));
          game.send(
            VillagerKnockedOut(
              kind: VillagerKind.jester,
              points: 500,
              remaining: 1,
              screenPosition: Offset(size.width - 2, 2),
            ),
          );
          await run(tester, const Duration(milliseconds: 600));
          expectNoFlutterErrors(tester, 'hud $index at $label');

          // The top row does not collide, and nothing hangs off the window.
          final plaque = tester.getRect(find.byKey(UiKeys.hudPlaque));
          final goal = tester.getRect(find.byKey(UiKeys.hudGoal));
          final score = tester.getRect(find.byKey(UiKeys.hudScore));
          final restart = tester.getRect(find.byKey(UiKeys.hudRestart));
          final pause = tester.getRect(find.byKey(UiKeys.hudPause));
          expect(
            plaque.right,
            lessThanOrEqualTo(goal.left),
            reason: '$plaque $goal',
          );
          expect(
            goal.right,
            lessThanOrEqualTo(score.left),
            reason: '$goal $score',
          );
          expect(
            score.right,
            lessThanOrEqualTo(restart.left),
            reason: '$score $restart',
          );
          expect(restart.right, lessThanOrEqualTo(pause.left));
          for (final k in [
            UiKeys.hudPlaque,
            UiKeys.hudRocks,
            UiKeys.hudPause,
            UiKeys.powerMeter,
            UiKeys.scorePopup,
          ]) {
            final rect = tester.getRect(find.byKey(k));
            expect(
              window.inflate(1).contains(rect.topLeft) &&
                  window.inflate(1).contains(rect.bottomRight),
              isTrue,
              reason: '$k at $rect is outside $window (level $index)',
            );
          }

          // Last rock.
          game.update(
            (s) => s.copyWith(
              phase: GamePhase.settling,
              pull: 0,
              shotsUsed: s.shotsAllowed - 1,
            ),
          );
          await tester.pump();
          game.update((s) => s.copyWith(phase: GamePhase.aiming));
          await run(tester, const Duration(milliseconds: 700));
          expectNoFlutterErrors(tester, 'last rock $index at $label');

          game.setPaused(true);
          await run(tester, const Duration(seconds: 1));
          expectNoFlutterErrors(tester, 'pause $index at $label');
          final resume = tester.getRect(find.byKey(UiKeys.pauseResume));
          expect(window.contains(resume.topLeft), isTrue);
          expect(window.contains(resume.bottomRight), isTrue);
          game.setPaused(false);
          await run(tester, const Duration(milliseconds: 400));
        }
      });

      testWidgets('$label results$suffix', (tester) async {
        final game = newGame();
        await pumpGame(tester, game, size: size);
        final window = Offset.zero & size;
        final last = levels.length - 1;
        Future<void> check(String what, List<Key> buttons) async {
          await showResults(tester);
          expectNoFlutterErrors(tester, '$what at $label');
          for (final k in buttons) {
            final rect = tester.getRect(find.byKey(k));
            expect(
              window.contains(rect.topLeft) &&
                  window.contains(rect.bottomRight),
              isTrue,
              reason: '$what: $k at $rect is outside $window',
            );
          }
        }

        game.beginLevel(0);
        await tester.pump();
        game.finishLevel(0, shotsUsed: 1, glassBroken: 7);
        await check('hole in one', [
          UiKeys.resultsNext,
          UiKeys.resultsRetry,
          UiKeys.resultsMenu,
        ]);

        // A long breakdown from a game with more kinds of bonus.
        game.beginLevel(0);
        await tester.pump();
        final base = game.resultFor(0, shotsUsed: 2, cleared: true);
        game.emit(
          game.state.copyWith(
            phase: GamePhase.won,
            result: LevelResult(
              levelIndex: 0,
              cleared: true,
              shotsUsed: 2,
              shotsAllowed: base.shotsAllowed,
              villagersDown: base.villagersDown,
              villagersTotal: base.villagersTotal,
              score: 8 * 12345,
              stars: 2,
              breakdown: [
                for (var i = 0; i < 8; i++)
                  ScoreLine(
                    'A very long bonus description number ${i + 1} of eight',
                    12345,
                  ),
              ],
            ),
          ),
        );
        await run(tester, const Duration(seconds: 4));
        await check('long breakdown', [UiKeys.resultsNext, UiKeys.resultsMenu]);

        game.beginLevel(last);
        await tester.pump();
        game.finishLevel(last, shotsUsed: 1, glassBroken: 3);
        await check('finale', [UiKeys.resultsRetry, UiKeys.resultsMenu]);

        final crowd = levels.indexWhere((l) => l.villagerCount > 8);
        final lossLevel = crowd < 0 ? 2 : crowd;
        game.beginLevel(lossLevel);
        await tester.pump();
        game.finishLevel(
          lossLevel,
          shotsUsed: levels[lossLevel].maxShots,
          cleared: false,
          villagersDown: 1,
        );
        await check('loss', [UiKeys.resultsRetry, UiKeys.resultsMenu]);
      });
    }
  }

  test('interface scale follows the short side, and narrow windows shrink', () {
    expect(uiScaleFor(const Size(1280, 720)), 1.0);
    expect(uiScaleFor(const Size(2560, 1440)), 2.0);
    expect(uiScaleFor(const Size(1920, 1080)), 1.5);
    expect(uiScaleFor(const Size(3440, 1440)), 2.0);
    expect(uiScaleFor(const Size(900, 700)), closeTo(0.9, 0.001));
    expect(uiScaleFor(Size.zero), 1.0);
  });

  test('points are grouped in thousands', () {
    expect(formatPoints(0), '0');
    expect(formatPoints(999), '999');
    expect(formatPoints(1000), '1,000');
    expect(formatPoints(12500), '12,500');
    expect(formatPoints(1234567), '1,234,567');
  });
}
