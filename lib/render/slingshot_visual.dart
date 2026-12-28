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

  /// Whether the pouch is on its way back to [rest].
  bool isActive = false;

  /// One [step] simulates at most this long, however late the frame is.
  static const double _longestStepSeconds = 0.1;

  /// The spring moves in slices this short.
  static const double _sliceSeconds = 1 / 480;

  /// Within 1 mm of rest and slower than 2 cm/s, the pouch has arrived.
  /// Both limits are squared, to compare against squared lengths.
  static const double _arrivedDistanceSquared = 1e-6;
  static const double _arrivedSpeedSquared = 4e-4;

  /// Starts the snap-back from [from].
  void releaseFrom(vm.Vector3 from) {
    position.setFrom(from);
    velocity.setZero();
    isActive = true;
  }

  /// Puts the pouch at rest with no motion.
  void settle() {
    position.setFrom(rest);
    velocity.setZero();
    isActive = false;
  }

  /// Advances by [dt] seconds. Returns whether it is still moving.
  bool step(double dt) {
    if (!isActive) return false;
    // Fixed small steps keep a stiff spring stable at any frame rate.
    var remaining = math.min(dt, _longestStepSeconds);
    final stiffness = frequency * frequency;
    final dampingRate = 2 * damping * frequency;
    while (remaining > 0) {
      final slice = math.min(_sliceSeconds, remaining);
      remaining -= slice;
      velocity
        ..x +=
            (-stiffness * (position.x - rest.x) - dampingRate * velocity.x) *
            slice
        ..y +=
            (-stiffness * (position.y - rest.y) - dampingRate * velocity.y) *
            slice
        ..z +=
            (-stiffness * (position.z - rest.z) - dampingRate * velocity.z) *
            slice;
      position
        ..x += velocity.x * slice
        ..y += velocity.y * slice
        ..z += velocity.z * slice;
    }
    if (position.distanceToSquared(rest) < _arrivedDistanceSquared &&
        velocity.length2 < _arrivedSpeedSquared) {
      settle();
    }
    return isActive;
  }
}

/// The big slingshot: the kit's fork, plus two elastic bands and a leather
/// pouch that follow the player's pull and snap back on release.
///
/// Inside this class positions are in the slingshot's own space (relative
/// to [node]) unless a name says "world".
class StylizedSlingshot implements SlingshotVisual {
  StylizedSlingshot({
    required Node? model,
    required Node? pouch,
    required Material bandMaterial,
    required Material fallbackMaterial,
    this.rockSeatDistance = 0.2488,
  }) {
    if (model != null) {
      node.add(model);
      _tipLeft = _markerPosition(model, 'tip_L', _standInTipLeft());
      _tipRight = _markerPosition(model, 'tip_R', _standInTipRight());
      _rest = _markerPosition(model, 'rest', _standInRest());
    } else {
      // Stand-in fork: a post and two prongs.
      _tipLeft = _standInTipLeft();
      _tipRight = _standInTipRight();
      _rest = _standInRest();
      node.add(_buildStandInFork(fallbackMaterial));
    }
    _spring.rest.setFrom(_rest);
    _spring.settle();

    _pouch =
        pouch ??
        Node(
          name: 'pouch_stand_in',
          mesh: Mesh(
            CuboidGeometry(vm.Vector3(0.5, 0.36, 0.08)),
            fallbackMaterial,
          ),
        );
    node.add(_pouch);

    _bandPositions = Float32List(_bandVertexCount * 3);
    _bandNormals = Float32List(_bandVertexCount * 3);
    _orientPouch(_rest);
    _restLength = (_pouchEdge(_leftSide) - _tipLeft).length;
    _fillBands();
    _bandGeometry = MeshGeometry.fromArrays(
      positions: _bandPositions,
      normals: _bandNormals,
      indices: _bandTriangleIndices(),
      storage: GeometryStorage.updatable,
    );
    _bands = Node(name: 'bands', mesh: Mesh(_bandGeometry, bandMaterial))
      ..addComponent(_SlingshotDriver(this));
    node.add(_bands);
    _poseFor(_rest);
  }

  // Each band is a tube: rings of vertices spaced evenly from the prong's
  // tip to the pouch, joined by triangles.
  static const int _bandCount = 2;
  static const int _ringsPerBand = 9;
  static const int _verticesPerRing = 6;
  static const int _bandVertexCount =
      _bandCount * _ringsPerBand * _verticesPerRing;

  // The tube is flattened into a strap: taller than it is thick.
  static const double _bandHalfWidth = 0.10;
  static const double _bandHalfThickness = 0.05;

  static const double _pouchHalfWidth = 0.25;

  /// How the two sides of the pouch are told apart, as a step along its
  /// right-pointing axis.
  static const double _leftSide = -1;
  static const double _rightSide = 1;

  /// How far (in meters, toward the target) the point the pouch faces is
  /// moved ahead of the fork.
  static const double _aimForwardLean = 1.2;

  @override
  final Node node = Node(name: 'slingshot');

  /// The tips of the two prongs and the place the rock's center rests.
  late final vm.Vector3 _tipLeft, _tipRight, _rest;
  late final Node _pouch;
  late final Node _bands;
  late final MeshGeometry _bandGeometry;
  late final Float32List _bandPositions, _bandNormals;

  /// Length of a band with the pouch at rest: shorter is slack, longer is
  /// stretched.
  late final double _restLength;

  /// How far in front of the pouch's origin the rock's center sits (from
  /// the art kit's manifest).
  final double rockSeatDistance;
  final PouchSpring _spring = PouchSpring();

  // Where the pouch is and which way it faces, kept between frames to avoid
  // allocating. Written by [_orientPouch].
  final vm.Vector3 _launchDirection = vm.Vector3.zero();
  final vm.Vector3 _pouchRight = vm.Vector3.zero();
  final vm.Vector3 _pouchUp = vm.Vector3.zero();
  final vm.Vector3 _pouchOrigin = vm.Vector3.zero();

  // Where the fork's markers are when the model is missing or lacks them.
  static vm.Vector3 _standInTipLeft() => vm.Vector3(-0.75, 3.0, 0);
  static vm.Vector3 _standInTipRight() => vm.Vector3(0.75, 3.0, 0);
  static vm.Vector3 _standInRest() => vm.Vector3(0, 2.92, 0.32);

  static vm.Vector3 _markerPosition(
    Node model,
    String name,
    vm.Vector3 fallback,
  ) {
    final marker = model.getChildByName(name);
    if (marker == null) {
      debugPrint(
        '[render] WARNING: slingshot has no "$name" node; using $fallback',
      );
      return fallback;
    }
    // The slingshot is not in a scene yet and its root is at identity, so
    // this is the marker's place in slingshot space.
    return marker.globalTransform.getTranslation();
  }

  static Node _buildStandInFork(Material material) {
    debugPrint('[render] WARNING: no model "slingshot"; using a stand-in fork');
    final fork = Node(name: 'slingshot_stand_in');
    final post = Node(
      mesh: Mesh(
        CylinderGeometry(
          bottomRadius: 0.22,
          topRadius: 0.2,
          height: 1.8,
          radialSegments: 12,
        ),
        material,
      ),
    )..position = vm.Vector3(0, 0.9, 0);
    fork.add(post);
    for (final side in const [_leftSide, _rightSide]) {
      final prong = Node(
        mesh: Mesh(
          CylinderGeometry(
            bottomRadius: 0.16,
            topRadius: 0.13,
            height: 1.5,
            radialSegments: 12,
          ),
          material,
        ),
      );
      // Each prong leans outward from the top of the post.
      prong.localTransform = vm.Matrix4.compose(
        vm.Vector3(side * 0.4, 2.35, 0),
        vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), -side * 0.5),
        vm.Vector3.all(1),
      );
      fork.add(prong);
    }
    return fork;
  }

  // Joins every ring of a band to the next ring with two triangles per
  // side of the tube.
  static List<int> _bandTriangleIndices() {
    final indices = <int>[];
    for (var band = 0; band < _bandCount; band++) {
      final firstVertex = band * _ringsPerBand * _verticesPerRing;
      for (var ring = 0; ring < _ringsPerBand - 1; ring++) {
        for (var corner = 0; corner < _verticesPerRing; corner++) {
          final nextCorner = (corner + 1) % _verticesPerRing;
          final here = firstVertex + ring * _verticesPerRing + corner;
          final beside = firstVertex + ring * _verticesPerRing + nextCorner;
          final hereOnNextRing = here + _verticesPerRing;
          final besideOnNextRing = beside + _verticesPerRing;
          indices
            ..add(here)
            ..add(beside)
            ..add(hereOnNextRing)
            ..add(beside)
            ..add(besideOnNextRing)
            ..add(hereOnNextRing);
        }
      }
    }
    return indices;
  }

  vm.Vector3 _toWorld(vm.Vector3 local) =>
      node.globalTransform.transformed3(local);

  @override
  vm.Vector3 get restPosition => _toWorld(_rest);

  @override
  vm.Vector3 get tipLeft => _toWorld(_tipLeft);

  @override
  vm.Vector3 get tipRight => _toWorld(_tipRight);

  @override
  void setPull(vm.Vector3 pouchPosition) {
    final seat = vm.Matrix4.inverted(node.globalTransform)
        .transformed3(pouchPosition);
    _spring
      ..isActive = false
      ..position.setFrom(seat)
      ..velocity.setZero();
    _poseFor(seat);
  }

  @override
  void release() {
    _spring.releaseFrom(_spring.position);
  }

  @override
  void reset() {
    _spring.settle();
    _poseFor(_rest);
  }

  void _advanceSnapBack(double dt) {
    if (!_spring.isActive) return;
    _spring.step(dt);
    _poseFor(_spring.position);
  }

  // Shapes the bands and places the pouch for a rock whose center is at
  // [seat].
  void _poseFor(vm.Vector3 seat) {
    _orientPouch(seat);
    _fillBands();
    _bandGeometry
      ..updatePositions(_bandPositions)
      ..updateNormals(_bandNormals);
    // Columns: the pouch's right, up and back axes, then its origin.
    _pouch.localTransform = vm.Matrix4(
      _pouchRight.x,
      _pouchRight.y,
      _pouchRight.z,
      0, //
      _pouchUp.x,
      _pouchUp.y,
      _pouchUp.z,
      0, //
      -_launchDirection.x,
      -_launchDirection.y,
      -_launchDirection.z,
      0, //
      _pouchOrigin.x,
      _pouchOrigin.y,
      _pouchOrigin.z,
      1,
    );
  }

  // Works out where the pouch is and which way it faces when the rock's
  // center is at [seat].
  void _orientPouch(vm.Vector3 seat) {
    // The pouch faces the fork. Leaning the aim toward straight ahead keeps
    // it from flipping around as it swings through the fork on release.
    _launchDirection
      ..setValues(
        (_tipLeft.x + _tipRight.x) * 0.5 - seat.x,
        (_tipLeft.y + _tipRight.y) * 0.5 - seat.y,
        (_tipLeft.z + _tipRight.z) * 0.5 - seat.z - _aimForwardLean,
      )
      ..normalize();
    // Pouch axes: its +Z points back at the player, +X to the player's right.
    _pouchRight
      ..setValues(-_launchDirection.z, 0, _launchDirection.x)
      ..normalize();
    // up = back × right, with back = -launch.
    _pouchUp.setValues(
      -_launchDirection.y * _pouchRight.z + _launchDirection.z * _pouchRight.y,
      -_launchDirection.z * _pouchRight.x + _launchDirection.x * _pouchRight.z,
      -_launchDirection.x * _pouchRight.y + _launchDirection.y * _pouchRight.x,
    );
    _pouchOrigin.setValues(
      seat.x - _launchDirection.x * rockSeatDistance,
      seat.y - _launchDirection.y * rockSeatDistance,
      seat.z - _launchDirection.z * rockSeatDistance,
    );
  }

  // Where the band on [side] meets the pouch, as [_orientPouch] left it.
  vm.Vector3 _pouchEdge(double side) => vm.Vector3(
    _pouchOrigin.x + _pouchRight.x * side * _pouchHalfWidth,
    _pouchOrigin.y + _pouchRight.y * side * _pouchHalfWidth,
    _pouchOrigin.z + _pouchRight.z * side * _pouchHalfWidth,
  );

  // Writes the vertices of both bands for the pouch as [_orientPouch] left
  // it.
  void _fillBands() {
    _fillBand(0, tip: _tipLeft, end: _pouchEdge(_leftSide));
    _fillBand(1, tip: _tipRight, end: _pouchEdge(_rightSide));
  }

  void _fillBand(int band, {required vm.Vector3 tip, required vm.Vector3 end}) {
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
    final firstOffset = band * _ringsPerBand * _verticesPerRing * 3;
    for (var ring = 0; ring < _ringsPerBand; ring++) {
      // 0 at the prong's tip, 1 at the pouch.
      final wayAlong = ring / (_ringsPerBand - 1);
      // A slack band hangs lowest in the middle, by [sag].
      final droop = 4 * sag * wayAlong * (1 - wayAlong);
      final centerX = tip.x + (end.x - tip.x) * wayAlong;
      final centerY = tip.y + (end.y - tip.y) * wayAlong - droop;
      final centerZ = tip.z + (end.z - tip.z) * wayAlong;
      for (var corner = 0; corner < _verticesPerRing; corner++) {
        final angle = corner * math.pi * 2 / _verticesPerRing;
        final cosine = math.cos(angle), sine = math.sin(angle);
        final offset = firstOffset + (ring * _verticesPerRing + corner) * 3;
        final alongWide = _bandHalfWidth * thickness * cosine;
        final alongThin = _bandHalfThickness * thickness * sine;
        _bandPositions[offset] =
            centerX + wide.x * alongWide + thin.x * alongThin;
        _bandPositions[offset + 1] =
            centerY + wide.y * alongWide + thin.y * alongThin;
        _bandPositions[offset + 2] =
            centerZ + wide.z * alongWide + thin.z * alongThin;
        // Normal of an ellipse: each axis weighted by the other's radius.
        var normalX =
            wide.x * cosine * _bandHalfThickness +
            thin.x * sine * _bandHalfWidth;
        var normalY =
            wide.y * cosine * _bandHalfThickness +
            thin.y * sine * _bandHalfWidth;
        var normalZ =
            wide.z * cosine * _bandHalfThickness +
            thin.z * sine * _bandHalfWidth;
        final normalLength = math.sqrt(
          normalX * normalX + normalY * normalY + normalZ * normalZ,
        );
        normalX /= normalLength;
        normalY /= normalLength;
        normalZ /= normalLength;
        _bandNormals[offset] = normalX;
        _bandNormals[offset + 1] = normalY;
        _bandNormals[offset + 2] = normalZ;
      }
    }
  }
}

// Runs the snap-back on the scene's clock.
class _SlingshotDriver extends Component {
  _SlingshotDriver(this.slingshot);

  final StylizedSlingshot slingshot;

  @override
  void update(double deltaSeconds) => slingshot._advanceSnapBack(deltaSeconds);
}
