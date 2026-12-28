import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'kit_batch.dart';
import 'kit_library.dart';
import 'look.dart';
import 'terrain.dart';

/// The materials the stage needs beyond the kit's. Loaded up front so
/// building the stage never waits.
class StageMaterials {
  late final PreprocessedSky sky;
  late final FmatMaterial ground;

  Future<void> load() async {
    sky = await loadFmatSky('assets/materials/sky.fmat');
    ground = await loadFmatMaterial('assets/materials/ground.fmat');
    ground.name = 'toon_ground';
    ground.parameters
      ..setFloat('terminator', -0.05)
      ..setFloat('softness', 0.3)
      ..setFloat('band2', 0.10)
      ..setFloat('rim_strength', 0.0)
      ..setVec3('shadow_tint', vm.Vector3(0.72, 0.98, 1.12));
  }
}

/// Everything that is not gameplay: sky, sun, land, scenery, and the things
/// in it that move (clouds, the windmill, the sky's cloud streaks).
class Stage {
  Stage(this.kit, this.materials, this.settings);

  final KitLibrary kit;
  final StageMaterials materials;
  final LookSettings settings;

  /// Parent of all scenery.
  final Node root = Node(name: 'stage');

  Scene? _scene;
  bool _isBuilt = false;

  Node? _rotor;
  vm.Matrix4? _rotorRestTransform;
  double _rotorTurnRadians = 0;
  final List<_Cloud> _clouds = [];
  double _clockSeconds = 0;

  /// Seeds every random choice in the scenery, so the stage comes out the
  /// same on every run.
  static const int _seed = 20260417;

  /// Where the windmill stands. Scattered trees keep off its hill.
  static const double _windmillX = 58.0;
  static const double _windmillZ = -118.0;

  static const double _rotorRadiansPerSecond = 0.55;

  /// How far the sky's cloud streaks slide each second, in the sky
  /// material's own units.
  static const double _skyCloudDriftPerSecond = 0.004;

  /// How many grass tufts and drifts of flowers there are at full
  /// [LookSettings.scatterDensity].
  static const int _fullTuftCount = 1500;
  static const int _fullFlowerDriftCount = 46;

  /// Puts the look on [scene] and the scenery in it. The scenery is made on
  /// the first call; after [detach] the same stage can go into another
  /// scene, which is how it is warmed up before the game's scene exists.
  void build(Scene scene) {
    _scene = scene;
    applyLook(scene, settings);
    _buildSky(scene);
    if (!_isBuilt) {
      _isBuilt = true;
      _buildLand();
      _buildScenery();
    }
    scene.add(root);
  }

  /// Takes the scenery out of the scene it is in.
  void detach() {
    _scene?.remove(root);
    _scene = null;
  }

  void _buildSky(Scene scene) {
    final sky = materials.sky;
    sky.parameters.setVec3('sun_direction', -kSunTravel);
    scene.skybox = Skybox(sky);
    scene.skyEnvironment = SkyEnvironment(sky);
  }

  void _buildLand() {
    final land = Node(name: 'land');
    for (final patch in buildTerrainPatches()) {
      land.add(
        Node(name: 'land_patch', mesh: Mesh(patch, materials.ground))
          ..shadowCastingMode = ShadowCastingMode.off
          ..shadowStatic = true,
      );
    }
    root.add(land);
  }

  // The steps share one random sequence, so their order is part of the
  // result: moving or removing a step moves everything placed after it.
  void _buildScenery() {
    final scatter = _Scatter(_seed);
    _plantTrees(scatter);
    _buildFences(scatter);
    _placeBouldersAndBushes(scatter);
    _placeMushrooms(scatter);
    _placeSignpost();
    _placeWindmill();
    _placeHills(scatter);
    _placeMountains();
    _floatClouds(scatter);
    _scatterSmallPlants(scatter);
  }

  // A batch for kit model [id], added to the scenery and ready to take
  // copies.
  KitBatch _addBatch(
    String id, {
    bool castsShadows = true,
    bool outlines = true,
  }) {
    final batch = KitBatch(
      kit,
      id,
      castsShadows: castsShadows,
      outlines: outlines && settings.outlines,
    );
    root.add(batch.node);
    return batch;
  }

  // Whether (x, z) is in the play area or within [margin] meters of it.
  static bool _isInPlayArea(double x, double z, {required double margin}) =>
      x > kPlayMinX - margin &&
      x < kPlayMaxX + margin &&
      z > kPlayMinZ - margin &&
      z < kPlayMaxZ + margin;

  // Whether (x, z) is in the calm corridor behind the structures, which
  // stays free of props.
  static bool _isInBackdropCorridor(double x, double z) =>
      x.abs() < 24 && z < kPlayMinZ && z > -130;

  // A few hero trees frame the view by hand; the rest are scattered,
  // thicker near the play area's flanks and thinning outward.
  void _plantTrees(_Scatter scatter) {
    final trees = {
      'tree_round': _addBatch('tree_round'),
      'tree_tall': _addBatch('tree_tall'),
      'tree_blossom': _addBatch('tree_blossom'),
    };
    void plant(String id, double x, double z, double scale) {
      trees[id]!.place(
        x,
        terrainHeight(x, z) - 0.07 * scale,
        z,
        yaw: scatter.between(0, math.pi * 2),
        scale: scale,
        color: scatter.tint(0.07),
      );
      scatter.take(x, z, radius: 2.0 * scale);
    }

    // Keep the scattered trees off the windmill's hill.
    scatter.take(_windmillX, _windmillZ, radius: 14.0);

    plant('tree_round', -19.5, -15.0, 1.35);
    plant('tree_tall', -23.0, -23.5, 1.25);
    plant('tree_blossom', -18.6, -31.0, 1.15);
    plant('tree_round', -25.5, -38.0, 1.5);
    plant('tree_tall', 19.0, -12.5, 1.15);
    plant('tree_blossom', 22.5, -20.0, 1.3);
    plant('tree_round', 19.2, -29.5, 1.2);
    plant('tree_tall', 24.0, -37.0, 1.4);
    plant('tree_round', 28.0, -47.0, 1.6);
    plant('tree_tall', -30.0, -49.0, 1.5);
    plant('tree_blossom', -17.5, 9.5, 1.1);
    plant('tree_round', 18.5, 11.0, 1.25);

    // Round trees are listed twice so that half the scattered ones are
    // round.
    const scatteredKinds = [
      'tree_round',
      'tree_round',
      'tree_tall',
      'tree_blossom',
    ];
    var attempts = 0;
    var planted = 0;
    while (planted < 70 && attempts < 4000) {
      attempts++;
      final x = scatter.between(-150, 150);
      final z = scatter.between(-190, 60);
      if (_isInPlayArea(x, z, margin: 5.0) || _isInBackdropCorridor(x, z)) {
        continue;
      }
      // Thin out with distance from the middle of the play area.
      final distance = math.sqrt(x * x + (z + 17) * (z + 17));
      if (scatter.random.nextDouble() > 1.25 - distance / 150) continue;
      if (!scatter.isFree(x, z, radius: 3.2)) continue;
      plant(
        scatteredKinds[scatter.random.nextInt(scatteredKinds.length)],
        x,
        z,
        scatter.between(0.9, 1.7),
      );
      planted++;
    }
  }

  // Fences along both flanks of the play area, with a few gaps.
  void _buildFences(_Scatter scatter) {
    final fence = _addBatch('fence_segment');
    const segmentsPerSide = 26;
    // The segments left out on each side, counted from the near end.
    const leftGaps = {7, 8, 19};
    const rightGaps = {4, 14, 15};
    for (final side in const [-1.0, 1.0]) {
      final x = side * 16.2;
      final gaps = side < 0 ? leftGaps : rightGaps;
      for (var segment = 0; segment < segmentsPerSide; segment++) {
        if (gaps.contains(segment)) continue;
        // A segment is 2 m long with its post at the low end; turned to run
        // away from the camera.
        final z = 8.0 - segment * 2.0;
        fence.place(
          x + scatter.between(-0.05, 0.05),
          0,
          z,
          yaw: math.pi / 2 + scatter.between(-0.02, 0.02),
          color: scatter.tint(0.05),
        );
      }
    }
  }

  // Boulders and bushes hugging the fence lines and tree bases, then more
  // of both scattered around.
  void _placeBouldersAndBushes(_Scatter scatter) {
    final boulders = [_addBatch('boulder_a'), _addBatch('boulder_b')];
    final bushes = [_addBatch('bush_a'), _addBatch('bush_b')];
    void placeBoulder(double x, double z, double scale) {
      boulders[scatter.random.nextInt(2)].place(
        x,
        terrainHeight(x, z) - 0.05,
        z,
        yaw: scatter.between(0, math.pi * 2),
        scale: scale,
        color: scatter.tint(0.05),
      );
      scatter.take(x, z, radius: 0.9 * scale);
    }

    void placeBush(double x, double z, double scale) {
      bushes[scatter.random.nextInt(2)].place(
        x,
        terrainHeight(x, z) - 0.04,
        z,
        yaw: scatter.between(0, math.pi * 2),
        scale: scale,
        color: scatter.tint(0.08),
      );
      scatter.take(x, z, radius: 0.8 * scale);
    }

    placeBoulder(-17.6, -9.5, 1.3);
    placeBoulder(17.4, -16.5, 1.1);
    placeBoulder(-18.2, -41.5, 1.6);
    placeBoulder(18.0, -43.0, 1.4);
    placeBoulder(-17.2, 4.0, 0.9);
    placeBush(-17.4, -19.5, 1.2);
    placeBush(17.6, -24.5, 1.3);
    placeBush(-17.8, -26.5, 1.0);
    placeBush(17.9, -8.0, 1.1);
    placeBush(-18.4, -35.0, 1.3);
    placeBush(18.3, -34.0, 1.0);
    placeBush(17.5, 2.0, 1.0);

    var attempts = 0;
    var placed = 0;
    while (placed < 60 && attempts < 3000) {
      attempts++;
      final x = scatter.between(-90, 90);
      final z = scatter.between(-120, 40);
      if (_isInPlayArea(x, z, margin: 3.5) || _isInBackdropCorridor(x, z)) {
        continue;
      }
      if (!scatter.isFree(x, z, radius: 1.2)) continue;
      final isBoulder = scatter.random.nextDouble() < 0.3;
      if (isBoulder) {
        placeBoulder(x, z, scatter.between(0.8, 2.0));
      } else {
        placeBush(x, z, scatter.between(0.8, 1.6));
      }
      placed++;
    }
  }

  // Mushrooms, three by each of a few tree feet.
  void _placeMushrooms(_Scatter scatter) {
    final mushrooms = _addBatch('mushroom');
    const treeFeet = [
      (-18.3, -13.4),
      (-18.0, -29.6),
      (20.2, -28.6),
      (17.9, -11.6),
      (-22.0, -22.6),
    ];
    for (final (footX, footZ) in treeFeet) {
      for (var i = 0; i < 3; i++) {
        final x = footX + scatter.between(-0.6, 0.6);
        final z = footZ + scatter.between(-0.6, 0.6);
        mushrooms.place(
          x,
          terrainHeight(x, z),
          z,
          yaw: scatter.between(0, 6.28),
          scale: scatter.between(0.8, 1.5),
        );
      }
    }
  }

  // A signpost by the left fence gap.
  void _placeSignpost() {
    final sign = kit.instance('signpost');
    if (sign == null) return;
    sign.localTransform = vm.Matrix4.compose(
      vm.Vector3(-15.4, 0, -7.4),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), 0.5),
      vm.Vector3.all(1.15),
    );
    root.add(sign);
  }

  // The windmill on the right, turned toward the play field, which also
  // turns its sails to the sun.
  void _placeWindmill() {
    final windmill = kit.instance('windmill');
    if (windmill == null) {
      debugPrint('[render] WARNING: no model "windmill"; leaving it out');
      return;
    }
    windmill.localTransform = vm.Matrix4.compose(
      vm.Vector3(
        _windmillX,
        terrainHeight(_windmillX, _windmillZ) - 0.2,
        _windmillZ,
      ),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), -0.5),
      vm.Vector3.all(2.2),
    );
    root.add(windmill);
    final rotor = windmill.getChildByName('rotor');
    if (rotor == null) {
      debugPrint(
        '[render] WARNING: windmill has no "rotor" node; it will not spin',
      );
      return;
    }
    _rotor = rotor;
    _rotorRestTransform = rotor.localTransform.clone();
  }

  // Kit hills in rings around the bowl.
  void _placeHills(_Scatter scatter) {
    final hills = [
      _addBatch('hill_a', castsShadows: false, outlines: false),
      _addBatch('hill_b', castsShadows: false, outlines: false),
    ];
    void placeHill(double x, double z, double scale, double yaw, int model) {
      hills[model].place(
        x,
        terrainHeight(x, z) - 1.2 * scale,
        z,
        yaw: yaw,
        scale: scale,
        color: scatter.tint(0.06),
      );
    }

    // x, z, scale, yaw in radians, and which of the two hill models.
    placeHill(-58, -96, 2.0, 0.2, 0);
    placeHill(52, -104, 2.3, -0.3, 1);
    placeHill(0, -150, 3.2, 0.05, 0);
    placeHill(-120, -150, 3.4, 0.4, 1);
    placeHill(125, -160, 3.6, -0.5, 0);
    placeHill(-75, -205, 4.2, 0.1, 1);
    placeHill(70, -215, 4.4, -0.15, 0);
    placeHill(-95, -30, 2.6, 1.3, 1);
    placeHill(98, -40, 2.8, -1.4, 0);
    placeHill(-80, 70, 3.0, 2.6, 0);
    placeHill(85, 80, 3.0, -2.7, 1);
  }

  // The far mountains, beyond the hills.
  void _placeMountains() {
    final mountains = _addBatch(
      'mountain_far',
      castsShadows: false,
      outlines: false,
    );
    mountains.place(70, 6, -330, yaw: -0.25, scale: 2.6);
    mountains.place(-150, 4, -360, yaw: 0.7, scale: 2.0);
    mountains.place(-20, 2, -420, yaw: 0.15, scale: 1.7);
  }

  // Clouds: a loose flock high over the far half of the bowl.
  void _floatClouds(_Scatter scatter) {
    const cloudIds = ['cloud_a', 'cloud_b', 'cloud_c'];
    for (var i = 0; i < 11; i++) {
      final node = kit.instance(cloudIds[i % 3]);
      if (node == null) continue;
      final scale = scatter.between(3.0, 6.5);
      final z = scatter.between(-340, -110);
      final cloud = _Cloud(
        node,
        x: scatter.between(-_Cloud.wrapDistance, _Cloud.wrapDistance),
        // The farther away, the higher.
        y: scatter.between(30, 55) + (-z - 110) * 0.1,
        z: z,
        scale: scale,
        yaw: scatter.between(-0.3, 0.3),
        metersPerSecond: scatter.between(0.9, 1.7),
      );
      _stopCastingShadows(node);
      cloud.place();
      _clouds.add(cloud);
      root.add(node);
    }
  }

  static void _stopCastingShadows(Node node) {
    node.shadowCastingMode = ShadowCastingMode.off;
    for (final child in node.children) {
      _stopCastingShadows(child);
    }
  }

  // Grass tufts and flowers: the only things allowed inside the play area.
  void _scatterSmallPlants(_Scatter scatter) {
    final tufts = _addBatch('grass_tuft', castsShadows: false, outlines: false);
    final flowers = [
      _addBatch('flower_a', castsShadows: false, outlines: false),
      _addBatch('flower_b', castsShadows: false, outlines: false),
    ];
    _scatterGrassTufts(scatter, tufts);
    _scatterFlowerDrifts(scatter, flowers);
  }

  static bool _canSmallPlantsGrowAt(double x, double z) {
    // Not on the worn dirt around the slingshot.
    const dirtRadius = 4.6;
    if (x * x + z * z < dirtRadius * dirtRadius) return false;
    // Not where structures stand: a tuft poking through a block reads as
    // a mistake.
    if (x.abs() < 12.5 && z < -15.5 && z > -36.5) return false;
    return true;
  }

  void _scatterGrassTufts(_Scatter scatter, KitBatch tufts) {
    final tuftCount = (_fullTuftCount * settings.scatterDensity).round();
    var grown = 0;
    var attempts = 0;
    while (grown < tuftCount && attempts < tuftCount * 8) {
      attempts++;
      final x = scatter.between(-70, 70);
      final z = scatter.between(-110, 30);
      if (!_canSmallPlantsGrowAt(x, z)) continue;
      // Sparser on the mown lane, thinning with distance.
      final isOnLane = x.abs() < 11 && z < 4 && z > -42;
      if (isOnLane && scatter.random.nextDouble() > 0.25) continue;
      final distance = math.sqrt(x * x + (z + 10) * (z + 10));
      if (scatter.random.nextDouble() < distance / 130) continue;
      final shade = scatter.between(0.82, 1.15);
      tufts.place(
        x,
        terrainHeight(x, z),
        z,
        yaw: scatter.between(0, math.pi * 2),
        scale: scatter.between(0.9, 2.1),
        color: vm.Vector4(
          shade * scatter.between(0.9, 1.1),
          shade,
          shade * 0.9,
          1,
        ),
      );
      grown++;
    }
  }

  // Flowers grow in drifts: a handful of one kind close together.
  void _scatterFlowerDrifts(_Scatter scatter, List<KitBatch> flowers) {
    final driftCount = (_fullFlowerDriftCount * settings.scatterDensity)
        .round();
    for (var drift = 0; drift < driftCount; drift++) {
      final centerX = scatter.between(-45, 45);
      final centerZ = scatter.between(-75, 22);
      final flower = flowers[scatter.random.nextInt(2)];
      final flowerCount = 4 + scatter.random.nextInt(7);
      for (var i = 0; i < flowerCount; i++) {
        final angle = scatter.between(0, math.pi * 2);
        final distance = scatter.between(0, 1.0) * scatter.between(0.4, 2.2);
        final x = centerX + math.cos(angle) * distance;
        final z = centerZ + math.sin(angle) * distance;
        if (!_canSmallPlantsGrowAt(x, z)) continue;
        flower.place(
          x,
          terrainHeight(x, z),
          z,
          yaw: scatter.between(0, math.pi * 2),
          scale: scatter.between(0.9, 1.7),
        );
      }
    }
  }

  /// Advances the moving scenery by [dt] real seconds and follows the
  /// camera for view-dependent effects.
  void update(double dt, vm.Vector3 eye, vm.Vector3 target) {
    _clockSeconds += dt;
    for (final cloud in _clouds) {
      cloud.drift(dt);
    }
    final rotor = _rotor;
    if (rotor != null) {
      _rotorTurnRadians =
          (_rotorTurnRadians + dt * _rotorRadiansPerSecond) % (math.pi * 2);
      rotor.localTransform =
          _rotorRestTransform! * vm.Matrix4.rotationZ(_rotorTurnRadians);
    }
    materials.sky.parameters.setFloat(
      'cloud_drift',
      _clockSeconds * _skyCloudDriftPerSecond,
    );

    final scene = _scene;
    if (scene != null && settings.depthOfField) {
      scene.depthOfField.focusDistance = (target - eye).length;
    }
  }

  void dispose() => detach();
}

/// What the steps of building the scenery share: one seeded source of
/// randomness, and a record of the ground large props already stand on.
class _Scatter {
  _Scatter(int seed) : random = math.Random(seed);

  final math.Random random;

  /// Circles of ground that are taken, as center x, center z and radius.
  final List<(double, double, double)> _takenCircles = [];

  double between(double min, double max) =>
      min + (max - min) * random.nextDouble();

  /// A color to multiply a model's own colors by, so that no two copies
  /// look quite alike: brightness off by up to [spread] either way, with
  /// red and blue each nudged by up to half of that again.
  vm.Vector4 tint(double spread) {
    final brightness = 1.0 + between(-spread, spread);
    return vm.Vector4(
      brightness * (1.0 + between(-spread, spread) * 0.5),
      brightness,
      brightness * (1.0 + between(-spread, spread) * 0.5),
      1,
    );
  }

  /// Marks the circle around (x, z) as taken.
  void take(double x, double z, {required double radius}) =>
      _takenCircles.add((x, z, radius));

  /// Whether a circle around (x, z) would touch no taken circle.
  bool isFree(double x, double z, {required double radius}) {
    for (final (takenX, takenZ, takenRadius) in _takenCircles) {
      final dx = takenX - x, dz = takenZ - z;
      final reach = takenRadius + radius;
      if (dx * dx + dz * dz < reach * reach) return false;
    }
    return true;
  }
}

/// A cloud that drifts along +X and, once past [wrapDistance], comes round
/// again from the other side.
class _Cloud {
  _Cloud(
    this.node, {
    required this.x,
    required this.y,
    required this.z,
    required this.scale,
    required this.yaw,
    required this.metersPerSecond,
  });

  static const double wrapDistance = 420.0;

  final Node node;
  double x;
  final double y;
  final double z;
  final double scale;
  final double yaw;
  final double metersPerSecond;

  void drift(double dt) {
    x += metersPerSecond * dt;
    if (x > wrapDistance) x -= 2 * wrapDistance;
    place();
  }

  void place() {
    node.localTransform = vm.Matrix4.compose(
      vm.Vector3(x, y, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw),
      vm.Vector3.all(scale),
    );
  }
}
