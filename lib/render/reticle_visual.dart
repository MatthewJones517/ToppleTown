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

    _ringShade = _meshNode(
      'reticle_ringshade',
      _solidRingGeometry(_shadePad),
      shadeMaterial,
    );
    _ring = _meshNode('reticle_solid', _solidRingGeometry(0), material);
    _dashesShade = _meshNode(
      'reticle_dashesshade',
      _brokenRingGeometry(_shadePad),
      shadeMaterial,
    );
    _dashes = _meshNode('reticle_broken', _brokenRingGeometry(0), material);
    _ghost = _meshNode('reticle_ghost', _thinRingGeometry(), ghostMaterial);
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
  static const double _shareOfWayFromEye = 0.88;

  /// How much wider the dark backing is than the colored shape.
  static const double _shadePad = 0.05;

  /// From this pull on, the sling counts as fully drawn.
  static const double _fullPullThreshold = 0.985;

  /// The eighth of a turn that makes the locked marker's ticks a cross.
  static const double _lockedTurnRadians = math.pi / 4;

  /// How fast the turn and the tightness settle on a new value, and how
  /// fast a kick dies away (per second; higher is faster).
  static const int _settleRate = 14;
  static const int _kickDecayRate = 9;

  /// How much larger than usual the marker is at the start of a kick.
  static const double _kickGrowth = 0.28;

  /// How much smaller the locked marker is at full pull than at no pull.
  static const double _fullPullShrink = 0.3;

  /// The out-of-reach marker: a little larger than usual, turning at this
  /// many radians per second.
  static const double _outOfReachTightness = 1.08;
  static const double _outOfReachTurnRate = 0.9;

  static final vm.Vector4 _cream = vm.Vector4(1.0, 0.95, 0.74, 1.0);
  static final vm.Vector4 _gold = vm.Vector4(1.0, 0.80, 0.16, 1.0);
  static final vm.Vector4 _hot = vm.Vector4(1.0, 0.40, 0.10, 1.0);
  static final vm.Vector4 _red = vm.Vector4(0.96, 0.13, 0.10, 1.0);

  final vm.Vector3 _position = vm.Vector3.zero();
  final vm.Vector3 _ghostPosition = vm.Vector3.zero();
  ReticleState _state = ReticleState.idle;
  bool _isShown = false;
  bool _isGhostShown = false;
  bool _isFullPull = false;
  double _size = 1;
  double _pull = 0;
  double _ghostSize = 1;

  /// Seconds either marker has been on screen; drives the pulsing.
  double _clockSeconds = 0;

  /// How far the marker is turned about the line of sight.
  double _turnRadians = 0;

  /// The marker's size next to its usual size: below 1 it has closed in.
  double _tightness = 1;

  /// 1 when what the marker says has just changed, dying away to 0.
  double _kick = 0;

  /// The look the material was last colored for; null before the first.
  _ReticleLook? _appliedLook;

  final _CameraAxes _camera = _CameraAxes();

  @override
  void show(
    vm.Vector3 position,
    ReticleState state, {
    required double size,
    double pull = 0,
  }) {
    _position.setFrom(position);
    _size = size;
    _pull = pull.clamp(0.0, 1.0);
    final isFullPull =
        state == ReticleState.locked && pull >= _fullPullThreshold;
    if (!_isShown || state != _state || isFullPull != _isFullPull) {
      // A little kick whenever what it says changes.
      if (_isShown) _kick = 1;
      _state = state;
      _isFullPull = isFullPull;
      _applyLook();
    }
    if (!_isShown) {
      _isShown = true;
      _tightness = 1;
      _turnRadians = state == ReticleState.locked ? _lockedTurnRadians : 0;
      node.visible = true;
    }
  }

  @override
  void hide() {
    if (!_isShown) return;
    _isShown = false;
    _kick = 0;
    node.visible = false;
  }

  @override
  void showGhost(vm.Vector3? position, {double size = 1}) {
    if (position == null) {
      if (_isGhostShown) {
        _isGhostShown = false;
        ghostNode.visible = false;
      }
      return;
    }
    _ghostPosition.setFrom(position);
    _ghostSize = size;
    if (!_isGhostShown) {
      _isGhostShown = true;
      ghostNode.visible = true;
    }
  }

  // Shows the shape and the color that go with the current state.
  void _applyLook() {
    final look = _currentLook();
    final isBroken = look == _ReticleLook.outOfReach;
    _ring.visible = !isBroken;
    _ringShade.visible = !isBroken;
    _dashes.visible = isBroken;
    _dashesShade.visible = isBroken;
    if (look == _appliedLook) return;
    _appliedLook = look;
    material.parameters.setVec4('color', switch (look) {
      _ReticleLook.idle => _cream,
      _ReticleLook.locked => _gold,
      _ReticleLook.fullPull => _hot,
      _ReticleLook.outOfReach => _red,
    });
  }

  _ReticleLook _currentLook() {
    if (_state == ReticleState.outOfReach) return _ReticleLook.outOfReach;
    if (_state == ReticleState.idle) return _ReticleLook.idle;
    return _isFullPull ? _ReticleLook.fullPull : _ReticleLook.locked;
  }

  /// Faces the camera and animates; [dt] in real seconds.
  void update(double dt, vm.Vector3 eye, vm.Vector3 target) {
    if (!_isShown && !_isGhostShown) return;
    _clockSeconds += dt;
    final hasAxes = _camera.pointFrom(eye, target);
    if (!hasAxes) return;

    if (_isShown) {
      final scale = _animate(dt);
      _faceCamera(node, _position, _size * scale, _turnRadians, eye);
    }
    if (_isGhostShown) {
      final scale = 0.8 + _pulse(0.03, radiansPerSecond: 5.0);
      _faceCamera(ghostNode, _ghostPosition, _ghostSize * scale, 0, eye);
    }
  }

  // Moves the turn and the tightness toward what the state asks for, lets
  // the kick die away, and returns the marker's scale for this frame.
  double _animate(double dt) {
    // The share of the way still to go that is covered this frame; it comes
    // out the same motion at any frame rate.
    final catchUp = 1 - math.exp(-_settleRate * dt);
    var scale = 1.0;
    switch (_state) {
      case ReticleState.idle:
        _turnRadians += (0 - _turnRadians) * catchUp;
        _tightness += (1 - _tightness) * catchUp;
        // Breathing slowly.
        scale = 1 + _pulse(0.035, radiansPerSecond: 3.0);
      case ReticleState.locked:
        _turnRadians += (_lockedTurnRadians - _turnRadians) * catchUp;
        _tightness += (1.0 - _fullPullShrink * _pull - _tightness) * catchUp;
        // Throbbing.
        if (_isFullPull) scale = 1.12 + _pulse(0.09, radiansPerSecond: 17.0);
      case ReticleState.outOfReach:
        _turnRadians =
            (_turnRadians + dt * _outOfReachTurnRate) % (math.pi * 2);
        _tightness += (_outOfReachTightness - _tightness) * catchUp;
    }
    _kick *= math.exp(-_kickDecayRate * dt);
    scale *= _tightness * (1 + _kickGrowth * _kick);
    return scale;
  }

  // A smooth swing between -[amplitude] and +[amplitude].
  double _pulse(double amplitude, {required double radiansPerSecond}) =>
      amplitude * math.sin(_clockSeconds * radiansPerSecond);

  // Stands [node] in front of [position] as seen from [eye], facing the
  // camera, [size] across and turned by [turnRadians] about the line of
  // sight. Needs [_camera] pointed first.
  void _faceCamera(
    Node node,
    vm.Vector3 position,
    double size,
    double turnRadians,
    vm.Vector3 eye,
  ) {
    final scale = size * _shareOfWayFromEye;
    final scaledCosine = math.cos(turnRadians) * scale;
    final scaledSine = math.sin(turnRadians) * scale;
    final matrix = node.localTransform.storage;
    // Columns: right and up turned about the view axis, then toward the
    // eye, then the position.
    matrix[0] = _camera.rightX * scaledCosine + _camera.upX * scaledSine;
    matrix[1] = _camera.upY * scaledSine;
    matrix[2] = _camera.rightZ * scaledCosine + _camera.upZ * scaledSine;
    matrix[3] = 0;
    matrix[4] = _camera.upX * scaledCosine - _camera.rightX * scaledSine;
    matrix[5] = _camera.upY * scaledCosine;
    matrix[6] = _camera.upZ * scaledCosine - _camera.rightZ * scaledSine;
    matrix[7] = 0;
    matrix[8] = -_camera.forwardX * scale;
    matrix[9] = -_camera.forwardY * scale;
    matrix[10] = -_camera.forwardZ * scale;
    matrix[11] = 0;
    matrix[12] = eye.x + (position.x - eye.x) * _shareOfWayFromEye;
    matrix[13] = eye.y + (position.y - eye.y) * _shareOfWayFromEye;
    matrix[14] = eye.z + (position.z - eye.z) * _shareOfWayFromEye;
    matrix[15] = 1;
    // The node does not notice numbers written into its matrix; assigning
    // the matrix back tells it that it has moved.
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

  static Node _meshNode(
    String name,
    MeshGeometry geometry,
    Material material,
  ) => Node(name: name, mesh: Mesh(geometry, material));

  // ------------------------------------------------------------- shapes
  //
  // All flat in the XY plane, facing +Z, 1 across. [pad] makes a shape that
  // much bigger all round, for the dark backing.

  // The marker in reach: a ring, four ticks and a dot in the middle.
  static MeshGeometry _solidRingGeometry(double pad) {
    final shape = _FlatShape();
    shape.addArc(
      outerRadius: 0.5 + pad,
      innerRadius: 0.405 - pad,
      fromRadians: 0,
      toRadians: math.pi * 2,
      steps: 48,
    );
    for (var tick = 0; tick < 4; tick++) {
      // Ticks reaching in from the ring.
      shape.addBar(
        angleRadians: tick * math.pi / 2,
        fromRadius: 0.42,
        toRadius: 0.24 - pad,
        width: 0.075 + pad * 2,
      );
    }
    shape.addDisc(radius: 0.055 + pad, steps: 14);
    return shape.build();
  }

  // The marker out of reach: a ring of dashes with a bar through it.
  static MeshGeometry _brokenRingGeometry(double pad) {
    final shape = _FlatShape();
    const dashCount = 6;
    const sectorRadians = math.pi * 2 / dashCount;
    // [pad] is a length; at the ring's radius it spans about this angle.
    final padRadians = pad / 0.45;
    for (var dash = 0; dash < dashCount; dash++) {
      // A dash fills the middle 60% of its sector.
      final from = dash * sectorRadians + sectorRadians * 0.2 - padRadians;
      shape.addArc(
        outerRadius: 0.5 + pad,
        innerRadius: 0.415 - pad,
        fromRadians: from,
        toRadians: from + sectorRadians * 0.6 + padRadians * 2,
        steps: 8,
      );
    }
    // A bar across the middle: no entry.
    shape.addSlab(
      left: -0.2 - pad,
      bottom: -0.045 - pad,
      right: 0.2 + pad,
      top: 0.045 + pad,
    );
    return shape.build();
  }

  // The hover marker: a thin ring with a small dot in the middle.
  static MeshGeometry _thinRingGeometry() {
    final shape = _FlatShape();
    shape.addArc(
      outerRadius: 0.5,
      innerRadius: 0.445,
      fromRadians: 0,
      toRadians: math.pi * 2,
      steps: 40,
    );
    shape.addDisc(radius: 0.04, steps: 10);
    return shape.build();
  }
}

/// What the marker is saying, which decides its color and shape.
enum _ReticleLook { idle, locked, fullPull, outOfReach }

/// The camera's right, up and forward directions in world space, as unit
/// vectors. Plain numbers on one long-lived object, so that facing the
/// camera every frame allocates nothing.
class _CameraAxes {
  // Right is always level, so it has no Y part.
  double rightX = 0, rightZ = 0;
  double upX = 0, upY = 0, upZ = 0;
  double forwardX = 0, forwardY = 0, forwardZ = 0;

  /// Points the axes for a camera at [eye] looking at [target].
  ///
  /// Returns false, leaving the axes unusable, when there is no answer: the
  /// two are the same point, or the camera looks straight up or down.
  bool pointFrom(vm.Vector3 eye, vm.Vector3 target) {
    forwardX = target.x - eye.x;
    forwardY = target.y - eye.y;
    forwardZ = target.z - eye.z;
    final forwardLength = math.sqrt(
      forwardX * forwardX + forwardY * forwardY + forwardZ * forwardZ,
    );
    if (forwardLength < 1e-6) return false;
    forwardX /= forwardLength;
    forwardY /= forwardLength;
    forwardZ /= forwardLength;
    // right = forward × the world's up.
    rightX = -forwardZ;
    rightZ = forwardX;
    final rightLength = math.sqrt(rightX * rightX + rightZ * rightZ);
    if (rightLength < 1e-6) return false;
    rightX /= rightLength;
    rightZ /= rightLength;
    // up = right × forward.
    upX = -rightZ * forwardY;
    upY = rightZ * forwardX - rightX * forwardZ;
    upZ = rightX * forwardY;
    return true;
  }
}

/// Gathers flat shapes in the XY plane into one mesh. Angles are in radians,
/// counter-clockwise from +X.
class _FlatShape {
  final List<vm.Vector3> points = [];
  final List<int> faces = [];

  // A four-cornered patch, as two triangles; corners counter-clockwise.
  void _addQuad(vm.Vector3 a, vm.Vector3 b, vm.Vector3 c, vm.Vector3 d) {
    final first = points.length;
    points.addAll([a, b, c, d]);
    faces.addAll([first, first + 1, first + 2, first, first + 2, first + 3]);
  }

  /// Part of a ring between two radii, from [fromRadians] round to
  /// [toRadians], made of [steps] straight pieces.
  void addArc({
    required double outerRadius,
    required double innerRadius,
    required double fromRadians,
    required double toRadians,
    required int steps,
  }) {
    for (var step = 0; step < steps; step++) {
      final angle = fromRadians + (toRadians - fromRadians) * step / steps;
      final nextAngle =
          fromRadians + (toRadians - fromRadians) * (step + 1) / steps;
      _addQuad(
        vm.Vector3(
          math.cos(angle) * innerRadius,
          math.sin(angle) * innerRadius,
          0,
        ),
        vm.Vector3(
          math.cos(angle) * outerRadius,
          math.sin(angle) * outerRadius,
          0,
        ),
        vm.Vector3(
          math.cos(nextAngle) * outerRadius,
          math.sin(nextAngle) * outerRadius,
          0,
        ),
        vm.Vector3(
          math.cos(nextAngle) * innerRadius,
          math.sin(nextAngle) * innerRadius,
          0,
        ),
      );
    }
  }

  /// A bar pointing along [angleRadians] that runs from [fromRadius] to
  /// [toRadius] away from the center.
  void addBar({
    required double angleRadians,
    required double fromRadius,
    required double toRadius,
    required double width,
  }) {
    final alongX = math.cos(angleRadians), alongY = math.sin(angleRadians);
    // Half the width, at a right angle to the bar.
    final sideX = -alongY * width / 2, sideY = alongX * width / 2;
    _addQuad(
      vm.Vector3(alongX * toRadius - sideX, alongY * toRadius - sideY, 0),
      vm.Vector3(alongX * fromRadius - sideX, alongY * fromRadius - sideY, 0),
      vm.Vector3(alongX * fromRadius + sideX, alongY * fromRadius + sideY, 0),
      vm.Vector3(alongX * toRadius + sideX, alongY * toRadius + sideY, 0),
    );
  }

  /// A rectangle with its sides along the axes.
  void addSlab({
    required double left,
    required double bottom,
    required double right,
    required double top,
  }) {
    _addQuad(
      vm.Vector3(left, bottom, 0),
      vm.Vector3(right, bottom, 0),
      vm.Vector3(right, top, 0),
      vm.Vector3(left, top, 0),
    );
  }

  /// A filled circle around the center, with [steps] straight edges.
  void addDisc({required double radius, required int steps}) {
    final center = points.length;
    points.add(vm.Vector3.zero());
    for (var step = 0; step < steps; step++) {
      final angle = step * math.pi * 2 / steps;
      points.add(
        vm.Vector3(math.cos(angle) * radius, math.sin(angle) * radius, 0),
      );
    }
    for (var step = 0; step < steps; step++) {
      faces.addAll([
        center,
        center + 1 + step,
        center + 1 + (step + 1) % steps,
      ]);
    }
  }

  MeshGeometry build() => buildFacetedGeometry(points, faces);
}
