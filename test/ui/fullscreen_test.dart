import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/ui/app.dart';
import 'package:topple_town/ui/dev/fake_game_controller.dart';
import 'package:topple_town/ui/keys.dart';

import 'support.dart';

/// A window that only remembers what it was asked to be.
class FakeWindow implements WindowMode {
  final ValueNotifier<bool> _isFullscreen = ValueNotifier(false);

  /// Every value [setFullscreen] was called with, oldest first.
  final List<bool> fullscreenRequests = [];

  @override
  bool get isSupported => true;

  @override
  ValueListenable<bool> get fullscreen => _isFullscreen;

  @override
  void setFullscreen(bool value) {
    fullscreenRequests.add(value);
    _isFullscreen.value = value;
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
      await letTimePass(tester);
      expect(find.byKey(UiKeys.muteButton), findsOneWidget);
      expect(find.byKey(UiKeys.fullscreenButton), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await letTimePass(tester, const Duration(milliseconds: 200));
    });

    testWidgets('the menu button switches the window and saves the choice', (
      tester,
    ) async {
      final game = FakeGameController()..finishLoading();
      final window = FakeWindow();
      final progress = MemoryProgressStore();
      await pumpGame(tester, game, progress: progress, windowMode: window);
      await letTimePass(tester);

      await tester.tap(find.byKey(UiKeys.fullscreenButton));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(window.fullscreenRequests, [true]);
      expect(progress.fullscreen, isTrue);

      await tester.tap(find.byKey(UiKeys.fullscreenButton));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(window.fullscreenRequests, [true, false]);
      expect(progress.fullscreen, isFalse);
    });

    testWidgets('F11 and Alt+Enter switch it too', (tester) async {
      final game = FakeGameController()..finishLoading();
      final window = FakeWindow();
      final progress = MemoryProgressStore();
      await pumpGame(tester, game, progress: progress, windowMode: window);
      await letTimePass(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await letTimePass(tester, const Duration(milliseconds: 200));
      expect(window.fullscreenRequests, [true]);
      expect(progress.fullscreen, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await letTimePass(tester, const Duration(milliseconds: 200));
      expect(window.fullscreenRequests, [true, false]);

      // Enter alone is not the shortcut.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await letTimePass(tester, const Duration(milliseconds: 200));
      expect(window.fullscreenRequests, [true, false]);
    });

    testWidgets('the pause screen has the button as well', (tester) async {
      final game = FakeGameController()..beginLevel(0);
      final window = FakeWindow();
      await pumpGame(tester, game, windowMode: window);
      await letTimePass(tester, const Duration(seconds: 1));
      await tester.tap(find.byKey(UiKeys.hudPause));
      await letTimePass(tester, const Duration(seconds: 1));

      await tester.tap(find.byKey(UiKeys.pauseFullscreen));
      await letTimePass(tester, const Duration(milliseconds: 500));
      expect(window.fullscreenRequests, [true]);
    });

    testWidgets('a saved choice is applied at start-up, once', (tester) async {
      final game = FakeGameController()..finishLoading();
      final window = FakeWindow();
      final progress = MemoryProgressStore()..fullscreen = true;
      await pumpGame(tester, game, progress: progress, windowMode: window);
      await letTimePass(tester);
      expect(window.fullscreenRequests, [true]);
      // Other saved changes do not ask again.
      progress.muted = true;
      await letTimePass(tester, const Duration(milliseconds: 200));
      expect(window.fullscreenRequests, [true]);
    });
  });

  test('the fullscreen choice is part of what a store saves', () {
    final store = MemoryProgressStore();
    expect(store.fullscreen, isFalse);
    var notifications = 0;
    store.addListener(() => notifications++);
    store.fullscreen = true;
    expect(notifications, 1);
    store.reset();
    expect(store.fullscreen, isFalse);
  });
}
