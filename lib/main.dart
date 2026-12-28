// Entry point of Topple Town. main() parses the command line and runs
// ToppleTownApp, which creates the game, hands it to the scenario and puts
// the interface over it. Both are right below the imports.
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
//                 menu=SECONDS       sit on the menu this long before the
//                                    level starts (also for level:L), so the
//                                    intro is not measured against loading
//                 sweep=DEGREES      while the pull is held, swing the aim
//                                    this far side to side and half as far
//                                    up and down (use with a long hold=)
//                 after=SECONDS      wait this long after the last shot
//                                    before the then= step (the results
//                                    tally takes about 6 s)
//                 linger=SECONDS     keep running this long after the then=
//                                    step before the scenario ends (also for
//                                    level:L, which otherwise never ends)
//               then= also takes next (the level after this one).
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
//   build/windows/x64/runner/Debug/topple_town.exe --scenario=demo \
//       --capture-dir=$D --exit-after-capture > $D/console.log 2>&1

import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_scene/scene.dart' show RenderFrameStats;
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math.dart' show Vector3;

import 'audio/soloud_game_audio.dart';
import 'dev/capture.dart';
import 'dev/game_shell.dart' as dev;
import 'dev/sandbox_scene.dart';
import 'dev/ui_taps.dart';
import 'game/contract/audio.dart';
import 'game/contract/hud.dart';
import 'game/contract/visuals.dart';
import 'game/levels.dart';
import 'game/scenario.dart';
import 'game/slingshot_game.dart';
import 'render/stylized_visuals.dart';
import 'ui/app.dart' as ui;
import 'ui/screens/loading_screen.dart' show LoadingScreen;
import 'ui/theme.dart' show ScaledUi, UiColors, UiText;
import 'ui/widgets/motion.dart' show MovingScale;

// Extra dev arguments understood here:
//   --dev-shell   use the bare text overlay from lib/dev instead of the real
//                 interface
//   --silent      no sound (also the default whenever --capture-dir is set,
//                 so scripted capture runs stay quiet)
//   --sound       force sound on even in a capture run
//   --render-stats  with --frame-stats, log the 3D renderer's per-pass draw
//                 counts and encode times every two seconds
//   --gpu-frames=N  override Scene.maxGpuFramesInFlight (see where the game
//                 sets it in lib/game/slingshot_game.dart), to measure it
//   --tap=KEY@T:KEY@T  press interface widgets by key at set times (see
//                 lib/dev/ui_taps.dart)
//   --real-progress  use the saved progress on disk even in a capture run
//                 (to measure saving; it writes the player's real file)
//   --no-layer-scale  draw cards, panels and popups that are changing size
//                 afresh every frame instead of as a stretched picture
//                 (MovingScale in lib/ui/widgets/motion.dart), to compare
//
// With --frame-stats (lib/dev/frame_stats.dart) every frame is tagged with
// the game phase and every sound call is timed, and the report is written
// before a scripted run quits. Stutter hunting, with sound as players have
// it and without the PNG captures that stall a frame:
//
//   topple_town.exe --scenario=play:0:-3.38/20/0.380:menu=2:after=7:then=restart:linger=5 \
//       --capture-dir=$D --exit-after-capture --frame-stats --no-png --sound

void main(List<String> arguments) {
  final args = DevArgs.parse(arguments);
  runWithDevHarness(args, () => runApp(ToppleTownApp(args: args)));
}

/// The scenarios that show the engine sandbox (lib/dev/sandbox_scene.dart)
/// in place of the game.
const _sandboxScenarios = {'stack', 'perf150', 'probe'};

/// The whole app: the game with its interface drawn over it, wrapped in the
/// capture harness.
class ToppleTownApp extends StatefulWidget {
  const ToppleTownApp({super.key, required this.args});

  final DevArgs args;

  @override
  State<ToppleTownApp> createState() => _ToppleTownAppState();
}

class _ToppleTownAppState extends State<ToppleTownApp> {
  SlingshotGame? _game;

  /// The game with its interface, or the start failure screen. Stays null
  /// for a sandbox scenario, which has no game.
  Widget? _gameRoot;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    final args = widget.args;
    if (_sandboxScenarios.contains(args.scenario)) return;

    final scenario = Scenario.parse(args.scenario);
    final audio = createAudio(args);
    final game = _createGameOrShowStartFailure(scenario, audio);
    if (game == null) return;

    _applyMeasuringOverrides(game, args.extra);
    game
      ..devTimeScale = args.timeScale
      // The capture clock starts with the first frame of the loaded scene.
      ..onFirstFrame = CaptureHarness.markSceneReady;
    _handleLoadingOutcome(game);
    _attachScenarioRunner(game, scenario);
    if (FrameStats.enabled) {
      _reportGameToFrameStats(
        game,
        logsRenderPasses: args.extra.contains('--render-stats'),
      );
    }
    _game = game;
    _gameRoot = buildGameRoot(game, audio, args);
    // Closing the window does not dispose the widget tree, so shut the game
    // (and with it the audio engine) down here.
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _shutDown();
        return AppExitResponse.exit;
      },
    );
  }

  /// Returns the game, or null after putting the start failure screen up.
  SlingshotGame? _createGameOrShowStartFailure(
    Scenario scenario,
    GameAudio audio,
  ) {
    try {
      return SlingshotGame(
        visuals: createVisuals(),
        audio: audio,
        levels: scenario.levelsFor(Levels.all()),
      );
    } catch (error, stack) {
      // The 3D scene is created with the game and needs a graphics device,
      // so a PC without a usable one fails here, before loading starts.
      debugPrint('[main] the game could not be created: $error\n$stack');
      if (widget.args.exitAfterCapture) {
        _failScriptedRun('[main] the game could not be created: $error');
      }
      _gameRoot = buildStartFailure('$error');
      return null;
    }
  }

  /// Starts the --tap presses once the game has loaded. A load that fails
  /// is logged, and ends a scripted run.
  void _handleLoadingOutcome(SlingshotGame game) {
    final args = widget.args;
    final afterLoading = game.loaded.then((_) => UiTaps.schedule(args.extra));
    afterLoading.catchError((Object error) {
      debugPrint('[main] the game failed to load: $error');
      if (args.exitAfterCapture) {
        _failScriptedRun('[main] the game failed to load: $error');
      }
    });
  }

  /// Hands the game to the scenario, which plays it as --scenario says.
  void _attachScenarioRunner(SlingshotGame game, Scenario scenario) {
    final args = widget.args;
    final savesScenarioFrames = _isCaptureRun(args) && !args.noPng;
    ScenarioRunner(
      game,
      scenario,
      capture: savesScenarioFrames ? CaptureHarness.captureNow : null,
      onDone: () {
        // Timed captures quit by themselves; a purely scripted run quits
        // here, after the last scripted frame has had time to be written.
        final quitsWhenScenarioEnds =
            args.exitAfterCapture &&
            _isCaptureRun(args) &&
            args.captureAt.isEmpty;
        if (quitsWhenScenarioEnds) {
          Future<void>.delayed(
            _lastFrameWriteTime,
            () => FrameStats.finish().whenComplete(() => exit(0)),
          );
        }
      },
    ).attach();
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
      child: _gameRoot ?? _buildDevApp(SandboxView(args: widget.args)),
    );
  }
}

// The pieces the game is assembled from.

/// How the game looks.
GameVisuals createVisuals() => StylizedVisuals();

/// How the game sounds. The same [ui.MuteGate] goes to the game and to the
/// interface, so the menu's mute button silences both.
GameAudio createAudio(DevArgs args) {
  if (_wantsSilence(args)) return const SilentAudio();
  final audio = SoloudGameAudio();
  return ui.MuteGate(
    args.frameStats ? _TimedAudio(audio) : audio,
    // Mute at the output, so the music and ambience keep their place.
    silence: (muted) {
      FrameStats.mark(muted ? 'mute' : 'unmute');
      audio.muted = muted;
    },
  );
}

/// True when the run saves frames to --capture-dir, which is what scripts
/// do: nobody is playing.
bool _isCaptureRun(DevArgs args) => args.captureDir != null;

bool _wantsSilence(DevArgs args) =>
    args.extra.contains('--silent') ||
    (_isCaptureRun(args) && !args.extra.contains('--sound'));

/// Reports every sound call to [FrameStats]: which sound, on which frame,
/// and how long the call kept the UI thread.
class _TimedAudio implements GameAudio {
  _TimedAudio(this.inner);

  static const String _costBucket = 'audio';

  final GameAudio inner;

  @override
  Future<void> load() => inner.load();

  @override
  void play(Sfx sfx, {double volume = 1, double pitch = 1, Vector3? position}) {
    FrameStats.mark('sfx:${sfx.name}');
    FrameStats.time(
      _costBucket,
      () => inner.play(sfx, volume: volume, pitch: pitch, position: position),
    );
  }

  @override
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1}) {
    FrameStats.mark('loop:${loop.name}=${volume.toStringAsFixed(2)}');
    FrameStats.time(
      _costBucket,
      () => inner.setLoop(loop, volume: volume, pitch: pitch),
    );
  }

  @override
  void setListener(Vector3 position, Vector3 forward) =>
      FrameStats.time(_costBucket, () => inner.setListener(position, forward));

  @override
  void dispose() => inner.dispose();
}

/// The interface drawn over the game.
Widget buildGameRoot(GameController game, GameAudio audio, DevArgs args) {
  if (args.extra.contains('--dev-shell')) {
    return _buildDevApp(dev.GameShell(game: game));
  }
  // Scripted capture runs must not read or write the player's saved bests.
  final usesSavedProgress =
      !_isCaptureRun(args) || args.extra.contains('--real-progress');
  return ui.SlingshotApp(
    controller: game,
    audio: audio,
    windowMode: ui.WindowMode.forPlatform(),
    progress: usesSavedProgress
        ? ui.SharedPrefsProgressStore()
        : ui.MemoryProgressStore(),
  );
}

/// The plain dark app that the developer screens (the --dev-shell overlay
/// and the engine sandbox) are shown in.
Widget _buildDevApp(Widget body) {
  return MaterialApp(
    title: ui.kGameTitle,
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    home: Scaffold(body: body),
  );
}

/// What the window shows when the game could not even be created: the
/// loading screen in its failed state, with no game behind it.
Widget buildStartFailure(String error) {
  final hud = ValueNotifier(HudState(loadError: error));
  return WidgetsApp(
    title: ui.kGameTitle,
    color: UiColors.sky,
    debugShowCheckedModeBanner: false,
    textStyle: UiText.body(18, color: UiColors.ink),
    builder: (context, _) => ScaledUi(child: LoadingScreen(hud: hud)),
  );
}

// What only developer and scripted runs use.

/// Applies --gpu-frames=N and --no-layer-scale, which change how the game
/// draws so that the difference can be measured.
void _applyMeasuringOverrides(SlingshotGame game, List<String> extraArgs) {
  const gpuFramesPrefix = '--gpu-frames=';
  for (final arg in extraArgs) {
    if (arg.startsWith(gpuFramesPrefix)) {
      final frames = int.tryParse(arg.substring(gpuFramesPrefix.length));
      if (frames != null) game.scene.maxGpuFramesInFlight = frames;
    }
    if (arg == '--no-layer-scale') MovingScale.throughLayer = false;
  }
}

/// How long a scripted run waits after its scenario ends before it quits,
/// so that the last frame it captured is on disk.
const Duration _lastFrameWriteTime = Duration(milliseconds: 900);

/// Ends a scripted run whose game never started. Nothing that would end it
/// can still happen (no first frame, so no captures, and the scenario never
/// finishes), and the exit code tells the script that it failed.
Future<void> _failScriptedRun(String message) async {
  stderr.writeln(message);
  try {
    await FrameStats.finish();
    await stdout.flush();
    await stderr.flush();
  } finally {
    exit(1);
  }
}

/// With --render-stats the renderer's passes are logged on every frame whose
/// number divides by this, which is every two seconds at 144 frames a second.
const int _renderStatsLogEveryFrames = 288;

/// Has [FrameStats] tag every frame with the game phase, the delta time the
/// game was given and what the 3D renderer did.
void _reportGameToFrameStats(
  SlingshotGame game, {
  required bool logsRenderPasses,
}) {
  // The scenario runner listens to the game's frames already: keep it.
  final scenarioOnFrame = game.onFrame;
  game.onFrame = (dt) {
    scenarioOnFrame?.call(dt);
    FrameStats.recordGameDt(dt);
  };
  FrameStats.describePhase = () => game.paused ? 'paused' : game.phase.name;
  FrameStats.heldFrameCount = () => game.scene.pacedFrameCount;
  var lastReportedFrameIndex = -1;
  FrameStats.onEndOfFrame = () {
    final frame = game.scene.renderStats.latest;
    if (frame == null || frame.frameIndex == lastReportedFrameIndex) return;
    lastReportedFrameIndex = frame.frameIndex;
    if (logsRenderPasses &&
        frame.frameIndex % _renderStatsLogEveryFrames == 0) {
      _logRenderPasses(frame, phaseName: game.phase.name);
    }
    _reportRenderWork(frame);
  };
}

void _logRenderPasses(RenderFrameStats frame, {required String phaseName}) {
  debugPrint(
    '[render-stats] $phaseName cpu ${frame.cpuMicros} us, '
    '${frame.counters.toJson()}',
  );
  for (final view in frame.views) {
    for (final pass in view.passes) {
      final counters = pass.counters;
      debugPrint(
        '[render-stats]   ${pass.name.padRight(14)} '
        '${pass.cpuMicros.toString().padLeft(5)} us  draws ${counters.draws} '
        'instances ${counters.instances} submitted ${counters.submitted} '
        'culled ${counters.culled} binds ${counters.pipelineBinds} '
        'batches ${counters.batches} (${counters.batchedItems} items)',
      );
    }
  }
}

/// Reports what the 3D renderer did for [frame]: the time the UI thread
/// spent encoding each pass, the draw calls, and any pipeline built on the
/// spot (a first-use shader compile, which is a hitch).
void _reportRenderWork(RenderFrameStats frame) {
  FrameStats.cost('render', frame.cpuMicros);
  FrameStats.count('draws', frame.counters.draws);
  for (final view in frame.views) {
    for (final pass in view.passes) {
      FrameStats.cost('pass:${pass.name}', pass.cpuMicros);
    }
  }
  final pipelineBuilds = frame.counters.pipelineBuilds;
  if (pipelineBuilds > 0) {
    FrameStats.count('pipelineBuilds', pipelineBuilds);
    FrameStats.mark('pipeline built x$pipelineBuilds');
  }
}
