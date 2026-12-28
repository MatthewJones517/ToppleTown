// The loading screen after a failed load: the reason and a Quit button in
// place of the progress bar. Also the window lib/main.dart shows when the
// game cannot even be created.
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/dev/dev_args.dart';
import 'package:topple_town/game/contract/hud.dart';
import 'package:topple_town/main.dart' show ToppleTownApp;
import 'package:topple_town/ui/dev/fake_game_controller.dart';
import 'package:topple_town/ui/keys.dart';
import 'package:topple_town/ui/screens/loading_screen.dart';

import 'support.dart';

/// flutter_test's own binding answers an exit request itself and sends
/// nothing to the platform channel, so there is no channel call to mock.
/// This binding remembers the requests instead.
class ExitRecordingBinding extends AutomatedTestWidgetsFlutterBinding {
  final List<(AppExitType, int)> exitRequests = [];

  @override
  Future<AppExitResponse> exitApplication(
    AppExitType exitType, [
    int exitCode = 0,
  ]) async {
    exitRequests.add((exitType, exitCode));
    return AppExitResponse.cancel;
  }
}

/// The heading the interface puts above the reason for the failure.
const failureHeading = 'The game could not start.';

const shortError = 'Exception: no physics library';

/// Longer than any panel, with a run of letters that cannot wrap and a
/// stack of lines under it, as a real exception may have.
final longError =
    'Invalid argument(s): Failed to load dynamic library '
    '\'C:\\Users\\somebody\\AppData\\Local\\Programs\\ToppleTown\\'
    '${'rapier' * 40}.dll\': The specified module could not be found.\n'
    '${[for (var i = 0; i < 30; i++) '#$i  frame number $i of the stack'].join('\n')}';

void main() {
  // Before the first testWidgets, which would install the usual binding.
  final binding = ExitRecordingBinding();

  setUpAll(loadUiFonts);
  setUp(binding.exitRequests.clear);

  for (final size in testedWindowSizes) {
    final sizeLabel = describeWindowSize(size);

    testWidgets('$sizeLabel a failed load shows the reason and a Quit button', (
      tester,
    ) async {
      final game = FakeGameController()..setLoading(0.4);
      await pumpGame(tester, game, size: size);
      await letTimePass(tester, const Duration(milliseconds: 500));
      final window = Offset.zero & size;

      for (final error in [shortError, longError]) {
        game.failLoading(error);
        await letTimePass(tester, const Duration(milliseconds: 500));
        expectNoFlutterErrors(tester, 'failed load at $sizeLabel');

        expect(game.state.phase, GamePhase.loading);
        expect(find.byKey(UiKeys.loading), findsOneWidget);
        expect(find.byType(ChunkyProgressBar), findsNothing);
        expect(find.text('Polishing rocks...'), findsNothing);
        for (final finder in [
          find.text(failureHeading),
          find.text(error),
          find.byKey(UiKeys.loadingQuit),
        ]) {
          expect(finder, findsOneWidget);
          final rect = tester.getRect(finder);
          expect(
            window.contains(rect.topLeft) && window.contains(rect.bottomRight),
            isTrue,
            reason: '$finder at $rect is outside $window',
          );
        }
        // The Quit button is under the text, not over it.
        expect(
          tester.getRect(find.text(error)).bottom,
          lessThan(tester.getRect(find.byKey(UiKeys.loadingQuit)).top),
        );
      }
    });
  }

  testWidgets('loading without an error shows the bar and no Quit button', (
    tester,
  ) async {
    final game = FakeGameController()..setLoading(0.4);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(milliseconds: 500));
    expect(game.state.loadError, isNull);
    expect(find.byType(ChunkyProgressBar), findsOneWidget);
    expect(find.text('Polishing rocks...'), findsOneWidget);
    expect(find.text(failureHeading), findsNothing);
    expect(find.byKey(UiKeys.loadingQuit), findsNothing);
  });

  testWidgets('Quit asks the framework to close the app', (tester) async {
    final game = FakeGameController()..failLoading(shortError);
    await pumpGame(tester, game);
    await letTimePass(tester, const Duration(milliseconds: 500));
    expect(binding.exitRequests, isEmpty);

    await tester.tap(find.byKey(UiKeys.loadingQuit));
    await letTimePass(tester, const Duration(milliseconds: 600));
    // Cancelable is the kind that goes to the exit-request listeners, where
    // lib/main.dart shuts the game down.
    expect(binding.exitRequests, [(AppExitType.cancelable, 0)]);
  });

  testWidgets('a game that cannot be created shows the reason and Quit too', (
    tester,
  ) async {
    // There is no 3D renderer under flutter test, so creating the scene
    // throws here just as it does on a PC with no usable graphics device.
    setWindow(tester, const Size(1280, 720));
    await tester.pumpWidget(ToppleTownApp(args: DevArgs.parse(['--silent'])));
    await letTimePass(tester, const Duration(milliseconds: 500));
    expectNoFlutterErrors(tester, 'the start failure window');
    expect(find.text(failureHeading), findsOneWidget);
    expect(find.byType(ChunkyProgressBar), findsNothing);

    await tester.tap(find.byKey(UiKeys.loadingQuit));
    await letTimePass(tester, const Duration(milliseconds: 600));
    expect(binding.exitRequests, [(AppExitType.cancelable, 0)]);
  });
}
