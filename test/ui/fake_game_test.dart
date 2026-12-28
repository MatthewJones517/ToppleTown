// The fake game is what the preview app and every other test stand on, so
// it gets a few checks of its own.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/ui/app.dart';
import 'package:topple_town/ui/dev/fake_game_controller.dart';
import 'package:topple_town/ui/keys.dart';

import 'support.dart';

void main() {
  setUpAll(loadUiFonts);

  test('results follow the scoring rules', () {
    final game = FakeGameController();
    // Level 2: five rocks, three stars within 2, two within 3, 4 people.
    final ace = game.resultFor(1, shotsUsed: 1, cleared: true, glassBroken: 3);
    expect(ace.stars, 3);
    // People, glass, the clear, four rocks to spare and the first-rock bonus.
    expect(ace.score, 4 * 500 + 3 * 100 + 1000 + 4 * 2000 + 3000);
    expect(
      ace.breakdown.fold<int>(0, (sum, line) => sum + line.points),
      ace.score,
    );

    final scrape = game.resultFor(
      1,
      shotsUsed: 5,
      cleared: true,
      glassBroken: 0,
    );
    expect(scrape.stars, 1);
    expect(scrape.score, 4 * 500 + 1000);

    final loss = game.resultFor(
      1,
      shotsUsed: 5,
      cleared: false,
      villagersDown: 3,
    );
    expect(loss.stars, 0);
    expect(loss.cleared, isFalse);
    expect(loss.score, 3 * 500 + 2 * 100);
  });

  testWidgets('the scripted demo runs from loading to a won level', (
    tester,
  ) async {
    final game = FakeGameController();
    final progress = MemoryProgressStore();
    // Each phase the game goes through, once per visit.
    final phases = <GamePhase>[];
    game.hud.addListener(() {
      final phase = game.hud.value.phase;
      if (phases.isEmpty || phases.last != phase) phases.add(phase);
    });
    final events = <GameEvent>[];
    final subscription = game.events.listen(events.add);
    addTearDown(subscription.cancel);

    await pumpGame(tester, game, progress: progress);
    game.runDemo();
    expect(find.byKey(UiKeys.loading), findsOneWidget);
    await letTimePass(tester, const Duration(seconds: 3));
    expect(find.byKey(UiKeys.mainMenu), findsOneWidget);
    await letTimePass(tester, const Duration(seconds: 20));

    expect(phases, [
      GamePhase.loading,
      GamePhase.menu,
      GamePhase.intro,
      GamePhase.aiming,
      GamePhase.flying,
      GamePhase.settling,
      GamePhase.aiming,
      GamePhase.flying,
      GamePhase.settling,
      GamePhase.won,
    ]);
    expect(events.whereType<ShotFired>(), hasLength(2));
    expect(events.whereType<VillagerKnockedOut>(), hasLength(2));
    expect(find.byKey(UiKeys.results), findsOneWidget);
    expect(find.byKey(UiKeys.resultsNext), findsOneWidget);
    expect(progress.progressFor(kFakeLevels[0].id).cleared, isTrue);
    expect(progress.progressFor(kFakeLevels[0].id).bestStars, 2);
    expectNoFlutterErrors(tester, 'the demo');
  });

  testWidgets('in simulate mode a drag on the view pulls and fires', (
    tester,
  ) async {
    final game = FakeGameController(simulate: true)..beginLevel(0);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(seconds: 1));

    final gesture = await tester.startGesture(const Offset(800, 500));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(game.state.pull, greaterThan(0.5));
    expect(
      tester.widget<AnimatedOpacity>(find.byKey(UiKeys.powerMeter)).opacity,
      1,
    );
    await gesture.up();
    await tester.pump();
    expect(game.state.phase, GamePhase.flying);
    expect(game.state.shotsUsed, 1);
    expect(game.state.pull, 0);

    // The shot plays out and the next rock is loaded or the level ends.
    await letTimePass(tester, const Duration(seconds: 4));
    expect(game.state.phase, anyOf(GamePhase.aiming, GamePhase.won));
    expect(game.state.score, greaterThan(0));
  });

  testWidgets('pausing holds the fake game still', (tester) async {
    final game = FakeGameController(simulate: true);
    await pumpGame(tester, game);
    game.startLevel(0);
    await letTimePass(tester, const Duration(seconds: 1));
    expect(game.state.phase, GamePhase.intro);
    game.setPaused(true);
    await letTimePass(tester, const Duration(seconds: 5));
    expect(game.state.phase, GamePhase.intro);
    game.setPaused(false);
    await letTimePass(tester, const Duration(seconds: 3));
    expect(game.state.phase, GamePhase.aiming);
  });
}
