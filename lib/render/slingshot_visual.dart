import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/visuals.dart';

/// A damped spring that carries the empty pouch back to rest after release:
/// it shoots forward through the fork, overshoots and wobbles to a stop.
///
/// Plain math, so it can be tested without a renderer.
class PouchSpring {
  PouchSpring({this.frequency = 34.0, this.damping = 0.2});

  /// Natural frequency in radians per second.
  final double frequency;

  /// Damping ratio; below 1 the pouch overshoots and wobbles.
  final double damping;

  final vm.Vector3 position = vm.Vector3.zero();
  final vm.Vector3 velocity = vm.Vector3.zero();
  final vm.Vector3 rest = vm.Vector3.zero();
  bool active = false;

  /// Starts the snap-back from [from].
  void releaseFrom(vm.Vector3 from) {
    position.setFrom(from);
    velocity.setZero();
    active = true;
  }

  /// Puts the pouch at rest with no motion.
  void settle() {
    position.setFrom(rest);
    velocity.setZero();
    active = false;
  }

  /// Advances by [dt] seconds. Returns whether it is still moving.
  bool step(double dt) {
    if (!active) return false;
    // Fixed small steps keep a stiff spring stable at any frame rate.
    var remaining = math.min(dt, 0.1);
    const h = 1 / 480;
    final w2 = frequency * frequency;
    final c = 2 * damping * frequency;
    while (remaining > 0) {
      final s = math.min(h, remaining);
      remaining -= s;
      velocity
        ..x += (-w2 * (position.x - rest.x) - c * velocity.x) * s
        ..y += (-w2 * (position.y - rest.y) - c * velocity.y) * s
        ..z += (-w2 * (position.z - rest.z) - c * velocity.z) * s;
      position
        ..x += velocity.x * s
        ..y += velocity.y * s
        ..z += velocity.z * s;
    }
    if (position.distanceToSquared(rest) < 1e-6 && velocity.length2 < 4e-4) {
      settle();
    }
    return active;
  }
}

/// The big slingshot: the kit's fork, plus two elastic bands and a leather
/// pouch that follow the player's pull and snap back on release.
class StylizedSlingshot implements SlingshotVisual {
  StylizedSlingshot({
    required Node? model,
    required Node? pouch,
    required Material bandMaterial,
    required Material fallbackMaterial,
    this.rockSeat = 0.2488,
  }) {
    if (model != null) {
      node.add(model);
      _tipL = _marker(model, 'tip_L', vm.Vector3(-0.75, 3.0, 0));
      _tipR = _marker(model, 'tip_R', vm.Vector3(0.75, 3.0, 0));
      _rest = _marker(model, 'rest', vm.Vector3(0, 2.92, 0.32));
    } else {
      // Stand-in fork: a post and two prongs.
      _tipL = vm.Vector3(-0.75, 3.0, 0);
      _tipR = vm.Vector3(0.75, 3.0, 0);
      _rest = vm.Vector3(0, 2.92, 0.32);
      node.add(_fallbackFork(fallbackMaterial));
    }
    _spring.rest.setFrom(_rest);
    _spring.settle();

    _pouch = pouch ??
        Node(
          name: 'pouch_stand_in',
          mesh: Mesh(CuboidGeometry(vm.Vector3(0.5, 0.36, 0.08)), fallbackMaterial),
        );
    node.add(_pouch);

    _positions = Float32List(2 * _stations * _ring * 3);
    _normals = Float32List(2 * _stations * _ring * 3);
    final indices = <int>[];
    for (var band = 0; band < 2; band++) {
      final base = band * _stations * _ring;
      for (var s = 0; s < _stations - 1; s++) {
        for (var k = 0; k < _ring; k++) {
          final a = base + s * _ring + k;
          final b = base + s * _ring + (k + 1) % _ring;
          final c = a + _ring;
          final d = b + _ring;
          indices
            ..add(a)
            ..add(b)
            ..add(c)
            ..add(b)
            ..add(d)
            ..add(c);
        }
      }
    }
    _restLength = (_bandEnd(-1, _rest) - _tipL).length;
    _fillBands(_rest);
    _bandGeometry = MeshGeometry.fromArrays(
      positions: _positions,
      normals: _normals,
      indices: indices,
      storage: GeometryStorage.updatable,
    );
    _bands = Node(name: 'bands', mesh: Mesh(_bandGeometry, bandMaterial))
      ..addComponent(_SlingshotDriver(this));
    node.add(_bands);
    _apply(_rest);
  }

  static const int _stations = 9;
  static const int _ring = 6;
  static const double _pouchHalfWidth = 0.25;

  @override
  final Node node = Node(name: 'slingshot');

  late final vm.Vector3 _tipL, _tipR, _rest;
  late final Node _pouch;
  late final Node _bands;
  late final MeshGeometry _bandGeometry;
  late final Float32List _positions, _normals;
  late final double _restLength;

  /// How far in front of the pouch's origin the rock's center sits (from
  /// the art kit's manifest).
  final double rockSeat;
  final PouchSpring _spring = PouchSpring();

  // The pouch frame, kept between frames to avoid allocating.
  final vm.Vector3 _launch = vm.Vector3.zero();
  final vm.Vector3 _side = vm.Vector3.zero();
  final vm.Vector3 _up = vm.Vector3.zero();
  final vm.Vector3 _origin = vm.Vector3.zero();

  static vm.Vector3 _marker(Node model, String name, vm.Vector3 fallback) {
    final marker = model.getChildByName(name);
    if (marker == null) {
      debugPrint('[render] WARNING: slingshot has no "$name" node; using $fallback');
      return fallback;
    }
    // The slingshot is not in a scene yet and its root is at identity, so
    // this is the marker's place in slingshot space.
    return marker.globalTransform.getTranslation();
  }

  static Node _fallbackFork(Material material) {
    debugPrint('[render] WARNING: no model "slingshot"; using a stand-in fork');
    final fork = Node(name: 'slingshot_stand_in');
    fork.add(
      Node(
        mesh: Mesh(CylinderGeometry(bottomRadius: 0.22, topRadius: 0.2, height: 1.8, radialSegments: 12), material),
      )..position = vm.Vector3(0, 0.9, 0),
    );
    for (final side in const [-1.0, 1.0]) {
      fork.add(
        Node(
          mesh: Mesh(CylinderGeometry(bottomRadius: 0.16, topRadius: 0.13, height: 1.5, radialSegments: 12), material),
        )..localTransform = vm.Matrix4.compose(
          vm.Vector3(side * 0.4, 2.35, 0),
          vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), -side * 0.5),
          vm.Vector3.all(1),
        ),
      );
    }
    return fork;
  }

  vm.Vector3 _toWorld(vm.Vector3 local) => node.globalTransform.transformed3(local);

  @override
  vm.Vector3 get restPosition => _toWorld(_rest);

  @override
  vm.Vector3 get tipLeft => _toWorld(_tipL);

  @override
  vm.Vector3 get tipRight => _toWorld(_tipR);

  @override
  void setPull(vm.Vector3 pouchPosition) {
    final local = vm.Matrix4.inverted(node.globalTransform).transformed3(pouchPosition);
    _spring
      ..active = false
      ..position.setFrom(local)
      ..velocity.setZero();
    _apply(local);
  }

  @override
  void release() {
    _spring.releaseFrom(_spring.position);
  }

  @override
  void reset() {
    _spring.settle();
    _apply(_rest);
  }

  void _tick(double dt) {
    if (!_spring.active) return;
    _spring.step(dt);
    _apply(_spring.position);
  }

  // Where the band on [side] (-1 left, +1 right) meets the pouch when the
  // rock seat is at [seat]. Leaves the pouch frame in the scratch fields.
  vm.Vector3 _bandEnd(double side, vm.Vector3 seat) {
    // The pouch faces the fork. Leaning the aim toward straight ahead keeps
    // it from flipping around as it swings through the fork on release.
    _launch
      ..setValues(
        (_tipL.x + _tipR.x) * 0.5 - seat.x,
        (_tipL.y + _tipR.y) * 0.5 - seat.y,
        (_tipL.z + _tipR.z) * 0.5 - seat.z - 1.2,
      )
      ..normalize();
    // Pouch axes: its +Z points back at the player, +X to the player's right.
    _side
      ..setValues(-_launch.z, 0, _launch.x)
      ..normalize();
    // up = back × side, with back = -launch.
    _up.setValues(
      -_launch.y * _side.z + _launch.z * _side.y,
      -_launch.z * _side.x + _launch.x * _side.z,
      -_launch.x * _side.y + _launch.y * _side.x,
    );
    _origin.setValues(
      seat.x - _launch.x * rockSeat,
      seat.y - _launch.y * rockSeat,
      seat.z - _launch.z * rockSeat,
    );
    return vm.Vector3(
      _origin.x + _side.x * side * _pouchHalfWidth,
      _origin.y + _side.y * side * _pouchHalfWidth,
      _origin.z + _side.z * side * _pouchHalfWidth,
    );
  }

  void _fillBands(vm.Vector3 seat) {
    for (var band = 0; band < 2; band++) {
      final tip = band == 0 ? _tipL : _tipR;
      final end = _bandEnd(band == 0 ? -1 : 1, seat);
      final along = end - tip;
      final length = math.max(along.length, 1e-4);
      along.scale(1 / length);
      // Rubber thins as it stretches and hangs in a curve when slack.
      final stretch = length / _restLength;
      final thickness = (1 / math.sqrt(stretch)).clamp(0.62, 1.15);
      final slack = math.max(0.0, _restLength - length);
      final sag = math.sqrt(slack * length) * 0.3;
      // A frame around the band: "wide" is the strap's tall side.
      final wide = vm.Vector3(0, 1, 0) - along * along.y;
      if (wide.length2 < 1e-6) wide.setValues(1, 0, 0);
      wide.normalize();
      final thin = along.cross(wide);
      const halfWide = 0.10;
      const halfThin = 0.05;
      final base = band * _stations * _ring * 3;
      for (var s = 0; s < _stations; s++) {
        final t = s / (_stations - 1);
        final cx = tip.x + (end.x - tip.x) * t;
        final cy = tip.y + (end.y - tip.y) * t - 4 * sag * t * (1 - t);
        final cz = tip.z + (end.z - tip.z) * t;
        for (var k = 0; k < _ring; k++) {
          final a = k * math.pi * 2 / _ring;
          final cw = math.cos(a), st = math.sin(a);
          final o = base + (s * _ring + k) * 3;
          final w = halfWide * thickness * cw, n = halfThin * thickness * st;
          _positions[o] = cx + wide.x * w + thin.x * n;
          _positions[o + 1] = cy + wide.y * w + thin.y * n;
          _positions[o + 2] = cz + wide.z * w + thin.z * n;
          // Normal of an ellipse: each axis weighted by the other's radius.
          var nx = wide.x * cw * halfThin + thin.x * st * halfWide;
          var ny = wide.y * cw * halfThin + thin.y * st * halfWide;
          var nz = wide.z * cw * halfThin + thin.z * st * halfWide;
          final nl = math.sqrt(nx * nx + ny * ny + nz * nz);
          nx /= nl;
          ny /= nl;
          nz /= nl;
          _normals[o] = nx;
          _normals[o + 1] = ny;
          _normals[o + 2] = nz;
        }
      }
    }
  }

  void _apply(vm.Vector3 seat) {
    _fillBands(seat);
    _bandGeometry
      ..updatePositions(_positions)
      ..updateNormals(_normals);
    // _fillBands ends on the right band, leaving the pouch frame current.
    _pouch.localTransform = vm.Matrix4(
      _side.x, _side.y, _side.z, 0, //
      _up.x, _up.y, _up.z, 0, //
      -_launch.x, -_launch.y, -_launch.z, 0, //
      _origin.x, _origin.y, _origin.z, 1,
    );
  }
}

// Runs the snap-back on the scene's clock.
class _SlingshotDriver extends Component {
  _SlingshotDriver(this.slingshot);

  final StylizedSlingshot slingshot;

  @override
  void update(double deltaSeconds) => slingshot._tick(deltaSeconds);
}
