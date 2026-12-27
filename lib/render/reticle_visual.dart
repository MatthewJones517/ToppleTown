import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/visuals.dart';
import 'particles.dart';

/// The aim marker: a ring with four ticks that always faces the camera and
/// keeps its size on screen.
///
/// - idle: cream, breathing slowly.
/// - locked (the arc passes through it): gold, turned an eighth so the
///   ticks make a cross, and closing in as the pull grows, so how hard the
///   sling is drawn can be read right where the player is looking; at full
///   pull it burns orange and throbs.
/// - out of reach: a broken red ring with a bar through it, turning.
///
/// Also the hover marker, a thin pale ring. Every mesh and material is
/// made once; a frame only writes transforms.
class StylizedReticle implements ReticleVisual {
  StylizedReticle({
    required this.material,
    required this.shadeMaterial,
    required this.ghostMaterial,
  }) {
    shadeMaterial.parameters.setVec4(
      'color',
      vm.Vector4(0.13, 0.08, 0.05, 0.82),
    );
    ghostMaterial.parameters.setVec4('color', vm.Vector4(1.0, 1.0, 1.0, 0.5));
    // Over the arc's dots and any glass in the way; the shade under the
    // color.
    shadeMaterial.renderOrder = 20;
    ghostMaterial.renderOrder = 20;
    material.renderOrder = 21;

    _ringShade = _part('reticle_ringshade', _solid(_pad), shadeMaterial);
    _ring = _part('reticle_solid', _solid(0), material);
    _dashesShade = _part('reticle_dashesshade', _broken(_pad), shadeMaterial);
    _dashes = _part('reticle_broken', _broken(0), material);
    _ghost = _part('reticle_ghost', _thinRing(), ghostMaterial);
    node
      ..add(_ringShade)
      ..add(_ring)
      ..add(_dashesShade)
      ..add(_dashes)
      ..shadowCastingMode = ShadowCastingMode.off
      ..visible = false;
    ghostNode
      ..add(_ghost)
      ..shadowCastingMode = ShadowCastingMode.off
      ..visible = false;
    _applyLook();
  }

  final FmatMaterial material;
  final FmatMaterial shadeMaterial;
  final FmatMaterial ghostMaterial;

  final Node node = Node(name: 'reticle');
  final Node ghostNode = Node(name: 'reticle_ghost');
  late final Node _ringShade, _ring, _dashesShade, _dashes, _ghost;

  /// The marker is drawn this share of the way from the eye to its spot
  /// (and shrunk to match, so it looks the same): in front of the surface
  /// it marks instead of half sunk into it.
  static const double _toward = 0.88;

  /// How much wider the dark backing is than the colored shape.
  static const double _pad = 0.05;

  static final vm.Vector4 _cream = vm.Vector4(1.0, 0.95, 0.74, 1.0);
  static final vm.Vector4 _gold = vm.Vector4(1.0, 0.80, 0.16, 1.0);
  static final vm.Vector4 _hot = vm.Vector4(1.0, 0.40, 0.10, 1.0);
  static final vm.Vector4 _red = vm.Vector4(0.96, 0.13, 0.10, 1.0);

  final vm.Vector3 _at = vm.Vector3.zero();
  final vm.Vector3 _ghostAt = vm.Vector3.zero();
  ReticleState _state = ReticleState.idle;
  bool _shown = false;
  bool _ghostShown = false;
  bool _full = false;
  double _size = 1;
  double _pull = 0;
  double _ghostSize = 1;
  double _clock = 0;
  double _turn = 0;
  double _tight = 1;
  double _pop = 0;
  int _look = -1;

  @override
  void show(
    vm.Vector3 position,
    ReticleState state, {
    required double size,
    double pull = 0,
  }) {
    _at.setFrom(position);
    _size = size;
    _pull = pull.clamp(0.0, 1.0);
    final full = state == ReticleState.locked && pull >= 0.985;
    if (!_shown || state != _state || full != _full) {
      // A little kick whenever what it says changes.
      if (_shown) _pop = 1;
      _state = state;
      _full = full;
      _applyLook();
    }
    if (!_shown) {
      _shown = true;
      _tight = 1;
      _turn = state == ReticleState.locked ? math.pi / 4 : 0;
      node.visible = true;
    }
  }

  @override
  void hide() {
    if (!_shown) return;
    _shown = false;
    _pop = 0;
    node.visible = false;
  }

  @override
  void showGhost(vm.Vector3? position, {double size = 1}) {
    if (position == null) {
      if (_ghostShown) {
        _ghostShown = false;
        ghostNode.visible = false;
      }
      return;
    }
    _ghostAt.setFrom(position);
    _ghostSize = size;
    if (!_ghostShown) {
      _ghostShown = true;
      ghostNode.visible = true;
    }
  }

  void _applyLook() {
    final broken = _state == ReticleState.outOfReach;
    final look = broken
        ? 3
        : (_state == ReticleState.idle ? 0 : (_full ? 2 : 1));
    _ring.visible = !broken;
    _ringShade.visible = !broken;
    _dashes.visible = broken;
    _dashesShade.visible = broken;
    if (look == _look) return;
    _look = look;
    material.parameters.setVec4('color', switch (look) {
      0 => _cream,
      1 => _gold,
      2 => _hot,
      _ => _red,
    });
  }

  /// Faces the camera and animates; [dt] in real seconds.
  void update(double dt, vm.Vector3 eye, vm.Vector3 target) {
    if (!_shown && !_ghostShown) return;
    _clock += dt;
    // The camera's right and up.
    var fx = target.x - eye.x, fy = target.y - eye.y, fz = target.z - eye.z;
    final fl = math.sqrt(fx * fx + fy * fy + fz * fz);
    if (fl < 1e-6) return;
    fx /= fl;
    fy /= fl;
    fz /= fl;
    var rx = -fz, rz = fx;
    final rl = math.sqrt(rx * rx + rz * rz);
    if (rl < 1e-6) return;
    rx /= rl;
    rz /= rl;
    final ux = -rz * fy, uy = rz * fx - rx * fz, uz = rx * fy;

    if (_shown) {
      final k = 1 - math.exp(-14 * dt);
      var scale = 1.0;
      switch (_state) {
        case ReticleState.idle:
          _turn += (0 - _turn) * k;
          _tight += (1 - _tight) * k;
          scale = 1 + 0.035 * math.sin(_clock * 3.0);
        case ReticleState.locked:
          _turn += (math.pi / 4 - _turn) * k;
          _tight += (1.0 - 0.3 * _pull - _tight) * k;
          if (_full) scale = 1.12 + 0.09 * math.sin(_clock * 17.0);
        case ReticleState.outOfReach:
          _turn = (_turn + dt * 0.9) % (math.pi * 2);
          _tight += (1.08 - _tight) * k;
      }
      _pop *= math.exp(-9 * dt);
      scale *= _tight * (1 + 0.28 * _pop);
      _place(
        node,
        _at,
        _size * scale,
        _turn,
        eye,
        rx,
        rz,
        ux,
        uy,
        uz,
        fx,
        fy,
        fz,
      );
    }
    if (_ghostShown) {
      _place(
        ghostNode,
        _ghostAt,
        _ghostSize * (0.8 + 0.03 * math.sin(_clock * 5.0)),
        0,
        eye,
        rx,
        rz,
        ux,
        uy,
        uz,
        fx,
        fy,
        fz,
      );
    }
  }

  static void _place(
    Node node,
    vm.Vector3 at,
    double size,
    double turn,
    vm.Vector3 eye,
    double rx,
    double rz,
    double ux,
    double uy,
    double uz,
    double fx,
    double fy,
    double fz,
  ) {
    final s = size * _toward;
    final c = math.cos(turn) * s, n = math.sin(turn) * s;
    final m = node.localTransform.storage;
    // Columns: right and up turned about the view axis, then toward the
    // eye, then the position.
    m[0] = rx * c + ux * n;
    m[1] = uy * n;
    m[2] = rz * c + uz * n;
    m[3] = 0;
    m[4] = ux * c - rx * n;
    m[5] = uy * c;
    m[6] = uz * c - rz * n;
    m[7] = 0;
    m[8] = -fx * s;
    m[9] = -fy * s;
    m[10] = -fz * s;
    m[11] = 0;
    m[12] = eye.x + (at.x - eye.x) * _toward;
    m[13] = eye.y + (at.y - eye.y) * _toward;
    m[14] = eye.z + (at.z - eye.z) * _toward;
    m[15] = 1;
    node.localTransform = node.localTransform;
  }

  /// One of each mesh, visible, for compiling their pipeline ahead of the
  /// first aim.
  Node warmUpNode() {
    final probe = Node(name: 'reticle_warm')
      ..shadowCastingMode = ShadowCastingMode.off;
    for (final part in [_ringShade, _ring, _ghost]) {
      probe.add(Node(mesh: part.mesh));
    }
    return probe;
  }

  static Node _part(String name, MeshGeometry geometry, Material material) =>
      Node(name: name, mesh: Mesh(geometry, material));

  // ------------------------------------------------------------- shapes
  //
  // All flat in the XY plane, facing +Z, 1 across.

  static MeshGeometry _solid(double pad) {
    final shape = _Shape();
    shape.arc(0.5 + pad, 0.405 - pad, 0, math.pi * 2, 48);
    for (var k = 0; k < 4; k++) {
      // Ticks reaching in from the ring.
      shape.bar(k * math.pi / 2, 0.42, 0.24 - pad, 0.075 + pad * 2);
    }
    shape.disc(0.055 + pad, 14);
    return shape.build();
  }

  static MeshGeometry _broken(double pad) {
    final shape = _Shape();
    const dashes = 6;
    const sweep = math.pi * 2 / dashes;
    final trim = pad / 0.45;
    for (var k = 0; k < dashes; k++) {
      final from = k * sweep + sweep * 0.2 - trim;
      shape.arc(0.5 + pad, 0.415 - pad, from, from + sweep * 0.6 + trim * 2, 8);
    }
    // A bar across the middle: no entry.
    shape.slab(-0.2 - pad, -0.045 - pad, 0.2 + pad, 0.045 + pad);
    return shape.build();
  }

  static MeshGeometry _thinRing() {
    final shape = _Shape();
    shape.arc(0.5, 0.445, 0, math.pi * 2, 40);
    shape.disc(0.04, 10);
    return shape.build();
  }
}

class _Shape {
  final List<vm.Vector3> points = [];
  final List<int> faces = [];

  void _quad(vm.Vector3 a, vm.Vector3 b, vm.Vector3 c, vm.Vector3 d) {
    final i = points.length;
    points.addAll([a, b, c, d]);
    faces.addAll([i, i + 1, i + 2, i, i + 2, i + 3]);
  }

  /// Part of a ring between two radii, counter-clockwise from [from] to
  /// [to] (radians, 0 at +X).
  void arc(double outer, double inner, double from, double to, int steps) {
    for (var k = 0; k < steps; k++) {
      final a = from + (to - from) * k / steps;
      final b = from + (to - from) * (k + 1) / steps;
      _quad(
        vm.Vector3(math.cos(a) * inner, math.sin(a) * inner, 0),
        vm.Vector3(math.cos(a) * outer, math.sin(a) * outer, 0),
        vm.Vector3(math.cos(b) * outer, math.sin(b) * outer, 0),
        vm.Vector3(math.cos(b) * inner, math.sin(b) * inner, 0),
      );
    }
  }

  /// A bar along the direction [angle], from radius [from] to [to].
  void bar(double angle, double from, double to, double width) {
    final cx = math.cos(angle), cy = math.sin(angle);
    final sx = -cy * width / 2, sy = cx * width / 2;
    _quad(
      vm.Vector3(cx * to - sx, cy * to - sy, 0),
      vm.Vector3(cx * from - sx, cy * from - sy, 0),
      vm.Vector3(cx * from + sx, cy * from + sy, 0),
      vm.Vector3(cx * to + sx, cy * to + sy, 0),
    );
  }

  void slab(double left, double bottom, double right, double top) {
    _quad(
      vm.Vector3(left, bottom, 0),
      vm.Vector3(right, bottom, 0),
      vm.Vector3(right, top, 0),
      vm.Vector3(left, top, 0),
    );
  }

  void disc(double radius, int steps) {
    final center = points.length;
    points.add(vm.Vector3.zero());
    for (var k = 0; k < steps; k++) {
      final a = k * math.pi * 2 / steps;
      points.add(vm.Vector3(math.cos(a) * radius, math.sin(a) * radius, 0));
    }
    for (var k = 0; k < steps; k++) {
      faces.addAll([center, center + 1 + k, center + 1 + (k + 1) % steps]);
    }
  }

  MeshGeometry build() => buildFacetedGeometry(points, faces);
}
