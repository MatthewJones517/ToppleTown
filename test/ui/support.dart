import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/audio.dart';
import 'package:topple_town/ui/app.dart';
import 'package:topple_town/ui/dev/fake_game_controller.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// Golden pictures here are for looking at, and behaviour is checked by
/// the other tests. So a comparison passes when at most [tolerance] of the
/// pixels differ, which absorbs anti-aliasing differences between machines
/// while still catching a screen that has really changed.
class TolerantGoldenComparator extends LocalFileComparator {
  TolerantGoldenComparator(super.testFile, {this.tolerance = 0.03});

  /// The share of pixels that may differ: 0.03 is 3%.
  final double tolerance;

  /// Makes this the comparator for the goldens of [testFileName], which
  /// are looked up next to that file.
  static void install(String testFileName) {
    final current = goldenFileComparator;
    if (current is LocalFileComparator &&
        current is! TolerantGoldenComparator) {
      goldenFileComparator = TolerantGoldenComparator(
        current.basedir.resolve(testFileName),
      );
    }
  }

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

bool _fontsLoaded = false;

/// Loads the bundled typefaces so text renders as letters, not test boxes.
Future<void> loadUiFonts() async {
  if (_fontsLoaded) return;
  Future<void> loadFont(String family, String path) async {
    final loader = FontLoader(family);
    final bytes = File(path).readAsBytesSync();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
    await loader.load();
  }

  await loadFont('Titan One', 'assets/fonts/TitanOne-Regular.ttf');
  await loadFont('Fredoka', 'assets/fonts/Fredoka-Variable.ttf');
  _fontsLoaded = true;
}

/// The window sizes the interface is checked at: the size it is designed
/// for, a large one and a narrow one.
const testedWindowSizes = [Size(1280, 720), Size(2560, 1440), Size(900, 700)];

/// A window size as it appears in test names, such as "1280x720".
String describeWindowSize(Size size) =>
    '${size.width.toInt()}x${size.height.toInt()}';

/// Gives the test a window of [size], one physical pixel to each logical
/// one, and puts the usual window back when the test ends.
void setWindow(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Remembers every sound asked for.
class RecordingAudio implements GameAudio {
  final List<Sfx> played = [];

  @override
  Future<void> load() async {}

  @override
  void play(
    Sfx sfx, {
    double volume = 1,
    double pitch = 1,
    vm.Vector3? position,
  }) => played.add(sfx);

  @override
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1}) {}

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {}

  @override
  void dispose() {}
}

/// Starts the whole interface on the fake [game] in a window of [size].
Future<void> pumpGame(
  WidgetTester tester,
  FakeGameController game, {
  ProgressStore? progress,
  GameAudio audio = const SilentAudio(),
  Size size = const Size(1600, 900),
  ValueChanged<bool>? onMutedChanged,
  WindowMode windowMode = const NoWindowMode(),
}) async {
  setWindow(tester, size);
  await tester.pumpWidget(
    SlingshotApp(
      controller: game,
      progress: progress,
      audio: audio,
      onMutedChanged: onMutedChanged,
      windowMode: windowMode,
    ),
  );
}

/// Lets [time] pass in small steps so animations and timers play out. The
/// interface has endless idle animations, so pumpAndSettle would never
/// return.
Future<void> letTimePass(
  WidgetTester tester, [
  Duration time = const Duration(seconds: 3),
]) async {
  const step = Duration(milliseconds: 50);
  var remaining = time;
  while (remaining > Duration.zero) {
    await tester.pump(remaining < step ? remaining : step);
    remaining -= step;
  }
}

/// Waits long enough after a level has ended for the results to be on
/// screen and fully played out.
Future<void> letResultsPlayOut(WidgetTester tester) =>
    letTimePass(tester, const Duration(seconds: 7));

/// Fails the test on the first layout overflow or other framework error,
/// with the screen name in the message.
void expectNoFlutterErrors(WidgetTester tester, String screenName) {
  final error = tester.takeException();
  expect(error, isNull, reason: 'Flutter reported an error on $screenName');
}
