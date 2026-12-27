/// Plain-primitive visuals: flat-colored boxes, capsule people, a
/// post-and-crossbar slingshot. Exists so the game can be developed and
/// verified before the real art arrives, and as a fallback when it is
/// missing. Sizes come from the catalog, so what you see is what collides.
library;

import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
import 'contract/visuals.dart';

PhysicallyBasedMaterial _flat(
  double r,
  double g,
  double b, {
  double roughness = 0.8,
}) => PhysicallyBasedMaterial()
  ..baseColorFactor = vm.Vector4(r, g, b, 1)
  ..metallicFactor = 0
  ..roughnessFactor = roughness;

class PlaceholderVisuals implements GameVisuals {
  late final Map<BlockKind, List<_Part>> _blockParts;
  late final Map<BlockMaterial, PhysicallyBasedMaterial> _blockMaterials;
  late final Geometry _capsule;
  late final Geometry _faceGeometry;
  late final Geometry _hatGeometry;
  late final Map<VillagerKind, PhysicallyBasedMaterial> _villagerMaterials;
  late final Map<VillagerFace, PhysicallyBasedMaterial> _faceMaterials;
  late final Geometry _rockGeometry;
  late final List<PhysicallyBasedMaterial> _rockMaterials;
  late final Geometry _unitSphere;
  late final Geometry _unitCube;
  late final PhysicallyBasedMaterial _woodDark;
  late final PhysicallyBasedMaterial _band;
  late final PhysicallyBasedMaterial _leather;
  late final PhysicallyBasedMaterial _cliffRock;
  late final PhysicallyBasedMaterial _grass;
  late final Map<_PuffColor, UnlitMaterial> _puffMaterials;
  late final UnlitMaterial _dotMaterial;

  Scene? _scene;
  _PlaceholderSlingshot? _slingshot;
  final List<_Puff> _puffs = [];
  final List<Node> _puffPool = [];
  final math.Random _random = math.Random(3);

  @override
  Future<void> load({void Function(double progress)? onProgress}) async {
    onProgress?.call(0);
    _blockMaterials = {
      BlockMaterial.wood: _flat(0.72, 0.38, 0.12),
      BlockMaterial.stone: _flat(0.37, 0.46, 0.58, roughness: 0.9),
      BlockMaterial.glass: _flat(0.27, 0.77, 0.60, roughness: 0.15),
      BlockMaterial.tnt: _flat(0.78, 0.05, 0.03, roughness: 0.6),
    };
    _blockParts = {
      for (final kind in BlockKind.values)
        kind: switch (kind.shape) {
          BlockShape.box => [
            _Part(CuboidGeometry(kind.size), vm.Matrix4.identity()),
          ],
          BlockShape.roofPrism => _roofParts(kind),
        },
    };
    _capsule = CapsuleGeometry(
      radius: villagerRadius,
      height: villagerHeight - 2 * villagerRadius,
      radialSegments: 20,
      capRings: 6,
    );
    _faceGeometry = SphereGeometry(radius: 0.13, segments: 14, rings: 8);
    _hatGeometry = CylinderGeometry(
      bottomRadius: 0.2,
      topRadius: 0.06,
      height: 0.2,
      radialSegments: 12,
    );
    _villagerMaterials = {
      VillagerKind.farmer: _flat(0.05, 0.21, 0.69),
      VillagerKind.knight: _flat(0.45, 0.50, 0.58, roughness: 0.4),
      VillagerKind.king: _flat(0.20, 0.06, 0.55),
      VillagerKind.jester: _flat(0.02, 0.46, 0.42),
    };
    _faceMaterials = {
      VillagerFace.idle: _flat(1.0, 0.61, 0.35),
      VillagerFace.scared: _flat(1.0, 0.85, 0.05),
      VillagerFace.ko: _flat(0.85, 0.04, 0.04),
    };
    _rockGeometry = SphereGeometry(radius: rockRadius, segments: 16, rings: 10);
    _rockMaterials = [
      _flat(0.20, 0.17, 0.14, roughness: 0.9),
      _flat(0.26, 0.24, 0.22, roughness: 0.9),
      _flat(0.16, 0.15, 0.17, roughness: 0.9),
    ];
    _unitSphere = SphereGeometry(radius: 0.5, segments: 12, rings: 8);
    _unitCube = CuboidGeometry(vm.Vector3(1, 1, 1));
    _woodDark = _flat(0.40, 0.13, 0.03);
    _band = _flat(0.72, 0.51, 0.22, roughness: 0.9);
    _leather = _flat(0.26, 0.07, 0.02, roughness: 0.7);
    _cliffRock = _flat(0.30, 0.25, 0.22, roughness: 0.95);
    _grass = _flat(0.20, 0.42, 0.12, roughness: 0.95);
    UnlitMaterial unlit(double r, double g, double b) =>
        UnlitMaterial()..baseColorFactor = vm.Vector4(r, g, b, 1);
    _puffMaterials = {
      _PuffColor.white: unlit(1, 1, 1),
      _PuffColor.dust: unlit(0.62, 0.52, 0.38),
      _PuffColor.glass: unlit(0.56, 0.94, 0.81),
      _PuffColor.fire: unlit(1.0, 0.45, 0.05),
      _PuffColor.flash: unlit(1.0, 0.9, 0.4),
      _PuffColor.party: unlit(1.0, 0.3, 0.6),
    };
    _dotMaterial = unlit(1, 1, 1);
    onProgress?.call(1);
  }

  static List<_Part> _roofParts(BlockKind kind) {
    // Two ramps back to back: each rises toward the ridge at x = 0.
    final half = WedgeGeometry(
      vm.Vector3(kind.depth, kind.height, kind.width / 2),
    );
    vm.Matrix4 place(double x, double turn) =>
        vm.Matrix4.translation(vm.Vector3(x, -kind.height / 2, 0))
          ..rotateY(turn);
    return [
      _Part(half, place(-kind.width / 4, math.pi / 2)),
      _Part(half, place(kind.width / 4, -math.pi / 2)),
    ];
  }

  @override
  void buildStage(Scene scene) {
    _scene = scene;
    scene.skybox = Skybox(
      GradientSkySource(
        zenithColor: vm.Vector3(0.10, 0.32, 0.75),
        horizonColor: vm.Vector3(0.55, 0.75, 0.95),
        groundColor: vm.Vector3(0.20, 0.42, 0.12),
        sunDirection: vm.Vector3(0.55, 1.0, 0.35),
      ),
    );
    scene.directionalLight = DirectionalLight(
      direction: vm.Vector3(-0.55, -1.0, -0.35),
      intensity: 3.2,
      castsShadow: true,
      shadowMaxDistance: 90,
    );
    scene.add(
      Node(
        name: 'placeholder_ground',
        localTransform: vm.Matrix4.translation(vm.Vector3(0, 0, -15)),
        mesh: Mesh(PlaneGeometry(width: 400, depth: 400), _grass),
      ),
    );
  }

  @override
  Node createBlock(BlockKind kind) {
    final root = Node(name: kind.assetId);
    final material = kind == BlockKind.woodRoof
        ? _woodDark
        : _blockMaterials[kind.material]!;
    for (final part in _blockParts[kind]!) {
      root.add(
        Node(
          localTransform: part.transform.clone(),
          mesh: Mesh(part.geometry, material),
        ),
      );
    }
    return root;
  }

  @override
  VillagerVisual createVillager(VillagerKind kind) =>
      _PlaceholderVillager(this, kind);

  @override
  Node createRock(int variant) {
    final root = Node(name: 'rock');
    root.add(
      Node(
        mesh: Mesh(_rockGeometry, _rockMaterials[variant % rockVariantCount]),
      ),
    );
    return root;
  }

  @override
  Node createStatic(StaticKind kind) {
    final root = Node(name: kind.assetId);
    switch (kind) {
      case StaticKind.platformCliff:
        const turf = 0.08;
        root.add(
          Node(
            localTransform: vm.Matrix4.translation(
              vm.Vector3(0, -(platformCliffDepth + turf) / 2, 0),
            ),
            mesh: Mesh(
              CylinderGeometry(
                bottomRadius: platformCliffRadius * 0.92,
                topRadius: platformCliffRadius,
                height: platformCliffDepth - turf,
                radialSegments: 28,
              ),
              _cliffRock,
            ),
          ),
        );
        root.add(
          Node(
            localTransform: vm.Matrix4.translation(vm.Vector3(0, -turf / 2, 0)),
            mesh: Mesh(
              CylinderGeometry(
                bottomRadius: platformCliffRadius,
                topRadius: platformCliffRadius,
                height: turf,
                radialSegments: 28,
              ),
              _grass,
            ),
          ),
        );
    }
    return root;
  }

  @override
  SlingshotVisual createSlingshot() =>
      _slingshot = _PlaceholderSlingshot(_unitCube, _woodDark, _band, _leather);

  @override
  TrajectoryVisual createTrajectory(Scene scene) =>
      _PlaceholderTrajectory(scene, _unitSphere, _dotMaterial);

  @override
  ReticleVisual createReticle(Scene scene) =>
      _PlaceholderReticle(scene, _unitSphere, _dotMaterial);

  // ------------------------------------------------------------- effects

  void _puff(
    vm.Vector3 position,
    double size,
    _PuffColor color, {
    double seconds = 0.35,
    vm.Vector3? drift,
    double delay = 0,
  }) {
    final scene = _scene;
    if (scene == null || _puffs.length > 80) return;
    final node = _puffPool.isNotEmpty
        ? _puffPool.removeLast()
        : Node(name: 'puff');
    node.mesh = Mesh(_unitSphere, _puffMaterials[color]!);
    node.visible = false;
    scene.add(node);
    _puffs.add(
      _Puff(
        node,
        position.clone(),
        size,
        seconds,
        drift ?? vm.Vector3.zero(),
        -delay,
      ),
    );
  }

  vm.Vector3 _scatter(double spread) => vm.Vector3(
    (_random.nextDouble() - 0.5) * spread,
    _random.nextDouble() * spread * 0.6,
    (_random.nextDouble() - 0.5) * spread,
  );

  @override
  void impact(vm.Vector3 position, double speed, BlockMaterial? material) {
    if (speed < 5) return;
    _puff(position, 0.25 + speed * 0.025, _PuffColor.dust, seconds: 0.3);
  }

  @override
  void blockShattered(BlockKind kind, vm.Matrix4 worldTransform) {
    final center = worldTransform.getTranslation();
    for (var i = 0; i < 7; i++) {
      final offset = _scatter(kind.width);
      _puff(
        center + offset,
        0.25,
        _PuffColor.glass,
        seconds: 0.45,
        drift: offset * 3,
      );
    }
  }

  @override
  void villagerPoof(vm.Vector3 position) {
    _puff(position, 1.1, _PuffColor.white, seconds: 0.4);
    for (var i = 0; i < 5; i++) {
      final offset = _scatter(0.8);
      _puff(
        position + offset,
        0.4,
        _PuffColor.white,
        seconds: 0.5,
        drift: offset * 2.5,
      );
    }
  }

  @override
  void explosion(vm.Vector3 position, double radius) {
    _puff(position, radius * 1.1, _PuffColor.flash, seconds: 0.22);
    _puff(position, radius * 0.9, _PuffColor.fire, seconds: 0.5);
    for (var i = 0; i < 8; i++) {
      final offset = _scatter(radius);
      _puff(
        position + offset * 0.4,
        0.7,
        _PuffColor.fire,
        seconds: 0.6,
        drift: offset * 2,
      );
    }
  }

  @override
  void rockLaunched(Node rock) {}

  @override
  void celebrate(vm.Vector3 position) {
    for (var i = 0; i < 16; i++) {
      final offset = _scatter(8)..y += 3;
      _puff(
        position + offset,
        0.7,
        i.isEven ? _PuffColor.party : _PuffColor.flash,
        seconds: 0.7,
        drift: vm.Vector3(0, 1.5, 0),
        delay: i * 0.09,
      );
    }
  }

  @override
  void update(
    double dt, {
    required vm.Vector3 eye,
    required vm.Vector3 target,
  }) {
    _slingshot?.update(dt);
    for (var i = _puffs.length - 1; i >= 0; i--) {
      final puff = _puffs[i];
      puff.age += dt;
      if (puff.age < 0) continue;
      final t = puff.age / puff.seconds;
      if (t >= 1) {
        puff.node.detach();
        _puffPool.add(puff.node);
        _puffs.removeAt(i);
        continue;
      }
      // Pop out fast, shrink away.
      final scale = puff.size * math.sin(math.pi * math.pow(t, 0.6));
      puff.node.visible = true;
      puff.node.localTransform = vm.Matrix4.compose(
        puff.position + puff.drift * puff.age,
        vm.Quaternion.identity(),
        vm.Vector3.all(math.max(scale, 0.001)),
      );
    }
  }

  @override
  void dispose() {
    for (final puff in _puffs) {
      puff.node.detach();
    }
    _puffs.clear();
  }
}

class _Part {
  _Part(this.geometry, this.transform);
  final Geometry geometry;
  final vm.Matrix4 transform;
}

enum _PuffColor { white, dust, glass, fire, flash, party }

class _Puff {
  _Puff(
    this.node,
    this.position,
    this.size,
    this.seconds,
    this.drift,
    this.age,
  );
  final Node node;
  final vm.Vector3 position;
  final double size;
  final double seconds;
  final vm.Vector3 drift;
  double age;
}

class _PlaceholderVillager implements VillagerVisual {
  _PlaceholderVillager(PlaceholderVisuals visuals, VillagerKind kind)
    : _visuals = visuals,
      node = Node(name: kind.assetId) {
    node.add(
      Node(mesh: Mesh(visuals._capsule, visuals._villagerMaterials[kind]!)),
    );
    // The face: a ball on the front (+Z) whose color is the expression.
    _face = Node(
      localTransform: vm.Matrix4.translation(vm.Vector3(0, 0.17, 0.22)),
      mesh: Mesh(
        visuals._faceGeometry,
        visuals._faceMaterials[VillagerFace.idle]!,
      ),
    );
    node.add(_face);
    node.add(
      Node(
        localTransform: vm.Matrix4.translation(vm.Vector3(0, 0.5, 0)),
        mesh: Mesh(visuals._hatGeometry, visuals._woodDark),
      ),
    );
  }

  final PlaceholderVisuals _visuals;
  late final Node _face;

  @override
  final Node node;

  @override
  void setFace(VillagerFace face) {
    _face.mesh = Mesh(_visuals._faceGeometry, _visuals._faceMaterials[face]!);
  }
}

class _PlaceholderSlingshot implements SlingshotVisual {
  _PlaceholderSlingshot(
    Geometry cube,
    Material wood,
    Material band,
    Material leather,
  ) : node = Node(name: 'slingshot') {
    void beam(double x, double y, double z, double w, double h, double d) {
      node.add(
        Node(
          localTransform: vm.Matrix4.compose(
            vm.Vector3(x, y, z),
            vm.Quaternion.identity(),
            vm.Vector3(w, h, d),
          ),
          mesh: Mesh(cube, wood),
        ),
      );
    }

    // Sizes differ on purpose so no two faces share a plane (z-fighting).
    beam(0, 0.925, 0, 0.36, 1.85, 0.36); // post
    beam(0, 2.0, 0, 1.84, 0.3, 0.3); // crossbar
    beam(-0.75, 2.575, 0, 0.26, 0.85, 0.26); // left prong
    beam(0.75, 2.575, 0, 0.26, 0.85, 0.26); // right prong
    _bandLeft = Node(mesh: Mesh(cube, band));
    _bandRight = Node(mesh: Mesh(cube, band));
    _pouchNode = Node(mesh: Mesh(cube, leather));
    node
      ..add(_bandLeft)
      ..add(_bandRight)
      ..add(_pouchNode);
    _pouch.setFrom(restPosition);
    _apply();
  }

  @override
  final Node node;

  late final Node _bandLeft;
  late final Node _bandRight;
  late final Node _pouchNode;

  final vm.Vector3 _pouch = vm.Vector3.zero();
  final vm.Vector3 _velocity = vm.Vector3.zero();
  bool _springing = false;

  @override
  vm.Vector3 get restPosition => vm.Vector3(0, 2.92, 0.32);

  @override
  vm.Vector3 get tipLeft => vm.Vector3(-0.75, 3.0, 0);

  @override
  vm.Vector3 get tipRight => vm.Vector3(0.75, 3.0, 0);

  @override
  void setPull(vm.Vector3 pouchPosition) {
    _springing = false;
    _pouch.setFrom(pouchPosition);
    _apply();
  }

  @override
  void release() {
    // Snap forward from wherever the pouch is and ring a little.
    _velocity.setFrom((restPosition - _pouch) * 30);
    _springing = true;
  }

  @override
  void reset() {
    _springing = false;
    _pouch.setFrom(restPosition);
    _apply();
  }

  void update(double dt) {
    if (!_springing || dt <= 0) return;
    const stiffness = 900.0;
    const damping = 14.0;
    final rest = restPosition;
    var remaining = math.min(dt, 0.05);
    while (remaining > 0) {
      final h = math.min(remaining, 1 / 240);
      remaining -= h;
      _velocity
        ..add((rest - _pouch) * (stiffness * h))
        ..scale(1 - damping * h);
      _pouch.add(_velocity * h);
    }
    if (_velocity.length2 < 0.01 && _pouch.distanceToSquared(rest) < 1e-4) {
      _springing = false;
      _pouch.setFrom(rest);
    }
    _apply();
  }

  void _apply() {
    _stretch(_bandLeft, tipLeft, _pouch + vm.Vector3(-0.2, 0, 0));
    _stretch(_bandRight, tipRight, _pouch + vm.Vector3(0.2, 0, 0));
    _pouchNode.localTransform = vm.Matrix4.compose(
      _pouch,
      vm.Quaternion.identity(),
      vm.Vector3(0.5, 0.36, 0.1),
    );
  }

  static void _stretch(Node band, vm.Vector3 from, vm.Vector3 to) {
    const thickness = 0.07;
    final along = to - from;
    final length = math.max(along.length, 1e-4);
    final z = along / length;
    var x = vm.Vector3(0, 1, 0).cross(z);
    if (x.length2 < 1e-8) x = vm.Vector3(1, 0, 0);
    x.normalize();
    final y = z.cross(x);
    final middle = (from + to) * 0.5;
    band.localTransform = vm.Matrix4.columns(
      vm.Vector4(x.x * thickness, x.y * thickness, x.z * thickness, 0),
      vm.Vector4(y.x * thickness, y.y * thickness, y.z * thickness, 0),
      vm.Vector4(z.x * length, z.y * length, z.z * length, 0),
      vm.Vector4(middle.x, middle.y, middle.z, 1),
    );
  }
}

/// A plain ball on the aim point, smaller while it is out of reach, and a
/// smaller one still under a hovering pointer.
class _PlaceholderReticle implements ReticleVisual {
  _PlaceholderReticle(Scene scene, Geometry sphere, Material material) {
    _marker = Node(mesh: Mesh(sphere, material))..visible = false;
    _ghost = Node(mesh: Mesh(sphere, material))..visible = false;
    scene
      ..add(_marker)
      ..add(_ghost);
  }

  late final Node _marker;
  late final Node _ghost;
  final vm.Vector3 _scale = vm.Vector3.zero();

  @override
  void show(
    vm.Vector3 position,
    ReticleState state, {
    required double size,
    double pull = 0,
  }) {
    final width =
        size *
        switch (state) {
          ReticleState.idle => 0.5,
          ReticleState.locked => 0.5 + 0.3 * pull,
          ReticleState.outOfReach => 0.25,
        };
    _marker
      ..visible = true
      ..localTransform = vm.Matrix4.compose(
        position,
        vm.Quaternion.identity(),
        _scale..setValues(width, width, width),
      );
  }

  @override
  void hide() => _marker.visible = false;

  @override
  void showGhost(vm.Vector3? position, {double size = 1}) {
    if (position == null) {
      _ghost.visible = false;
      return;
    }
    _ghost
      ..visible = true
      ..localTransform = vm.Matrix4.compose(
        position,
        vm.Quaternion.identity(),
        _scale..setValues(size * 0.2, size * 0.2, size * 0.2),
      );
  }
}

class _PlaceholderTrajectory implements TrajectoryVisual {
  _PlaceholderTrajectory(Scene scene, Geometry sphere, Material material) {
    _root = Node(name: 'trajectory');
    for (var i = 0; i < _maxDots; i++) {
      final dot = Node(mesh: Mesh(sphere, material))..visible = false;
      _dots.add(dot);
      _root.add(dot);
    }
    scene.add(_root);
  }

  static const int _maxDots = 32;
  late final Node _root;
  final List<Node> _dots = [];

  @override
  void show(List<vm.Vector3> points) {
    // The first point is the rock itself.
    for (var i = 0; i < _maxDots; i++) {
      final dot = _dots[i];
      final index = i + 1;
      if (index >= points.length) {
        dot.visible = false;
        continue;
      }
      final size = 0.2 * (1 - 0.6 * index / points.length);
      dot.visible = true;
      dot.localTransform = vm.Matrix4.compose(
        points[index],
        vm.Quaternion.identity(),
        vm.Vector3.all(size),
      );
    }
  }

  @override
  void hide() {
    for (final dot in _dots) {
      dot.visible = false;
    }
  }
}
