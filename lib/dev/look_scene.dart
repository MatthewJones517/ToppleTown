import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/catalog.dart';
import '../game/contract/visuals.dart';
import '../render/look.dart';
import '../render/stylized_visuals.dart';
import 'dev_args.dart';

/// Content and cameras of the look harness: the stage, a hand-placed
/// structure made of every block kind with the four villagers, a cliff with
/// a few blocks, the slingshot part-way through a pull with its aiming arc,
/// and a scripted loop that fires every effect in turn. Nothing is
/// simulated; everything is placed and timed by hand so frames repeat.
///
/// Scenarios (--scenario=NAME):
///   gameplay   behind the slingshot, looking down the field (the default)
///   beauty     three-quarter view of the structure
///   villager   close on the little people
///   slingshot  close on the slingshot, pouch and bands
///   effects    the structure from the side while the effect loop runs
///   perf       gameplay camera, a wall of blocks (--blocks=150), effects
///   kit        every model of the art kit on a grid (--view=0..5)
///
/// Switches, for comparing one change at a time:
///   --no-outlines --no-ao --no-bloom --no-vignette --no-fog --contact
///   --no-shadows --dof --fxaa --tonemap=aces|neutral|agx
///   --shadow-res=N --cascades=N --scatter=X
///   --render-scale=X   render at X times the window's resolution (to load
///                      the GPU until it, not the display, sets the rate)
///   --fx / --no-fx     force the effect loop on or off
///   --no-warmup        skip shader warm-up (to see the hitch it prevents)
///   --warm-check       warm up again in the shown scene and log what
///                      load() had left uncompiled (should be nothing)
///   --stats            log draw counts and per-pass CPU time every 2 s
///   --probe            log depth conflicts, overlaps and inverted meshes
///   --eye=x:y:z --target=x:y:z --fov=DEGREES   look from somewhere else
class LookScene {
  LookScene(this.args);

  final DevArgs args;
  final Scene scene = Scene();
  late PerspectiveCamera camera;
  late final StylizedVisuals visuals;

  vm.Vector3 _eye = vm.Vector3(0, 5.2, 10.5);
  vm.Vector3 _target = vm.Vector3(0, 2.6, -20);
  double _fovDegrees = 45;

  /// Seconds of scene time so far (real time scaled by --time-scale).
  double sceneSeconds = 0;
  bool _runsEffectLoop = false;
  bool _jigglesWall = false;
  bool _hasProbed = false;

  String get scenario => args.scenario.isEmpty ? 'gameplay' : args.scenario;

  bool get _isKitScenario => scenario == 'kit';

  // ---- Arguments -------------------------------------------------------

  bool _hasFlag(String name) => args.extra.contains('--$name');

  // The text after "--name=", or null when that argument was not given.
  String? _valueOf(String name) {
    final prefix = '--$name=';
    for (final arg in args.extra) {
      if (arg.startsWith(prefix)) return arg.substring(prefix.length);
    }
    return null;
  }

  // These are null when the argument is missing or is not a number.
  int? _intOf(String name) => int.tryParse(_valueOf(name) ?? '');
  double? _doubleOf(String name) => double.tryParse(_valueOf(name) ?? '');

  // Reads "--name=x:y:z"; null when it is missing or malformed.
  vm.Vector3? _vectorOf(String name) {
    final parts = _valueOf(name)?.split(':').map(double.tryParse).toList();
    if (parts == null || parts.length != 3 || parts.contains(null)) return null;
    return vm.Vector3(parts[0]!, parts[1]!, parts[2]!);
  }

  LookSettings _readLookSettings() {
    final settings = LookSettings()
      ..outlines = !_hasFlag('no-outlines')
      ..ambientOcclusion = !_hasFlag('no-ao')
      ..bloom = !_hasFlag('no-bloom')
      ..vignette = !_hasFlag('no-vignette')
      ..fog = !_hasFlag('no-fog')
      ..contactShadows = _hasFlag('contact')
      ..shadows = !_hasFlag('no-shadows')
      ..depthOfField = _hasFlag('dof')
      ..msaa = !_hasFlag('fxaa');
    settings.toneMapping = switch (_valueOf('tonemap')) {
      'aces' => LookToneMapping.aces,
      'neutral' => LookToneMapping.neutral,
      'agx' => LookToneMapping.agx,
      _ => settings.toneMapping,
    };
    settings.shadowResolution =
        _intOf('shadow-res') ?? settings.shadowResolution;
    settings.shadowCascades = _intOf('cascades') ?? settings.shadowCascades;
    settings.scatterDensity = _doubleOf('scatter') ?? settings.scatterDensity;
    return settings;
  }

  // ---- Loading ---------------------------------------------------------

  Future<void> load({void Function(double progress)? onProgress}) async {
    final stopwatch = Stopwatch()..start();
    await Scene.initializeStaticResources();
    // As the game does it: load() reads the kit and compiles the shaders.
    visuals = StylizedVisuals(
      settings: _readLookSettings(),
      warmUpInLoad: !_isKitScenario && !_hasFlag('no-warmup'),
    );
    await visuals.load(onProgress: onProgress);
    debugPrint('[look] visuals loaded in ${stopwatch.elapsedMilliseconds} ms');

    if (_isKitScenario) {
      _buildKitGrid();
    } else {
      _buildGameScene();
    }
    camera = PerspectiveCamera(
      position: _eye,
      target: _target,
      fovRadiansY: _fovDegrees * math.pi / 180,
    );
    debugPrint('[look] scene built at ${stopwatch.elapsedMilliseconds} ms');

    if (_hasFlag('warm-check')) {
      // What load() left uncompiled for this scene: ideally nothing.
      final warmUpStopwatch = Stopwatch()..start();
      await visuals.warmUp(scene, camera);
      debugPrint(
        '[look] second warm-up took '
        '${warmUpStopwatch.elapsedMilliseconds} ms',
      );
    }
    onProgress?.call(1);
    debugPrint(
      '[look] ready after ${stopwatch.elapsedMilliseconds} ms, '
      'scenario "$scenario"',
    );
  }

  // The stage with the slingshot, something to shoot at, and a camera on it.
  void _buildGameScene() {
    visuals.buildStage(scene);
    final renderScale = _doubleOf('render-scale');
    if (renderScale != null) scene.renderScale = renderScale;
    _buildSlingshot();
    if (scenario == 'perf') {
      _buildWall(_intOf('blocks') ?? 150);
    } else {
      _buildStructure();
    }
    _buildCliff();
    _pickCamera();
  }

  void _pickCamera() {
    switch (scenario) {
      case 'beauty':
        _eye = vm.Vector3(-8.5, 4.2, -13.5);
        _target = vm.Vector3(0.3, 2.3, -24);
        _fovDegrees = 40;
      case 'villager':
        _eye = vm.Vector3(-0.9, 3.0, -20.6);
        _target = vm.Vector3(-0.1, 2.25, -24);
        _fovDegrees = 30;
      case 'slingshot':
        _eye = vm.Vector3(3.4, 3.6, 6.4);
        _target = vm.Vector3(0.1, 2.4, 0.9);
        _fovDegrees = 40;
      case 'effects':
        _eye = vm.Vector3(7.5, 4.6, -11.5);
        _target = vm.Vector3(0.5, 2.2, -24);
        _fovDegrees = 45;
        _runsEffectLoop = true;
      case 'perf':
        _runsEffectLoop = true;
        _jigglesWall = true;
      default:
        _runsEffectLoop = true;
    }
    if (_hasFlag('fx')) _runsEffectLoop = true;
    if (_hasFlag('no-fx')) _runsEffectLoop = false;
    _eye = _vectorOf('eye') ?? _eye;
    _target = _vectorOf('target') ?? _target;
    _fovDegrees = _doubleOf('fov') ?? _fovDegrees;
  }

  // ---- Content ---------------------------------------------------------

  /// Where the structure (or the wall of the perf scenario) stands.
  static const double _structureZ = -24.0;

  /// The things the effect loop does something to, by name.
  final Map<String, Node> _namedNodes = {};
  final List<Node> _wallBlocks = [];
  late final SlingshotVisual _slingshot;
  late final TrajectoryVisual _trajectory;

  /// The path the rock would fly, one point every [_arcStepSeconds].
  final List<vm.Vector3> _arcPoints = [];
  static const double _arcStepSeconds = 0.07;
  Node? _flyingRock;

  // Adds a block at (x, y, z). Giving it a [name] lets the effect loop find
  // it later.
  Node _addBlock(
    BlockKind kind,
    double x,
    double y,
    double z, {
    double yaw = 0,
    double roll = 0,
    String? name,
  }) {
    final node = visuals.createBlock(kind);
    node.localTransform = vm.Matrix4.compose(
      vm.Vector3(x, y, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw) *
          vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), roll),
      vm.Vector3.all(1),
    );
    scene.add(node);
    if (name != null) _namedNodes[name] = node;
    return node;
  }

  // Adds a villager standing with its feet at (x, feetY, z).
  VillagerVisual _addVillager(
    VillagerKind kind,
    VillagerFace face,
    double x,
    double feetY,
    double z, {
    double yaw = 0,
    String? name,
  }) {
    final villager = visuals.createVillager(kind)..setFace(face);
    villager.node.localTransform = vm.Matrix4.compose(
      vm.Vector3(x, feetY + villagerHeight / 2, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw),
      vm.Vector3.all(1),
    );
    scene.add(villager.node);
    if (name != null) _namedNodes[name] = villager.node;
    return villager;
  }

  // A small keep built from every block kind.
  void _buildStructure() {
    const z = _structureZ;
    // Ground floor: stone pillars, glass walls, and a doorway.
    _addBlock(BlockKind.stonePillar, -3.0, 0.8, z);
    _addBlock(BlockKind.stonePillar, 3.0, 0.8, z);
    _addBlock(BlockKind.glassPanel, -2.1, 0.8, z, name: 'glass_panel');
    _addBlock(BlockKind.glassPanel, 2.1, 0.8, z);
    _addBlock(BlockKind.woodPost, -1.2, 0.8, z);
    _addBlock(BlockKind.woodPost, 1.2, 0.8, z);
    _addBlock(BlockKind.tntCrate, 0.45, 0.3, z, name: 'tnt');
    _addVillager(
      VillagerKind.farmer,
      VillagerFace.idle,
      -0.4,
      0,
      z + 0.05,
      yaw: 0.2,
      name: 'farmer',
    );
    // First floor.
    _addBlock(BlockKind.stoneSlab, -2.2, 1.75, z);
    _addBlock(BlockKind.stoneSlab, 2.2, 1.75, z);
    _addBlock(BlockKind.woodPlankLong, 0, 2.0, z);
    _addBlock(BlockKind.stoneCube, -3.0, 2.2, z);
    _addBlock(BlockKind.glassCube, -2.3, 2.2, z);
    _addVillager(
      VillagerKind.knight,
      VillagerFace.scared,
      -1.55,
      1.9,
      z + 0.05,
      yaw: -0.15,
      name: 'knight',
    );
    _addBlock(BlockKind.woodCube, 3.0, 2.2, z);
    _addBlock(BlockKind.woodPostShort, 2.4, 2.3, z);
    _addVillager(
      VillagerKind.jester,
      VillagerFace.knockedOut,
      1.6,
      1.9,
      z + 0.05,
      yaw: 0.25,
      name: 'jester',
    );
    // The tower over the doorway, with the king in it.
    _addBlock(BlockKind.woodPost, -0.8, 2.9, z);
    _addBlock(BlockKind.woodPost, 0.8, 2.9, z);
    _addVillager(
      VillagerKind.king,
      VillagerFace.idle,
      0,
      2.1,
      z + 0.05,
      name: 'king',
    );
    _addBlock(BlockKind.woodPlankLong, 0, 3.8, z);
    _addBlock(BlockKind.woodRoof, 0, 4.3, z);
    // Loose pieces in front.
    _addBlock(
      BlockKind.stoneBlock,
      -4.6,
      0.3,
      z + 0.9,
      yaw: 0.45,
      name: 'stone_block',
    );
    _addBlock(
      BlockKind.woodPlankShort,
      4.4,
      0.1,
      z + 1.1,
      yaw: -0.6,
      name: 'plank_short',
    );
    _addBlock(BlockKind.stoneCube, 5.3, 0.3, z + 0.2, yaw: 0.2);
    _addBlock(BlockKind.woodCube, -5.6, 0.3, z - 0.3, yaw: -0.3);
  }

  // The frame-rate test: a wall of [count] blocks, with the villagers on
  // top and, beside it, the things the effect loop needs.
  void _buildWall(int count) {
    // Mixed by column and row, so the wall is not striped.
    const kinds = [
      BlockKind.woodCube,
      BlockKind.stoneCube,
      BlockKind.woodCube,
      BlockKind.stoneCube,
      BlockKind.glassCube,
      BlockKind.woodCube,
      BlockKind.tntCrate,
      BlockKind.stoneCube,
    ];
    const columns = 15;
    for (var i = 0; i < count; i++) {
      final column = i % columns, row = i ~/ columns;
      final node = _addBlock(
        kinds[(column * 3 + row * 5) % kinds.length],
        (column - (columns - 1) / 2) * 0.62,
        0.3 + row * 0.6,
        _structureZ,
      );
      _wallBlocks.add(node);
    }
    final wallTopY = (count / columns).ceil() * 0.6;
    _addVillager(
      VillagerKind.farmer,
      VillagerFace.idle,
      -3.0,
      wallTopY,
      _structureZ,
      name: 'farmer',
    );
    _addVillager(
      VillagerKind.knight,
      VillagerFace.scared,
      -1.0,
      wallTopY,
      _structureZ,
      name: 'knight',
    );
    _addVillager(
      VillagerKind.jester,
      VillagerFace.knockedOut,
      1.0,
      wallTopY,
      _structureZ,
      name: 'jester',
    );
    _addVillager(
      VillagerKind.king,
      VillagerFace.idle,
      3.0,
      wallTopY,
      _structureZ,
      name: 'king',
    );
    _namedNodes['tnt'] = _addBlock(BlockKind.tntCrate, 5.6, 0.3, -23.5);
    _namedNodes['glass_panel'] = _addBlock(
      BlockKind.glassPanel,
      -5.8,
      0.8,
      -23.5,
    );
    _namedNodes['stone_block'] = _addBlock(
      BlockKind.stoneBlock,
      -7.2,
      0.3,
      -23.0,
      yaw: 0.4,
    );
    _namedNodes['plank_short'] = _addBlock(
      BlockKind.woodPlankShort,
      7.0,
      0.1,
      -23.0,
      yaw: -0.5,
    );
  }

  // A cliff to one side with a few blocks on top.
  void _buildCliff() {
    final cliff = visuals.createStatic(StaticKind.platformCliff)
      ..position = vm.Vector3(9.4, 3.5, -30);
    scene.add(cliff);
    const topY = 3.5;
    _addBlock(BlockKind.woodPost, 8.4, topY + 0.8, -30);
    _addBlock(BlockKind.woodPost, 9.6, topY + 0.8, -30);
    _addBlock(BlockKind.woodPlankShort, 9.0, topY + 1.7, -30);
    _addBlock(BlockKind.glassCube, 9.0, topY + 2.1, -30);
    _addBlock(BlockKind.stoneBlock, 10.9, topY + 0.3, -29.6, yaw: 0.3);
  }

  void _buildSlingshot() {
    _slingshot = visuals.createSlingshot();
    scene.add(_slingshot.node);
    _trajectory = visuals.createTrajectory(scene);

    // Part-way through a pull, with a rock in the pouch.
    final rest = _slingshot.restPosition;
    final pull = rest + vm.Vector3(0.22, -0.75, 1.75);
    _slingshot.setPull(pull);
    final rock = visuals.createRock(0)..position = pull;
    scene.add(rock);
    _namedNodes['loaded_rock'] = rock;

    // The arc the rock would fly: launch speed grows with the pull.
    final velocity = (rest - pull) * 12.0;
    const gravity = 9.81;
    for (var i = 0; i < 44; i++) {
      final seconds = i * _arcStepSeconds;
      final fall = vm.Vector3(0, -0.5 * gravity * seconds * seconds, 0);
      final point = pull + velocity * seconds + fall;
      // The arc ends where the rock would land.
      if (point.y < 0.05) break;
      _arcPoints.add(point);
    }
    _trajectory.show(_arcPoints);
  }

  // ---- The effect loop -------------------------------------------------

  static const double _loopSeconds = 9.0;

  /// Which run of the loop is playing, counted from 0; -1 before the first.
  int _currentLoop = -1;
  int _nextCue = 0;
  double _rockFlightSeconds = -1;

  vm.Vector3 _positionOf(String name, vm.Vector3 fallback) =>
      _namedNodes[name]?.globalTransform.getTranslation() ?? fallback;

  /// What happens in one run of the loop, in order.
  late final List<({double atSeconds, void Function() fire})> _cues = [
    (atSeconds: 0.3, fire: _launchRock),
    (
      atSeconds: 1.0,
      fire: () =>
          visuals.impact(vm.Vector3(-0.8, 3.0, -23.6), 14, BlockMaterial.wood),
    ),
    (
      atSeconds: 1.5,
      fire: () =>
          visuals.impact(vm.Vector3(-3.0, 1.2, -23.6), 18, BlockMaterial.stone),
    ),
    (
      atSeconds: 2.0,
      fire: () =>
          visuals.impact(vm.Vector3(2.1, 1.0, -23.6), 12, BlockMaterial.glass),
    ),
    (
      atSeconds: 2.4,
      fire: () => visuals.impact(vm.Vector3(4.0, 0, -21.5), 20, null),
    ),
    (atSeconds: 2.9, fire: () => _shatter('glass_panel', BlockKind.glassPanel)),
    (
      atSeconds: 3.5,
      fire: () => _shatter('plank_short', BlockKind.woodPlankShort),
    ),
    (atSeconds: 4.1, fire: () => _shatter('stone_block', BlockKind.stoneBlock)),
    (
      atSeconds: 4.8,
      fire: () {
        final position = _positionOf(
          'jester',
          vm.Vector3(1.6, 2.35, _structureZ),
        );
        _namedNodes['jester']?.visible = false;
        visuals.villagerPoof(position);
      },
    ),
    (
      atSeconds: 5.6,
      fire: () {
        final position = _positionOf('tnt', vm.Vector3(0.45, 0.3, _structureZ));
        _namedNodes['tnt']?.visible = false;
        visuals.explosion(position, 3.0);
      },
    ),
    (
      atSeconds: 6.6,
      fire: () => visuals.celebrate(vm.Vector3(0, 2.2, _structureZ)),
    ),
  ];

  // A rock flies the arc (moved by hand along it, not simulated).
  void _launchRock() {
    final rock = visuals.createRock(1)..position = _arcPoints.first;
    scene.add(rock);
    visuals.rockLaunched(rock);
    _namedNodes['loaded_rock']?.visible = false;
    _slingshot.release();
    _flyingRock = rock;
    _rockFlightSeconds = 0;
  }

  void _shatter(String name, BlockKind kind) {
    final node = _namedNodes[name];
    if (node == null) return;
    node.visible = false;
    visuals.blockShattered(kind, node.globalTransform);
  }

  void _runEffectLoop(double dt) {
    final loop = (sceneSeconds / _loopSeconds).floor();
    final secondsIntoLoop = sceneSeconds - loop * _loopSeconds;
    if (loop != _currentLoop) {
      _currentLoop = loop;
      _restartLoop();
    }
    while (_nextCue < _cues.length &&
        secondsIntoLoop >= _cues[_nextCue].atSeconds) {
      _cues[_nextCue].fire();
      _nextCue++;
    }
    _moveFlyingRock(dt);
  }

  // Puts back everything the last run hid and pulls the sling again.
  void _restartLoop() {
    _nextCue = 0;
    for (final node in _namedNodes.values) {
      node.visible = true;
    }
    _slingshot.setPull(_arcPoints.first);
  }

  void _moveFlyingRock(double dt) {
    final rock = _flyingRock;
    if (rock == null) return;
    _rockFlightSeconds += dt;
    // How far along the arc the rock is, counted in arc points.
    final arcPosition = _rockFlightSeconds / _arcStepSeconds;
    final segment = arcPosition.floor();
    final hasLanded = segment >= _arcPoints.length - 1;
    if (hasLanded) {
      visuals.impact(_arcPoints.last, 20, null);
      scene.remove(rock);
      _flyingRock = null;
    } else {
      final from = _arcPoints[segment];
      final to = _arcPoints[segment + 1];
      rock.position = from + (to - from) * (arcPosition - segment);
    }
  }

  // ---- Per frame -------------------------------------------------------

  void onFirstFrame() {}

  /// A frame longer than this is reported as slow.
  static const double _slowFrameSeconds = 0.025;
  double _slowestFrameSeconds = 0;
  double _slowFrameWindowSeconds = 0;

  void tick(double dt) {
    final step = dt * args.timeScale;
    sceneSeconds += step;
    _updateStopwatch.start();
    _updateFrameCount++;
    if (!_isKitScenario) {
      if (_runsEffectLoop) _runEffectLoop(step);
      if (_jigglesWall) _jiggleWall();
      visuals.update(dt, eye: _eye, target: _target);
    }
    scene.update(step);
    _updateStopwatch.stop();

    _reportSlowFrames(dt);

    if (_hasFlag('stats')) _logStats(dt);

    if (_hasFlag('probe') && !_hasProbed && sceneSeconds > 1.2) {
      _hasProbed = true;
      _probe();
    }
  }

  // Keeps every block's transform changing, as it would under physics.
  void _jiggleWall() {
    final wobble = math.sin(sceneSeconds * 5) * 0.004;
    for (var i = 0; i < _wallBlocks.length; i++) {
      final node = _wallBlocks[i];
      final position = node.position;
      node.position = vm.Vector3(
        position.x,
        position.y,
        _structureZ + (i.isEven ? wobble : -wobble),
      );
    }
  }

  // Reports hitches: the slowest frame of each second, when it is slow.
  void _reportSlowFrames(double dt) {
    if (dt > _slowestFrameSeconds) _slowestFrameSeconds = dt;
    _slowFrameWindowSeconds += dt;
    final isSecondOver = _slowFrameWindowSeconds >= 1.0;
    if (!isSecondOver) return;
    if (_slowestFrameSeconds > _slowFrameSeconds) {
      debugPrint(
        '[look] slow frame: '
        '${(_slowestFrameSeconds * 1000).toStringAsFixed(1)} ms '
        'in the second ending t=${sceneSeconds.toStringAsFixed(1)}',
      );
    }
    _slowestFrameSeconds = 0;
    _slowFrameWindowSeconds = 0;
  }

  double _statsWindowSeconds = 0;

  /// Times the scene update, summed over [_updateFrameCount] frames.
  final Stopwatch _updateStopwatch = Stopwatch();
  int _updateFrameCount = 0;

  // Every two seconds: what an average frame of the last 120 cost and drew,
  // pass by pass.
  void _logStats(double dt) {
    _statsWindowSeconds += dt;
    if (_statsWindowSeconds < 2.0) return;
    _statsWindowSeconds = 0;
    final history = scene.renderStats.history;
    if (history.isEmpty) return;

    // Totals over every frame in the history; times in microseconds.
    var cpuMicros = 0, gpuMicros = 0;
    var draws = 0, instances = 0, vertices = 0;
    final passCpuMicros = <String, int>{};
    final passDraws = <String, int>{};
    for (final frame in history) {
      cpuMicros += frame.cpuMicros;
      draws += frame.counters.draws;
      instances += frame.counters.instances;
      vertices += frame.counters.vertices;
      for (final view in frame.views) {
        for (final pass in view.passes) {
          passCpuMicros[pass.name] =
              (passCpuMicros[pass.name] ?? 0) + pass.cpuMicros;
          gpuMicros += pass.gpuMicros ?? 0;
          passDraws[pass.name] =
              (passDraws[pass.name] ?? 0) + pass.counters.draws;
        }
      }
    }

    final frameCount = history.length;
    // A total of microseconds as milliseconds per frame.
    String averageMs(int totalMicros) =>
        (totalMicros / frameCount / 1000).toStringAsFixed(2);
    final gpuText = gpuMicros == 0
        ? 'no gpu timing'
        : '${averageMs(gpuMicros)} ms gpu';
    final updateMs =
        (_updateStopwatch.elapsedMicroseconds /
                math.max(_updateFrameCount, 1) /
                1000)
            .toStringAsFixed(2);
    final passesSlowestFirst = passCpuMicros.keys.toList()
      ..sort((a, b) => passCpuMicros[b]!.compareTo(passCpuMicros[a]!));
    final passTexts = [
      for (final pass in passesSlowestFirst.take(9))
        '$pass ${averageMs(passCpuMicros[pass]!)}ms'
            '/${passDraws[pass]! ~/ frameCount}',
    ];
    debugPrint(
      '[stats] render ${averageMs(cpuMicros)} ms cpu, $gpuText, '
      '${draws ~/ frameCount} draws, ${instances ~/ frameCount} instances, '
      '${vertices ~/ frameCount} vertices; '
      'update $updateMs ms; '
      '${passTexts.join(', ')}',
    );
    _updateStopwatch.reset();
    _updateFrameCount = 0;
  }

  Future<void> _probe() async {
    final report = await scene.probeDepthConflicts(camera: camera);
    debugPrint(
      '[probe] depth conflicts from the "$scenario" camera: '
      '${report.conflicts.length}',
    );
    if (report.conflicts.isNotEmpty) debugPrint('[probe] ${report.describe()}');
    final overlaps = scene.findCoplanarOverlaps();
    debugPrint('[probe] coplanar overlaps: ${overlaps.length}');
    for (final overlap in overlaps.take(12)) {
      debugPrint('[probe]   ${overlap.describe()}');
    }
    final inverted = scene.findInvertedMeshes();
    debugPrint('[probe] inverted meshes: ${inverted.length}');
    for (final item in inverted.take(12)) {
      debugPrint('[probe]   $item');
    }
  }

  // ---- The kit grid ----------------------------------------------------

  // Every model of the kit, in rows on a plain floor.
  void _buildKitGrid() {
    applyLook(scene, visuals.settings);
    final kit = visuals.kit;
    scene.add(
      Node(
        name: 'floor',
        mesh: Mesh(
          PlaneGeometry(width: 200, depth: 200),
          PhysicallyBasedMaterial()
            ..baseColorFactor = vm.Vector4(0.25, 0.45, 0.15, 1)
            ..metallicFactor = 0
            ..roughnessFactor = 1,
        ),
      ),
    );

    const rowStartX = -14.0;
    const rowEndX = 16;
    // Anything wider (hills, mountains) is left out.
    const widestModelShown = 15;
    const gapBetweenModels = 0.6;
    const gapBetweenRows = 1.0;
    final ids = kit.ids.toList()..sort();
    var x = rowStartX;
    var z = 0.0;
    var rowDepth = 0.0;
    for (final id in ids) {
      final node = kit.instance(id)!;
      final bounds = node.combinedLocalBounds;
      final width = bounds == null ? 1.0 : bounds.max.x - bounds.min.x;
      final depth = bounds == null ? 1.0 : bounds.max.z - bounds.min.z;
      final lowestY = bounds == null ? 0.0 : bounds.min.y;
      if (width > widestModelShown) continue;
      final isRowFull = x + width > rowEndX;
      if (isRowFull) {
        // The next row goes behind this one.
        x = rowStartX;
        z -= rowDepth + gapBetweenRows;
        rowDepth = 0;
      }
      // Standing on the floor, its left edge at x.
      node.position = vm.Vector3(x + width / 2, -lowestY, z);
      scene.add(node);
      x += width + gapBetweenModels;
      if (depth > rowDepth) rowDepth = depth;
    }
    _pickKitCamera();
  }

  // --view=N picks one of these cameras, each an eye and what it looks at.
  void _pickKitCamera() {
    final views = [
      (vm.Vector3(0, 9, 14), vm.Vector3(0, 0, -6)),
      (vm.Vector3(-8, 3, 5), vm.Vector3(-8, 0.5, 0)),
      (vm.Vector3(4, 3, 5), vm.Vector3(4, 0.5, 0)),
      (vm.Vector3(-8, 4, 1), vm.Vector3(-8, 0.5, -5)),
      (vm.Vector3(4, 4, 1), vm.Vector3(4, 0.5, -5)),
      (vm.Vector3(0, 8, -2), vm.Vector3(0, 2, -14)),
    ];
    final view = _intOf('view') ?? 0;
    final (eye, target) = views[view.clamp(0, views.length - 1)];
    _eye = eye;
    _target = target;
  }
}
