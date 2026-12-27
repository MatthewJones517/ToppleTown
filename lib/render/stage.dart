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
    final p = ground.parameters;
    p.setFloat('terminator', -0.05);
    p.setFloat('softness', 0.3);
    p.setFloat('band2', 0.10);
    p.setFloat('rim_strength', 0.0);
    p.setVec3('shadow_tint', vm.Vector3(0.72, 0.98, 1.12));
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
  Node? _rotor;
  vm.Matrix4? _rotorBase;
  double _rotorAngle = 0;
  final List<_Cloud> _clouds = [];
  double _time = 0;

  static const int _seed = 20260417;

  bool _built = false;

  /// Puts the look on [scene] and the scenery in it. The scenery is made on
  /// the first call; after [detach] the same stage can go into another
  /// scene, which is how it is warmed up before the game's scene exists.
  void build(Scene scene) {
    _scene = scene;
    applyLook(scene, settings);
    _buildSky(scene);
    if (!_built) {
      _built = true;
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

  void _buildScenery() {
    final random = math.Random(_seed);
    double range(double a, double b) => a + (b - a) * random.nextDouble();
    vm.Vector4 tint(double spread) {
      final v = 1.0 + range(-spread, spread);
      return vm.Vector4(
        v * (1.0 + range(-spread, spread) * 0.5),
        v,
        v * (1.0 + range(-spread, spread) * 0.5),
        1,
      );
    }

    KitBatch batch(String id, {bool shadows = true, bool outlines = true}) {
      final b = KitBatch(
        kit,
        id,
        castsShadows: shadows,
        outlines: outlines && settings.outlines,
      );
      root.add(b.node);
      return b;
    }

    // Keeps props out of the play area (with a little room to spare) and
    // out of the calm corridor behind the structures.
    bool inPlayArea(double x, double z, [double pad = 2.0]) =>
        x > kPlayMinX - pad &&
        x < kPlayMaxX + pad &&
        z > kPlayMinZ - pad &&
        z < kPlayMaxZ + pad;
    bool inBackdropCorridor(double x, double z) =>
        x.abs() < 24 && z < kPlayMinZ && z > -130;

    final placed = <(double, double, double)>[];
    bool free(double x, double z, double radius) {
      for (final (px, pz, pr) in placed) {
        final dx = px - x, dz = pz - z, r = pr + radius;
        if (dx * dx + dz * dz < r * r) return false;
      }
      return true;
    }

    // ---- Trees. A few hero trees frame the view by hand; the rest are
    // scattered, thicker near the play area's flanks and thinning outward.
    final trees = {
      'tree_round': batch('tree_round'),
      'tree_tall': batch('tree_tall'),
      'tree_blossom': batch('tree_blossom'),
    };
    void tree(String id, double x, double z, double scale, [double? yaw]) {
      trees[id]!.place(
        x,
        terrainHeight(x, z) - 0.07 * scale,
        z,
        yaw: yaw ?? range(0, math.pi * 2),
        scale: scale,
        color: tint(0.07),
      );
      placed.add((x, z, 2.0 * scale));
    }

    // Keep the scattered trees off the windmill's hill.
    placed.add((58.0, -118.0, 14.0));

    tree('tree_round', -19.5, -15.0, 1.35);
    tree('tree_tall', -23.0, -23.5, 1.25);
    tree('tree_blossom', -18.6, -31.0, 1.15);
    tree('tree_round', -25.5, -38.0, 1.5);
    tree('tree_tall', 19.0, -12.5, 1.15);
    tree('tree_blossom', 22.5, -20.0, 1.3);
    tree('tree_round', 19.2, -29.5, 1.2);
    tree('tree_tall', 24.0, -37.0, 1.4);
    tree('tree_round', 28.0, -47.0, 1.6);
    tree('tree_tall', -30.0, -49.0, 1.5);
    tree('tree_blossom', -17.5, 9.5, 1.1);
    tree('tree_round', 18.5, 11.0, 1.25);

    const treeKinds = ['tree_round', 'tree_round', 'tree_tall', 'tree_blossom'];
    var attempts = 0;
    var scattered = 0;
    while (scattered < 70 && attempts < 4000) {
      attempts++;
      final x = range(-150, 150);
      final z = range(-190, 60);
      if (inPlayArea(x, z, 5.0) || inBackdropCorridor(x, z)) continue;
      // Thin out with distance from the middle of the play area.
      final d = math.sqrt(x * x + (z + 17) * (z + 17));
      if (random.nextDouble() > 1.25 - d / 150) continue;
      if (!free(x, z, 3.2)) continue;
      tree(treeKinds[random.nextInt(treeKinds.length)], x, z, range(0.9, 1.7));
      scattered++;
    }

    // ---- Fences along both flanks of the play area, with a few gaps.
    final fence = batch('fence_segment');
    for (final side in const [-1.0, 1.0]) {
      final x = side * 16.2;
      for (var k = 0; k < 26; k++) {
        if (side < 0 ? (k == 7 || k == 8 || k == 19) : (k == 4 || k == 14 || k == 15)) {
          continue;
        }
        // A segment is 2 m long with its post at the low end; turned to run
        // away from the camera.
        final z = 8.0 - k * 2.0;
        fence.place(
          x + range(-0.05, 0.05),
          0,
          z,
          yaw: math.pi / 2 + range(-0.02, 0.02),
          color: tint(0.05),
        );
      }
    }

    // ---- Boulders and bushes hugging the fence lines and tree bases.
    final boulders = [batch('boulder_a'), batch('boulder_b')];
    final bushes = [batch('bush_a'), batch('bush_b')];
    void boulder(double x, double z, double scale) {
      boulders[random.nextInt(2)].place(
        x,
        terrainHeight(x, z) - 0.05,
        z,
        yaw: range(0, math.pi * 2),
        scale: scale,
        color: tint(0.05),
      );
      placed.add((x, z, 0.9 * scale));
    }

    void bush(double x, double z, double scale) {
      bushes[random.nextInt(2)].place(
        x,
        terrainHeight(x, z) - 0.04,
        z,
        yaw: range(0, math.pi * 2),
        scale: scale,
        color: tint(0.08),
      );
      placed.add((x, z, 0.8 * scale));
    }

    boulder(-17.6, -9.5, 1.3);
    boulder(17.4, -16.5, 1.1);
    boulder(-18.2, -41.5, 1.6);
    boulder(18.0, -43.0, 1.4);
    boulder(-17.2, 4.0, 0.9);
    bush(-17.4, -19.5, 1.2);
    bush(17.6, -24.5, 1.3);
    bush(-17.8, -26.5, 1.0);
    bush(17.9, -8.0, 1.1);
    bush(-18.4, -35.0, 1.3);
    bush(18.3, -34.0, 1.0);
    bush(17.5, 2.0, 1.0);
    attempts = 0;
    scattered = 0;
    while (scattered < 60 && attempts < 3000) {
      attempts++;
      final x = range(-90, 90);
      final z = range(-120, 40);
      if (inPlayArea(x, z, 3.5) || inBackdropCorridor(x, z)) continue;
      final radius = 1.2;
      if (!free(x, z, radius)) continue;
      if (random.nextDouble() < 0.3) {
        boulder(x, z, range(0.8, 2.0));
      } else {
        bush(x, z, range(0.8, 1.6));
      }
      scattered++;
    }

    // ---- Mushrooms by a few tree feet, a signpost by the left fence gap.
    final mushrooms = batch('mushroom');
    for (final (x, z) in const [
      (-18.3, -13.4),
      (-18.0, -29.6),
      (20.2, -28.6),
      (17.9, -11.6),
      (-22.0, -22.6),
    ]) {
      for (var i = 0; i < 3; i++) {
        final mx = x + range(-0.6, 0.6), mz = z + range(-0.6, 0.6);
        mushrooms.place(
          mx,
          terrainHeight(mx, mz),
          mz,
          yaw: range(0, 6.28),
          scale: range(0.8, 1.5),
        );
      }
    }
    final sign = kit.instance('signpost');
    if (sign != null) {
      sign.localTransform = vm.Matrix4.compose(
        vm.Vector3(-15.4, 0, -7.4),
        vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), 0.5),
        vm.Vector3.all(1.15),
      );
      root.add(sign);
    }

    // ---- Windmill on the right, turned toward the play field, which also
    // turns its sails to the sun.
    final windmill = kit.instance('windmill');
    if (windmill != null) {
      const wx = 58.0, wz = -118.0;
      windmill.localTransform = vm.Matrix4.compose(
        vm.Vector3(wx, terrainHeight(wx, wz) - 0.2, wz),
        vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), -0.5),
        vm.Vector3.all(2.2),
      );
      root.add(windmill);
      _rotor = windmill.getChildByName('rotor');
      if (_rotor == null) {
        debugPrint('[render] WARNING: windmill has no "rotor" node; it will not spin');
      } else {
        _rotorBase = _rotor!.localTransform.clone();
      }
    } else {
      debugPrint('[render] WARNING: no model "windmill"; leaving it out');
    }

    // ---- Kit hills in rings around the bowl, then the far mountains.
    final hills = [
      batch('hill_a', shadows: false, outlines: false),
      batch('hill_b', shadows: false, outlines: false),
    ];
    void hill(double x, double z, double scale, double yaw, [int? which]) {
      hills[which ?? random.nextInt(2)].place(
        x,
        terrainHeight(x, z) - 1.2 * scale,
        z,
        yaw: yaw,
        scale: scale,
        color: tint(0.06),
      );
    }

    hill(-58, -96, 2.0, 0.2, 0);
    hill(52, -104, 2.3, -0.3, 1);
    hill(0, -150, 3.2, 0.05, 0);
    hill(-120, -150, 3.4, 0.4, 1);
    hill(125, -160, 3.6, -0.5, 0);
    hill(-75, -205, 4.2, 0.1, 1);
    hill(70, -215, 4.4, -0.15, 0);
    hill(-95, -30, 2.6, 1.3, 1);
    hill(98, -40, 2.8, -1.4, 0);
    hill(-80, 70, 3.0, 2.6, 0);
    hill(85, 80, 3.0, -2.7, 1);

    final mountains = batch('mountain_far', shadows: false, outlines: false);
    mountains.place(70, 6, -330, yaw: -0.25, scale: 2.6);
    mountains.place(-150, 4, -360, yaw: 0.7, scale: 2.0);
    mountains.place(-20, 2, -420, yaw: 0.15, scale: 1.7);

    // ---- Clouds: a loose flock high over the far half of the bowl.
    const cloudIds = ['cloud_a', 'cloud_b', 'cloud_c'];
    for (var i = 0; i < 11; i++) {
      final cloud = kit.instance(cloudIds[i % 3]);
      if (cloud == null) continue;
      final scale = range(3.0, 6.5);
      final z = range(-340, -110);
      final item = _Cloud(
        cloud,
        x: range(-_Cloud.wrap, _Cloud.wrap),
        y: range(30, 55) + (-z - 110) * 0.1,
        z: z,
        scale: scale,
        yaw: range(-0.3, 0.3),
        speed: range(0.9, 1.7),
      );
      _setShadows(cloud, false);
      item.apply();
      _clouds.add(item);
      root.add(cloud);
    }

    _scatterSmallPlants(random, batch);
  }

  static void _setShadows(Node node, bool casts) {
    node.shadowCastingMode = casts ? ShadowCastingMode.on : ShadowCastingMode.off;
    for (final child in node.children) {
      _setShadows(child, casts);
    }
  }

  // Grass tufts and flowers: the only things allowed inside the play area.
  void _scatterSmallPlants(
    math.Random random,
    KitBatch Function(String id, {bool shadows, bool outlines}) batch,
  ) {
    double range(double a, double b) => a + (b - a) * random.nextDouble();
    final tufts = batch('grass_tuft', shadows: false, outlines: false);
    final flowers = [
      batch('flower_a', shadows: false, outlines: false),
      batch('flower_b', shadows: false, outlines: false),
    ];

    bool allowed(double x, double z) {
      // Not on the worn dirt around the slingshot.
      if (x * x + z * z < 4.6 * 4.6) return false;
      // Not where structures stand: a tuft poking through a block reads as
      // a mistake.
      if (x.abs() < 12.5 && z < -15.5 && z > -36.5) return false;
      return true;
    }

    final tuftCount = (1500 * settings.scatterDensity).round();
    var made = 0;
    var attempts = 0;
    while (made < tuftCount && attempts < tuftCount * 8) {
      attempts++;
      final x = range(-70, 70);
      final z = range(-110, 30);
      if (!allowed(x, z)) continue;
      // Sparser on the mown lane, thinning with distance.
      final onLane = x.abs() < 11 && z < 4 && z > -42;
      if (onLane && random.nextDouble() > 0.25) continue;
      final d = math.sqrt(x * x + (z + 10) * (z + 10));
      if (random.nextDouble() < d / 130) continue;
      final shade = range(0.82, 1.15);
      tufts.place(
        x,
        terrainHeight(x, z),
        z,
        yaw: range(0, math.pi * 2),
        scale: range(0.9, 2.1),
        color: vm.Vector4(shade * range(0.9, 1.1), shade, shade * 0.9, 1),
      );
      made++;
    }

    // Flowers grow in drifts.
    final driftCount = (46 * settings.scatterDensity).round();
    for (var drift = 0; drift < driftCount; drift++) {
      final cx = range(-45, 45);
      final cz = range(-75, 22);
      final which = flowers[random.nextInt(2)];
      final size = 4 + random.nextInt(7);
      for (var i = 0; i < size; i++) {
        final a = range(0, math.pi * 2);
        final r = range(0, 1.0) * range(0.4, 2.2);
        final x = cx + math.cos(a) * r, z = cz + math.sin(a) * r;
        if (!allowed(x, z)) continue;
        which.place(
          x,
          terrainHeight(x, z),
          z,
          yaw: range(0, math.pi * 2),
          scale: range(0.9, 1.7),
        );
      }
    }
  }

  /// Advances the moving scenery by [dt] real seconds and follows the
  /// camera for view-dependent effects.
  void update(double dt, vm.Vector3 eye, vm.Vector3 target) {
    _time += dt;
    for (final cloud in _clouds) {
      cloud.advance(dt);
    }
    final rotor = _rotor;
    if (rotor != null) {
      _rotorAngle = (_rotorAngle + dt * 0.55) % (math.pi * 2);
      rotor.localTransform = _rotorBase! * vm.Matrix4.rotationZ(_rotorAngle);
    }
    materials.sky.parameters.setFloat('cloud_drift', _time * 0.004);

    final scene = _scene;
    if (scene != null && settings.depthOfField) {
      scene.depthOfField.focusDistance = (target - eye).length;
    }
  }

  void dispose() => detach();
}

class _Cloud {
  _Cloud(
    this.node, {
    required this.x,
    required this.y,
    required this.z,
    required this.scale,
    required this.yaw,
    required this.speed,
  });

  static const double wrap = 420.0;

  final Node node;
  double x;
  final double y;
  final double z;
  final double scale;
  final double yaw;
  final double speed;

  void advance(double dt) {
    x += speed * dt;
    if (x > wrap) x -= 2 * wrap;
    apply();
  }

  void apply() {
    node.localTransform = vm.Matrix4.compose(
      vm.Vector3(x, y, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw),
      vm.Vector3.all(scale),
    );
  }
}
