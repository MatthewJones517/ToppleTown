import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slingshot/game/contract/audio.dart';
import 'package:slingshot/ui/app.dart';
import 'package:slingshot/ui/dev/fake_game_controller.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// Golden pictures here are for looking at, and behaviour is checked by
/// the other tests. So a comparison passes when at most [tolerance] of the
/// pixels differ, which absorbs anti-aliasing differences between machines
/// while still catching a screen that has really changed.
class TolerantGoldenComparator extends LocalFileComparator {
  TolerantGoldenComparator(super.testFile, {this.tolerance = 0.03});

  final double tolerance;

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
  Future<void> load(String family, String path) async {
    final loader = FontLoader(family);
    final bytes = File(path).readAsBytesSync();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
    await loader.load();
  }

  await load('Titan One', 'assets/fonts/TitanOne-Regular.ttf');
  await load('Fredoka', 'assets/fonts/Fredoka-Variable.ttf');
  _fontsLoaded = true;
}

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
Future<void> run(
  WidgetTester tester, [
  Duration time = const Duration(seconds: 3),
]) async {
  const step = Duration(milliseconds: 50);
  var left = time;
  while (left > Duration.zero) {
    await tester.pump(left < step ? left : step);
    left -= step;
  }
}

/// A finished game on screen: results visible and fully played out.
Future<void> showResults(WidgetTester tester) =>
    run(tester, const Duration(seconds: 7));

/// Fails the test on the first layout overflow or other framework error,
/// with the screen name in the message.
void expectNoFlutterErrors(WidgetTester tester, String what) {
  final error = tester.takeException();
  expect(error, isNull, reason: 'Flutter reported an error on $what');
}
