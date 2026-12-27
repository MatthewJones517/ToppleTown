/// Runs the whole interface on a fake game, so every screen can be clicked
/// through without the 3D simulation:
///
///     flutter run -t lib/dev/ui_preview.dart -d windows
///
/// Add --dart-define=DEMO=true to watch it play itself, and
/// --dart-define=BUSY=true for a cluttered backdrop.
library;

import 'package:flutter/widgets.dart';

import '../ui/app.dart';
import '../ui/dev/fake_game_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const demo = bool.fromEnvironment('DEMO');
  const busy = bool.fromEnvironment('BUSY');
  final game = FakeGameController(
    simulate: true,
    backdrop: busy ? FakeBackdrop.busy : FakeBackdrop.gradient,
  );
  if (demo) {
    game.runDemo();
  } else {
    game.boot();
  }
  runApp(
    SlingshotApp(
      controller: game,
      progress: SharedPrefsProgressStore(storageKey: 'topple_town.preview.v1'),
    ),
  );
}
