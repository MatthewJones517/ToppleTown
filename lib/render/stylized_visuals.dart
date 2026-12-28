import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/catalog.dart';
import '../game/contract/visuals.dart';
import 'effects.dart';
import 'kit_library.dart';
import 'look.dart';
import 'reticle_visual.dart';
import 'slingshot_visual.dart';
import 'stage.dart';
import 'toon_materials.dart';
import 'trajectory_visual.dart';
import 'villager_visual.dart';

/// The game's look: a sunny storybook toy world, toon shaded.
///
/// Use, in this order (exactly the [GameVisuals] contract):
///
///   final visuals = StylizedVisuals();
///   await Scene.initializeStaticResources();
///   await visuals.load(onProgress: ...);       // models, materials, shaders
///   visuals.buildStage(scene);                 // sky, light, land, scenery
///   ... create blocks, villagers, the slingshot ...
///   visuals.update(dt, eye: ..., target: ...);  // once per frame
///   visuals.dispose();
///
/// [load] is the slow step, a few seconds, nearly all of it compiling
/// shaders: it draws one of everything the game can show into a scene nobody
/// sees, so that neither the first frame nor the first shot, shatter or
/// explosion stalls. Its progress callback covers that work too.
class StylizedVisuals implements GameVisuals {
  StylizedVisuals({LookSettings? settings, this.warmUpInLoad = true})
    : settings = settings ?? LookSettings();

  /// The switches of the look. Change them before [load].
  final LookSettings settings;

  /// Whether [load] also compiles the shaders. Without it loading takes a
  /// fraction of a second, and the first frame and each first-time effect
  /// freeze instead, unless the caller awaits [warmUp] itself.
  final bool warmUpInLoad;

  final ToonMaterials _materials = ToonMaterials();
  late final KitLibrary kit = KitLibrary(_materials)
    ..outlines = settings.outlines;
  final StageMaterials _stageMaterials = StageMaterials();
  final EffectMaterials _effectMaterials = EffectMaterials();

  late final FmatMaterial _bandMaterial;
  late final FmatMaterial _trajectoryDotMaterial;
  late final FmatMaterial _reticleMaterial;
  late final FmatMaterial _reticleShadeMaterial;
  late final FmatMaterial _reticleGhostMaterial;

  // What stands in for a model that failed to load.
  late final Map<BlockMaterial, Material> _fallbackBlockMaterials;
  late final FmatMaterial _fallbackGenericMaterial;
  late final FmatMaterial _fallbackRockMaterial;

  Stage? _stage;
  Effects? _effects;
  StylizedTrajectory? _trajectory;
  StylizedReticle? _reticle;
  Scene? _scene;
  bool _isLoaded = false;
  int _villagersMade = 0;

  /// Each villager's animation clock starts this many seconds after the
  /// one made before it. The number is the golden angle, a step whose
  /// multiples spread out evenly without ever lining up.
  static const double _villagerClockStagger = 2.399963;

  /// How far a model's size or center may be from its catalog entry, in
  /// meters, before [load] warns about it.
  static const double _catalogTolerance = 0.03;

  @override
  Future<void> load({void Function(double progress)? onProgress}) async {
    if (_isLoaded) {
      onProgress?.call(1);
      return;
    }
    // Reading files is quick; most of the bar is left for the shaders.
    final filesShare = warmUpInLoad ? 0.25 : 1.0;
    void reportFiles(double progress) =>
        onProgress?.call(progress * filesShare);
    await kit.load(onProgress: (progress) => reportFiles(progress * 0.8));
    await _stageMaterials.load();
    reportFiles(0.86);
    await _effectMaterials.load();
    reportFiles(0.92);
    await _loadBandMaterial();
    await _loadTrajectoryDotMaterial();
    await _loadReticleMaterials();
    await _loadFallbackMaterials();

    _checkKitAgainstCatalog();
    _isLoaded = true;
    if (warmUpInLoad) {
      reportFiles(1);
      await _warmUpOffstage(
        (progress) =>
            onProgress?.call(filesShare + (1 - filesShare) * progress),
      );
    }
    onProgress?.call(1);
  }

  // The slingshot's rubber bands.
  Future<void> _loadBandMaterial() async {
    _bandMaterial = await _materials.createToon(
      const ToonRecipe(
        specStrength: 0.8,
        specSize: 0.9,
        rimStrength: 0.35,
        band2: 0.25,
      ),
      vm.Vector4(0.50, 0.07, 0.05, 1),
      name: 'toon_band',
    );
  }

  Future<void> _loadTrajectoryDotMaterial() async {
    _trajectoryDotMaterial =
        await loadFmatMaterial('assets/materials/fx_glow_alpha.fmat')
          ..name = 'fx_trajectory';
    _trajectoryDotMaterial.parameters
      ..setVec4('color', vm.Vector4(1.0, 0.96, 0.78, 1.0))
      ..setFloat('intensity', 1.5)
      ..setFloat('core', 1.0)
      ..setFloat('edge_fade', 0.7);
  }

  // The aim marker: flat shapes that face the camera, bright enough to
  // bloom a little, over a dark backing that keeps them readable on sky
  // and pale stone.
  Future<void> _loadReticleMaterials() async {
    Future<FmatMaterial> loadFlatGlow(String name, double intensity) async =>
        (await loadFmatMaterial('assets/materials/fx_glow_alpha.fmat'))
          ..name = name
          ..parameters.setFloat('intensity', intensity);
    _reticleMaterial = await loadFlatGlow('fx_reticle', 1.2);
    _reticleShadeMaterial = await loadFlatGlow('fx_reticle_shade', 1.0);
    _reticleGhostMaterial = await loadFlatGlow('fx_reticle_ghost', 1.2);
  }

  // Materials for the plain shapes that stand in for models that failed to
  // load, made now because the create calls must not wait.
  Future<void> _loadFallbackMaterials() async {
    const plain = ToonRecipe();
    _fallbackBlockMaterials = {
      BlockMaterial.wood: await _materials.createToon(
        plain,
        vm.Vector4(0.80, 0.50, 0.22, 1),
        name: 'fallback_wood',
      ),
      BlockMaterial.stone: await _materials.createToon(
        plain,
        vm.Vector4(0.55, 0.62, 0.76, 1),
        name: 'fallback_stone',
      ),
      BlockMaterial.glass: await _materials.createGlass(
        recipeFor('mat_glass'),
        vm.Vector4(0.30, 0.80, 0.62, 1),
        name: 'fallback_glass',
      ),
      BlockMaterial.tnt: await _materials.createToon(
        plain,
        vm.Vector4(0.80, 0.08, 0.05, 1),
        name: 'fallback_tnt',
      ),
    };
    _fallbackGenericMaterial = await _materials.createToon(
      plain,
      vm.Vector4(0.75, 0.55, 0.40, 1),
      name: 'fallback_generic',
    );
    _fallbackRockMaterial = await _materials.createToon(
      plain,
      vm.Vector4(0.33, 0.33, 0.38, 1),
      name: 'fallback_rock',
    );
  }

  // Builds the stage in a scene of its own, lit and post-processed exactly
  // as the game's will be, and draws it there once with one of everything
  // else. Compiled shaders are shared by all scenes, so the game's scene
  // finds them ready. The stage and the effects then wait for [buildStage].
  Future<void> _warmUpOffstage(
    void Function(double progress) onProgress,
  ) async {
    final stopwatch = Stopwatch()..start();
    final offstage = Scene();
    final stage = _stage = Stage(kit, _stageMaterials, settings)
      ..build(offstage);
    final effects = _effects = Effects(_effectMaterials);
    offstage.add(effects.root);
    try {
      await warmUp(
        offstage,
        // About where the game's camera sits; what it sees does not matter.
        PerspectiveCamera(
          position: vm.Vector3(0, 5.2, 10.5),
          target: vm.Vector3(0, 2.6, -20),
        ),
        onProgress: onProgress,
      );
    } catch (error) {
      // The game still runs without it, with a stall at each first use.
      debugPrint('[render] WARNING: shader warm-up failed: $error');
    } finally {
      stage.detach();
      offstage.remove(effects.root);
      offstage.dispose();
      // Villagers made for the warm-up must not shift the idle phases of
      // the real ones.
      _villagersMade = 0;
    }
    debugPrint('[render] shaders ready in ${stopwatch.elapsedMilliseconds} ms');
  }

  // The catalog's sizes are the physics shapes; say so when a model does
  // not match its entry.
  void _checkKitAgainstCatalog() {
    for (final kind in BlockKind.values) {
      final probe = kit.instance(kind.assetId);
      if (probe == null) continue;
      final bounds = probe.combinedLocalBounds;
      if (bounds == null) continue;
      final size = bounds.max - bounds.min;
      final sizeError = (size - kind.size)..absolute();
      final center = (bounds.max + bounds.min) * 0.5;
      if (sizeError.x > _catalogTolerance ||
          sizeError.y > _catalogTolerance ||
          sizeError.z > _catalogTolerance ||
          center.length > _catalogTolerance) {
        debugPrint(
          '[render] WARNING: model "${kind.assetId}" is $size centered at $center, '
          'catalog says ${kind.size} centered at the origin',
        );
      }
    }
  }

  @override
  void buildStage(Scene scene) {
    assert(_isLoaded, 'load() must finish before buildStage()');
    _scene = scene;
    // Both already exist when load() warmed them up.
    (_stage ??= Stage(kit, _stageMaterials, settings)).build(scene);
    scene.add((_effects ??= Effects(_effectMaterials)).root);
  }

  /// Compiles the shaders and pipelines of everything this class can put on
  /// screen in [scene], so the first shot, shatter or explosion does not
  /// stall a frame. [load] already does this unless [warmUpInLoad] is off;
  /// call it yourself, behind the loading screen and after [buildStage],
  /// only in that case or after changing the scene's lights or post effects.
  ///
  /// [camera] is any camera looking at the scene; nothing is shown.
  Future<void> warmUp(
    Scene scene,
    Camera camera, {
    void Function(double progress)? onProgress,
    Duration? sliceBudget = const Duration(milliseconds: 8),
  }) async {
    var pipelineCount = 0;
    // One of everything the game creates later, which the scene does not
    // hold yet.
    final nodesToComeLater = <Node>[
      for (final kind in BlockKind.values) createBlock(kind),
      for (final kind in VillagerKind.values) createVillager(kind).node,
      for (var i = 0; i < rockVariantCount; i++) createRock(i),
      for (final kind in StaticKind.values) createStatic(kind),
      createSlingshot().node,
      StylizedTrajectory(_trajectoryDotMaterial).warmUpNode(),
      _newReticle().warmUpNode(),
      Node(name: 'warm_trail')..addComponent(_createRockTrail()),
      // The effect pools draw nothing while empty, so each lends a stand-in.
      ...?_effects?.warmUpNodes(),
    ];
    await scene.warmUp(
      [RenderView(camera: camera)],
      extraNodes: nodesToComeLater,
      sliceBudget: sliceBudget,
      onProgress: (progress) {
        pipelineCount = progress.total;
        onProgress?.call(progress.fraction);
      },
    );
    debugPrint('[render] warm-up built $pipelineCount pipelines');
    onProgress?.call(1);
  }

  Material _fallbackMaterialFor(BlockMaterial material) =>
      _fallbackBlockMaterials[material]!;

  @override
  Node createBlock(BlockKind kind) {
    final model = kit.instance(kind.assetId, name: kind.name);
    if (model != null) return model;
    return Node(
      name: kind.name,
      mesh: Mesh(
        kind.shape == BlockShape.roofPrism
            ? WedgeGeometry(kind.size)
            : CuboidGeometry(kind.size),
        _fallbackMaterialFor(kind.material),
      ),
    );
  }

  @override
  VillagerVisual createVillager(VillagerKind kind) {
    final index = _villagersMade++;
    return StylizedVillager(
      model: kit.instance(kind.assetId, name: kind.name),
      fallbackMaterial: _fallbackGenericMaterial,
      // Spread the idle cycles so no two people move in step.
      clockStartSeconds: index * _villagerClockStagger,
    );
  }

  @override
  Node createRock(int variant) {
    // The rock models are rock_a, rock_b and so on.
    const codeOfLetterA = 0x61;
    final variantIndex = variant % rockVariantCount;
    final letter = String.fromCharCode(codeOfLetterA + variantIndex);
    final model = kit.instance('rock_$letter', name: 'rock');
    if (model != null) return model;
    return Node(
      name: 'rock',
      mesh: Mesh(
        IcosphereGeometry(radius: rockRadius, subdivisions: 1),
        _fallbackRockMaterial,
      ),
    );
  }

  @override
  Node createStatic(StaticKind kind) {
    final model = kit.instance(kind.assetId, name: kind.name);
    if (model != null) return model;
    debugPrint(
      '[render] WARNING: no model "${kind.assetId}"; using a stand-in',
    );
    // A plain drum with its flat top at y = 0, like the real cliff.
    return Node(name: kind.name)..add(
      Node(
        mesh: Mesh(
          CylinderGeometry(
            bottomRadius: 3.2,
            topRadius: 4.0,
            height: 3.5,
            radialSegments: 24,
          ),
          _fallbackMaterialFor(BlockMaterial.stone),
        ),
      )..position = vm.Vector3(0, -1.75, 0),
    );
  }

  @override
  SlingshotVisual createSlingshot() {
    return StylizedSlingshot(
      model: kit.instance('slingshot', name: 'slingshot_model'),
      pouch: kit.instance('pouch', name: 'pouch'),
      bandMaterial: _bandMaterial,
      fallbackMaterial: _fallbackMaterialFor(BlockMaterial.wood),
    );
  }

  @override
  TrajectoryVisual createTrajectory(Scene scene) {
    final trajectory = StylizedTrajectory(_trajectoryDotMaterial);
    scene.add(trajectory.node);
    _trajectory = trajectory;
    return trajectory;
  }

  StylizedReticle _newReticle() => StylizedReticle(
    material: _reticleMaterial,
    shadeMaterial: _reticleShadeMaterial,
    ghostMaterial: _reticleGhostMaterial,
  );

  @override
  ReticleVisual createReticle(Scene scene) {
    final reticle = _newReticle();
    scene
      ..add(reticle.node)
      ..add(reticle.ghostNode);
    _reticle = reticle;
    return reticle;
  }

  @override
  void impact(vm.Vector3 position, double speed, BlockMaterial? material) =>
      _effects?.impact(position, speed, material);

  @override
  void blockShattered(BlockKind kind, vm.Matrix4 worldTransform) =>
      _effects?.blockShattered(kind, worldTransform);

  @override
  void villagerPoof(vm.Vector3 position) => _effects?.villagerPoof(position);

  @override
  void explosion(vm.Vector3 position, double radius) =>
      _effects?.explosion(position, radius);

  // The white streak behind a flying rock, fading and narrowing to nothing.
  TrailComponent _createRockTrail() => TrailComponent(
    width: 0.42,
    lifetime: 0.45,
    minVertexDistance: 0.12,
    maxPoints: 40,
    widthOverTrail: ParticleCurve.linear(from: 1.0, to: 0.0),
    colorOverTrail: ColorGradient([
      ColorStop(0.0, vm.Vector4(1.0, 1.0, 1.0, 0.75)),
      ColorStop(1.0, vm.Vector4(1.0, 1.0, 1.0, 0.0)),
    ]),
  );

  @override
  void rockLaunched(Node rock) {
    // The streak rides a child of the rock, so the rock's own transform
    // stays the game's.
    rock.add(Node(name: 'rock_trail')..addComponent(_createRockTrail()));
    _effects?.trackRock(rock);
  }

  @override
  void celebrate(vm.Vector3 position) => _effects?.celebrate(position);

  @override
  void update(
    double dt, {
    required vm.Vector3 eye,
    required vm.Vector3 target,
  }) {
    _stage?.update(dt, eye, target);
    _trajectory?.update(dt, eye);
    _reticle?.update(dt, eye, target);
  }

  @override
  void dispose() {
    final scene = _scene;
    if (scene != null) {
      final effects = _effects;
      if (effects != null) scene.remove(effects.root);
      final trajectory = _trajectory;
      if (trajectory != null && trajectory.node.parent != null) {
        scene.remove(trajectory.node);
      }
      final reticle = _reticle;
      if (reticle != null) {
        if (reticle.node.parent != null) scene.remove(reticle.node);
        if (reticle.ghostNode.parent != null) scene.remove(reticle.ghostNode);
      }
    }
    _stage?.dispose();
    _stage = null;
    _effects = null;
    _trajectory = null;
    _reticle = null;
    _scene = null;
  }
}
