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
       levelSpecs = List.unmodifiable(
         _withScenarioFixture(levels ?? Levels.all()),
       ) {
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
  static List<LevelSpec> _withScenarioFixture(List<LevelSpec> levels) {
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
  final vm.Vector3 _slingRest = Sling.defaultRest;

  bool _isDisposed = false;
  bool _isFirstFrame = true;

  /// The level asked for while still loading; it starts when loading ends.
  int? _pendingStartLevelIndex;
  GamePhase _phase = GamePhase.loading;
  int _levelIndex = 0;
  bool _isPaused = false;

  /// A stand-in until the view is first laid out.
  Size _viewSize = const Size(1600, 900);

  // Aim: point and pull. The player says where (the aim point, a place in
  // the world) and how hard (the pull); heading and elevation are solved
  // from those two every frame (Sling.solve). A press puts the aim point
  // under the pointer, dragging down from there draws the sling, dragging
  // sideways slides the aim point, and letting go fires.
  bool _isPulling = false;

  /// The pointer that is making the pull, when one is.
  int? _activePointerId;

  /// Where that pointer went down, in logical pixels of the view.
  Offset _pressPosition = Offset.zero;

  /// True once the pointer has moved since the press: a press and release
  /// on the spot never fires.
  bool _hasDragged = false;

  /// The sideways slide of this drag: how far it has been applied (pixels
  /// past the dead zone) and the world step per pixel, fixed at the press
  /// so that the camera's own movement cannot feed back into it.
  double _appliedSlidePixels = 0;
  double _slideXPerPixel = 0;
  double _slideZPerPixel = 0;

  /// Where the shot is aimed. Stays put from rock to rock and when a pull
  /// is cancelled; a new level puts it on the front of the structure.
  final vm.Vector3 _aimPoint = vm.Vector3(0, 2, -24);
  final AimSolution _aimSolution = AimSolution();
  final AimPicker _aimPicker = AimPicker();

  /// Scratch: the direction of the ray last cast into the scene.
  final vm.Vector3 _rayDirection = vm.Vector3.zero();

  /// Where the mouse is hovering with no button down, if anywhere.
  Offset? _hoverPosition;

  /// Wheel travel (meters of aim height) not yet applied; it is fed in over
  /// a few frames so a notch glides instead of jumping.
  double _pendingWheelMeters = 0;

  /// True while a scripted shot gives heading and elevation directly
  /// ([setAim]) instead of an aim point.
  bool _isManualAim = false;
  double _targetYawDeg = 0;
  double _targetPitchDeg = Tuning.defaultPitchDeg;

  // The pull the input asks for, and the shown values (what is drawn and
  // fired): the pull chases its target, the rest follows from the solver.
  double _targetPower = 0;
  double _yawDeg = 0;
  double _power = 0;
  double _pitchDeg = Tuning.defaultPitchDeg;

  /// The pull the HUD was last told.
  double _publishedPull = 0;
  bool _hasPlayedStretchSound = false;
  bool _isTrajectoryShown = false;
  bool _isReticleShown = false;
  bool _isGhostShown = false;
  final List<vm.Vector3> _previewPoints = List.generate(
    Tuning.previewPoints,
    (_) => vm.Vector3.zero(),
  );

  double _timeScale = 1;
  double _slowMotionSecondsLeft = 0;

  /// How loud the rock's whoosh was last set, 0 to 1.
  double _whooshLevel = 0;

  // What the camera needs to frame the action: where every block and
  // villager stood when the rock left (x, y and z of each, one after the
  // other), and where the rock first hit.
  Float32List _blockStartPositions = Float32List(0);
  Float32List _villagerStartPositions = Float32List(0);
  final vm.Vector3 _impactPoint = vm.Vector3.zero();
  bool _hasImpact = false;

  // The box around everything the shot has set in motion, built afresh
  // every frame by [_updateAction].
  final vm.Vector3 _actionMin = vm.Vector3.zero();
  final vm.Vector3 _actionMax = vm.Vector3.zero();
  bool _isActionBoxEmpty = true;

  /// Scratch: the middle of the villagers going down in slow motion.
  final vm.Vector3 _spotlightPoint = vm.Vector3.zero();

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
    if (_isDisposed) return;
    if (_phase == GamePhase.loading) {
      _pendingStartLevelIndex = index;
      return;
    }
    _beginLevel(index.clamp(0, levelSpecs.length - 1), retry: false);
  }

  @override
  void restartLevel() {
    if (_isDisposed ||
        _phase == GamePhase.loading ||
        _phase == GamePhase.menu) {
      return;
    }
    // A retry skips the establishing shot.
    _beginLevel(_levelIndex, retry: true);
  }

  @override
  void showMenu() {
    if (_isDisposed || _phase == GamePhase.loading) return;
    _cancelPull();
    _isPaused = false;
    _timeScale = 1;
    _slowMotionSecondsLeft = 0;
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
    if (_isDisposed || paused == _isPaused) return;
    if (paused && !_isInLevel) return;
    _isPaused = paused;
    if (paused) _cancelPull();
    _publishHud();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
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
  bool get paused => _isPaused;
  int get levelIndex => _levelIndex;

  /// Logical size of the view returned by [buildView].
  Size get viewSize => _viewSize;

  /// Where the pouch rests (from the slingshot visual once loaded).
  vm.Vector3 get slingRest => _slingRest;

  /// The aim currently drawn (and fired on release).
  SlingAim get aim =>
      SlingAim(yawDeg: _yawDeg, pitchDeg: _pitchDeg, power: _power);

  /// The point the player is aiming at.
  vm.Vector3 get aimPoint => _aimPoint;

  /// Whether the arc drawn for the current pull passes through [aimPoint].
  AimReach get aimReach => _aimSolution.reach;

  /// True when a pull may begin.
  bool get canAim => _phase == GamePhase.aiming && !_isPaused && !_isDisposed;

  /// Where the pouch rests on screen, in logical pixels of the view (for
  /// scripted input that grabs the sling), or null when it is out of view.
  Offset? get slingScreenPosition => projectToScreen(_slingRest);

  /// Starts a pull as if the player had pressed, aimed at [aimPoint].
  /// Pointer input and scripted scenarios both go through these four.
  bool beginPull() {
    if (!canAim || _isPulling) return false;
    _isPulling = true;
    _isManualAim = false;
    _hasPlayedStretchSound = false;
    _targetPower = 0;
    _power = 0;
    return true;
  }

  /// Moves the pull; a null leaves that value. [power] alone keeps the
  /// player's kind of aim: the arc through [aimPoint] for that pull. Giving
  /// [yawDeg] or [pitchDeg] switches this pull to a hand-set heading and
  /// elevation (clamped), which is how recorded shots are replayed.
  void setAim({double? yawDeg, double? pitchDeg, double? power}) {
    if ((yawDeg != null || pitchDeg != null) && !_isManualAim) {
      _isManualAim = true;
      _yawDeg = 0;
      _targetYawDeg = 0;
      _targetPitchDeg = Tuning.defaultPitchDeg;
      _pitchDeg = (pitchDeg ?? _targetPitchDeg).clamp(
        Tuning.minPitchDeg,
        Tuning.maxPitchDeg,
      );
    }
    if (yawDeg != null) {
      _targetYawDeg = yawDeg.clamp(-Tuning.maxYawDeg, Tuning.maxYawDeg);
    }
    if (pitchDeg != null) {
      _targetPitchDeg = pitchDeg.clamp(Tuning.minPitchDeg, Tuning.maxPitchDeg);
    }
    if (power != null) _targetPower = power.clamp(0.0, 1.0);
  }

  /// Lets go. Fires what is drawn, or cancels when the pull is too short.
  /// Returns true when a rock was fired.
  bool releasePull() {
    if (!_isPulling) return false;
    if (!canAim || _power < Tuning.cancelPull) {
      _cancelPull();
      return false;
    }
    final shot = aim;
    final pouch = Sling.pouchPosition(_slingRest, shot);
    final velocity = Sling.velocity(shot);
    final rockNode = sim.rock?.node;
    _isPulling = false;
    _activePointerId = null;
    _rememberStartPositions();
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
    _isManualAim = false;
    _targetPower = 0;
    _power = 0;
    _publishHud();
    return true;
  }

  // -------------------------------------------------------------- loading

  Future<void> _load() async {
    try {
      await Scene.initializeStaticResources();
      await RapierWorld.ensureInitialized();
      if (_isDisposed) return;
      _setLoadingProgress(0.1);

      _createPhysics();
      await visuals.load(
        onProgress: (progress) => _setLoadingProgress(0.1 + 0.75 * progress),
      );
      if (_isDisposed) return;
      visuals.buildStage(scene);
      _createCamera();
      _createSim();
      _createAimVisuals();
      _setLoadingProgress(0.9);

      try {
        await audio.load();
      } catch (error, stack) {
        // Sound must never block the game.
        debugPrint('[game] audio failed to load: $error\n$stack');
      }
      if (_isDisposed) return;
      audio.setLoop(SfxLoop.ambientMeadow, volume: 0.5);
      audio.setLoop(SfxLoop.music, volume: 0.35);

      _showFirstLevelBehindMenu();
      debugPrint(
        '[game] loaded: ${levelSpecs.length} levels, '
        '${visuals.runtimeType}, ${audio.runtimeType}, '
        'physics ${physics.backendName} at ${(1 / physics.fixedTimestep).round()} Hz',
      );
      final pendingLevelIndex = _pendingStartLevelIndex;
      if (pendingLevelIndex != null) {
        _pendingStartLevelIndex = null;
        startLevel(pendingLevelIndex);
      }
    } catch (error, stack) {
      debugPrint('[game] load failed: $error\n$stack');
      // Tell the interface, so the loading screen can say so and offer a way
      // out instead of showing a bar that never moves again. Set directly:
      // _publishHud does nothing while the phase is loading.
      if (!_isDisposed && _phase == GamePhase.loading) {
        _hud.value = _hud.value.copyWith(loadError: '$error');
      }
      rethrow;
    }
  }

  void _createPhysics() {
    physics = PhysicsWorld(
      RapierWorld(gravity: vm.Vector3(0, -Tuning.gravity, 0)),
    );
    scene.root.addComponent(physics);
  }

  void _createCamera() {
    _cameraNode = Node(name: 'game_camera')
      ..addComponent(CameraComponent(projection: _lens, activateOnMount: true));
    scene.add(_cameraNode);
  }

  /// Creates the simulation and connects what it reports to the game.
  void _createSim() {
    sim =
        GameSim(
            root: scene.root,
            physics: physics,
            visuals: visuals,
            audio: audio,
          )
          ..onPhaseChanged = _onSimPhaseChanged
          ..onChanged = _publishHud
          ..onEvent = _onSimEvent
          ..onShake = director.addShake
          ..onLastVillagerDown = _onLastVillagerDown
          ..projectToScreen = projectToScreen;
    scene.root.addComponent(_SimDriver(sim));
  }

  /// Creates the slingshot, the dotted arc of the shot and the aim marker.
  void _createAimVisuals() {
    _slingshot = visuals.createSlingshot();
    scene.add(_slingshot.node);
    _slingRest.setFrom(_slingshot.restPosition);
    director.slingRest.setFrom(_slingRest);
    _trajectory = visuals.createTrajectory(scene);
    _trajectory.hide();
    _reticle = visuals.createReticle(scene);
    _reticle.hide();
  }

  /// The first level stands in the meadow behind the menu.
  void _showFirstLevelBehindMenu() {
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
  }

  void _setLoadingProgress(double value) {
    if (_phase != GamePhase.loading) return;
    _hud.value = _hud.value.copyWith(loadingProgress: value);
  }

  // --------------------------------------------------------------- phases

  bool get _isInLevel =>
      _phase != GamePhase.loading && _phase != GamePhase.menu;

  void _beginLevel(int index, {required bool retry}) {
    _cancelPull();
    _levelIndex = index;
    _isPaused = false;
    _timeScale = 1;
    _slowMotionSecondsLeft = 0;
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
      // By way of the menu mode, so that the intro starts over even when a
      // retry comes while it is still playing.
      ..setMode(CameraMode.menu)
      ..setMode(CameraMode.intro);
    if (!retry) _placeAimPoint(spec);
    _setPhase(GamePhase.intro);
    debugPrint('[game] level $index "${spec.name}" started');
  }

  void _setPhase(GamePhase phase) {
    _phase = phase;
    _publishHud();
  }

  void _publishHud() {
    if (_isDisposed || _phase == GamePhase.loading) return;
    final spec = levelSpecs[_levelIndex];
    final result = sim.result;
    final isLevelOver = _phase == GamePhase.won || _phase == GamePhase.lost;
    _publishedPull = _isPulling ? _power : 0;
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
      paused: _isPaused,
      result: isLevelOver ? result : null,
    );
  }

  void _onSimEvent(GameEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// The slow-motion beat ends with the win: from then on it runs for this
  /// long at most.
  static const double _maxSlowMotionSecondsAfterWin = 0.35;

  void _onSimPhaseChanged(SimPhase simPhase) {
    if (!_isInLevel) return;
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
        _slowMotionSecondsLeft = math.min(
          _slowMotionSecondsLeft,
          _maxSlowMotionSecondsAfterWin,
        );
        _setPhase(GamePhase.won);
        debugPrint('[game] won: ${_describeResult(sim.result)}');
      case SimPhase.lost:
        _cancelPull();
        director.setMode(CameraMode.hold);
        _setPhase(GamePhase.lost);
        debugPrint('[game] lost: ${_describeResult(sim.result)}');
      case SimPhase.idle:
      case SimPhase.settlingIn:
        break;
    }
  }

  static String _describeResult(LevelResult? result) => result == null
      ? 'no result'
      : '${result.score} points, ${result.stars} stars, '
            '${result.shotsUsed}/${result.shotsAllowed} rocks, '
            '${result.villagersDown}/${result.villagersTotal} villagers';

  void _enterAiming() {
    _isPulling = false;
    _activePointerId = null;
    _isManualAim = false;
    _power = 0;
    _targetPower = 0;
    _pendingWheelMeters = 0;
    sim.loadRock(_slingRest);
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
    _slowMotionSecondsLeft = Tuning.slowMoMaxRealSeconds;
    debugPrint('[game] last villager down: slow motion');
  }

  // ------------------------------------------------------------------ aim

  void _cancelPull() {
    final wasPulling = _isPulling;
    _isPulling = false;
    _activePointerId = null;
    _isManualAim = false;
    _targetPower = 0;
    _power = 0;
    director
      ..pull = 0
      ..pouch = null;
    if (!_sceneReady.value) return;
    _hideTrajectory();
    if (wasPulling) {
      _slingshot.release();
      sim.moveLoadedRock(_slingRest);
      _publishHud();
    }
  }

  void _hideTrajectory() {
    if (!_isTrajectoryShown) return;
    _isTrajectoryShown = false;
    _trajectory.hide();
  }

  void _hideReticle() {
    if (_isReticleShown) {
      _isReticleShown = false;
      _reticle.hide();
    }
    _hideHoverGhost();
  }

  void _hideHoverGhost() {
    if (!_isGhostShown) return;
    _isGhostShown = false;
    _reticle.showGhost(null);
  }

  bool get _pickedBlockOrVillager =>
      _aimPicker.kind == AimPickKind.block ||
      _aimPicker.kind == AimPickKind.villager;

  bool get _pickedBlockVillagerOrCliff =>
      _pickedBlockOrVillager || _aimPicker.kind == AimPickKind.cliff;

  /// Starts a level with the aim on the front of the structure: the first
  /// thing on the line from the pouch to the level's focus, or the focus.
  void _placeAimPoint(LevelSpec spec) {
    _aimPoint.setFrom(spec.focus);
    _rayDirection
      ..setFrom(spec.focus)
      ..sub(_slingRest);
    final distanceToFocus = _rayDirection.normalize();
    if (distanceToFocus > 1e-3 &&
        _aimPicker.pick(sim, _slingRest, _slingRest, _rayDirection) &&
        _pickedBlockVillagerOrCliff &&
        _aimPicker.point.distanceTo(_slingRest) < distanceToFocus) {
      _aimPoint.setFrom(_aimPicker.point);
    }
    _keepAimPointInRange();
  }

  /// How much of the way to the heading limit the aim point may go: a hair
  /// short of all of it.
  static const double _headingLimitShare = 0.999;
  static const double _aimPointMinHeight = 0.1;

  /// Keeps the aim point where the sling can turn to and the player can
  /// see it: downrange, inside the heading limits, between the ground and
  /// some way above the level.
  void _keepAimPointInRange() {
    final point = _aimPoint;
    if (_slingRest.z - point.z < Tuning.aimMinRange) {
      point.z = _slingRest.z - Tuning.aimMinRange;
    }
    final maxSideways =
        (_slingRest.z - point.z) *
        math.tan(Tuning.maxYawDeg * math.pi / 180) *
        _headingLimitShare;
    point.x = point.x.clamp(
      _slingRest.x - maxSideways,
      _slingRest.x + maxSideways,
    );
    point.y = point.y.clamp(
      _aimPointMinHeight,
      math.max(director.contentMax.y, director.focus.y) +
          Tuning.aimHeadroomAbove,
    );
  }

  /// Half the height of what the camera sees one meter in front of it, in
  /// meters.
  double get _halfViewHeightAtOneMeter =>
      math.tan(director.fovDeg * math.pi / 360);

  /// Width in meters of something at [at] that should span [share] of the
  /// view's height.
  double _worldSizeAt(vm.Vector3 at, double share) =>
      2 * at.distanceTo(director.eye) * _halfViewHeightAtOneMeter * share;

  /// What is under the view position [at], into [_aimPicker]. False when
  /// that is no place to aim at.
  bool _pickAt(Offset at) {
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (width <= 0 || height <= 0) return false;
    // From pixels of the view to the camera's frame, which runs from -1 to
    // 1 with x to the right and y up.
    final frameX = at.dx / width * 2 - 1;
    final frameY = 1 - at.dy / height * 2;
    if (!director.ray(frameX, frameY, _rayDirection)) return false;
    return _aimPicker.pick(sim, _slingRest, director.eye, _rayDirection);
  }

  // The part of the view that counts as the slingshot, in widths of its
  // fork: this far to either side of the fork's middle, and from this far
  // above its tips down.
  static const double _slingshotGrabHalfWidthInForks = 0.75;
  static const double _slingshotGrabRiseInForks = 0.12;

  /// Whether the view position [at] is on or near the slingshot: the
  /// column under its fork, one and a half forks wide, from a little above
  /// the prong tips to the bottom of the view.
  bool _isOnSlingshot(Offset at) {
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (!director.project(_slingshot.tipLeft, _framePoint)) return false;
    final leftTipX = _framePoint.x;
    final leftTipY = _framePoint.y;
    if (!director.project(_slingshot.tipRight, _framePoint)) return false;
    final rightTipX = _framePoint.x;
    final rightTipY = _framePoint.y;
    // The fork in pixels of the view: how wide it is, where its middle is
    // and where its higher tip is.
    final forkWidth = (rightTipX - leftTipX).abs() * 0.5 * width;
    final forkMiddleX = ((rightTipX + leftTipX) * 0.25 + 0.5) * width;
    final forkTopY = (0.5 - math.max(rightTipY, leftTipY) * 0.5) * height;
    return (at.dx - forkMiddleX).abs() <=
            forkWidth * _slingshotGrabHalfWidthInForks &&
        at.dy >= forkTopY - forkWidth * _slingshotGrabRiseInForks;
  }

  /// Decides what a press at [at] means. Returns true when it moved the aim
  /// point there; false when it is a grab of the sling as it is aimed (a
  /// press on the slingshot, or on nothing that can be aimed at).
  bool _aimAtPress(Offset at) {
    final hasPicked = _pickAt(at);
    if (!hasPicked) return false;
    // The camera keeps targets clear of the slingshot, but if one does show
    // through the fork, pressing it still means that target.
    if (!_pickedBlockOrVillager && _isOnSlingshot(at)) return false;
    _aimPoint.setFrom(_aimPicker.point);
    _keepAimPointInRange();
    return true;
  }

  /// Works out heading and elevation for the aim point and [power].
  void _solveAim(double power) {
    Sling.solve(_aimPoint, power, rest: _slingRest, into: _aimSolution);
  }

  /// Aims what is shown (and fired) along the arc through the aim point
  /// for the pull that is shown.
  void _solveShownAim() {
    _solveAim(_power);
    _yawDeg = _aimSolution.yawDeg;
    _pitchDeg = _aimSolution.pitchDeg;
  }

  /// How quickly the shown pull (and a hand-set heading and elevation)
  /// closes in on what the input asks for.
  static const int _aimSmoothingRate = 18;

  /// The pull at which the sling is heard to stretch.
  static const double _stretchSoundMinPower = 0.05;

  /// How far the shown pull must move before the HUD is told again.
  static const double _hudPullStep = 0.004;

  /// Once per frame: moves the aim point, eases the shown pull toward the
  /// input, and brings the sling, the dotted arc, the markers and the camera
  /// in line with it.
  void _updateAim(double dt) {
    if (!canAim) {
      if (_isPulling) _cancelPull();
      _hideReticle();
      return;
    }
    final smoothing = 1 - math.exp(-_aimSmoothingRate * dt);
    if (!_isManualAim) _nudgeAimPoint(dt);

    if (!_isPulling) {
      _showRestingReticle();
      _updateHoverGhost();
      return;
    }

    _power += (_targetPower - _power) * smoothing;
    if (_isManualAim) {
      _yawDeg += (_targetYawDeg - _yawDeg) * smoothing;
      _pitchDeg += (_targetPitchDeg - _pitchDeg) * smoothing;
    } else {
      _solveShownAim();
    }
    if (!_hasPlayedStretchSound && _power > _stretchSoundMinPower) {
      _hasPlayedStretchSound = true;
      audio.play(Sfx.slingStretch, volume: 0.8);
    }
    final shot = aim;
    final pouch = Sling.pouchPosition(_slingRest, shot);
    sim.moveLoadedRock(pouch);
    _slingshot.setPull(pouch);
    // A shorter pull than this is cancelled on release, so it shows no arc.
    final isDrawnFarEnoughToFire = _power >= Tuning.cancelPull;
    if (isDrawnFarEnoughToFire) {
      _showTrajectory(pouch, shot);
    } else {
      _hideTrajectory();
    }
    if (_isManualAim) {
      _hideReticle();
    } else {
      _showPullReticle(isDrawnFarEnoughToFire);
    }
    director
      ..aimYawDeg = _yawDeg
      ..pull = _power
      ..pouch = pouch;
    if ((_power - _publishedPull).abs() > _hudPullStep) _publishHud();
  }

  /// At rest the marker says whether a full pull could get there at all.
  void _showRestingReticle() {
    _solveAim(1);
    _showReticle(
      _aimSolution.reach == AimReach.short
          ? ReticleState.outOfReach
          : ReticleState.idle,
      0,
    );
  }

  /// The marker while pulling: whether the arc drawn for this pull passes
  /// through the aim point.
  void _showPullReticle(bool isDrawnFarEnoughToFire) {
    _showReticle(
      !isDrawnFarEnoughToFire
          ? ReticleState.idle
          : (_aimSolution.onTarget
                ? ReticleState.locked
                : ReticleState.outOfReach),
      _power,
    );
    _hideHoverGhost();
  }

  /// Draws the dotted arc of a rock let go from [pouch] with the aim [shot].
  void _showTrajectory(vm.Vector3 pouch, SlingAim shot) {
    final velocity = Sling.velocity(shot);
    // All the way: to the aim point when the arc passes through it, or
    // down to the ground when the rock falls short.
    final flightSeconds = _isManualAim
        ? Sling.timeToHeight(pouch.y, velocity.y, rockRadius)
        : _aimSolution.flightSeconds;
    final secondsPerPoint =
        math.min(flightSeconds, Tuning.previewMaxSeconds) /
        (Tuning.previewPoints - 1);
    Sling.trajectory(pouch, velocity, secondsPerPoint, _previewPoints);
    _trajectory.show(_previewPoints);
    _isTrajectoryShown = true;
  }

  void _showReticle(ReticleState state, double pull) {
    _isReticleShown = true;
    _reticle.show(
      _aimPoint,
      state,
      size: _worldSizeAt(_aimPoint, Tuning.reticleScreenFraction),
      pull: pull,
    );
  }

  /// A hover this close to the aim point (0.2 m, squared) shows no ghost.
  static const double _ghostMinDistanceSquared = 0.04;

  /// The faint marker under a hovering mouse: where a press would put the
  /// aim point. Nothing over the slingshot, or where the aim already is.
  void _updateHoverGhost() {
    final hover = _hoverPosition;
    var shouldShow = false;
    if (hover != null && _pickAt(hover)) {
      shouldShow =
          (_pickedBlockOrVillager || !_isOnSlingshot(hover)) &&
          _aimPicker.point.distanceToSquared(_aimPoint) >
              _ghostMinDistanceSquared;
    }
    if (!shouldShow) {
      _hideHoverGhost();
      return;
    }
    _isGhostShown = true;
    _reticle.showGhost(
      _aimPicker.point,
      size: _worldSizeAt(_aimPicker.point, Tuning.reticleScreenFraction),
    );
  }

  static bool _isEitherKeyHeld(LogicalKeyboardKey a, LogicalKeyboardKey b) =>
      HardwareKeyboard.instance.isLogicalKeyPressed(a) ||
      HardwareKeyboard.instance.isLogicalKeyPressed(b);

  /// The optional fine controls: held keys move the aim point at a steady
  /// speed every frame (not on the keyboard's repeat), and the wheel's
  /// notches are fed in smoothly.
  void _nudgeAimPoint(double dt) {
    final hasWheelMoved = _feedInWheelTravel(dt);
    final haveKeysMoved = keyboardShortcuts && _moveAimPointWithHeldKeys(dt);
    if (hasWheelMoved || haveKeysMoved) _keepAimPointInRange();
  }

  /// How quickly pending wheel travel is fed into the aim point.
  static const int _wheelGlideRate = 14;

  /// A remainder of wheel travel smaller than this is applied in one go.
  static const double _wheelSnapMeters = 0.004;

  /// Raises or lowers the aim point by part of the wheel travel still
  /// pending. Returns whether it moved.
  bool _feedInWheelTravel(double dt) {
    if (_pendingWheelMeters == 0) return false;
    final step = _pendingWheelMeters.abs() < _wheelSnapMeters
        ? _pendingWheelMeters
        : _pendingWheelMeters * (1 - math.exp(-_wheelGlideRate * dt));
    _pendingWheelMeters -= step;
    _aimPoint.y += step;
    return true;
  }

  /// Moves the aim point by the aim keys held down. Returns whether it
  /// moved.
  bool _moveAimPointWithHeldKeys(double dt) {
    var up = 0.0;
    var right = 0.0;
    if (_isEitherKeyHeld(LogicalKeyboardKey.keyW, LogicalKeyboardKey.arrowUp)) {
      up += 1;
    }
    if (_isEitherKeyHeld(
      LogicalKeyboardKey.keyS,
      LogicalKeyboardKey.arrowDown,
    )) {
      up -= 1;
    }
    if (_isEitherKeyHeld(
      LogicalKeyboardKey.keyD,
      LogicalKeyboardKey.arrowRight,
    )) {
      right += 1;
    }
    if (_isEitherKeyHeld(
      LogicalKeyboardKey.keyA,
      LogicalKeyboardKey.arrowLeft,
    )) {
      right -= 1;
    }
    if (up == 0 && right == 0) return false;
    final step = Tuning.aimNudgeSpeed * dt;
    _aimPoint
      ..x += right * step
      ..y += up * step;
    return true;
  }

  // ------------------------------------------------- what the camera frames

  // Where a node's position is kept in the storage of its transform (a 4x4
  // matrix stored column by column).
  static const int _matrixX = 12;
  static const int _matrixY = 13;
  static const int _matrixZ = 14;

  /// Remembers where everything stands as the rock leaves.
  void _rememberStartPositions() {
    final blocks = sim.blocks;
    if (_blockStartPositions.length != blocks.length * 3) {
      _blockStartPositions = Float32List(blocks.length * 3);
    }
    for (var i = 0; i < blocks.length; i++) {
      _storePosition(_blockStartPositions, i, blocks[i].node);
    }
    final villagers = sim.villagers;
    if (_villagerStartPositions.length != villagers.length * 3) {
      _villagerStartPositions = Float32List(villagers.length * 3);
    }
    for (var i = 0; i < villagers.length; i++) {
      _storePosition(_villagerStartPositions, i, villagers[i].node);
    }
    _hasImpact = false;
  }

  /// Writes the position of [node] into [positions] as entry [index]: x, y
  /// and z, one after the other.
  static void _storePosition(Float32List positions, int index, Node node) {
    final transform = node.localTransform.storage;
    positions[index * 3] = transform[_matrixX];
    positions[index * 3 + 1] = transform[_matrixY];
    positions[index * 3 + 2] = transform[_matrixZ];
  }

  static const double _actionMoveDistanceSquared =
      Tuning.actionMoveDistance * Tuning.actionMoveDistance;

  /// Whether the thing with [transform] is still (nearly) where entry
  /// [index] of [startPositions] says it stood when the rock left.
  static bool _isStillAtStart(
    Float32List startPositions,
    int index,
    List<double> transform,
  ) {
    final dx = transform[_matrixX] - startPositions[index * 3];
    final dy = transform[_matrixY] - startPositions[index * 3 + 1];
    final dz = transform[_matrixZ] - startPositions[index * 3 + 2];
    return dx * dx + dy * dy + dz * dz < _actionMoveDistanceSquared;
  }

  /// Where a rock leaving [from] with [velocity] first meets the level (the
  /// box around it as built) or the ground.
  vm.Vector3 _predictImpact(vm.Vector3 from, vm.Vector3 velocity) {
    const pad = 0.4;
    const stepSeconds = 0.04;
    const maxSeconds = 5;
    final min = director.contentMin;
    final max = director.contentMax;
    final at = vm.Vector3.copy(from);
    for (
      var seconds = stepSeconds;
      seconds < maxSeconds;
      seconds += stepSeconds
    ) {
      at.setValues(
        from.x + velocity.x * seconds,
        from.y +
            velocity.y * seconds -
            0.5 * Tuning.gravity * seconds * seconds,
        from.z + velocity.z * seconds,
      );
      final hasReachedGround = at.y <= rockRadius;
      if (hasReachedGround) break;
      final isInsideLevelBox =
          at.x > min.x - pad &&
          at.x < max.x + pad &&
          at.y < max.y + pad &&
          at.z > min.z - pad &&
          at.z < max.z + pad;
      if (isInsideLevelBox) break;
    }
    return at;
  }

  // How much room the action box leaves around each thing it takes in.
  static const double _blockActionPad = 0.7;
  static const double _villagerActionPad = 0.8;
  static const double _impactActionPad = 0.6;

  /// Grows the action box to take in the point with [pad] around it. The
  /// box never reaches below the ground.
  void _growActionBox(double x, double y, double z, double pad) {
    if (_isActionBoxEmpty) {
      _isActionBoxEmpty = false;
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
    _isActionBoxEmpty = true;
    _addMovedBlocksToAction();
    _addMovedVillagersToAction();
    _addImpactToAction();
    if (!_isActionBoxEmpty) {
      director.setAction(_actionMin, _actionMax);
    } else if (_phase == GamePhase.settling) {
      // Nothing was touched at all.
      director.clearAction();
    }
  }

  void _addMovedBlocksToAction() {
    final blocks = sim.blocks;
    final hasStartPositions = _blockStartPositions.length == blocks.length * 3;
    if (!hasStartPositions) return;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (!block.alive) continue;
      final transform = block.node.localTransform.storage;
      if (_isStillAtStart(_blockStartPositions, i, transform)) continue;
      final x = transform[_matrixX];
      final y = transform[_matrixY];
      final z = transform[_matrixZ];
      if (!director.inArena(x, y, z)) continue;
      _growActionBox(x, y, z, _blockActionPad);
    }
  }

  /// A villager that is no longer standing is part of the action wherever
  /// it lies; one that still stands only once it has been pushed away.
  void _addMovedVillagersToAction() {
    final villagers = sim.villagers;
    final hasStartPositions =
        _villagerStartPositions.length == villagers.length * 3;
    if (!hasStartPositions) return;
    for (var i = 0; i < villagers.length; i++) {
      final villager = villagers[i];
      if (villager.state == VillagerState.gone) continue;
      final transform = villager.node.localTransform.storage;
      if (villager.isStanding &&
          _isStillAtStart(_villagerStartPositions, i, transform)) {
        continue;
      }
      final x = transform[_matrixX];
      final y = transform[_matrixY];
      final z = transform[_matrixZ];
      if (!director.inArena(x, y, z)) continue;
      _growActionBox(x, y, z, _villagerActionPad);
    }
  }

  void _addImpactToAction() {
    final impact = _impactPoint;
    if (!_hasImpact || !director.inArena(impact.x, impact.y, impact.z)) return;
    final isMiss = _isActionBoxEmpty;
    _growActionBox(impact.x, impact.y, impact.z, _impactActionPad);
    if (isMiss) {
      // Show where the rock landed against the whole level.
      final min = director.contentMin;
      final max = director.contentMax;
      _growActionBox(min.x, min.y, min.z, 0);
      _growActionBox(max.x, max.y, max.z, 0);
    }
  }

  /// During the slow-motion beat: the middle of whoever is going down.
  void _updateSpotlight() {
    final isShotInProgress =
        _phase == GamePhase.flying || _phase == GamePhase.settling;
    if (_slowMotionSecondsLeft <= 0 || !isShotInProgress) {
      director.spotlight = null;
      return;
    }
    var knockedOutCount = 0;
    _spotlightPoint.setZero();
    for (final villager in sim.villagers) {
      if (villager.state != VillagerState.knockedOut) continue;
      final transform = villager.node.localTransform.storage;
      _spotlightPoint
        ..x += transform[_matrixX]
        ..y += transform[_matrixY]
        ..z += transform[_matrixZ];
      knockedOutCount++;
    }
    if (knockedOutCount == 0) {
      director.spotlight = null;
      return;
    }
    _spotlightPoint.scale(1 / knockedOutCount);
    director.spotlight = _spotlightPoint;
  }

  // ---------------------------------------------------------------- input

  void _pointerDown(PointerDownEvent event) {
    if (_activePointerId != null ||
        event.buttons & kSecondaryMouseButton != 0) {
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons & kPrimaryMouseButton == 0) {
      return;
    }
    if (!canAim || _isPulling) return;
    final at = event.localPosition;
    // A press on the scene puts the aim point there first; a press on the
    // slingshot grabs it as it is aimed. Either way the pull starts here.
    _aimAtPress(at);
    if (!beginPull()) return;
    _activePointerId = event.pointer;
    _pressPosition = at;
    _hasDragged = false;
    _hoverPosition = null;
    _measureSlideStep();
    _dragTo(at);
  }

  /// Fixes the sideways slide for the drag that is starting: one pixel of
  /// pointer is one pixel of aim point at its distance, along the camera's
  /// right, as the camera stands now.
  void _measureSlideStep() {
    _appliedSlidePixels = 0;
    _slideXPerPixel = 0;
    _slideZPerPixel = 0;
    final width = _viewSize.width;
    final hasViewDirectionOverGround =
        width > 0 &&
        director.ray(0, 0, _rayDirection) &&
        (_rayDirection.x != 0 || _rayDirection.z != 0);
    if (!hasViewDirectionOverGround) return;
    final toAimPoint = _aimPoint - director.eye;
    final depth = toAimPoint.dot(_rayDirection);
    final flatLength = math.sqrt(
      _rayDirection.x * _rayDirection.x + _rayDirection.z * _rayDirection.z,
    );
    final metersPerPixel =
        2 * depth * _halfViewHeightAtOneMeter * director.aspect / width;
    _slideXPerPixel = -_rayDirection.z / flatLength * metersPerPixel;
    _slideZPerPixel = _rayDirection.x / flatLength * metersPerPixel;
  }

  /// A press becomes a drag once the pointer is more than 3 pixels from
  /// where it went down (squared here).
  static const int _dragStartDistanceSquared = 9;

  /// Takes the pull and the sideways slide from the pointer at [at].
  void _dragTo(Offset at) {
    final height = _viewSize.height;
    if ((at - _pressPosition).distanceSquared > _dragStartDistanceSquared) {
      _hasDragged = true;
    }
    _targetPower = PullRule.power(_pressPosition.dy, at.dy, height);
    // Sideways only past a dead zone, so a straight pull stays on what was
    // pressed; from its edge the aim point follows the pointer.
    final deadZonePixels = height * Tuning.slideDeadFraction;
    final sidewaysPixels = at.dx - _pressPosition.dx;
    final slidePixels = sidewaysPixels.abs() <= deadZonePixels
        ? 0.0
        : sidewaysPixels - deadZonePixels * sidewaysPixels.sign;
    if (slidePixels != _appliedSlidePixels) {
      final stepPixels = slidePixels - _appliedSlidePixels;
      _appliedSlidePixels = slidePixels;
      _aimPoint
        ..x += _slideXPerPixel * stepPixels
        ..z += _slideZPerPixel * stepPixels;
      _keepAimPointInRange();
    }
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointerId || !_isPulling) return;
    _dragTo(event.localPosition);
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointerId) return;
    if (event.kind == PointerDeviceKind.mouse) {
      _hoverPosition = event.localPosition;
    }
    if (!_isPulling) {
      _activePointerId = null;
      return;
    }
    _dragTo(event.localPosition);
    if (!_hasDragged) {
      // A plain click: the aim point has moved, nothing is fired.
      _cancelPull();
      return;
    }
    // Fire what the player set, not where the smoothing has got to.
    _power = _targetPower;
    _solveShownAim();
    releasePull();
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (event.pointer == _activePointerId) _cancelPull();
  }

  void _pointerHover(PointerHoverEvent event) {
    _hoverPosition = event.localPosition;
  }

  void _pointerExit(PointerExitEvent event) {
    _hoverPosition = null;
  }

  /// What a mouse reports for one notch of its wheel.
  static const int _scrollDeltaPerNotch = 100;
  static const double _maxNotchesPerEvent = 2.0;
  static const double _maxPendingWheelMeters = 3.0;

  void _pointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !keyboardShortcuts) return;
    if (!canAim || _isManualAim) return;
    // A trackpad sends many small steps. A free-spinning wheel can send a
    // burst in one event, which is capped. Rolling away from the player
    // raises the aim point.
    final notches = (event.scrollDelta.dy / _scrollDeltaPerNotch).clamp(
      -_maxNotchesPerEvent,
      _maxNotchesPerEvent,
    );
    _pendingWheelMeters = (_pendingWheelMeters - notches * Tuning.aimWheelStep)
        .clamp(-_maxPendingWheelMeters, _maxPendingWheelMeters);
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
    if (!keyboardShortcuts || _isDisposed || event is KeyUpEvent) return false;
    final key = event.logicalKey;
    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.keyR && _isInLevel) {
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
    if (_isDisposed || !_sceneReady.value) return;
    if (_isFirstFrame) {
      _isFirstFrame = false;
      onFirstFrame?.call();
    }
    // With --frame-stats: what the simulation and the whole tick cost.
    final stopwatch = FrameStats.enabled ? (Stopwatch()..start()) : null;
    final realSeconds = _limitFrameSeconds(
      _frameSeconds(elapsed, deltaSeconds),
    );
    final dt = _isPaused ? 0.0 : realSeconds;

    _updateSlowMotion(dt);
    _updateAim(dt);

    // Stepping the scene ourselves makes the engine skip its own wall-clock
    // tick, which is what lets pause and slow motion work.
    scene.update(dt * _timeScale * devTimeScale);
    final simMicroseconds = stopwatch?.elapsedMicroseconds ?? 0;

    final isIntroOver =
        _phase == GamePhase.intro &&
        director.introDone &&
        sim.phase == SimPhase.ready;
    if (isIntroOver) _enterAiming();

    _setWhooshLevel(_followRock());

    final hasShotLanded =
        _phase == GamePhase.settling ||
        (_phase == GamePhase.flying && _hasImpact);
    if (hasShotLanded) _updateAction();
    _updateSpotlight();
    if (_viewSize.height > 0) {
      director.aspect = _viewSize.width / _viewSize.height;
    }
    director.update(dt);
    _applyCamera(dt);
    visuals.update(dt, eye: director.eye, target: director.target);
    onFrame?.call(dt);
    if (stopwatch != null) {
      FrameStats.cost('sim', simMicroseconds);
      FrameStats.cost('tick', stopwatch.elapsedMicroseconds);
    }
  }

  static const double _maxFrameSeconds = 0.1;

  /// A long hitch should not turn into a leap.
  static double _limitFrameSeconds(double seconds) => seconds > _maxFrameSeconds
      ? _maxFrameSeconds
      : (seconds < 0 ? 0.0 : seconds);

  /// How quickly the speed of time closes in on slow motion and back.
  static const int _timeScaleEaseRate = 12;

  /// Slow motion for the last knock-out, eased in and out.
  void _updateSlowMotion(double dt) {
    if (_slowMotionSecondsLeft > 0) _slowMotionSecondsLeft -= dt;
    final targetTimeScale = _slowMotionSecondsLeft > 0
        ? Tuning.slowMoScale
        : 1.0;
    _timeScale +=
        (targetTimeScale - _timeScale) *
        (1 - math.exp(-_timeScaleEaseRate * dt));
  }

  /// Tells the camera where the flying rock is, and notes where it first
  /// hits. Returns how loud its whoosh should be, 0 to 1.
  double _followRock() {
    final rock = sim.rock;
    if (_phase != GamePhase.flying || rock == null || !rock.flying) {
      director.rock = null;
      return 0.0;
    }
    director.rock = rock.node.globalTransform.getTranslation();
    if (rock.hasHit) {
      if (!_hasImpact) {
        _hasImpact = true;
        _impactPoint.setFrom(director.rock!);
      }
      director.setMode(CameraMode.hold);
      return 0.0;
    }
    // While paused the rock keeps its speed, so the whoosh would go on.
    if (_isPaused) return 0.0;
    return (rock.body.linearVelocity.length / Tuning.launchSpeedMax).clamp(
      0.0,
      1.0,
    );
  }

  /// How far the whoosh must change before the audio is told again.
  static const double _whooshLevelStep = 0.03;

  void _setWhooshLevel(double level) {
    final hasChangedEnough =
        (level - _whooshLevel).abs() > _whooshLevelStep ||
        (level == 0 && _whooshLevel != 0);
    if (!hasChangedEnough) return;
    _whooshLevel = level;
    audio.setLoop(
      SfxLoop.rockWhoosh,
      volume: level * 0.8,
      pitch: 0.8 + 0.5 * level,
    );
  }

  /// When the previous frame was shown, as the ticker counts.
  Duration? _previousElapsed;

  /// When the step between two display times and the wall clock differ by
  /// more than this, the wall clock is believed.
  static const double _maxClockDisagreementSeconds = 0.05;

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
    final previousElapsed = _previousElapsed;
    _previousElapsed = elapsed;
    if (previousElapsed == null) return wallSeconds;
    final displayStepSeconds = (elapsed - previousElapsed).inMicroseconds / 1e6;
    if (displayStepSeconds <= 0 ||
        (displayStepSeconds - wallSeconds).abs() >
            _maxClockDisagreementSeconds) {
      return wallSeconds;
    }
    return displayStepSeconds;
  }

  /// Scratch: the way the camera faces.
  final vm.Vector3 _cameraForward = vm.Vector3.zero();

  void _applyCamera(double dt) {
    _lens.fovRadiansY = director.fovDeg * math.pi / 180;
    _cameraNode.lookAtFrom(director.eye, director.target);
    _cameraNode.localTransform =
        _cameraNode.localTransform * director.shakeTransform(dt);
    _cameraForward
      ..setFrom(director.target)
      ..sub(director.eye)
      ..normalize();
    audio.setListener(director.eye, _cameraForward);
  }

  /// Maps a world point to logical pixels in the view returned by
  /// [buildView], or null when it is behind the camera or off screen.
  Offset? projectToScreen(vm.Vector3 world) {
    final width = _viewSize.width;
    final height = _viewSize.height;
    if (width <= 0 || height <= 0) return null;
    if (!director.project(world, _framePoint)) return null;
    if (_framePoint.x.abs() > 1 || _framePoint.y.abs() > 1) return null;
    return Offset(
      (_framePoint.x * 0.5 + 0.5) * width,
      (0.5 - _framePoint.y * 0.5) * height,
    );
  }

  /// Scratch: a point in the camera's frame, -1 to 1 across it (see
  /// [CameraDirector.project]).
  final vm.Vector2 _framePoint = vm.Vector2.zero();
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
