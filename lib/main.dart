// Entry point of Topple Town.
//
// Command line arguments are the dev arguments documented in
// lib/dev/dev_args.dart (--capture-dir, --capture-at, --exit-after-capture,
// --log-fps, --time-scale, ...) plus --scenario, which scripts the game:
//
//   --scenario=            (empty) or  --scenario=menu
//       Boot to the menu phase and wait for the interface to start a level.
//
//   --scenario=level:L
//       Start level L and leave it to a human. L is a level index (0 is the
//       first), a level id (test_cliff, or just cliff), or one of the
//       off-menu test levels: tnt, stress (a 150 block wall).
//
//   --scenario=play:L:SHOT:SHOT:...[:OPTION...]
//       Start level L, wait for the aiming phase, then for each SHOT draw
//       the sling the way a player would, hold, and let go; the next shot
//       waits for the game to load the next rock. Stops early when the
//       level is won or lost.
//         SHOT    YAW/PITCH/POWER    degrees, degrees, 0 to 1. Yaw 0 is
//                                    straight ahead, positive is to the
//                                    right. An x takes the default (0, 20,
//                                    0.6):  -4/x/0.7
//                 @N  or  @N/PITCH   aim at villager N of the level (0 is
//                                    the first in its spec); the pull is
//                                    worked out so the rock lands on it.
//                 p@N/POWER          the player's own gesture, made with
//                 p@sling/POWER      real pointer events: press on villager
//                 pXxY/POWER         N, on the slingshot, or at X, Y (shares
//                                    of the view from its top left, as in
//                                    p0.5x0.4), pull back to POWER, let go.
//                                    The game works out the elevation. A
//                                    POWER of 0 is a plain click, which
//                                    moves the aim point and fires nothing.
//                                    An optional /SLIDE drags sideways by
//                                    that share of the view's width during
//                                    the pull:  p@2/0.8/0.05
//                 kKEYS/SECONDS      not a shot: hold some of the aim keys
//                                    w, a, s, d for that long (kw/0.5), to
//                                    move the aim point as a player would
//                 wNOTCHES           not a shot: turn the mouse wheel, away
//                                    from the player when positive (w3)
//         OPTION  pull=SECONDS       how long the draw takes (default 0.9)
//                 hold=SECONDS       how long it is held (default 0.4)
//                 then=menu|restart  what to do after the last shot
//                 pause=T            at scenario time T pause the game for
//                                    1.5 s, then resume
//                 input=pointer      make the @N shots with pointer events
//                                    too (a press on the villager and a
//                                    pull) instead of calling the game.
//                                    Shots given as numbers are always made
//                                    by calling the game: the gesture has
//                                    no way to ask for an elevation.
//
//   --scenario=demo            the same as play:0:0/14/0.6:11/14/0.6:-12/14/0.55
//   --scenario=stress          the stress wall with two canned shots, for
//                              --log-fps
//   --scenario=stack | perf150 | probe
//       The engine sandbox from before the game existed (lib/dev).
//
// Colons separate everything because `flutter run -a` splits arguments at
// commas. With --capture-dir a play scenario also saves a frame at each key
// moment of every shot, named shotN_0_aim (before the press, with the aim
// marker at rest), shotN_1_pull, shotN_2_flight, shotN_3_impact,
// shotN_4_collapse and shotN_5_rest (or shotN_5_result), next to any
// --capture-at frames; with --exit-after-capture and no --capture-at it
// quits when the scenario ends. Every step is logged as a "[scenario]"
// line with its time, which is how to pick --capture-at times.
//
//   D=$PWD/captures/demo; mkdir -p $D
//   build/windows/x64/runner/Debug/slingshot.exe --scenario=demo \
//       --capture-dir=$D --exit-after-capture > $D/console.log 2>&1

import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';

import 'audio/soloud_game_audio.dart';
import 'dev/capture.dart';
import 'dev/game_shell.dart' as dev;
import 'dev/sandbox_scene.dart';
import 'game/contract/audio.dart';
import 'game/contract/hud.dart';
import 'game/contract/visuals.dart';
import 'game/levels.dart';
import 'game/scenario.dart';
import 'game/slingshot_game.dart';
import 'render/stylized_visuals.dart';
import 'ui/app.dart' as ui;

// The pieces the game is assembled from.
//
// Extra dev arguments understood here:
//   --dev-shell   use the bare text overlay from lib/dev instead of the real
//                 interface
//   --silent      no sound (also the default whenever --capture-dir is set,
//                 so scripted capture runs stay quiet)
//   --sound       force sound on even in a capture run

/// How the game looks.
GameVisuals createVisuals() => StylizedVisuals();

/// How the game sounds. The same [ui.MuteGate] goes to the game and to the
/// interface, so the menu's mute button silences both.
GameAudio createAudio(DevArgs args) {
  final quiet =
      args.extra.contains('--silent') ||
      (args.captureDir != null && !args.extra.contains('--sound'));
  if (quiet) return const SilentAudio();
  return ui.MuteGate(SoloudGameAudio());
}

/// The interface drawn over the game.
Widget buildGameRoot(GameController game, GameAudio audio, DevArgs args) {
  if (args.extra.contains('--dev-shell')) {
    return MaterialApp(
      title: ui.kGameTitle,
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: Scaffold(body: dev.GameShell(game: game)),
    );
  }
  return ui.SlingshotApp(
    controller: game,
    audio: audio,
    // Scripted capture runs must not read or write the player's saved bests.
    progress: args.captureDir != null
        ? ui.MemoryProgressStore()
        : ui.SharedPrefsProgressStore(),
  );
}

void main(List<String> arguments) {
  final args = DevArgs.parse(arguments);
  runWithDevHarness(args, () => runApp(ToppleTownApp(args: args)));
}

const _sandboxScenarios = {'stack', 'perf150', 'probe'};

class ToppleTownApp extends StatefulWidget {
  const ToppleTownApp({super.key, required this.args});

  final DevArgs args;

  @override
  State<ToppleTownApp> createState() => _ToppleTownAppState();
}

class _ToppleTownAppState extends State<ToppleTownApp> {
  SlingshotGame? _game;
  Widget? _root;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    final args = widget.args;
    if (_sandboxScenarios.contains(args.scenario)) return;

    final scenario = Scenario.parse(args.scenario);
    final audio = createAudio(args);
    final game = SlingshotGame(
      visuals: createVisuals(),
      audio: audio,
      levels: scenario.levelsFor(Levels.all()),
    );
    game
      ..devTimeScale = args.timeScale
      // The capture clock starts with the first frame of the loaded scene.
      ..onFirstFrame = CaptureHarness.markSceneReady;
    game.loaded.catchError((Object error) {
      debugPrint('[main] the game failed to load: $error');
    });
    ScenarioRunner(
      game,
      scenario,
      capture: args.captureDir == null ? null : CaptureHarness.captureNow,
      onDone: () {
        // Timed captures quit by themselves; a purely scripted run quits
        // here, after the last scripted frame has had time to be written.
        if (args.exitAfterCapture &&
            args.captureDir != null &&
            args.captureAt.isEmpty) {
          Future<void>.delayed(
            const Duration(milliseconds: 900),
            () => exit(0),
          );
        }
      },
    ).attach();
    _game = game;
    _root = buildGameRoot(game, audio, args);
    // Closing the window does not dispose the widget tree, so shut the game
    // (and with it the audio engine) down here.
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _shutDown();
        return AppExitResponse.exit;
      },
    );
  }

  void _shutDown() {
    _game?.dispose();
    _game = null;
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _shutDown();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CaptureHarness(
      args: widget.args,
      child:
          _root ??
          MaterialApp(
            title: ui.kGameTitle,
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: Scaffold(body: SandboxView(args: widget.args)),
          ),
    );
  }
}
