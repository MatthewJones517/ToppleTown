import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slingshot/ui/app.dart';
import 'package:slingshot/ui/dev/fake_game_controller.dart';
import 'package:slingshot/ui/keys.dart';

import 'support.dart';

/// A window that only remembers what it was asked to be.
class FakeWindow implements WindowMode {
  final ValueNotifier<bool> state = ValueNotifier(false);
  final List<bool> asked = [];

  @override
  bool get supported => true;

  @override
  ValueListenable<bool> get fullscreen => state;

  @override
  void setFullscreen(bool value) {
    asked.add(value);
    state.value = value;
  }
}

void main() {
  setUpAll(loadUiFonts);

  group('fullscreen', () {
    testWidgets('no button where the window cannot be switched', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      await pumpGame(tester, game);
      await run(tester);
      expect(find.byKey(UiKeys.muteButton), findsOneWidget);
      expect(find.byKey(UiKeys.fullscreenButton), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await run(tester, const Duration(milliseconds: 200));
    });

    testWidgets('the menu button switches the window and saves the choice', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      final window = FakeWindow();
      final progress = MemoryProgressStore();
      await pumpGame(tester, game, progress: progress, windowMode: window);
      await run(tester);

      await tester.tap(find.byKey(UiKeys.fullscreenButton));
      await run(tester, const Duration(milliseconds: 500));
      expect(window.asked, [true]);
      expect(progress.fullscreen, isTrue);

      await tester.tap(find.byKey(UiKeys.fullscreenButton));
      await run(tester, const Duration(milliseconds: 500));
      expect(window.asked, [true, false]);
      expect(progress.fullscreen, isFalse);
    });

    testWidgets('F11 and Alt+Enter switch it too', (tester) async {
      final game = FakeGameController()..finishLoading();
      final window = FakeWindow();
      final progress = MemoryProgressStore();
      await pumpGame(tester, game, progress: progress, windowMode: window);
      await run(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await run(tester, const Duration(milliseconds: 200));
      expect(window.asked, [true]);
      expect(progress.fullscreen, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await run(tester, const Duration(milliseconds: 200));
      expect(window.asked, [true, false]);

      // Enter alone is not the shortcut.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await run(tester, const Duration(milliseconds: 200));
      expect(window.asked, [true, false]);
    });

    testWidgets('the pause screen has the button as well', (tester) async {
      final game = FakeGameController()..beginLevel(0);
      final window = FakeWindow();
      await pumpGame(tester, game, windowMode: window);
      await run(tester, const Duration(seconds: 1));
      await tester.tap(find.byKey(UiKeys.hudPause));
      await run(tester, const Duration(seconds: 1));

      await tester.tap(find.byKey(UiKeys.pauseFullscreen));
      await run(tester, const Duration(milliseconds: 500));
      expect(window.asked, [true]);
    });

    testWidgets('a saved choice is applied at start-up, once', (tester) async {
      final game = FakeGameController()..finishLoading();
      final window = FakeWindow();
      final progress = MemoryProgressStore()..fullscreen = true;
      await pumpGame(tester, game, progress: progress, windowMode: window);
      await run(tester);
      expect(window.asked, [true]);
      // Other saved changes do not ask again.
      progress.muted = true;
      await run(tester, const Duration(milliseconds: 200));
      expect(window.asked, [true]);
    });
  });

  test('the fullscreen choice is part of what a store saves', () {
    final store = MemoryProgressStore();
    expect(store.fullscreen, isFalse);
    var notified = 0;
    store.addListener(() => notified++);
    store.fullscreen = true;
    expect(notified, 1);
    store.reset();
    expect(store.fullscreen, isFalse);
  });
}
