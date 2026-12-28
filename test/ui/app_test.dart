import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/audio.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/ui/app.dart';
import 'package:topple_town/ui/dev/fake_game_controller.dart';
import 'package:topple_town/ui/keys.dart';
import 'package:topple_town/ui/screens/game_hud.dart';
import 'package:topple_town/ui/widgets/outlined_text.dart';

import 'support.dart';

/// Short for find.byKey, which nearly every line of this file needs.
Finder key(Key widgetKey) => find.byKey(widgetKey);

/// Types of the widgets whose elements are waiting to rebuild.
Set<Type> dirtyWidgets(WidgetTester tester) {
  final dirtyTypes = <Type>{};
  void visit(Element element) {
    if (element.dirty) dirtyTypes.add(element.widget.runtimeType);
    element.visitChildren(visit);
  }

  tester.binding.rootElement!.visitChildren(visit);
  return dirtyTypes;
}

/// How many of the stars on the results screen have appeared so far.
int countRevealedResultStars() {
  bool isResultStar(Widget widget) {
    final widgetKey = widget.key;
    return widgetKey is ValueKey<String> &&
        widgetKey.value.startsWith('ui.results.star.');
  }

  return find.byWidgetPredicate(isResultStar).evaluate().length;
}

void main() {
  setUpAll(loadUiFonts);

  group('phase to screen', () {
    testWidgets('loading shows the loading screen and nothing else', (
      tester,
    ) async {
      final game = FakeGameController()..setLoading(0.3);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(key(UiKeys.loading), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
      expect(key(UiKeys.mainMenu), findsNothing);
      expect(key(UiKeys.hud), findsNothing);

      game.setLoading(0.8);
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(find.text('80%'), findsOneWidget);
    });

    testWidgets('menu shows the title, Play leads to level select and back', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      await pumpGame(tester, game);
      await letTimePass(tester);
      expect(key(UiKeys.mainMenu), findsOneWidget);
      expect(key(UiKeys.levelSelect), findsNothing);

      await tester.tap(key(UiKeys.playButton));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(key(UiKeys.levelSelect), findsOneWidget);
      expect(key(UiKeys.mainMenu), findsNothing);
      for (var i = 0; i < game.levels.length; i++) {
        expect(key(UiKeys.levelCard(i)), findsOneWidget);
      }

      await tester.tap(key(UiKeys.levelsBack));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(key(UiKeys.mainMenu), findsOneWidget);
      expect(key(UiKeys.levelSelect), findsNothing);
    });

    testWidgets('every playing phase shows the HUD and no modal', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(1, phase: GamePhase.intro);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      expect(key(UiKeys.introCard), findsOneWidget);
      for (final phase in [
        GamePhase.aiming,
        GamePhase.flying,
        GamePhase.settling,
      ]) {
        game.update((hud) => hud.copyWith(phase: phase));
        await letTimePass(tester, const Duration(seconds: 1));
        expect(key(UiKeys.hud), findsOneWidget, reason: '$phase');
        expect(key(UiKeys.introCard), findsNothing, reason: '$phase');
        for (final modal in [
          UiKeys.loading,
          UiKeys.mainMenu,
          UiKeys.levelSelect,
          UiKeys.pause,
          UiKeys.results,
        ]) {
          expect(key(modal), findsNothing, reason: '$phase $modal');
        }
      }
      expect(find.text('LEVEL 2'), findsOneWidget);
      expect(find.text('TO GO'), findsOneWidget);
    });

    testWidgets('paused shows the pause overlay; its buttons drive the game', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));

      await tester.tap(key(UiKeys.hudPause));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['setPaused(true)']);
      expect(key(UiKeys.pause), findsOneWidget);

      await tester.tap(key(UiKeys.pauseResume));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls.last, 'setPaused(false)');
      expect(key(UiKeys.pause), findsNothing);

      game.setPaused(true);
      await letTimePass(tester, const Duration(seconds: 1));
      game.calls.clear();
      await tester.tap(key(UiKeys.pauseRestart));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['setPaused(false)', 'restartLevel']);
      expect(key(UiKeys.pause), findsNothing);

      game.update((hud) => hud.copyWith(phase: GamePhase.aiming, paused: true));
      await letTimePass(tester, const Duration(seconds: 1));
      game.calls.clear();
      await tester.tap(key(UiKeys.pauseMenu));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['setPaused(false)', 'showMenu']);
      // Coming back from a level lands on level select, not the title.
      expect(key(UiKeys.levelSelect), findsOneWidget);
    });

    testWidgets('escape toggles pause while playing', (tester) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(key(UiKeys.pause), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(key(UiKeys.pause), findsNothing);
    });

    testWidgets('results wait about a second after the level ends', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(0, shotsUsed: 1);
      await letTimePass(tester, const Duration(milliseconds: 900));
      expect(key(UiKeys.results), findsNothing);
      expect(key(UiKeys.hud), findsOneWidget);
      await letTimePass(tester, const Duration(milliseconds: 300));
      expect(key(UiKeys.results), findsOneWidget);
    });
  });

  group('pointer events', () {
    testWidgets('a drag on empty HUD space reaches the 3D view', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester);
      expect(game.viewDragStarts, 0);

      await tester.dragFrom(const Offset(800, 450), const Offset(0, 160));
      await tester.pump();
      expect(game.viewPointerDowns, 1);
      expect(game.viewDragStarts, 1);
      expect(game.viewDragUpdates, greaterThan(0));
    });

    testWidgets('a drag that starts on HUD decoration also reaches the view', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester);
      var expectedDragStarts = 0;
      for (final decoration in [
        UiKeys.hudScore,
        UiKeys.hudPlaque,
        UiKeys.hudGoal,
        UiKeys.hudRocks,
        UiKeys.hint,
      ]) {
        await tester.dragFrom(
          tester.getCenter(key(decoration)),
          const Offset(40, 160),
        );
        await tester.pump();
        expectedDragStarts++;
        expect(
          game.viewDragStarts,
          expectedDragStarts,
          reason: '$decoration swallowed the drag',
        );
      }
    });

    testWidgets('the power meter does not block the view either', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester);
      game.update((hud) => hud.copyWith(pull: 0.5));
      await letTimePass(tester, const Duration(milliseconds: 500));
      await tester.dragFrom(
        tester.getCenter(key(UiKeys.powerMeter)),
        const Offset(60, 120),
      );
      await tester.pump();
      expect(game.viewDragStarts, 1);
    });

    testWidgets('buttons take their own taps and the view sees nothing', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester);
      await tester.tap(key(UiKeys.hudRestart));
      await tester.pump();
      expect(game.calls, ['restartLevel']);
      expect(game.viewPointerDowns, 0);
    });

    testWidgets('modal overlays swallow drags', (tester) async {
      final game = FakeGameController()..finishLoading();
      await pumpGame(tester, game);
      await letTimePass(tester);
      await tester.dragFrom(const Offset(300, 450), const Offset(0, 160));
      expect(game.viewPointerDowns, 0, reason: 'main menu');

      await tester.tap(key(UiKeys.playButton));
      await letTimePass(tester, const Duration(seconds: 1));
      await tester.dragFrom(const Offset(100, 850), const Offset(0, -160));
      expect(game.viewPointerDowns, 0, reason: 'level select');

      game.beginLevel(0);
      game.setPaused(true);
      await letTimePass(tester, const Duration(seconds: 1));
      await tester.dragFrom(const Offset(300, 450), const Offset(0, 160));
      expect(game.viewPointerDowns, 0, reason: 'pause');

      game.finishLevel(0, shotsUsed: 2);
      await letResultsPlayOut(tester);
      await tester.dragFrom(const Offset(100, 450), const Offset(0, 160));
      expect(game.viewPointerDowns, 0, reason: 'results');

      // And once play resumes the view gets its drags back.
      game.beginLevel(0);
      await letTimePass(tester, const Duration(seconds: 1));
      await tester.dragFrom(const Offset(800, 450), const Offset(0, 160));
      expect(game.viewDragStarts, 1);
    });
  });

  group('HUD', () {
    testWidgets('pulling rebuilds the power meter and nothing else', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(1);
      await pumpGame(tester, game);
      await letTimePass(tester);
      await tester.pump();
      expect(dirtyWidgets(tester), isEmpty);

      for (final pull in [0.1, 0.35, 0.8]) {
        game.update((hud) => hud.copyWith(pull: pull));
        expect(dirtyWidgets(tester), {PowerMeter}, reason: 'pull $pull');
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.text('80%'), findsWidgets);
      final meter = tester.widget<AnimatedOpacity>(key(UiKeys.powerMeter));
      expect(meter.opacity, 1);

      game.update((hud) => hud.copyWith(pull: 0));
      await letTimePass(tester, const Duration(milliseconds: 600));
      expect(tester.widget<AnimatedOpacity>(key(UiKeys.powerMeter)).opacity, 0);
    });

    testWidgets('score counts up to the new value', (tester) async {
      final game = FakeGameController()..beginLevel(1);
      await pumpGame(tester, game);
      await letTimePass(tester);
      expect(tester.widget<Text>(key(UiKeys.hudScore)).data, '0');
      game.update((hud) => hud.copyWith(score: 1500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final midway = int.parse(
        tester.widget<Text>(key(UiKeys.hudScore)).data!.replaceAll(',', ''),
      );
      expect(midway, inExclusiveRange(0, 1500));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(tester.widget<Text>(key(UiKeys.hudScore)).data, '1,500');
    });

    testWidgets('the hint shows on the first level until the first shot', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester);
      expect(key(UiKeys.hint), findsOneWidget);
      game.update((hud) => hud.copyWith(phase: GamePhase.flying, shotsUsed: 1));
      game.send(const ShotFired(shotNumber: 1, power: 0.7));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(key(UiKeys.hint), findsNothing);
      game.update((hud) => hud.copyWith(phase: GamePhase.aiming));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(key(UiKeys.hint), findsNothing);

      game.beginLevel(1);
      await letTimePass(tester, const Duration(seconds: 1));
      expect(key(UiKeys.hint), findsNothing, reason: 'only on the first level');
    });

    testWidgets('score popups appear where the game says and then go away', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(1);
      await pumpGame(tester, game);
      await letTimePass(tester);
      game.send(
        const VillagerKnockedOut(
          kind: VillagerKind.king,
          points: 500,
          remaining: 3,
          screenPosition: Offset(1000, 500),
        ),
      );
      game.send(
        const BlockDestroyed(material: BlockMaterial.glass, points: 100),
      );
      game.send(const ShotFired(shotNumber: 1, power: 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Only the event with a position on screen gets a popup.
      expect(key(UiKeys.scorePopup), findsOneWidget);
      final popupCenter = tester.getCenter(key(UiKeys.scorePopup));
      expect((popupCenter.dx - 1000).abs(), lessThan(8));
      expect(
        popupCenter.dy,
        inInclusiveRange(440, 505),
        reason: 'starts at the spot and rises',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        tester.getCenter(key(UiKeys.scorePopup)).dy,
        lessThan(popupCenter.dy),
      );
      await letTimePass(tester, const Duration(seconds: 2));
      expect(key(UiKeys.scorePopup), findsNothing);
    });

    testWidgets('a banner announces the last rock', (tester) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester);
      expect(key(UiKeys.lastRockBanner), findsNothing);
      game.update(
        (hud) => hud.copyWith(phase: GamePhase.settling, shotsUsed: 3),
      );
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(key(UiKeys.lastRockBanner), findsNothing);
      game.update((hud) => hud.copyWith(phase: GamePhase.aiming));
      await letTimePass(tester, const Duration(milliseconds: 800));
      expect(key(UiKeys.lastRockBanner), findsOneWidget);
      await letTimePass(tester, const Duration(seconds: 3));
      expect(key(UiKeys.lastRockBanner), findsNothing, reason: 'it is brief');
    });
  });

  group('progress', () {
    testWidgets('levels unlock one at a time as they are cleared', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      final progress = MemoryProgressStore();
      await pumpGame(tester, game, progress: progress);
      await letTimePass(tester);
      await tester.tap(key(UiKeys.playButton));
      await letTimePass(tester, const Duration(seconds: 2));

      // Locked: pressing does nothing.
      await tester.tap(key(UiKeys.levelCard(1)));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(game.calls, isEmpty);
      expect(find.textContaining('to unlock'), findsNWidgets(3));

      await tester.tap(key(UiKeys.levelCard(0)));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(game.calls, ['startLevel(0)']);
      expect(key(UiKeys.hud), findsOneWidget);

      // A loss records nothing and unlocks nothing.
      game.finishLevel(0, shotsUsed: 4, cleared: false, villagersDown: 1);
      await letResultsPlayOut(tester);
      expect(progress.progressFor(kFakeLevels[0].id), LevelProgress.none);

      // A two-star win is recorded the moment the result arrives.
      game.beginLevel(0);
      await letTimePass(tester, const Duration(seconds: 1));
      final win = game.resultFor(0, shotsUsed: 2, cleared: true);
      game.finishLevel(0, shotsUsed: 2);
      await tester.pump();
      expect(
        progress.progressFor(kFakeLevels[0].id),
        LevelProgress(bestScore: win.score, bestStars: 2, cleared: true),
      );
      await letResultsPlayOut(tester);
      expect(
        key(UiKeys.resultsNewBest),
        findsNothing,
        reason: 'a first clear is not a new best',
      );

      await tester.tap(key(UiKeys.resultsMenu));
      await letTimePass(tester, const Duration(seconds: 2));
      expect(key(UiKeys.levelSelect), findsOneWidget);
      expect(find.textContaining('to unlock'), findsNWidgets(2));
      expect(find.text(formatScore(win.score)), findsOneWidget);

      game.calls.clear();
      await tester.tap(key(UiKeys.levelCard(2)));
      await letTimePass(tester, const Duration(milliseconds: 300));
      expect(game.calls, isEmpty, reason: 'level 3 is still locked');
      await tester.tap(key(UiKeys.levelCard(1)));
      await letTimePass(tester, const Duration(milliseconds: 300));
      expect(game.calls, ['startLevel(1)']);
    });

    testWidgets('a better score is a new best; a worse one changes nothing', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(0);
      final progress = MemoryProgressStore();
      await pumpGame(tester, game, progress: progress);
      await letTimePass(tester, const Duration(seconds: 1));
      final id = kFakeLevels[0].id;

      game.finishLevel(0, shotsUsed: 3);
      await letResultsPlayOut(tester);
      final first = progress.progressFor(id);
      expect(first.bestStars, 1);

      game.beginLevel(0);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(0, shotsUsed: 1);
      await letResultsPlayOut(tester);
      expect(key(UiKeys.resultsNewBest), findsOneWidget);
      final best = progress.progressFor(id);
      expect(best.bestStars, 3);
      expect(best.bestScore, greaterThan(first.bestScore));

      game.beginLevel(0);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(0, shotsUsed: 4);
      await letResultsPlayOut(tester);
      expect(key(UiKeys.resultsNewBest), findsNothing);
      expect(progress.progressFor(id), best);
    });
  });

  group('results', () {
    for (final (shots, stars, headline) in [
      (2, 3, 'FLAWLESS!'),
      (3, 2, 'SMASHING!'),
      (5, 1, 'CLEARED!'),
    ]) {
      testWidgets('a win with $stars star(s)', (tester) async {
        final game = FakeGameController()..beginLevel(1);
        final audio = RecordingAudio();
        await pumpGame(tester, game, audio: audio);
        await letTimePass(tester, const Duration(seconds: 1));
        final result = game.resultFor(1, shotsUsed: shots, cleared: true);
        expect(result.stars, stars);
        game.finishLevel(1, shotsUsed: shots);

        // Stars arrive one at a time, never more than were earned.
        await letTimePass(tester, const Duration(milliseconds: 1000));
        var starsSeen = 0;
        for (var frame = 0; frame < 40; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
          final starsNow = countRevealedResultStars();
          expect(
            starsNow,
            inInclusiveRange(starsSeen, starsSeen + 1),
            reason: 'one at a time',
          );
          starsSeen = starsNow;
        }
        expect(starsSeen, stars);

        await letResultsPlayOut(tester);
        expect(find.text(headline), findsWidgets);
        for (var i = 0; i < 3; i++) {
          expect(
            key(UiKeys.resultsStar(i)),
            i < stars ? findsOneWidget : findsNothing,
          );
        }
        const starSounds = [Sfx.star1, Sfx.star2, Sfx.star3];
        expect(audio.played.where((sfx) => sfx == Sfx.levelWin), hasLength(1));
        expect(
          audio.played.where(starSounds.contains).toList(),
          starSounds.take(stars).toList(),
        );
        expect(
          audio.played.where((sfx) => sfx == Sfx.scoreTick).length,
          greaterThan(5),
        );

        // Every breakdown line is there and the total is the final score.
        for (final line in result.breakdown) {
          expect(find.text(line.label), findsOneWidget);
          expect(find.text('+${formatScore(line.points)}'), findsWidgets);
        }
        expect(
          tester.widget<OutlinedText>(key(UiKeys.resultsTotal)).text,
          formatScore(result.score),
        );

        game.calls.clear();
        await tester.tap(key(UiKeys.resultsNext));
        await tester.pump();
        expect(game.calls, [
          'startLevel(2)',
        ], reason: 'clearing level 2 unlocks level 3');
      });
    }

    testWidgets('the total ticks up line by line', (tester) async {
      final game = FakeGameController()..beginLevel(1);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      final result = game.resultFor(1, shotsUsed: 2, cleared: true);
      game.finishLevel(1, shotsUsed: 2);
      await letTimePass(tester, const Duration(milliseconds: 1000));
      int readTotalOnScreen() => int.parse(
        tester
            .widget<OutlinedText>(key(UiKeys.resultsTotal))
            .text
            .replaceAll(',', ''),
      );
      final totalsSeen = <int>{};
      var previousTotal = 0;
      for (var frame = 0; frame < 120; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        final total = readTotalOnScreen();
        expect(total, greaterThanOrEqualTo(previousTotal));
        previousTotal = total;
        totalsSeen.add(total);
      }
      expect(previousTotal, result.score);
      expect(
        totalsSeen.length,
        greaterThan(10),
        reason: 'it should count, not jump',
      );
    });

    testWidgets('Next Level, Retry and Menu', (tester) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(0, shotsUsed: 1);
      await letResultsPlayOut(tester);

      await tester.tap(key(UiKeys.resultsNext));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['startLevel(1)']);
      expect(key(UiKeys.results), findsNothing);

      game.finishLevel(1, shotsUsed: 2);
      await letResultsPlayOut(tester);
      game.calls.clear();
      await tester.tap(key(UiKeys.resultsRetry));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['restartLevel']);
      expect(key(UiKeys.results), findsNothing);

      game.finishLevel(1, shotsUsed: 2);
      await letResultsPlayOut(tester);
      game.calls.clear();
      await tester.tap(key(UiKeys.resultsMenu));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['showMenu']);
      expect(key(UiKeys.levelSelect), findsOneWidget);
    });

    testWidgets(
      'tapping skips the reveal; buttons cannot be hit before they show',
      (tester) async {
        final game = FakeGameController()..beginLevel(0);
        await pumpGame(tester, game);
        await letTimePass(tester, const Duration(seconds: 1));
        game.finishLevel(0, shotsUsed: 1);
        await letTimePass(tester, const Duration(milliseconds: 1400));
        await tester.tap(key(UiKeys.resultsNext), warnIfMissed: false);
        await tester.pump();
        expect(game.calls, isEmpty);
        // That tap skipped to the end instead.
        await tester.pump(const Duration(milliseconds: 50));
        final result = game.resultFor(0, shotsUsed: 1, cleared: true);
        expect(
          tester.widget<OutlinedText>(key(UiKeys.resultsTotal)).text,
          formatScore(result.score),
        );
        await tester.tap(key(UiKeys.resultsNext));
        await tester.pump();
        expect(game.calls, ['startLevel(1)']);
      },
    );

    testWidgets('the last level has no Next, and a finale instead', (
      tester,
    ) async {
      final game = FakeGameController()..beginLevel(3);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(3, shotsUsed: 3);
      await letResultsPlayOut(tester);
      expect(key(UiKeys.resultsNext), findsNothing);
      expect(key(UiKeys.resultsFinale), findsOneWidget);
      expect(key(UiKeys.resultsRetry), findsOneWidget);
      expect(key(UiKeys.resultsMenu), findsOneWidget);
    });

    testWidgets('a loss', (tester) async {
      final game = FakeGameController()..beginLevel(2);
      final audio = RecordingAudio();
      await pumpGame(tester, game, audio: audio);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(2, shotsUsed: 5, cleared: false, villagersDown: 2);
      await letResultsPlayOut(tester);
      expect(key(UiKeys.results), findsOneWidget);
      expect(find.text('3 little people still standing'), findsOneWidget);
      expect(find.text('OUT OF ROCKS!'), findsWidgets);
      expect(key(UiKeys.resultsNext), findsNothing);
      expect(key(UiKeys.resultsStar(0)), findsNothing);
      expect(key(UiKeys.resultsFinale), findsNothing);
      expect(audio.played, contains(Sfx.levelFail));
      expect(audio.played, isNot(contains(Sfx.levelWin)));
      expect(audio.played, isNot(contains(Sfx.star1)));

      await tester.tap(key(UiKeys.resultsRetry));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(game.calls, ['restartLevel']);
    });

    testWidgets('one survivor is singular', (tester) async {
      final game = FakeGameController()..beginLevel(0);
      await pumpGame(tester, game);
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(0, shotsUsed: 4, cleared: false, villagersDown: 1);
      await letResultsPlayOut(tester);
      expect(find.text('1 little person still standing'), findsOneWidget);
    });
  });

  group('sound', () {
    testWidgets('buttons click, and the mute button silences them', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      final audio = RecordingAudio();
      final progress = MemoryProgressStore();
      final reported = <bool>[];
      await pumpGame(
        tester,
        game,
        audio: audio,
        progress: progress,
        onMutedChanged: reported.add,
      );
      await letTimePass(tester);

      await tester.tap(key(UiKeys.playButton));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(audio.played, contains(Sfx.uiClick));
      await tester.tap(key(UiKeys.levelsBack));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(audio.played, contains(Sfx.uiBack));

      await tester.tap(key(UiKeys.muteButton));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(reported, [true]);
      expect(progress.muted, isTrue);
      audio.played.clear();
      await tester.tap(key(UiKeys.playButton));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(audio.played, isEmpty);

      await tester.tap(key(UiKeys.levelsBack));
      await letTimePass(tester, const Duration(seconds: 1));
      await tester.tap(key(UiKeys.muteButton));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(reported, [true, false]);
      expect(progress.muted, isFalse);
      expect(audio.played, [Sfx.uiClick]);
    });

    testWidgets(
      'a MuteGate shared with the game is flipped by the mute button',
      (tester) async {
        final game = FakeGameController()..finishLoading();
        final inner = RecordingAudio();
        final gate = MuteGate(inner);
        await pumpGame(tester, game, audio: gate);
        await letTimePass(tester);
        await tester.tap(key(UiKeys.muteButton));
        await letTimePass(tester, const Duration(milliseconds: 500));
        expect(gate.muted.value, isTrue);
        gate.play(Sfx.explosion);
        // Only the click of the mute button itself, from before it took
        // effect.
        expect(inner.played, [Sfx.uiClick]);
        inner.played.clear();
        await tester.tap(key(UiKeys.muteButton));
        await letTimePass(tester, const Duration(milliseconds: 500));
        gate.play(Sfx.explosion);
        expect(inner.played, [Sfx.uiClick, Sfx.explosion]);
      },
    );

    testWidgets('a saved mute preference is applied at start-up', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      final audio = RecordingAudio();
      final progress = MemoryProgressStore()..muted = true;
      final reported = <bool>[];
      await pumpGame(
        tester,
        game,
        audio: audio,
        progress: progress,
        onMutedChanged: reported.add,
      );
      await letTimePass(tester);
      expect(reported, [true]);
      await tester.tap(key(UiKeys.playButton));
      await letTimePass(tester, const Duration(seconds: 1));
      expect(audio.played, isEmpty);
    });
  });
}

/// [value] with a comma between each group of three digits, which is how
/// the interface writes points: 12500 becomes "12,500".
String formatScore(int value) {
  final digits = value.toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final digitsLeft = digits.length - i;
    if (i > 0 && digitsLeft % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  return grouped.toString();
}
