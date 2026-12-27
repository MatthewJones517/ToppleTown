/// The live game: owns the Scene, the camera, input and the frame loop,
/// and presents the simulation (game_sim.dart) to the UI as a
/// [GameController].
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide BoxShape;
import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'camera_director.dart';
import 'contract/audio.dart';
import 'contract/hud.dart';
import 'contract/level_spec.dart';
import 'contract/visuals.dart';
import 'game_sim.dart';
import 'levels.dart';
import 'placeholder_visuals.dart';
import 'sling.dart';
import 'tuning.dart';

class SlingshotGame implements GameController {
  /// [visuals] defaults to [PlaceholderVisuals], [audio] to [SilentAudio]
  /// and [levels] to [Levels.all]. Loading starts at once; watch
  /// [HudState.phase] leave [GamePhase.loading] or await [loaded].
  SlingshotGame({
    GameVisuals? visuals,
    GameAudio? audio,
    List<LevelSpec>? levels,
    this.keyboardShortcuts = true,
  }) : visuals = visuals ?? PlaceholderVisuals(),
       audio = audio ?? const SilentAudio(),
       levelSpecs = List.unmodifiable(levels ?? Levels.all()) {
    assert(levelSpecs.isNotEmpty, 'SlingshotGame needs at least one level');
    _levelInfos = [
      for (var i = 0; i < levelSpecs.length; i++)
        LevelInfo(
          index: i,
          id: levelSpecs[i].id,
          name: levelSpecs[i].name,
          tagline: levelSpecs[i].tagline,
          maxShots: levelSpecs[i].maxShots,
          threeStarShots: levelSpecs[i].threeStarShots,
          twoStarShots: levelSpecs[i].twoStarShots,
          villagerCount: levelSpecs[i].villagers.length,
        ),
    ];
    HardwareKeyboard.instance.addHandler(_onKey);
    loaded = _load();
  }

  final GameVisuals visuals;
  final GameAudio audio;
  final List<LevelSpec> levelSpecs;

  /// R restarts, Escape toggles pause, W/S or Up/Down (and the mouse wheel)
  /// raise and lower the sling. Set false if the UI handles keys itself.
  bool keyboardShortcuts;

  /// Completes when the scene is built and the game is in [GamePhase.menu].
  late final Future<void> loaded;

  final Scene scene = Scene();
  late final PhysicsWorld physics;
  late final GameSim sim;
  final CameraDirector director = CameraDirector();

  // Dev hooks (lib/main.dart, scenarios). Not part of GameController.

  /// Called once, on the first frame of the loaded scene.
  VoidCallback? onFirstFrame;

  /// Called every frame after the game has updated, with real seconds.
  void Function(double dt)? onFrame;

  /// Extra simulation speed multiplier (the --time-scale dev argument).
  double devTimeScale = 1;

  late final List<LevelInfo> _levelInfos;
  final ValueNotifier<HudState> _hud = ValueNotifier(const HudState());
  final StreamController<GameEvent> _events = StreamController.broadcast();
  final ValueNotifier<bool> _sceneReady = ValueNotifier(false);

  late final Node _cameraNode;
  late final SlingshotVisual _slingshot;
  late final TrajectoryVisual _trajectory;
  final vm.Vector3 _rest = Sling.defaultRest;

  bool _disposed = false;
  bool _firstFrame = true;
  int? _pendingStart;
  GamePhase _phase = GamePhase.loading;
  int _levelIndex = 0;
  bool _paused = false;
  Size _viewSize = const Size(1600, 900);

  // Aim. The targets are what the input asks for; the shown values chase
  // them and are what gets drawn and fired.
  bool _pulling = false;
  int? _pointer;
  Offset _pressAt = Offset.zero;
  double _yawTarget = 0;
  double _powerTarget = 0;
  double _pitchTarget = Tuning.defaultPitchDeg;
  double _yaw = 0;
  double _power = 0;
  double _pitch = Tuning.defaultPitchDeg;
  double _publishedPull = 0;
  bool _trajectoryShown = false;
  final List<vm.Vector3> _preview = List.generate(
    Tuning.previewPoints,
    (_) => vm.Vector3.zero(),
  );

  double _timeScale = 1;
  double _slowMoLeft = 0;
  double _whoosh = 0;

  // ----------------------------------------------------- GameController

  @override
  ValueListenable<HudState> get hud => _hud;

  @override
  Stream<GameEvent> get events => _events.stream;

  @override
  List<LevelInfo> get levels => _levelInfos;

  @override
  Widget buildView() => _GameView(this);

  @override
  void startLevel(int index) {
    if (_disposed) return;
    if (_phase == GamePhase.loading) {
      _pendingStart = index;
      return;
    }
    _beginLevel(index.clamp(0, levelSpecs.length - 1), Tuning.introSeconds);
  }

  @override
  void restartLevel() {
    if (_disposed || _phase == GamePhase.loading || _phase == GamePhase.menu) {
      return;
    }
    // A retry gets a shorter fly-over.
    _beginLevel(_levelIndex, Tuning.introSeconds * 0.55);
  }

  @override
  void showMenu() {
    if (_disposed || _phase == GamePhase.loading) return;
    _cancelPull();
    _paused = false;
    _timeScale = 1;
    _slowMoLeft = 0;
    // A fresh copy of the level makes a tidy backdrop.
    sim.loadLevel(levelSpecs[_levelIndex], index: _levelIndex);
    _slingshot.reset();
    director.setMode(CameraMode.menu);
    _setPhase(GamePhase.menu);
  }

  @override
  void setPaused(bool paused) {
    if (_disposed || paused == _paused) return;
    if (paused && !_inLevel) return;
    _paused = paused;
    if (paused) _cancelPull();
    _publish();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    HardwareKeyboard.instance.removeHandler(_onKey);
    loaded.whenComplete(() {
      if (_sceneReady.value) {
        sim.dispose();
        visuals.dispose();
      }
      audio.dispose();
      _events.close();
    }).ignore();
  }

  // ---------------------------------------------------------- dev access

  GamePhase get phase => _phase;
  bool get paused => _paused;
  int get levelIndex => _levelIndex;

  /// Logical size of the view returned by [buildView].
  Size get viewSize => _viewSize;

  /// Where the pouch rests (from the slingshot visual once loaded).
  vm.Vector3 get slingRest => _rest;

  /// The aim currently drawn (and fired on release).
  SlingAim get aim => SlingAim(yawDeg: _yaw, pitchDeg: _pitch, power: _power);

  /// True when a pull may begin.
  bool get canAim => _phase == GamePhase.aiming && !_paused && !_disposed;

  /// Starts a pull as if the player had pressed. Pointer input and scripted
  /// scenarios both go through these four.
  bool beginPull() {
    if (!canAim || _pulling) return false;
    _pulling = true;
    _yawTarget = 0;
    _powerTarget = 0;
    audio.play(Sfx.slingStretch, volume: 0.8);
    return true;
  }

  /// Moves the pull. Yaw and power are clamped; a null leaves that value.
  void setAim({double? yawDeg, double? pitchDeg, double? power}) {
    if (yawDeg != null) {
      _yawTarget = yawDeg.clamp(-Tuning.maxYawDeg, Tuning.maxYawDeg);
    }
    if (pitchDeg != null) {
      _pitchTarget = pitchDeg.clamp(Tuning.minPitchDeg, Tuning.maxPitchDeg);
    }
    if (power != null) _powerTarget = power.clamp(0.0, 1.0);
  }

  /// Lets go. Fires what is drawn, or cancels when the pull is too short.
  /// Returns true when a rock was fired.
  bool releasePull() {
    if (!_pulling) return false;
    if (!canAim || _power < Tuning.cancelPull) {
      _cancelPull();
      return false;
    }
    final shot = aim;
    final pouch = Sling.pouchPosition(_rest, shot);
    final rockNode = sim.rock?.node;
    _pulling = false;
    _pointer = null;
    if (!sim.fire(pouch, Sling.velocity(shot), power: shot.power)) {
      _cancelPull();
      return false;
    }
    _slingshot.release();
    _hideTrajectory();
    audio.play(
      Sfx.slingRelease,
      volume: 0.6 + 0.4 * shot.power,
      pitch: 0.9 + 0.25 * shot.power,
    );
    if (rockNode != null) visuals.rockLaunched(rockNode);
    _powerTarget = 0;
    _power = 0;
    _publish();
    return true;
  }

  // -------------------------------------------------------------- loading

  Future<void> _load() async {
    try {
      await Scene.initializeStaticResources();
      await RapierWorld.ensureInitialized();
      if (_disposed) return;
      _setProgress(0.1);

      physics = PhysicsWorld(
        RapierWorld(gravity: vm.Vector3(0, -Tuning.gravity, 0)),
      );
      scene.root.addComponent(physics);

      await visuals.load(onProgress: (p) => _setProgress(0.1 + 0.75 * p));
      if (_disposed) return;
      visuals.buildStage(scene);

      _cameraNode = Node(name: 'game_camera')
        ..addComponent(
          CameraComponent(
            projection: PerspectiveProjection(
              fovRadiansY: Tuning.cameraFovDeg * math.pi / 180,
            ),
            activateOnMount: true,
          ),
        );
      scene.add(_cameraNode);

      sim =
          GameSim(
              root: scene.root,
              physics: physics,
              visuals: visuals,
              audio: audio,
            )
            ..onPhaseChanged = _onSimPhase
            ..onChanged = _publish
            ..onEvent = _onSimEvent
            ..onShake = director.addShake
            ..onLastVillagerDown = _onLastVillagerDown
            ..projectToScreen = projectToScreen;
      scene.root.addComponent(_SimDriver(sim));

      _slingshot = visuals.createSlingshot();
      scene.add(_slingshot.node);
      _rest.setFrom(_slingshot.restPosition);
      director.slingRest.setFrom(_rest);
      _trajectory = visuals.createTrajectory(scene);
      _trajectory.hide();
      _setProgress(0.9);

      try {
        await audio.load();
      } catch (error, stack) {
        // Sound must never block the game.
        debugPrint('[game] audio failed to load: $error\n$stack');
      }
      if (_disposed) return;
      audio.setLoop(SfxLoop.ambientMeadow, volume: 0.5);
      audio.setLoop(SfxLoop.music, volume: 0.35);

      // The first level stands in the meadow behind the menu.
      _levelIndex = 0;
      final spec = levelSpecs[0];
      sim.loadLevel(spec, index: 0);
      director
        ..setLevel(spec.focus, spec.focusRadius)
        ..setMode(CameraMode.menu, snap: true)
        ..update(0);
      _applyCamera(0);
      _sceneReady.value = true;
      _setPhase(GamePhase.menu);
      debugPrint(
        '[game] loaded: ${levelSpecs.length} levels, '
        '${visuals.runtimeType}, ${audio.runtimeType}, '
        'physics ${physics.backendName} at ${(1 / physics.fixedTimestep).round()} Hz',
      );
      final pending = _pendingStart;
      if (pending != null) {
        _pendingStart = null;
        startLevel(pending);
      }
    } catch (error, stack) {
      debugPrint('[game] load failed: $error\n$stack');
      rethrow;
    }
  }

  void _setProgress(double value) {
    if (_phase != GamePhase.loading) return;
    _hud.value = _hud.value.copyWith(loadingProgress: value);
  }

  // --------------------------------------------------------------- phases

  bool get _inLevel => _phase != GamePhase.loading && _phase != GamePhase.menu;

  void _beginLevel(int index, double introSeconds) {
    _cancelPull();
    _levelIndex = index;
    _paused = false;
    _timeScale = 1;
    _slowMoLeft = 0;
    final spec = levelSpecs[index];
    sim.loadLevel(spec, index: index);
    _slingshot.reset();
    director
      ..setLevel(spec.focus, spec.focusRadius)
      ..introSeconds = introSeconds
      ..aimYawDeg = 0
      ..pull = 0
      ..rock = null
      ..setMode(CameraMode.menu)
      ..setMode(CameraMode.intro);
    _setPhase(GamePhase.intro);
    debugPrint('[game] level $index "${spec.name}" started');
  }

  void _setPhase(GamePhase phase) {
    _phase = phase;
    _publish();
  }

  void _publish() {
    if (_disposed || _phase == GamePhase.loading) return;
    final spec = levelSpecs[_levelIndex];
    final result = sim.result;
    final showResult = _phase == GamePhase.won || _phase == GamePhase.lost;
    _publishedPull = _pulling ? _power : 0;
    _hud.value = HudState(
      phase: _phase,
      loadingProgress: 1,
      levelIndex: _levelIndex,
      levelName: spec.name,
      shotsUsed: sim.shotsUsed,
      shotsAllowed: spec.maxShots,
      villagersRemaining: sim.villagersRemaining,
      villagersTotal: sim.villagersTotal,
      score: sim.score,
      pull: _publishedPull,
      paused: _paused,
      result: showResult ? result : null,
    );
  }

  void _onSimEvent(GameEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _onSimPhase(SimPhase simPhase) {
    if (!_inLevel) return;
    switch (simPhase) {
      case SimPhase.flying:
        director.setMode(CameraMode.follow);
        _setPhase(GamePhase.flying);
      case SimPhase.settling:
        director.setMode(CameraMode.hold);
        _setPhase(GamePhase.settling);
      case SimPhase.ready:
        // After the intro the frame loop moves on; after a shot, reload.
        if (_phase == GamePhase.flying || _phase == GamePhase.settling) {
          _enterAiming();
        }
      case SimPhase.won:
        _cancelPull();
        director.setMode(CameraMode.celebrate);
        _slowMoLeft = math.min(_slowMoLeft, 0.35);
        _setPhase(GamePhase.won);
        debugPrint('[game] won: ${_describe(sim.result)}');
      case SimPhase.lost:
        _cancelPull();
        director.setMode(CameraMode.hold);
        _setPhase(GamePhase.lost);
        debugPrint('[game] lost: ${_describe(sim.result)}');
      case SimPhase.idle:
      case SimPhase.settlingIn:
        break;
    }
  }

  static String _describe(LevelResult? result) => result == null
      ? 'no result'
      : '${result.score} points, ${result.stars} stars, '
            '${result.shotsUsed}/${result.shotsAllowed} rocks, '
            '${result.villagersDown}/${result.villagersTotal} villagers';

  void _enterAiming() {
    _pulling = false;
    _pointer = null;
    _power = 0;
    _powerTarget = 0;
    _yaw = 0;
    _yawTarget = 0;
    sim.loadRock(_rest);
    _slingshot.reset();
    _hideTrajectory();
    director
      ..aimYawDeg = 0
      ..pull = 0
      ..rock = null
      ..setMode(CameraMode.aim);
    _setPhase(GamePhase.aiming);
  }

  void _onLastVillagerDown(vm.Vector3 position) {
    // The slow-motion beat: lasts until the poof, capped in real time.
    _slowMoLeft = Tuning.slowMoMaxRealSeconds;
    debugPrint('[game] last villager down: slow motion');
  }

  // ------------------------------------------------------------------ aim

  void _cancelPull() {
    final wasPulling = _pulling;
    _pulling = false;
    _pointer = null;
    _powerTarget = 0;
    _yawTarget = 0;
    _power = 0;
    _yaw = 0;
    if (!_sceneReady.value) return;
    _hideTrajectory();
    if (wasPulling) {
      _slingshot.release();
      sim.moveLoadedRock(_rest);
      _publish();
    }
  }

  void _hideTrajectory() {
    if (!_trajectoryShown) return;
    _trajectoryShown = false;
    _trajectory.hide();
  }

  void _updateAim(double dt) {
    final k = 1 - math.exp(-16 * dt);
    _pitch += (_pitchTarget - _pitch) * k;
    if (!_pulling) return;
    if (!canAim) {
      _cancelPull();
      return;
    }
    _yaw += (_yawTarget - _yaw) * k;
    _power += (_powerTarget - _power) * k;
    final shot = aim;
    final pouch = Sling.pouchPosition(_rest, shot);
    sim.moveLoadedRock(pouch);
    _slingshot.setPull(pouch);
    if (_power >= Tuning.cancelPull) {
      Sling.trajectory(
        pouch,
        Sling.velocity(shot),
        Tuning.previewSeconds / (Tuning.previewPoints - 1),
        _preview,
      );
      _trajectory.show(_preview);
      _trajectoryShown = true;
    } else {
      _hideTrajectory();
    }
    director
      ..aimYawDeg = _yaw
      ..pull = _power;
    if ((_power - _publishedPull).abs() > 0.004) _publish();
  }

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null || event.buttons & kSecondaryMouseButton != 0) return;
    if (!beginPull()) return;
    _pointer = event.pointer;
    _pressAt = event.localPosition;
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || !_pulling) return;
    final delta = event.localPosition - _pressAt;
    // Drag down (or back) to draw; drag sideways to swing the shot the
    // other way, as the pouch of a real sling would.
    setAim(
      power: delta.dy / (_viewSize.height * Tuning.pullScreenFraction),
      yawDeg:
          -delta.dx /
          (_viewSize.width * Tuning.yawScreenFraction) *
          Tuning.maxYawDeg,
    );
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    // Fire what the player set, not where the smoothing has got to.
    _yaw = _yawTarget;
    _power = _powerTarget;
    releasePull();
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _cancelPull();
  }

  void _pointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !keyboardShortcuts) return;
    if (_phase != GamePhase.aiming || _paused) return;
    setAim(pitchDeg: _pitchTarget - event.scrollDelta.dy * 0.02);
  }

  bool _onKey(KeyEvent event) {
    if (!keyboardShortcuts || _disposed || event is KeyUpEvent) return false;
    final key = event.logicalKey;
    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.keyR && _inLevel) {
        restartLevel();
        return true;
      }
      if (key == LogicalKeyboardKey.escape && _inLevel) {
        setPaused(!_paused);
        return true;
      }
    }
    if (_phase == GamePhase.aiming && !_paused) {
      if (key == LogicalKeyboardKey.keyW || key == LogicalKeyboardKey.arrowUp) {
        setAim(pitchDeg: _pitchTarget + 1.5);
        return true;
      }
      if (key == LogicalKeyboardKey.keyS ||
          key == LogicalKeyboardKey.arrowDown) {
        setAim(pitchDeg: _pitchTarget - 1.5);
        return true;
      }
    }
    return false;
  }

  // ----------------------------------------------------------- frame loop

  void _onTick(Duration elapsed, double deltaSeconds) {
    if (_disposed || !_sceneReady.value) return;
    if (_firstFrame) {
      _firstFrame = false;
      onFirstFrame?.call();
    }
    // A long hitch should not turn into a leap.
    final real = deltaSeconds > 0.1
        ? 0.1
        : (deltaSeconds < 0 ? 0.0 : deltaSeconds);
    final dt = _paused ? 0.0 : real;

    // Slow motion for the last knock-out, eased in and out.
    if (_slowMoLeft > 0) _slowMoLeft -= dt;
    final wantScale = _slowMoLeft > 0 ? Tuning.slowMoScale : 1.0;
    _timeScale += (wantScale - _timeScale) * (1 - math.exp(-12 * dt));

    _updateAim(dt);

    // Stepping the scene ourselves makes the engine skip its own wall-clock
    // tick, which is what lets pause and slow motion work.
    scene.update(dt * _timeScale * devTimeScale);

    if (_phase == GamePhase.intro &&
        director.introDone &&
        sim.phase == SimPhase.ready) {
      _enterAiming();
    }

    final rock = sim.rock;
    var whoosh = 0.0;
    if (_phase == GamePhase.flying && rock != null && rock.flying) {
      director.rock = rock.node.globalTransform.getTranslation();
      if (rock.hasHit) {
        director.setMode(CameraMode.hold);
      } else {
        whoosh = (rock.body.linearVelocity.length / Tuning.launchSpeedMax)
            .clamp(0.0, 1.0);
      }
    } else {
      director.rock = null;
    }
    if ((whoosh - _whoosh).abs() > 0.03 || (whoosh == 0 && _whoosh != 0)) {
      _whoosh = whoosh;
      audio.setLoop(
        SfxLoop.rockWhoosh,
        volume: whoosh * 0.8,
        pitch: 0.8 + 0.5 * whoosh,
      );
    }

    director.update(dt);
    _applyCamera(dt);
    visuals.update(dt, eye: director.eye, target: director.target);
    onFrame?.call(dt);
  }

  final vm.Vector3 _forward = vm.Vector3.zero();

  void _applyCamera(double dt) {
    _cameraNode.lookAtFrom(director.eye, director.target);
    _cameraNode.localTransform =
        _cameraNode.localTransform * director.shakeTransform(dt);
    _forward
      ..setFrom(director.target)
      ..sub(director.eye)
      ..normalize();
    audio.setListener(director.eye, _forward);
  }

  /// Maps a world point to logical pixels in the view returned by
  /// [buildView], or null when it is behind the camera or off screen.
  Offset? projectToScreen(vm.Vector3 world) {
    final eye = director.eye;
    final forward = (director.target - eye)..normalize();
    final right = forward.cross(vm.Vector3(0, 1, 0))..normalize();
    final up = right.cross(forward);
    final offset = world - eye;
    final depth = offset.dot(forward);
    if (depth < 0.1) return null;
    final halfHeight = math.tan(Tuning.cameraFovDeg * math.pi / 360);
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (width <= 0 || height <= 0) return null;
    final halfWidth = halfHeight * width / height;
    final x = (offset.dot(right) / depth / halfWidth * 0.5 + 0.5) * width;
    final y = (0.5 - offset.dot(up) / depth / halfHeight * 0.5) * height;
    if (x < 0 || y < 0 || x > width || y > height) return null;
    return Offset(x, y);
  }
}

/// Runs the rules once per fixed step, before the solver.
class _SimDriver extends Component {
  _SimDriver(this.sim);

  final GameSim sim;

  @override
  void fixedUpdate(double fixedDt) => sim.fixedStep(fixedDt);
}

/// The 3D view with the pointer handling for aiming.
class _GameView extends StatelessWidget {
  const _GameView(this.game);

  final SlingshotGame game;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.hasBoundedWidth && constraints.hasBoundedHeight) {
          game._viewSize = constraints.biggest;
        }
        return ValueListenableBuilder<bool>(
          valueListenable: game._sceneReady,
          builder: (context, ready, _) {
            if (!ready) return const SizedBox.expand();
            return Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: game._pointerDown,
              onPointerMove: game._pointerMove,
              onPointerUp: game._pointerUp,
              onPointerCancel: game._pointerCancel,
              onPointerSignal: game._pointerSignal,
              child: SceneView(game.scene, onTick: game._onTick),
            );
          },
        );
      },
    );
  }
}
