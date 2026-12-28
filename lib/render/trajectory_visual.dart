import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/visuals.dart';

/// The aiming arc: a string of glowing dots that march along the predicted
/// path all the way to where the rock is expected to arrive, with one
/// larger dot standing on that spot.
///
/// The camera looks along the arc from behind the slingshot, so dots spaced
/// evenly along the flight would pile into a solid bar at the far end,
/// which is the end the player is judging. They are spaced evenly as the
/// eye sees them instead, and sized by their distance, so the arc reads as
/// the same dotted line from the pouch to the target.
class StylizedTrajectory implements TrajectoryVisual {
  StylizedTrajectory(Material material)
    : _mesh = InstancedMesh(
        geometry: IcosphereGeometry(radius: 0.5, subdivisions: 2),
        material: material,
      ) {
    final zero = vm.Matrix4.zero();
    for (var dot = 0; dot < _dotCount; dot++) {
      _mesh.addInstance(zero);
      // The colors never change: the marching dots a touch see-through,
      // the end marker solid.
      _color.a = dot == _endMarkerIndex ? 1.0 : 0.92;
      _mesh.setInstanceColor(dot, _color);
    }
    node
      ..addComponent(InstancedMeshComponent(_mesh))
      ..shadowCastingMode = ShadowCastingMode.off
      ..visible = false;
  }

  /// One instance per dot: the marching dots first, the end marker last.
  static const int _dotCount = 40;
  static const int _marchingDotCount = _dotCount - 1;
  static const int _endMarkerIndex = _dotCount - 1;

  /// Gap between dots and width of a dot at the pouch end, at the far end,
  /// and of the end marker, all as angles seen from the eye (radians: 0.01
  /// is about 17 pixels of a 900 pixel view through a 30 degree lens).
  static const double _gapRadians = 0.0165;
  static const double _nearDotRadians = 0.0088;
  static const double _farDotRadians = 0.0064;
  static const double _endMarkerRadians = 0.0105;

  /// Dots per second that pass any point of the arc.
  static const double _marchRate = 2.2;

  final Node node = Node(name: 'trajectory');
  final InstancedMesh _mesh;
  final List<vm.Vector3> _points = [];
  int _pointCount = 0;

  /// How far along the arc each point is, as the eye sees it (radians).
  Float32List _pointSeenAlong = Float32List(64);
  final vm.Vector3 _eye = vm.Vector3(0, 5, 12);

  /// How far the dots have marched toward the next dot's place, 0 to 1.
  double _marchPhase = 0;
  bool _isShown = false;
  final vm.Vector4 _color = vm.Vector4(1, 1, 1, 1);

  /// A throwaway node that draws one dot, for compiling the dots' pipeline
  /// ahead of the first aim.
  Node warmUpNode() {
    final probe = InstancedMesh(
      geometry: _mesh.geometry,
      material: _mesh.material,
    )..addInstance(vm.Matrix4.identity());
    return Node(name: 'trajectory_warm')
      ..addComponent(InstancedMeshComponent(probe))
      ..shadowCastingMode = ShadowCastingMode.off;
  }

  @override
  void show(List<vm.Vector3> points) {
    // Copy into our own storage; the caller may reuse its list.
    while (_points.length < points.length) {
      _points.add(vm.Vector3.zero());
    }
    if (_pointSeenAlong.length < points.length) {
      _pointSeenAlong = Float32List(points.length);
    }
    _pointCount = points.length;
    for (var i = 0; i < _pointCount; i++) {
      _points[i].setFrom(points[i]);
    }
    _isShown = _pointCount >= 2;
    node.visible = _isShown;
    if (_isShown) _placeDots();
  }

  @override
  void hide() {
    _isShown = false;
    node.visible = false;
  }

  /// Marches the dots; [dt] in real seconds, [eye] where the camera is.
  void update(double dt, vm.Vector3 eye) {
    _eye.setFrom(eye);
    if (!_isShown) return;
    _marchPhase = (_marchPhase + dt * _marchRate) % 1.0;
    _placeDots();
  }

  void _placeDots() {
    final seenLength = _measureArcAsSeen();
    // The marching dots are one gap apart (closer when the arc is too long
    // for them all).
    final gap = math.max(_gapRadians, seenLength / (_marchingDotCount - 1));
    _mesh.updateInstanceTransforms((transforms) {
      _placeMarchingDots(transforms, seenLength, gap);
      _placeEndMarker(transforms[_endMarkerIndex].storage);
    }, recomputeWinding: false);
  }

  // Fills [_pointSeenAlong] and returns the length of the arc as the eye
  // sees it: the turn of the line of sight from each point to the next,
  // added up.
  double _measureArcAsSeen() {
    final eyeX = _eye.x, eyeY = _eye.y, eyeZ = _eye.z;
    var previousX = 0.0, previousY = 0.0, previousZ = 0.0;
    var seenLength = 0.0;
    for (var i = 0; i < _pointCount; i++) {
      final point = _points[i];
      // The direction from the eye to the point, one unit long.
      var directionX = point.x - eyeX;
      var directionY = point.y - eyeY;
      var directionZ = point.z - eyeZ;
      final distance = math.sqrt(
        directionX * directionX +
            directionY * directionY +
            directionZ * directionZ,
      );
      if (distance > 1e-6) {
        directionX /= distance;
        directionY /= distance;
        directionZ /= distance;
      }
      if (i > 0) {
        // How far apart two unit directions are is, for a small turn, the
        // angle between them.
        final changeX = directionX - previousX;
        final changeY = directionY - previousY;
        final changeZ = directionZ - previousZ;
        seenLength += math.sqrt(
          changeX * changeX + changeY * changeY + changeZ * changeZ,
        );
      }
      _pointSeenAlong[i] = seenLength;
      previousX = directionX;
      previousY = directionY;
      previousZ = directionZ;
    }
    return seenLength;
  }

  void _placeMarchingDots(
    List<vm.Matrix4> transforms,
    double seenLength,
    double gap,
  ) {
    final lastPoint = _pointCount - 1;
    // The stretch of the arc, from one point to the next, the dot is on.
    var segment = 0;
    for (var dot = 0; dot < _marchingDotCount; dot++) {
      final matrix = transforms[dot].storage;
      final dotSeenAlong = (dot + _marchPhase) * gap;
      if (dotSeenAlong >= seenLength) {
        _hideDot(matrix);
        continue;
      }
      while (segment < lastPoint - 1 &&
          _pointSeenAlong[segment + 1] <= dotSeenAlong) {
        segment++;
      }
      final segmentSpan =
          _pointSeenAlong[segment + 1] - _pointSeenAlong[segment];
      final wayAlongSegment = segmentSpan > 1e-9
          ? (dotSeenAlong - _pointSeenAlong[segment]) / segmentSpan
          : 0.0;
      final from = _points[segment], to = _points[segment + 1];
      final x = from.x + (to.x - from.x) * wayAlongSegment;
      final y = from.y + (to.y - from.y) * wayAlongSegment;
      final z = from.z + (to.z - from.z) * wayAlongSegment;
      // Grow in at the pouch and melt into the end marker.
      final growIn = math.min(1.0, dotSeenAlong / gap);
      final meltAway = math.min(1.0, (seenLength - dotSeenAlong) / gap);
      final seenSize =
          _nearDotRadians +
          (_farDotRadians - _nearDotRadians) * dotSeenAlong / seenLength;
      // A dot farther away must be larger to look the same size.
      final size = _distanceFromEye(x, y, z) * seenSize * growIn * meltAway;
      _writeDot(matrix, size, x, y, z);
    }
  }

  void _placeEndMarker(Float32List matrix) {
    final end = _points[_pointCount - 1];
    final size = _distanceFromEye(end.x, end.y, end.z) * _endMarkerRadians;
    _writeDot(matrix, size, end.x, end.y, end.z);
  }

  double _distanceFromEye(double x, double y, double z) => math.sqrt(
    (x - _eye.x) * (x - _eye.x) +
        (y - _eye.y) * (y - _eye.y) +
        (z - _eye.z) * (z - _eye.z),
  );

  // A dot is a ball scaled to [size] and moved to (x, y, z). In a
  // transform's storage, entries 0, 5 and 10 are the scale along the three
  // axes and entries 12 to 14 the position; the rest stay 0 as they began.
  static void _writeDot(
    Float32List matrix,
    double size,
    double x,
    double y,
    double z,
  ) {
    matrix[0] = size;
    matrix[5] = size;
    matrix[10] = size;
    matrix[12] = x;
    matrix[13] = y;
    matrix[14] = z;
    matrix[15] = 1;
  }

  // Scaled to nothing, a dot is not drawn.
  static void _hideDot(Float32List matrix) {
    matrix[0] = 0;
    matrix[5] = 0;
    matrix[10] = 0;
  }
}
