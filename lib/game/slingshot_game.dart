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

import '../dev/dev_args.dart';
import '../dev/frame_stats.dart';
import 'aim.dart';
import 'camera_director.dart';
import 'camera_fixtures.dart';
import 'contract/audio.dart';
import 'contract/catalog.dart';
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
       levelSpecs = List.unmodifiable(_withFixture(levels ?? Levels.all())) {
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

  /// A dev scenario may name one of the camera fixture levels; it is then
  /// added after the real ones. Players never get there.
  static List<LevelSpec> _withFixture(List<LevelSpec> levels) {
    final fixture = CameraFixtures.forScenario(DevArgs.current.scenario);
    if (fixture == null || levels.any((level) => level.id == fixture.id)) {
      return levels;
    }
    return [...levels, fixture];
  }

  /// R restarts; W/S or Up/Down (and the mouse wheel) raise and lower the
  /// aim point, A/D or Left/Right move it sideways. Set false if the UI
  /// handles keys itself.
  bool keyboardShortcuts;

  /// Completes when the scene is built and the game is in [GamePhase.menu].
  late final Future<void> loaded;

  /// How many frames of GPU work may be outstanding before the 3D view
  /// shows its previous picture again instead of drawing a new one (the
  /// engine calls such a frame paced).
  ///
  /// The engine's default away from Apple platforms is 1. On Windows the
  /// work of a frame is reported finished about one refresh after it was
  /// encoded, so at 144 Hz the report often arrives a moment after the next
  /// frame has started and that frame is held for nothing: measured with
  /// --frame-stats, 9% of all frames (23% on the menu) repeated the picture
  /// before them while every frame time looked healthy, which shows as a
  /// constant fine stutter in anything that moves. With 2 no frame was held
  /// in any run and frame times did not change. The limit still holds
  /// frames back when the GPU really is two frames behind.
  static const int gpuFramesInFlight = 2;

  final Scene scene = Scene()..maxGpuFramesInFlight = gpuFramesInFlight;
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
  final PerspectiveProjection _lens = PerspectiveProjection(
    fovRadiansY: Tuning.cameraFovDeg * math.pi / 180,
  );
  late final SlingshotVisual _slingshot;
  late final TrajectoryVisual _trajectory;
  late final ReticleVisual _reticle;
  final vm.Vector3 _rest = Sling.defaultRest;

  bool _disposed = false;
  bool _firstFrame = true;
  int? _pendingStart;
  GamePhase _phase = GamePhase.loading;
  int _levelIndex = 0;
  bool _paused = false;
  Size _viewSize = const Size(1600, 900);

  // Aim: point and pull. The player says where (the aim point, a place in
  // the world) and how hard (the pull); heading and elevation are solved
  // from those two every frame (Sling.solve). A press puts the aim point
  // under the pointer, dragging down from there draws the sling, dragging
  // sideways slides the aim point, and letting go fires.
  bool _pulling = false;
  int? _pointer;
  Offset _pressAt = Offset.zero;

  /// True once the pointer has moved since the press: a press and release
  /// on the spot never fires.
  bool _dragged = false;

  /// The sideways slide of this drag: how far it has been applied (pixels
  /// past the dead zone) and the world step per pixel, fixed at the press
  /// so that the camera's own movement cannot feed back into it.
  double _slid = 0;
  double _slideX = 0;
  double _slideZ = 0;

  /// Where the shot is aimed. Stays put from rock to rock and when a pull
  /// is cancelled; a new level puts it on the front of the structure.
  final vm.Vector3 _aimPoint = vm.Vector3(0, 2, -24);
  final AimSolution _solution = AimSolution();
  final AimPicker _picker = AimPicker();
  final vm.Vector3 _ray = vm.Vector3.zero();

  /// Where the mouse is hovering with no button down, if anywhere.
  Offset? _hover;

  /// Wheel travel (meters of aim height) not yet applied; it is fed in over
  /// a few frames so a notch glides instead of jumping.
  double _wheel = 0;

  /// True while a scripted shot gives heading and elevation directly
  /// ([setAim]) instead of an aim point.
  bool _manualAim = false;
  double _yawTarget = 0;
  double _pitchTarget = Tuning.defaultPitchDeg;

  // The pull the input asks for, and the shown values (what is drawn and
  // fired): the pull chases its target, the rest follows from the solver.
  double _powerTarget = 0;
  double _yaw = 0;
  double _power = 0;
  double _pitch = Tuning.defaultPitchDeg;
  double _publishedPull = 0;
  bool _stretchHeard = false;
  bool _trajectoryShown = false;
  bool _reticleShown = false;
  bool _ghostShown = false;
  final List<vm.Vector3> _preview = List.generate(
    Tuning.previewPoints,
    (_) => vm.Vector3.zero(),
  );

  double _timeScale = 1;
  double _slowMoLeft = 0;
  double _whoosh = 0;

  // What the camera needs to frame the action: where every block and
  // villager stood when the rock left, and where the rock first hit.
  Float32List _blockStart = Float32List(0);
  Float32List _villagerStart = Float32List(0);
  final vm.Vector3 _impact = vm.Vector3.zero();
  bool _hasImpact = false;
  final vm.Vector3 _actionMin = vm.Vector3.zero();
  final vm.Vector3 _actionMax = vm.Vector3.zero();
  final vm.Vector3 _spot = vm.Vector3.zero();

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
    _beginLevel(index.clamp(0, levelSpecs.length - 1), retry: false);
  }

  @override
  void restartLevel() {
    if (_disposed || _phase == GamePhase.loading || _phase == GamePhase.menu) {
      return;
    }
    // A retry skips the establishing shot.
    _beginLevel(_levelIndex, retry: true);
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
    _hideReticle();
    director
      ..clearAction()
      ..spotlight = null
      ..pouch = null
      ..rock = null
      ..setMode(CameraMode.menu);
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

  /// The point the player is aiming at.
  vm.Vector3 get aimPoint => _aimPoint;

  /// Whether the arc drawn for the current pull passes through [aimPoint].
  AimReach get aimReach => _solution.reach;

  /// True when a pull may begin.
  bool get canAim => _phase == GamePhase.aiming && !_paused && !_disposed;

  /// Where the pouch rests on screen, in logical pixels of the view (for
  /// scripted input that grabs the sling), or null when it is out of view.
  Offset? get slingScreenPosition => projectToScreen(_rest);

  /// Starts a pull as if the player had pressed, aimed at [aimPoint].
  /// Pointer input and scripted scenarios both go through these four.
  bool beginPull() {
    if (!canAim || _pulling) return false;
    _pulling = true;
    _manualAim = false;
    _stretchHeard = false;
    _powerTarget = 0;
    _power = 0;
    return true;
  }

  /// Moves the pull; a null leaves that value. [power] alone keeps the
  /// player's kind of aim: the arc through [aimPoint] for that pull. Giving
  /// [yawDeg] or [pitchDeg] switches this pull to a hand-set heading and
  /// elevation (clamped), which is how recorded shots are replayed.
  void setAim({double? yawDeg, double? pitchDeg, double? power}) {
    if ((yawDeg != null || pitchDeg != null) && !_manualAim) {
      _manualAim = true;
      _yaw = 0;
      _yawTarget = 0;
      _pitchTarget = Tuning.defaultPitchDeg;
      _pitch = (pitchDeg ?? _pitchTarget).clamp(
        Tuning.minPitchDeg,
        Tuning.maxPitchDeg,
      );
    }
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
    final velocity = Sling.velocity(shot);
    final rockNode = sim.rock?.node;
    _pulling = false;
    _pointer = null;
    _snapshotLevel();
    director
      ..pouch = null
      ..expectAction(_predictImpact(pouch, velocity));
    if (!sim.fire(pouch, velocity, power: shot.power)) {
      _cancelPull();
      return false;
    }
    _slingshot.release();
    _hideTrajectory();
    _hideReticle();
    audio.play(
      Sfx.slingRelease,
      volume: 0.6 + 0.4 * shot.power,
      pitch: 0.9 + 0.25 * shot.power,
    );
    if (rockNode != null) visuals.rockLaunched(rockNode);
    _manualAim = false;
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
          CameraComponent(projection: _lens, activateOnMount: true),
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
      _reticle = visuals.createReticle(scene);
      _reticle.hide();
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
        ..setLevel(spec)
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
      // Tell the interface, so the loading screen can say so and offer a way
      // out instead of showing a bar that never moves again. Set directly:
      // _publish does nothing while the phase is loading.
      if (!_disposed && _phase == GamePhase.loading) {
        _hud.value = _hud.value.copyWith(loadError: '$error');
      }
      rethrow;
    }
  }

  void _setProgress(double value) {
    if (_phase != GamePhase.loading) return;
    _hud.value = _hud.value.copyWith(loadingProgress: value);
  }

  // --------------------------------------------------------------- phases

  bool get _inLevel => _phase != GamePhase.loading && _phase != GamePhase.menu;

  void _beginLevel(int index, {required bool retry}) {
    _cancelPull();
    _levelIndex = index;
    _paused = false;
    _timeScale = 1;
    _slowMoLeft = 0;
    final spec = levelSpecs[index];
    sim.loadLevel(spec, index: index);
    _slingshot.reset();
    _hasImpact = false;
    director
      ..setLevel(spec)
      ..introSeconds = retry ? Tuning.introRetrySeconds : Tuning.introSeconds
      ..introShowcase = !retry
      ..aimYawDeg = 0
      ..pull = 0
      ..pouch = null
      ..rock = null
      ..spotlight = null
      ..setMode(CameraMode.menu)
      ..setMode(CameraMode.intro);
    if (!retry) _placeAimPoint(spec);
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
    _manualAim = false;
    _power = 0;
    _powerTarget = 0;
    _wheel = 0;
    sim.loadRock(_rest);
    _slingshot.reset();
    _hideTrajectory();
    _hasImpact = false;
    director
      ..aimYawDeg = 0
      ..pull = 0
      ..pouch = null
      ..rock = null
      ..spotlight = null
      ..clearAction()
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
    _manualAim = false;
    _powerTarget = 0;
    _power = 0;
    director
      ..pull = 0
      ..pouch = null;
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

  void _hideReticle() {
    if (_reticleShown) {
      _reticleShown = false;
      _reticle.hide();
    }
    if (_ghostShown) {
      _ghostShown = false;
      _reticle.showGhost(null);
    }
  }

  /// Starts a level with the aim on the front of the structure: the first
  /// thing on the line from the pouch to the level's focus, or the focus.
  void _placeAimPoint(LevelSpec spec) {
    _aimPoint.setFrom(spec.focus);
    _ray
      ..setFrom(spec.focus)
      ..sub(_rest);
    final reach = _ray.normalize();
    if (reach > 1e-3 &&
        _picker.pick(sim, _rest, _rest, _ray) &&
        (_picker.kind == AimPickKind.block ||
            _picker.kind == AimPickKind.villager ||
            _picker.kind == AimPickKind.cliff) &&
        _picker.point.distanceTo(_rest) < reach) {
      _aimPoint.setFrom(_picker.point);
    }
    _keepAimPointInRange();
  }

  /// Keeps the aim point where the sling can turn to and the player can
  /// see it: downrange, inside the heading limits, between the ground and
  /// some way above the level.
  void _keepAimPointInRange() {
    final p = _aimPoint;
    if (_rest.z - p.z < Tuning.aimMinRange) p.z = _rest.z - Tuning.aimMinRange;
    final side =
        (_rest.z - p.z) * math.tan(Tuning.maxYawDeg * math.pi / 180) * 0.999;
    p.x = p.x.clamp(_rest.x - side, _rest.x + side);
    p.y = p.y.clamp(
      0.1,
      math.max(director.contentMax.y, director.focus.y) +
          Tuning.aimHeadroomAbove,
    );
  }

  /// Width in meters of something at [at] that should span [share] of the
  /// view's height.
  double _sizeOnScreen(vm.Vector3 at, double share) =>
      2 *
      at.distanceTo(director.eye) *
      math.tan(director.fovDeg * math.pi / 360) *
      share;

  /// What is under the view position [at], into [_picker]. False when
  /// that is no place to aim at.
  bool _pickAt(Offset at) {
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (width <= 0 || height <= 0) return false;
    if (!director.ray(at.dx / width * 2 - 1, 1 - at.dy / height * 2, _ray)) {
      return false;
    }
    return _picker.pick(sim, _rest, director.eye, _ray);
  }

  /// Whether the view position [at] is on or near the slingshot: the
  /// column under its fork, one and a half forks wide, from a little above
  /// the prong tips to the bottom of the view.
  bool _onSling(Offset at) {
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (!director.project(_slingshot.tipLeft, _screen)) return false;
    final leftX = _screen.x;
    final leftY = _screen.y;
    if (!director.project(_slingshot.tipRight, _screen)) return false;
    final span = (_screen.x - leftX).abs() * 0.5 * width;
    final middle = ((_screen.x + leftX) * 0.25 + 0.5) * width;
    final top = (0.5 - math.max(_screen.y, leftY) * 0.5) * height;
    return (at.dx - middle).abs() <= span * 0.75 && at.dy >= top - span * 0.12;
  }

  /// Decides what a press at [at] means. Returns true when it moved the aim
  /// point there; false when it is a grab of the sling as it is aimed (a
  /// press on the slingshot, or on nothing that can be aimed at).
  bool _aimAtPress(Offset at) {
    final picked = _pickAt(at);
    if (!picked) return false;
    final solid =
        _picker.kind == AimPickKind.block ||
        _picker.kind == AimPickKind.villager;
    // The camera keeps targets clear of the slingshot, but if one does show
    // through the fork, pressing it still means that target.
    if (!solid && _onSling(at)) return false;
    _aimPoint.setFrom(_picker.point);
    _keepAimPointInRange();
    return true;
  }

  /// Works out heading and elevation for the aim point and [power].
  void _solve(double power) {
    Sling.solve(_aimPoint, power, rest: _rest, into: _solution);
  }

  void _updateAim(double dt) {
    if (!canAim) {
      if (_pulling) _cancelPull();
      _hideReticle();
      return;
    }
    final k = 1 - math.exp(-18 * dt);
    if (!_manualAim) _nudgeAimPoint(dt);

    if (!_pulling) {
      // At rest the marker says whether a full pull could get there at all.
      _solve(1);
      _showReticle(
        _solution.reach == AimReach.short
            ? ReticleState.outOfReach
            : ReticleState.idle,
        0,
      );
      _updateGhost();
      return;
    }

    _power += (_powerTarget - _power) * k;
    if (_manualAim) {
      _yaw += (_yawTarget - _yaw) * k;
      _pitch += (_pitchTarget - _pitch) * k;
    } else {
      _solve(_power);
      _yaw = _solution.yawDeg;
      _pitch = _solution.pitchDeg;
    }
    if (!_stretchHeard && _power > 0.05) {
      _stretchHeard = true;
      audio.play(Sfx.slingStretch, volume: 0.8);
    }
    final shot = aim;
    final pouch = Sling.pouchPosition(_rest, shot);
    sim.moveLoadedRock(pouch);
    _slingshot.setPull(pouch);
    final drawn = _power >= Tuning.cancelPull;
    if (drawn) {
      final velocity = Sling.velocity(shot);
      // All the way: to the aim point when the arc passes through it, or
      // down to the ground when the rock falls short.
      final seconds = _manualAim
          ? Sling.timeToHeight(pouch.y, velocity.y, rockRadius)
          : _solution.flightSeconds;
      Sling.trajectory(
        pouch,
        velocity,
        math.min(seconds, Tuning.previewMaxSeconds) /
            (Tuning.previewPoints - 1),
        _preview,
      );
      _trajectory.show(_preview);
      _trajectoryShown = true;
    } else {
      _hideTrajectory();
    }
    if (_manualAim) {
      _hideReticle();
    } else {
      _showReticle(
        !drawn
            ? ReticleState.idle
            : (_solution.onTarget
                  ? ReticleState.locked
                  : ReticleState.outOfReach),
        _power,
      );
      if (_ghostShown) {
        _ghostShown = false;
        _reticle.showGhost(null);
      }
    }
    director
      ..aimYawDeg = _yaw
      ..pull = _power
      ..pouch = pouch;
    if ((_power - _publishedPull).abs() > 0.004) _publish();
  }

  void _showReticle(ReticleState state, double pull) {
    _reticleShown = true;
    _reticle.show(
      _aimPoint,
      state,
      size: _sizeOnScreen(_aimPoint, Tuning.reticleScreenFraction),
      pull: pull,
    );
  }

  /// The faint marker under a hovering mouse: where a press would put the
  /// aim point. Nothing over the slingshot, or where the aim already is.
  void _updateGhost() {
    final hover = _hover;
    var show = false;
    if (hover != null && _pickAt(hover)) {
      final solid =
          _picker.kind == AimPickKind.block ||
          _picker.kind == AimPickKind.villager;
      show =
          (solid || !_onSling(hover)) &&
          _picker.point.distanceToSquared(_aimPoint) > 0.04;
    }
    if (show) {
      _ghostShown = true;
      _reticle.showGhost(
        _picker.point,
        size: _sizeOnScreen(_picker.point, Tuning.reticleScreenFraction),
      );
    } else if (_ghostShown) {
      _ghostShown = false;
      _reticle.showGhost(null);
    }
  }

  static bool _held(LogicalKeyboardKey a, LogicalKeyboardKey b) =>
      HardwareKeyboard.instance.isLogicalKeyPressed(a) ||
      HardwareKeyboard.instance.isLogicalKeyPressed(b);

  /// The optional fine controls: held keys move the aim point at a steady
  /// speed every frame (not on the keyboard's repeat), and the wheel's
  /// notches are fed in smoothly.
  void _nudgeAimPoint(double dt) {
    var moved = false;
    if (_wheel != 0) {
      final step = _wheel.abs() < 0.004
          ? _wheel
          : _wheel * (1 - math.exp(-14 * dt));
      _wheel -= step;
      _aimPoint.y += step;
      moved = true;
    }
    if (keyboardShortcuts) {
      var up = 0.0;
      var right = 0.0;
      if (_held(LogicalKeyboardKey.keyW, LogicalKeyboardKey.arrowUp)) up += 1;
      if (_held(LogicalKeyboardKey.keyS, LogicalKeyboardKey.arrowDown)) up -= 1;
      if (_held(LogicalKeyboardKey.keyD, LogicalKeyboardKey.arrowRight)) {
        right += 1;
      }
      if (_held(LogicalKeyboardKey.keyA, LogicalKeyboardKey.arrowLeft)) {
        right -= 1;
      }
      if (up != 0 || right != 0) {
        final step = Tuning.aimNudgeSpeed * dt;
        _aimPoint
          ..x += right * step
          ..y += up * step;
        moved = true;
      }
    }
    if (moved) _keepAimPointInRange();
  }

  // ------------------------------------------------- what the camera frames

  /// Remembers where everything stands as the rock leaves.
  void _snapshotLevel() {
    final blocks = sim.blocks;
    if (_blockStart.length != blocks.length * 3) {
      _blockStart = Float32List(blocks.length * 3);
    }
    for (var i = 0; i < blocks.length; i++) {
      final m = blocks[i].node.localTransform.storage;
      _blockStart[i * 3] = m[12];
      _blockStart[i * 3 + 1] = m[13];
      _blockStart[i * 3 + 2] = m[14];
    }
    final villagers = sim.villagers;
    if (_villagerStart.length != villagers.length * 3) {
      _villagerStart = Float32List(villagers.length * 3);
    }
    for (var i = 0; i < villagers.length; i++) {
      final m = villagers[i].node.localTransform.storage;
      _villagerStart[i * 3] = m[12];
      _villagerStart[i * 3 + 1] = m[13];
      _villagerStart[i * 3 + 2] = m[14];
    }
    _hasImpact = false;
  }

  /// Where a rock leaving [from] with [velocity] first meets the level (the
  /// box around it as built) or the ground.
  vm.Vector3 _predictImpact(vm.Vector3 from, vm.Vector3 velocity) {
    const pad = 0.4;
    const step = 0.04;
    final min = director.contentMin;
    final max = director.contentMax;
    final at = vm.Vector3.copy(from);
    for (var t = step; t < 5; t += step) {
      at.setValues(
        from.x + velocity.x * t,
        from.y + velocity.y * t - 0.5 * Tuning.gravity * t * t,
        from.z + velocity.z * t,
      );
      if (at.y <= rockRadius) break;
      if (at.x > min.x - pad &&
          at.x < max.x + pad &&
          at.y < max.y + pad &&
          at.z > min.z - pad &&
          at.z < max.z + pad) {
        break;
      }
    }
    return at;
  }

  void _addToAction(double x, double y, double z, double pad, bool first) {
    if (first) {
      _actionMin.setValues(x - pad, math.max(0, y - pad), z - pad);
      _actionMax.setValues(x + pad, y + pad, z + pad);
      return;
    }
    if (x - pad < _actionMin.x) _actionMin.x = x - pad;
    if (y - pad < _actionMin.y) _actionMin.y = math.max(0, y - pad);
    if (z - pad < _actionMin.z) _actionMin.z = z - pad;
    if (x + pad > _actionMax.x) _actionMax.x = x + pad;
    if (y + pad > _actionMax.y) _actionMax.y = y + pad;
    if (z + pad > _actionMax.z) _actionMax.z = z + pad;
  }

  /// Tells the camera what the shot has set in motion: everything that has
  /// left its place since the rock was fired, and the spot the rock hit.
  /// Uses the drawn transforms, which cost nothing to read.
  void _updateAction() {
    const moved = Tuning.actionMoveDistance * Tuning.actionMoveDistance;
    var any = false;
    final blocks = sim.blocks;
    if (_blockStart.length == blocks.length * 3) {
      for (var i = 0; i < blocks.length; i++) {
        final block = blocks[i];
        if (!block.alive) continue;
        final m = block.node.localTransform.storage;
        final dx = m[12] - _blockStart[i * 3];
        final dy = m[13] - _blockStart[i * 3 + 1];
        final dz = m[14] - _blockStart[i * 3 + 2];
        if (dx * dx + dy * dy + dz * dz < moved) continue;
        if (!director.inArena(m[12], m[13], m[14])) continue;
        _addToAction(m[12], m[13], m[14], 0.7, !any);
        any = true;
      }
    }
    final villagers = sim.villagers;
    if (_villagerStart.length == villagers.length * 3) {
      for (var i = 0; i < villagers.length; i++) {
        final villager = villagers[i];
        if (villager.state == VillagerState.gone) continue;
        final m = villager.node.localTransform.storage;
        if (villager.isStanding) {
          final dx = m[12] - _villagerStart[i * 3];
          final dy = m[13] - _villagerStart[i * 3 + 1];
          final dz = m[14] - _villagerStart[i * 3 + 2];
          if (dx * dx + dy * dy + dz * dz < moved) continue;
        }
        if (!director.inArena(m[12], m[13], m[14])) continue;
        _addToAction(m[12], m[13], m[14], 0.8, !any);
        any = true;
      }
    }
    if (_hasImpact && director.inArena(_impact.x, _impact.y, _impact.z)) {
      _addToAction(_impact.x, _impact.y, _impact.z, 0.6, !any);
      if (!any) {
        // A miss: show where the rock landed against the whole level.
        final min = director.contentMin;
        final max = director.contentMax;
        _addToAction(min.x, min.y, min.z, 0, false);
        _addToAction(max.x, max.y, max.z, 0, false);
      }
      any = true;
    }
    if (any) {
      director.setAction(_actionMin, _actionMax);
    } else if (_phase == GamePhase.settling) {
      // Nothing was touched at all.
      director.clearAction();
    }
  }

  /// During the slow-motion beat: the middle of whoever is going down.
  void _updateSpotlight() {
    if (_slowMoLeft <= 0 ||
        (_phase != GamePhase.flying && _phase != GamePhase.settling)) {
      director.spotlight = null;
      return;
    }
    var count = 0;
    _spot.setZero();
    for (final villager in sim.villagers) {
      if (villager.state != VillagerState.knockedOut) continue;
      final m = villager.node.localTransform.storage;
      _spot
        ..x += m[12]
        ..y += m[13]
        ..z += m[14];
      count++;
    }
    if (count == 0) {
      director.spotlight = null;
      return;
    }
    _spot.scale(1 / count);
    director.spotlight = _spot;
  }

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null || event.buttons & kSecondaryMouseButton != 0) return;
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons & kPrimaryMouseButton == 0) {
      return;
    }
    if (!canAim || _pulling) return;
    final at = event.localPosition;
    // A press on the scene puts the aim point there first; a press on the
    // slingshot grabs it as it is aimed. Either way the pull starts here.
    _aimAtPress(at);
    if (!beginPull()) return;
    _pointer = event.pointer;
    _pressAt = at;
    _dragged = false;
    _hover = null;
    // The sideways slide: one pixel of pointer is one pixel of aim point
    // at its distance, along the camera's right, as the camera stands now.
    _slid = 0;
    _slideX = 0;
    _slideZ = 0;
    final width = _viewSize.width;
    if (width > 0 && director.ray(0, 0, _ray) && (_ray.x != 0 || _ray.z != 0)) {
      final toAim = _aimPoint - director.eye;
      final depth = toAim.dot(_ray);
      final flat = math.sqrt(_ray.x * _ray.x + _ray.z * _ray.z);
      final perPixel =
          2 *
          depth *
          math.tan(director.fovDeg * math.pi / 360) *
          director.aspect /
          width;
      _slideX = -_ray.z / flat * perPixel;
      _slideZ = _ray.x / flat * perPixel;
    }
    _dragTo(at);
  }

  /// Takes the pull and the sideways slide from the pointer at [at].
  void _dragTo(Offset at) {
    final height = _viewSize.height;
    if ((at - _pressAt).distanceSquared > 9) _dragged = true;
    _powerTarget = PullRule.power(_pressAt.dy, at.dy, height);
    // Sideways only past a dead zone, so a straight pull stays on what was
    // pressed; from its edge the aim point follows the pointer.
    final dead = height * Tuning.slideDeadFraction;
    final dx = at.dx - _pressAt.dx;
    final slide = dx.abs() <= dead ? 0.0 : dx - dead * dx.sign;
    if (slide != _slid) {
      final step = slide - _slid;
      _slid = slide;
      _aimPoint
        ..x += _slideX * step
        ..z += _slideZ * step;
      _keepAimPointInRange();
    }
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || !_pulling) return;
    _dragTo(event.localPosition);
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    if (event.kind == PointerDeviceKind.mouse) _hover = event.localPosition;
    if (!_pulling) {
      _pointer = null;
      return;
    }
    _dragTo(event.localPosition);
    if (!_dragged) {
      // A plain click: the aim point has moved, nothing is fired.
      _cancelPull();
      return;
    }
    // Fire what the player set, not where the smoothing has got to.
    _power = _powerTarget;
    _solve(_power);
    _yaw = _solution.yawDeg;
    _pitch = _solution.pitchDeg;
    releasePull();
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _cancelPull();
  }

  void _pointerHover(PointerHoverEvent event) {
    _hover = event.localPosition;
  }

  void _pointerExit(PointerExitEvent event) {
    _hover = null;
  }

  void _pointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !keyboardShortcuts) return;
    if (!canAim || _manualAim) return;
    // One notch of a wheel is 100; a trackpad sends many small steps. A
    // free-spinning wheel can send a burst in one event, which is capped.
    // Rolling away from the player raises the aim point.
    final notches = (event.scrollDelta.dy / 100).clamp(-2.0, 2.0);
    _wheel = (_wheel - notches * Tuning.aimWheelStep).clamp(-3.0, 3.0);
  }

  static final Set<LogicalKeyboardKey> _aimKeys = {
    LogicalKeyboardKey.keyW,
    LogicalKeyboardKey.keyA,
    LogicalKeyboardKey.keyS,
    LogicalKeyboardKey.keyD,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  bool _onKey(KeyEvent event) {
    if (!keyboardShortcuts || _disposed || event is KeyUpEvent) return false;
    final key = event.logicalKey;
    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.keyR && _inLevel) {
        restartLevel();
        return true;
      }
      // Escape (pause) is handled by the interface in lib/ui.
    }
    // The aim keys are only claimed here; they are read once per frame
    // while held (see _nudgeAimPoint), which is what makes them smooth.
    return canAim && _aimKeys.contains(key);
  }

  // ----------------------------------------------------------- frame loop

  void _onTick(Duration elapsed, double deltaSeconds) {
    if (_disposed || !_sceneReady.value) return;
    if (_firstFrame) {
      _firstFrame = false;
      onFirstFrame?.call();
    }
    // With --frame-stats: what the simulation and the whole tick cost.
    final watch = FrameStats.enabled ? (Stopwatch()..start()) : null;
    final frameSeconds = _frameSeconds(elapsed, deltaSeconds);
    // A long hitch should not turn into a leap.
    final real = frameSeconds > 0.1
        ? 0.1
        : (frameSeconds < 0 ? 0.0 : frameSeconds);
    final dt = _paused ? 0.0 : real;

    // Slow motion for the last knock-out, eased in and out.
    if (_slowMoLeft > 0) _slowMoLeft -= dt;
    final wantScale = _slowMoLeft > 0 ? Tuning.slowMoScale : 1.0;
    _timeScale += (wantScale - _timeScale) * (1 - math.exp(-12 * dt));

    _updateAim(dt);

    // Stepping the scene ourselves makes the engine skip its own wall-clock
    // tick, which is what lets pause and slow motion work.
    scene.update(dt * _timeScale * devTimeScale);
    final simMicros = watch?.elapsedMicroseconds ?? 0;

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
        if (!_hasImpact) {
          _hasImpact = true;
          _impact.setFrom(director.rock!);
        }
        director.setMode(CameraMode.hold);
      } else if (!_paused) {
        // While paused the rock keeps its speed, so the whoosh would go on.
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

    if (_phase == GamePhase.settling ||
        (_phase == GamePhase.flying && _hasImpact)) {
      _updateAction();
    }
    _updateSpotlight();
    if (_viewSize.height > 0) {
      director.aspect = _viewSize.width / _viewSize.height;
    }
    director.update(dt);
    _applyCamera(dt);
    visuals.update(dt, eye: director.eye, target: director.target);
    onFrame?.call(dt);
    if (watch != null) {
      FrameStats.cost('sim', simMicros);
      FrameStats.cost('tick', watch.elapsedMicroseconds);
    }
  }

  Duration? _lastElapsed;

  /// The time this frame stands for: the step between the display times of
  /// this frame and the one before, which is what [elapsed] counts.
  ///
  /// [wallSeconds] (the wall clock between two ticks, which is what the
  /// engine hands out) wanders by a millisecond or two around that step,
  /// because a tick starts a little sooner or later after each refresh:
  /// measured at 144 Hz, half the frames were off by more than 0.6 ms and
  /// one in ten by more than 1.6 ms of a 6.9 ms step. Frames are shown at an
  /// even pace, so a camera or a body moved by that uneven step is drawn a
  /// little ahead or behind on every frame, which reads as judder. The wall
  /// clock is kept for the frames where the two disagree outright (the
  /// first tick, a ticker that was stopped and started again).
  double _frameSeconds(Duration elapsed, double wallSeconds) {
    final last = _lastElapsed;
    _lastElapsed = elapsed;
    if (last == null) return wallSeconds;
    final shown = (elapsed - last).inMicroseconds / 1e6;
    if (shown <= 0 || (shown - wallSeconds).abs() > 0.05) return wallSeconds;
    return shown;
  }

  final vm.Vector3 _forward = vm.Vector3.zero();

  void _applyCamera(double dt) {
    _lens.fovRadiansY = director.fovDeg * math.pi / 180;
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
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (width <= 0 || height <= 0) return null;
    if (!director.project(world, _screen)) return null;
    if (_screen.x.abs() > 1 || _screen.y.abs() > 1) return null;
    return Offset(
      (_screen.x * 0.5 + 0.5) * width,
      (0.5 - _screen.y * 0.5) * height,
    );
  }

  final vm.Vector2 _screen = vm.Vector2.zero();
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
            return MouseRegion(
              opaque: false,
              onHover: game._pointerHover,
              onExit: game._pointerExit,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: game._pointerDown,
                onPointerMove: game._pointerMove,
                onPointerUp: game._pointerUp,
                onPointerCancel: game._pointerCancel,
                onPointerSignal: game._pointerSignal,
                child: SceneView(game.scene, onTick: game._onTick),
              ),
            );
          },
        );
      },
    );
  }
}
