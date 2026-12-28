// Renders every screen to test/ui/goldens. Refresh the pictures with
//
//     flutter test test/ui/golden_test.dart --update-goldens
//
// and look at them: they are how the interface gets reviewed without a
// window.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/ui/app.dart';
import 'package:topple_town/ui/dev/fake_game_controller.dart';
import 'package:topple_town/ui/keys.dart';

import 'support.dart';

/// Compares the whole interface, as it is right now, with the picture
/// goldens/[name].png.
Future<void> snap(WidgetTester tester, String name) async {
  await expectLater(
    find.byType(SlingshotApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

/// A player who has cleared the first two levels, so menus have best
/// scores, stars and both locked and unlocked levels to show.
MemoryProgressStore progressWithTwoLevelsCleared() => MemoryProgressStore({
  kFakeLevels[0].id: const LevelProgress(
    bestScore: 11200,
    bestStars: 3,
    cleared: true,
  ),
  kFakeLevels[1].id: const LevelProgress(
    bestScore: 5400,
    bestStars: 1,
    cleared: true,
  ),
});

void main() {
  setUpAll(() async {
    TolerantGoldenComparator.install('golden_test.dart');
    await loadUiFonts();
  });

  testWidgets('loading', (tester) async {
    final game = FakeGameController()..setLoading(0.62);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(milliseconds: 600));
    await snap(tester, 'loading');
  });

  for (final backdrop in FakeBackdrop.values) {
    testWidgets('main menu over ${backdrop.name}', (tester) async {
      final game = FakeGameController(backdrop: backdrop)..finishLoading();
      await pumpGame(tester, game, progress: progressWithTwoLevelsCleared());
      await letTimePass(tester);
      await snap(tester, 'main_menu_${backdrop.name}');
    });
  }

  testWidgets('level select', (tester) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)
      ..finishLoading();
    await pumpGame(tester, game, progress: progressWithTwoLevelsCleared());
    await letTimePass(tester, const Duration(seconds: 2));
    await tester.tap(find.byKey(UiKeys.playButton));
    await letTimePass(tester);
    await snap(tester, 'level_select');
  });

  testWidgets('hud intro', (tester) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)
      ..beginLevel(1, phase: GamePhase.intro);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(milliseconds: 1500));
    await snap(tester, 'hud_intro');
    game.update((hud) => hud.copyWith(phase: GamePhase.aiming));
    await letTimePass(tester, const Duration(milliseconds: 260));
    await snap(tester, 'hud_intro_leaving');
  });

  testWidgets('hud first level hint', (tester) async {
    final game = FakeGameController()..beginLevel(0);
    await pumpGame(tester, game);
    await letTimePass(tester);
    await snap(tester, 'hud_hint');
  });

  testWidgets('hud mid-level over a busy scene, pulling, with popups', (
    tester,
  ) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)..beginLevel(2);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(seconds: 2));
    game.update(
      (hud) => hud.copyWith(shotsUsed: 2, villagersRemaining: 3, score: 1200),
    );
    await letTimePass(tester, const Duration(seconds: 1));
    game.update((hud) => hud.copyWith(pull: 0.72));
    game.send(
      const VillagerKnockedOut(
        kind: VillagerKind.farmer,
        points: 500,
        remaining: 2,
        screenPosition: Offset(820, 420),
      ),
    );
    game.send(
      const BlockDestroyed(
        material: BlockMaterial.glass,
        points: 100,
        screenPosition: Offset(980, 500),
      ),
    );
    game.update((hud) => hud.copyWith(villagersRemaining: 2, score: 1800));
    await letTimePass(tester, const Duration(milliseconds: 150));
    await snap(tester, 'hud_busy_popup_early');
    await letTimePass(tester, const Duration(milliseconds: 450));
    await snap(tester, 'hud_busy');
    await letTimePass(tester, const Duration(milliseconds: 600));
    await snap(tester, 'hud_busy_popup_late');
  });

  testWidgets('hud last rock banner', (tester) async {
    final game = FakeGameController()..beginLevel(1, phase: GamePhase.settling);
    await pumpGame(tester, game);
    game.update(
      (hud) => hud.copyWith(shotsUsed: 4, villagersRemaining: 1, score: 1700),
    );
    await letTimePass(tester, const Duration(seconds: 2));
    game.update((hud) => hud.copyWith(phase: GamePhase.aiming));
    await letTimePass(tester, const Duration(milliseconds: 1000));
    await snap(tester, 'hud_last_rock');
  });

  testWidgets('pause', (tester) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)..beginLevel(1);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(seconds: 2));
    game.setPaused(true);
    await letTimePass(tester, const Duration(seconds: 2));
    await snap(tester, 'pause');
  });

  testWidgets('results: three stars, with the star reveal mid-flight', (
    tester,
  ) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)..beginLevel(1);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(seconds: 1));
    game.finishLevel(1, shotsUsed: 2);
    // One second of looking at the wreckage, then the panel.
    await letTimePass(tester, const Duration(milliseconds: 1000));
    await letTimePass(tester, const Duration(milliseconds: 700));
    await snap(tester, 'results_anim_1_first_star');
    await letTimePass(tester, const Duration(milliseconds: 500));
    await snap(tester, 'results_anim_2_second_star');
    await letTimePass(tester, const Duration(milliseconds: 1600));
    await snap(tester, 'results_anim_3_counting');
    await letResultsPlayOut(tester);
    await snap(tester, 'results_win_3_stars');
  });

  testWidgets('results: two stars and a new best', (tester) async {
    final game = FakeGameController()..beginLevel(1);
    await pumpGame(tester, game, progress: progressWithTwoLevelsCleared());
    await letTimePass(tester, const Duration(seconds: 1));
    game.finishLevel(1, shotsUsed: 3);
    await letResultsPlayOut(tester);
    await snap(tester, 'results_win_2_stars_new_best');
  });

  testWidgets('results: one star', (tester) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)..beginLevel(0);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(seconds: 1));
    game.finishLevel(0, shotsUsed: 4, glassBroken: 0);
    await letResultsPlayOut(tester);
    await snap(tester, 'results_win_1_star');
  });

  testWidgets('results: last level, hole in one', (tester) async {
    final game = FakeGameController()..beginLevel(3);
    await pumpGame(tester, game, progress: progressWithTwoLevelsCleared());
    await letTimePass(tester, const Duration(seconds: 1));
    game.finishLevel(3, shotsUsed: 1, glassBroken: 5);
    await letResultsPlayOut(tester);
    await snap(tester, 'results_finale');
  });

  testWidgets('results: lost', (tester) async {
    final game = FakeGameController(backdrop: FakeBackdrop.busy)..beginLevel(2);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(seconds: 1));
    game.finishLevel(2, shotsUsed: 5, cleared: false, villagersDown: 2);
    await letResultsPlayOut(tester);
    await snap(tester, 'results_lost');
  });

  group('narrow 900x700 window', () {
    const narrowWindow = Size(900, 700);

    testWidgets('menu, level select', (tester) async {
      final game = FakeGameController(backdrop: FakeBackdrop.busy)
        ..finishLoading();
      await pumpGame(
        tester,
        game,
        progress: progressWithTwoLevelsCleared(),
        size: narrowWindow,
      );
      await letTimePass(tester);
      await snap(tester, 'narrow_main_menu');
      await tester.tap(find.byKey(UiKeys.playButton));
      await letTimePass(tester);
      await snap(tester, 'narrow_level_select');
    });

    testWidgets('hud with a long name, many rocks and a full pull', (
      tester,
    ) async {
      final game = FakeGameController(
        backdrop: FakeBackdrop.busy,
        levels: const [
          LevelInfo(
            index: 0,
            id: 'long',
            name: 'The Extraordinarily Precarious Pavilion',
            tagline: 'A tagline that goes on rather longer than it should.',
            maxShots: 9,
            threeStarShots: 3,
            twoStarShots: 5,
            villagerCount: 12,
          ),
        ],
      )..beginLevel(0, phase: GamePhase.intro);
      await pumpGame(tester, game, size: narrowWindow);
      await letTimePass(tester, const Duration(milliseconds: 1500));
      await snap(tester, 'narrow_hud_intro');
      game.update((hud) => hud.copyWith(phase: GamePhase.aiming));
      await letTimePass(tester, const Duration(seconds: 2));
      game.update(
        (hud) => hud.copyWith(
          shotsUsed: 4,
          score: 123456,
          pull: 1,
          villagersRemaining: 10,
        ),
      );
      await letTimePass(tester, const Duration(seconds: 1));
      await snap(tester, 'narrow_hud');
    });

    testWidgets('results', (tester) async {
      final game = FakeGameController(backdrop: FakeBackdrop.busy)
        ..beginLevel(3);
      await pumpGame(
        tester,
        game,
        progress: progressWithTwoLevelsCleared(),
        size: narrowWindow,
      );
      await letTimePass(tester, const Duration(seconds: 1));
      game.finishLevel(3, shotsUsed: 1, glassBroken: 5);
      await letResultsPlayOut(tester);
      await snap(tester, 'narrow_results_finale');
    });
  });
}
