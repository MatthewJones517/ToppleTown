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
///   --warm-slice=MS    warm-up work per slice; 0 compiles in one go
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

  double time = 0;
  bool _fxLoop = false;
  bool _jiggle = false;
  bool _probed = false;

  String get scenario => args.scenario.isEmpty ? 'gameplay' : args.scenario;

  // ---- Arguments -------------------------------------------------------

  bool _flag(String name) => args.extra.contains('--$name');

  String? _value(String name) {
    for (final arg in args.extra) {
      if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
    }
    return null;
  }

  vm.Vector3? _vector(String name) {
    final parts = _value(name)?.split(':').map(double.tryParse).toList();
    if (parts == null || parts.length != 3 || parts.contains(null)) return null;
    return vm.Vector3(parts[0]!, parts[1]!, parts[2]!);
  }

  LookSettings _settings() {
    final s = LookSettings()
      ..outlines = !_flag('no-outlines')
      ..ambientOcclusion = !_flag('no-ao')
      ..bloom = !_flag('no-bloom')
      ..vignette = !_flag('no-vignette')
      ..fog = !_flag('no-fog')
      ..contactShadows = _flag('contact')
      ..shadows = !_flag('no-shadows')
      ..depthOfField = _flag('dof')
      ..msaa = !_flag('fxaa');
    s.toneMapping = switch (_value('tonemap')) {
      'aces' => LookToneMapping.aces,
      'neutral' => LookToneMapping.neutral,
      'agx' => LookToneMapping.agx,
      _ => s.toneMapping,
    };
    s.shadowResolution = int.tryParse(_value('shadow-res') ?? '') ?? s.shadowResolution;
    s.shadowCascades = int.tryParse(_value('cascades') ?? '') ?? s.shadowCascades;
    s.scatterDensity = double.tryParse(_value('scatter') ?? '') ?? s.scatterDensity;
    return s;
  }

  // ---- Loading ---------------------------------------------------------

  Future<void> load({void Function(double progress)? onProgress}) async {
    final watch = Stopwatch()..start();
    await Scene.initializeStaticResources();
    visuals = StylizedVisuals(settings: _settings());
    await visuals.load(onProgress: (p) => onProgress?.call(p * 0.6));
    debugPrint('[look] models and materials loaded in ${watch.elapsedMilliseconds} ms');

    if (scenario == 'kit') {
      _buildKitGrid();
    } else {
      visuals.buildStage(scene);
      final renderScale = double.tryParse(_value('render-scale') ?? '');
      if (renderScale != null) scene.renderScale = renderScale;
      _buildSlingshot();
      if (scenario == 'perf') {
        _buildWall(int.tryParse(_value('blocks') ?? '') ?? 150);
      } else {
        _buildStructure();
      }
      _buildCliff();
      _pickCamera();
    }
    camera = PerspectiveCamera(
      position: _eye,
      target: _target,
      fovRadiansY: _fovDegrees * math.pi / 180,
    );
    debugPrint('[look] scene built at ${watch.elapsedMilliseconds} ms');

    if (scenario != 'kit' && !_flag('no-warmup')) {
      final warm = Stopwatch()..start();
      await visuals.warmUp(
        scene,
        camera,
        onProgress: (p) => onProgress?.call(0.6 + p * 0.4),
        sliceBudget: switch (int.tryParse(_value('warm-slice') ?? '')) {
          null => const Duration(milliseconds: 8),
          0 => null,
          final ms => Duration(milliseconds: ms),
        },
      );
      debugPrint('[look] warm-up took ${warm.elapsedMilliseconds} ms');
    }
    onProgress?.call(1);
    debugPrint('[look] ready after ${watch.elapsedMilliseconds} ms, scenario "$scenario"');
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
        _fxLoop = true;
      case 'perf':
        _fxLoop = true;
        _jiggle = true;
      default:
        _fxLoop = true;
    }
    if (_flag('fx')) _fxLoop = true;
    if (_flag('no-fx')) _fxLoop = false;
    _eye = _vector('eye') ?? _eye;
    _target = _vector('target') ?? _target;
    _fovDegrees = double.tryParse(_value('fov') ?? '') ?? _fovDegrees;
  }

  // ---- Content ---------------------------------------------------------

  final Map<String, Node> _named = {};
  final List<Node> _wall = [];
  late final SlingshotVisual _slingshot;
  late final TrajectoryVisual _trajectory;
  final List<vm.Vector3> _arc = [];
  Node? _flyingRock;

  Node _block(BlockKind kind, double x, double y, double z, {double yaw = 0, double roll = 0, String? name}) {
    final node = visuals.createBlock(kind);
    node.localTransform = vm.Matrix4.compose(
      vm.Vector3(x, y, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw) *
          vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), roll),
      vm.Vector3.all(1),
    );
    scene.add(node);
    if (name != null) _named[name] = node;
    return node;
  }

  VillagerVisual _villager(VillagerKind kind, VillagerFace face, double x, double feetY, double z, {double yaw = 0, String? name}) {
    final villager = visuals.createVillager(kind)..setFace(face);
    villager.node.localTransform = vm.Matrix4.compose(
      vm.Vector3(x, feetY + villagerHeight / 2, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw),
      vm.Vector3.all(1),
    );
    scene.add(villager.node);
    if (name != null) _named[name] = villager.node;
    return villager;
  }

  // A small keep built from every block kind, centered on z = -24.
  void _buildStructure() {
    const z = -24.0;
    // Ground floor: stone pillars, glass walls, and a doorway.
    _block(BlockKind.stonePillar, -3.0, 0.8, z);
    _block(BlockKind.stonePillar, 3.0, 0.8, z);
    _block(BlockKind.glassPanel, -2.1, 0.8, z, name: 'glass_panel');
    _block(BlockKind.glassPanel, 2.1, 0.8, z);
    _block(BlockKind.woodPost, -1.2, 0.8, z);
    _block(BlockKind.woodPost, 1.2, 0.8, z);
    _block(BlockKind.tntCrate, 0.45, 0.3, z, name: 'tnt');
    _villager(VillagerKind.farmer, VillagerFace.idle, -0.4, 0, z + 0.05, yaw: 0.2, name: 'farmer');
    // First floor.
    _block(BlockKind.stoneSlab, -2.2, 1.75, z);
    _block(BlockKind.stoneSlab, 2.2, 1.75, z);
    _block(BlockKind.woodPlankLong, 0, 2.0, z);
    _block(BlockKind.stoneCube, -3.0, 2.2, z);
    _block(BlockKind.glassCube, -2.3, 2.2, z);
    _villager(VillagerKind.knight, VillagerFace.scared, -1.55, 1.9, z + 0.05, yaw: -0.15, name: 'knight');
    _block(BlockKind.woodCube, 3.0, 2.2, z);
    _block(BlockKind.woodPostShort, 2.4, 2.3, z);
    _villager(VillagerKind.jester, VillagerFace.ko, 1.6, 1.9, z + 0.05, yaw: 0.25, name: 'jester');
    // The tower over the doorway, with the king in it.
    _block(BlockKind.woodPost, -0.8, 2.9, z);
    _block(BlockKind.woodPost, 0.8, 2.9, z);
    _villager(VillagerKind.king, VillagerFace.idle, 0, 2.1, z + 0.05, name: 'king');
    _block(BlockKind.woodPlankLong, 0, 3.8, z);
    _block(BlockKind.woodRoof, 0, 4.3, z);
    // Loose pieces in front.
    _block(BlockKind.stoneBlock, -4.6, 0.3, z + 0.9, yaw: 0.45, name: 'stone_block');
    _block(BlockKind.woodPlankShort, 4.4, 0.1, z + 1.1, yaw: -0.6, name: 'plank_short');
    _block(BlockKind.stoneCube, 5.3, 0.3, z + 0.2, yaw: 0.2);
    _block(BlockKind.woodCube, -5.6, 0.3, z - 0.3, yaw: -0.3);
  }

  // The frame-rate test: a wall of [count] blocks.
  void _buildWall(int count) {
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
      final c = i % columns, r = i ~/ columns;
      final node = _block(
        kinds[(c * 3 + r * 5) % kinds.length],
        (c - (columns - 1) / 2) * 0.62,
        0.3 + r * 0.6,
        -24,
      );
      _wall.add(node);
    }
    final top = (count / columns).ceil() * 0.6;
    _villager(VillagerKind.farmer, VillagerFace.idle, -3.0, top, -24, name: 'farmer');
    _villager(VillagerKind.knight, VillagerFace.scared, -1.0, top, -24, name: 'knight');
    _villager(VillagerKind.jester, VillagerFace.ko, 1.0, top, -24, name: 'jester');
    _villager(VillagerKind.king, VillagerFace.idle, 3.0, top, -24, name: 'king');
    _named['tnt'] = _block(BlockKind.tntCrate, 5.6, 0.3, -23.5);
    _named['glass_panel'] = _block(BlockKind.glassPanel, -5.8, 0.8, -23.5);
    _named['stone_block'] = _block(BlockKind.stoneBlock, -7.2, 0.3, -23.0, yaw: 0.4);
    _named['plank_short'] = _block(BlockKind.woodPlankShort, 7.0, 0.1, -23.0, yaw: -0.5);
  }

  void _buildCliff() {
    final cliff = visuals.createStatic(StaticKind.platformCliff)
      ..position = vm.Vector3(9.4, 3.5, -30);
    scene.add(cliff);
    const y = 3.5;
    _block(BlockKind.woodPost, 8.4, y + 0.8, -30);
    _block(BlockKind.woodPost, 9.6, y + 0.8, -30);
    _block(BlockKind.woodPlankShort, 9.0, y + 1.7, -30);
    _block(BlockKind.glassCube, 9.0, y + 2.1, -30);
    _block(BlockKind.stoneBlock, 10.9, y + 0.3, -29.6, yaw: 0.3);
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
    _named['loaded_rock'] = rock;

    // The arc the rock would fly: launch speed grows with the pull.
    final velocity = (rest - pull) * 12.0;
    const g = 9.81;
    const dt = 0.07;
    for (var i = 0; i < 44; i++) {
      final t = i * dt;
      final p = pull + velocity * t + vm.Vector3(0, -0.5 * g * t * t, 0);
      if (p.y < 0.05) break;
      _arc.add(p);
    }
    _trajectory.show(_arc);
  }

  // ---- The effect loop -------------------------------------------------

  static const double _loopLength = 9.0;
  int _loopIndex = -1;
  int _nextCue = 0;
  double _rockTime = -1;

  vm.Vector3 _positionOf(String name, vm.Vector3 fallback) =>
      _named[name]?.globalTransform.getTranslation() ?? fallback;

  late final List<(double, void Function())> _cues = [
    (0.3, () {
      // A rock flies the arc (moved by hand along it, not simulated).
      final rock = visuals.createRock(1)..position = _arc.first;
      scene.add(rock);
      visuals.rockLaunched(rock);
      _named['loaded_rock']?.visible = false;
      _slingshot.release();
      _flyingRock = rock;
      _rockTime = 0;
    }),
    (1.0, () => visuals.impact(vm.Vector3(-0.8, 3.0, -23.6), 14, BlockMaterial.wood)),
    (1.5, () => visuals.impact(vm.Vector3(-3.0, 1.2, -23.6), 18, BlockMaterial.stone)),
    (2.0, () => visuals.impact(vm.Vector3(2.1, 1.0, -23.6), 12, BlockMaterial.glass)),
    (2.4, () => visuals.impact(vm.Vector3(4.0, 0, -21.5), 20, null)),
    (2.9, () => _shatter('glass_panel', BlockKind.glassPanel)),
    (3.5, () => _shatter('plank_short', BlockKind.woodPlankShort)),
    (4.1, () => _shatter('stone_block', BlockKind.stoneBlock)),
    (4.8, () {
      final at = _positionOf('jester', vm.Vector3(1.6, 2.35, -24));
      _named['jester']?.visible = false;
      visuals.villagerPoof(at);
    }),
    (5.6, () {
      final at = _positionOf('tnt', vm.Vector3(0.45, 0.3, -24));
      _named['tnt']?.visible = false;
      visuals.explosion(at, 3.0);
    }),
    (6.6, () => visuals.celebrate(vm.Vector3(0, 2.2, -24))),
  ];

  void _shatter(String name, BlockKind kind) {
    final node = _named[name];
    if (node == null) return;
    node.visible = false;
    visuals.blockShattered(kind, node.globalTransform);
  }

  void _runLoop(double dt) {
    final index = (time / _loopLength).floor();
    final local = time - index * _loopLength;
    if (index != _loopIndex) {
      _loopIndex = index;
      _nextCue = 0;
      for (final node in _named.values) {
        node.visible = true;
      }
      _slingshot.setPull(_arc.first);
    }
    while (_nextCue < _cues.length && local >= _cues[_nextCue].$1) {
      _cues[_nextCue].$2();
      _nextCue++;
    }
    final rock = _flyingRock;
    if (rock != null) {
      _rockTime += dt;
      final f = _rockTime / 0.07;
      final k = f.floor();
      if (k >= _arc.length - 1) {
        visuals.impact(_arc.last, 20, null);
        scene.remove(rock);
        _flyingRock = null;
      } else {
        rock.position = _arc[k] + (_arc[k + 1] - _arc[k]) * (f - k);
      }
    }
  }

  // ---- Per frame -------------------------------------------------------

  void onFirstFrame() {}

  double _worstFrame = 0;
  double _worstWindow = 0;

  void tick(double dt) {
    final step = dt * args.timeScale;
    time += step;
    _updateWatch.start();
    _updateFrames++;
    if (scenario != 'kit') {
      if (_fxLoop) _runLoop(step);
      if (_jiggle) {
        // Keep every block's transform changing, as it would under physics.
        final wobble = math.sin(time * 5) * 0.004;
        for (var i = 0; i < _wall.length; i++) {
          final node = _wall[i];
          final p = node.position;
          node.position = vm.Vector3(p.x, p.y, -24 + (i.isEven ? wobble : -wobble));
        }
      }
      visuals.update(dt, eye: _eye, target: _target);
    }
    scene.update(step);
    _updateWatch.stop();

    // Report hitches: the slowest frame of each second, when it is slow.
    if (dt > _worstFrame) _worstFrame = dt;
    _worstWindow += dt;
    if (_worstWindow >= 1.0) {
      if (_worstFrame > 0.025) {
        debugPrint('[look] slow frame: ${(_worstFrame * 1000).toStringAsFixed(1)} ms in the second ending t=${time.toStringAsFixed(1)}');
      }
      _worstFrame = 0;
      _worstWindow = 0;
    }

    if (_flag('stats')) _logStats(dt);

    if (_flag('probe') && !_probed && time > 1.2) {
      _probed = true;
      _probe();
    }
  }

  double _statsWindow = 0;
  final Stopwatch _updateWatch = Stopwatch();
  int _updateFrames = 0;

  // Every two seconds: what an average frame of the last 120 cost and drew,
  // pass by pass.
  void _logStats(double dt) {
    _statsWindow += dt;
    if (_statsWindow < 2.0) return;
    _statsWindow = 0;
    final history = scene.renderStats.history;
    if (history.isEmpty) return;
    var cpu = 0, draws = 0, instances = 0, vertices = 0, gpu = 0;
    final passCpu = <String, int>{};
    final passDraws = <String, int>{};
    for (final frame in history) {
      cpu += frame.cpuMicros;
      draws += frame.counters.draws;
      instances += frame.counters.instances;
      vertices += frame.counters.vertices;
      for (final view in frame.views) {
        for (final pass in view.passes) {
          passCpu[pass.name] = (passCpu[pass.name] ?? 0) + pass.cpuMicros;
          gpu += pass.gpuMicros ?? 0;
          passDraws[pass.name] = (passDraws[pass.name] ?? 0) + pass.counters.draws;
        }
      }
    }
    final n = history.length;
    final passes = passCpu.keys.toList()
      ..sort((a, b) => passCpu[b]!.compareTo(passCpu[a]!));
    debugPrint(
      '[stats] render ${(cpu / n / 1000).toStringAsFixed(2)} ms cpu, '
      '${gpu == 0 ? 'no gpu timing' : '${(gpu / n / 1000).toStringAsFixed(2)} ms gpu'}, '
      '${draws ~/ n} draws, ${instances ~/ n} instances, ${vertices ~/ n} vertices; '
      'update ${(_updateWatch.elapsedMicroseconds / math.max(_updateFrames, 1) / 1000).toStringAsFixed(2)} ms; '
      '${[for (final p in passes.take(9)) '$p ${(passCpu[p]! / n / 1000).toStringAsFixed(2)}ms/${passDraws[p]! ~/ n}'].join(', ')}',
    );
    _updateWatch.reset();
    _updateFrames = 0;
  }

  Future<void> _probe() async {
    final report = await scene.probeDepthConflicts(camera: camera);
    debugPrint('[probe] depth conflicts from the "$scenario" camera: ${report.conflicts.length}');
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
    final ids = kit.ids.toList()..sort();
    var x = -14.0;
    var z = 0.0;
    var rowDepth = 0.0;
    for (final id in ids) {
      final node = kit.instance(id)!;
      final bounds = node.combinedLocalBounds;
      final width = bounds == null ? 1.0 : bounds.max.x - bounds.min.x;
      final depth = bounds == null ? 1.0 : bounds.max.z - bounds.min.z;
      final minY = bounds == null ? 0.0 : bounds.min.y;
      if (width > 15) continue;
      if (x + width > 16) {
        x = -14.0;
        z -= rowDepth + 1.0;
        rowDepth = 0;
      }
      node.position = vm.Vector3(x + width / 2, -minY, z);
      scene.add(node);
      x += width + 0.6;
      if (depth > rowDepth) rowDepth = depth;
    }
    final view = int.tryParse(_value('view') ?? '') ?? 0;
    final views = [
      (vm.Vector3(0, 9, 14), vm.Vector3(0, 0, -6)),
      (vm.Vector3(-8, 3, 5), vm.Vector3(-8, 0.5, 0)),
      (vm.Vector3(4, 3, 5), vm.Vector3(4, 0.5, 0)),
      (vm.Vector3(-8, 4, 1), vm.Vector3(-8, 0.5, -5)),
      (vm.Vector3(4, 4, 1), vm.Vector3(4, 0.5, -5)),
      (vm.Vector3(0, 8, -2), vm.Vector3(0, 2, -14)),
    ];
    final (eye, target) = views[view.clamp(0, views.length - 1)];
    _eye = eye;
    _target = target;
  }
}
