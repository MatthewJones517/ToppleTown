/// Decides where the camera is, what it looks at and how wide its lens is,
/// for every phase of the game. Pure math over vectors and level data; the
/// game applies the result to the camera node.
///
/// Everything is worked out from the level: [LevelSpec.focus] and
/// [LevelSpec.focusRadius], where its blocks and villagers stand, and where
/// its cliffs are. Nothing here knows a particular level.
library;

import 'dart:math' as math;

import 'package:flutter_scene/kit.dart' show CameraShake;
import 'package:vector_math/vector_math.dart' as vm;

import 'contract/catalog.dart';
import 'contract/level_spec.dart';
import 'tuning.dart';

enum CameraMode {
  /// Slow drift behind the slingshot, composed around the menu.
  menu,

  /// Show the structure off, then pull back to the slingshot.
  intro,

  /// Over the slingshot's shoulder, the structure in the upper half.
  aim,

  /// Rush forward with the rock toward the stand-off spot.
  follow,

  /// Stand off and watch what the rock did.
  hold,

  /// Slow sweep in front of the structure after a win.
  celebrate,
}

/// Where one block or villager stands on the ground, and the heights of its
/// foot and its top.
class _Spot {
  const _Spot(this.x, this.z, this.bottom, this.top);

  final double x;
  final double z;
  final double bottom;
  final double top;
}

/// One cliff: an upright cylinder around ([x], [z]) whose flat top is at
/// height [top].
class _Cliff {
  const _Cliff(this.x, this.z, this.radius, this.top);

  final double x;
  final double z;
  final double radius;
  final double top;
}

/// Conventions used throughout this class:
///
/// * An angle is in radians unless its name ends in Deg. A bearing or yaw
///   is a heading over the ground (0 is downrange, positive to the right);
///   an elevation or pitch is an angle above the horizon.
/// * A position in the frame runs from -1 to 1 across it, x to the right
///   and y up.
/// * A lens is given either as its vertical field of view in degrees
///   (fovDeg) or as the tangent of half that angle (halfFovTan): the
///   half-height of the picture one meter in front of the eye.
class CameraDirector {
  CameraDirector() {
    _resetLevel();
  }

  /// Where the camera is this frame, before shake.
  final vm.Vector3 eye = vm.Vector3(-4.6, 3.3, 10);

  /// What it looks at this frame.
  final vm.Vector3 target = vm.Vector3(0, 2, -24);

  /// Vertical field of view this frame, in degrees.
  double fovDeg = Tuning.cameraFovDeg;

  // ------------------------------------------------------------- inputs

  /// Where the pouch rests. Set before [setLevel].
  final vm.Vector3 slingRest = vm.Vector3(
    Tuning.slingRestX,
    Tuning.slingRestY,
    Tuning.slingRestZ,
  );

  /// Width over height of the view.
  double get aspect => _aspect;
  set aspect(double value) {
    if (value <= 0 || (value - _aspect).abs() < 1e-3) return;
    _aspect = value;
    _isAimRigSolved = false;
  }

  /// Current aim, so the view turns with the sling and eases back as the
  /// pull grows.
  double aimYawDeg = 0;
  double pull = 0;

  /// Where the pouch is while the player is pulling, or null. The aiming
  /// view tilts down as far as it takes to keep it in the frame.
  vm.Vector3? pouch;

  /// Position of the rock in flight, or null.
  vm.Vector3? rock;

  /// Something the stand-off view should close in on (the last villager
  /// going down in slow motion), or null.
  vm.Vector3? spotlight;

  double introSeconds = Tuning.introSeconds;

  /// False for a retry: the player has seen the level, so the camera only
  /// settles in behind the slingshot.
  bool introShowcase = true;

  // -------------------------------------------------------------- level

  final vm.Vector3 focus = vm.Vector3(0, 2, -24);
  double focusRadius = 8;

  /// Box around every block and villager of the level as it was built.
  final vm.Vector3 contentMin = vm.Vector3.zero();
  final vm.Vector3 contentMax = vm.Vector3.zero();

  /// The same, with the cliffs they stand on.
  final vm.Vector3 _stageMin = vm.Vector3.zero();
  final vm.Vector3 _stageMax = vm.Vector3.zero();

  /// Every block and villager of the level.
  final List<_Spot> _spots = [];

  final List<_Cliff> _cliffs = [];

  // The aiming rig, solved once per level (see [_solveAimRig]).
  bool _isAimRigSolved = false;
  double _aspect = 16 / 9;

  /// The heading from the slingshot to the level's focus.
  double _aimBearing = 0;
  double _aimHeight = 5;
  double _aimPitch = 0;
  double _aimHalfFovTan = 0.25;

  /// How far the view is turned away from where the rig faces, so that the
  /// focus sits where it should although the eye stands beside the
  /// slingshot.
  double _aimToeIn = 0;

  // What the stand-off view frames: a box (its center and half its size),
  // eased toward the action the game reports.
  final vm.Vector3 _subjectCenter = vm.Vector3.zero();
  final vm.Vector3 _subjectHalf = vm.Vector3.zero();
  final vm.Vector3 _actionCenter = vm.Vector3.zero();
  final vm.Vector3 _actionHalf = vm.Vector3.zero();
  bool _hasAction = false;

  /// The side of the level the stand-off view watches from: 1 for the
  /// right, -1 for the left.
  double _holdSide = -1;

  final CameraShake _shake = CameraShake(
    decayRate: 1.8,
    frequency: 26,
    maxTranslation: vm.Vector3(0.24, 0.24, 0.1),
  );

  CameraMode _mode = CameraMode.menu;
  double _modeSeconds = 0;

  /// Seconds since this director was made; the menu's drift runs on it.
  double _totalSeconds = 0;

  /// True when the next [update] should jump to its pose instead of moving
  /// there.
  bool _snapNextUpdate = true;
  double _releaseYawDeg = 0;

  /// How much of the ground between the slingshot and the action the rock
  /// has covered, 0 to 1. Never goes down during a flight.
  double _flightProgress = 0;

  // The pose a mode change started from, and how far the blend to the new
  // mode has got.
  final vm.Vector3 _fromEye = vm.Vector3.zero();
  final vm.Vector3 _fromTarget = vm.Vector3.zero();
  double _fromFovDeg = Tuning.cameraFovDeg;
  double _blendElapsedSeconds = 0;
  double _blendSeconds = 0;

  // The pose the current mode asks for; the real pose moves toward it.
  final vm.Vector3 _wantedEye = vm.Vector3.zero();
  final vm.Vector3 _wantedTarget = vm.Vector3.zero();
  double _wantedFovDeg = Tuning.cameraFovDeg;

  // Scratch vectors, reused so that a frame allocates nothing. A function
  // that works with one gives it a local name that says what it holds.
  final vm.Vector3 _scratchA = vm.Vector3.zero();
  final vm.Vector3 _scratchB = vm.Vector3.zero();
  final vm.Vector3 _scratchC = vm.Vector3.zero();
  final vm.Vector3 _scratchD = vm.Vector3.zero();
  final vm.Vector3 _scratchDirection = vm.Vector3.zero();

  // What [_measureSpan] last measured.
  double _spanTop = 0;
  double _spanBottom = 0;

  /// The lens [_computeShowcasePose] last chose.
  double _showcaseFovDeg = Tuning.introFovDeg;

  static const double _radiansPerDegree = math.pi / 180;

  /// How far ahead of the pouch's rest (toward the level) the slingshot's
  /// post and fork stand.
  static const double _forkAheadOfRest = 0.32;

  CameraMode get mode => _mode;

  /// Seconds (real time) spent in the current mode.
  double get modeSeconds => _modeSeconds;

  bool get introDone =>
      _mode != CameraMode.intro || _modeSeconds >= introSeconds;

  /// The lens of the aiming view for this level, in degrees.
  double get aimFovDeg {
    if (!_isAimRigSolved) _solveAimRig();
    return _aimFovDeg;
  }

  double get _aimFovDeg => _fovDegOf(_aimHalfFovTan);

  // ---------------------------------------------------------- level data

  /// Takes everything the cameras need from [spec].
  void setLevel(LevelSpec spec) {
    focus.setFrom(spec.focus);
    focusRadius = spec.focusRadius;
    _spots.clear();
    _cliffs.clear();
    for (final block in spec.blocks) {
      _addBlockSpot(block);
    }
    for (final villager in spec.villagers) {
      _addSpot(
        villager.position,
        villagerRadius,
        villagerHeight / 2,
        villagerRadius,
      );
    }
    if (_spots.isEmpty) _addStandInSpotAtFocus();
    _stageMin.setFrom(contentMin);
    _stageMax.setFrom(contentMax);
    for (final static in spec.statics) {
      switch (static.kind) {
        case StaticKind.platformCliff:
          _addCliff(static.position);
      }
    }
    if (_stageMin.y < 0) _stageMin.y = 0;
    _hasAction = false;
    spotlight = null;
    _holdSide = -1;
    _copyContentBox(_subjectCenter, _subjectHalf);
    _isAimRigSolved = false;
  }

  void _resetLevel() {
    _spots.clear();
    _cliffs.clear();
    _addStandInSpotAtFocus();
    _stageMin.setFrom(contentMin);
    _stageMax.setFrom(contentMax);
    _copyContentBox(_subjectCenter, _subjectHalf);
  }

  /// With nothing built, a box half as wide as the focus sphere stands in
  /// for the structure, so the cameras still have something to frame.
  void _addStandInSpotAtFocus() {
    final half = focusRadius * 0.5;
    _addSpot(focus, half, math.min(half, focus.y), half);
  }

  void _addBlockSpot(BlockSpec block) {
    final rotation = block.rotation.asRotationMatrix();
    final half = block.kind.halfExtents;
    // Half extents of the turned box along the world axes.
    final halfX =
        rotation.entry(0, 0).abs() * half.x +
        rotation.entry(0, 1).abs() * half.y +
        rotation.entry(0, 2).abs() * half.z;
    final halfY =
        rotation.entry(1, 0).abs() * half.x +
        rotation.entry(1, 1).abs() * half.y +
        rotation.entry(1, 2).abs() * half.z;
    final halfZ =
        rotation.entry(2, 0).abs() * half.x +
        rotation.entry(2, 1).abs() * half.y +
        rotation.entry(2, 2).abs() * half.z;
    _addSpot(block.position, halfX, halfY, halfZ);
  }

  /// Adds a thing centered on [center] with the given half extents, and
  /// grows the content box around it.
  void _addSpot(vm.Vector3 center, double halfX, double halfY, double halfZ) {
    if (_spots.isEmpty) {
      contentMin.setValues(
        center.x - halfX,
        center.y - halfY,
        center.z - halfZ,
      );
      contentMax.setValues(
        center.x + halfX,
        center.y + halfY,
        center.z + halfZ,
      );
    } else {
      _growBoxToInclude(
        contentMin,
        contentMax,
        center.x - halfX,
        center.y - halfY,
        center.z - halfZ,
      );
      _growBoxToInclude(
        contentMin,
        contentMax,
        center.x + halfX,
        center.y + halfY,
        center.z + halfZ,
      );
    }
    _spots.add(_Spot(center.x, center.z, center.y - halfY, center.y + halfY));
  }

  /// Adds the cliff whose top is centered on [topCenter], and grows the
  /// stage box around it.
  void _addCliff(vm.Vector3 topCenter) {
    const radius = platformCliffRadius;
    _cliffs.add(_Cliff(topCenter.x, topCenter.z, radius, topCenter.y));
    _growBoxToInclude(
      _stageMin,
      _stageMax,
      topCenter.x - radius,
      topCenter.y - platformCliffDepth,
      topCenter.z - radius,
    );
    _growBoxToInclude(
      _stageMin,
      _stageMax,
      topCenter.x + radius,
      topCenter.y,
      topCenter.z + radius,
    );
  }

  static void _growBoxToInclude(
    vm.Vector3 min,
    vm.Vector3 max,
    double x,
    double y,
    double z,
  ) {
    if (x < min.x) min.x = x;
    if (y < min.y) min.y = y;
    if (z < min.z) min.z = z;
    if (x > max.x) max.x = x;
    if (y > max.y) max.y = y;
    if (z > max.z) max.z = z;
  }

  /// How far around the content box something still counts as part of the
  /// level.
  double get _arenaMargin => focusRadius * Tuning.holdArenaGrow;

  /// True when a point is close enough to the level to be worth framing.
  /// Debris that flies farther is left to leave the picture.
  bool inArena(double x, double y, double z) {
    final margin = _arenaMargin;
    return x > contentMin.x - margin &&
        x < contentMax.x + margin &&
        z > contentMin.z - margin &&
        z < contentMax.z + margin &&
        y < contentMax.y + margin;
  }

  // ------------------------------------------------------------- subject

  /// Turns the box from [min] to [max] into its center and half its size.
  static void _setCenterAndHalf(
    vm.Vector3 min,
    vm.Vector3 max,
    vm.Vector3 outCenter,
    vm.Vector3 outHalf,
  ) {
    outCenter
      ..setFrom(min)
      ..add(max)
      ..scale(0.5);
    outHalf
      ..setFrom(max)
      ..sub(min)
      ..scale(0.5);
  }

  void _copyContentBox(vm.Vector3 outCenter, vm.Vector3 outHalf) =>
      _setCenterAndHalf(contentMin, contentMax, outCenter, outHalf);

  /// The rock is about to leave toward [around]: the stand-off view gets
  /// ready to frame that spot, from the side it is on.
  void expectAction(vm.Vector3 around) {
    _hasAction = true;
    final margin = _arenaMargin;
    _actionCenter.setValues(
      around.x.clamp(contentMin.x - margin, contentMax.x + margin),
      around.y.clamp(
        contentMin.y + 1,
        math.max(contentMin.y + 1, contentMax.y),
      ),
      around.z.clamp(contentMin.z - margin, contentMax.z + margin),
    );
    _actionHalf.setZero();
    _applyMinimumSubjectSize(_actionHalf);
    _subjectCenter.setFrom(_actionCenter);
    _subjectHalf.setFrom(_actionHalf);
    // Watch from the side of the level the shot goes to, so the rest of
    // the structure is behind the action instead of in front of it. A shot
    // down the middle is watched from the sunlit left.
    final rangeX = focus.x - slingRest.x;
    final rangeZ = focus.z - slingRest.z;
    final rangeLength = math.max(
      1e-3,
      math.sqrt(rangeX * rangeX + rangeZ * rangeZ),
    );
    // Sideways distance of the spot from the line sling to focus, positive
    // to the right of it.
    final sideways =
        ((around.x - slingRest.x) * -rangeZ +
            (around.z - slingRest.z) * rangeX) /
        rangeLength;
    _holdSide = sideways > Tuning.holdSideDeadband ? 1 : -1;
  }

  /// What the shot has set in motion, as a box. The stand-off view eases
  /// toward framing it.
  void setAction(vm.Vector3 min, vm.Vector3 max) {
    _hasAction = true;
    _setCenterAndHalf(min, max, _actionCenter, _actionHalf);
  }

  /// Back to framing the whole level.
  void clearAction() => _hasAction = false;

  /// Keeps the stand-off view from closing in on something tiny.
  void _applyMinimumSubjectSize(vm.Vector3 half) {
    final minHalfWidth = math.max(
      Tuning.holdMinHalfWidth,
      focusRadius * Tuning.holdMinRadiusShare,
    );
    if (half.x < minHalfWidth) half.x = minHalfWidth;
    if (half.z < minHalfWidth) half.z = minHalfWidth;
    if (half.y < Tuning.holdMinHalfHeight) half.y = Tuning.holdMinHalfHeight;
  }

  /// Eases the framed box toward the spotlight, the action or the whole
  /// level, whichever applies.
  void _updateSubject(double dt) {
    final goalCenter = _scratchA;
    final goalHalf = _scratchB;
    final spot = spotlight;
    var centerRate = 3.5;
    var shrinkRate = 0.8;
    if (spot != null) {
      goalCenter.setFrom(spot);
      goalHalf.setValues(
        Tuning.spotlightHalfWidth,
        Tuning.spotlightHalfHeight,
        Tuning.spotlightHalfWidth,
      );
      centerRate = 4.5;
      shrinkRate = 2.6;
    } else if (_hasAction) {
      goalCenter.setFrom(_actionCenter);
      goalHalf.setFrom(_actionHalf);
      _applyMinimumSubjectSize(goalHalf);
    } else {
      _copyContentBox(goalCenter, goalHalf);
      _applyMinimumSubjectSize(goalHalf);
    }
    _ease(_subjectCenter, goalCenter, centerRate, dt);
    _subjectHalf
      ..x = _easeSize(_subjectHalf.x, goalHalf.x, shrinkRate, dt)
      ..y = _easeSize(_subjectHalf.y, goalHalf.y, shrinkRate, dt)
      ..z = _easeSize(_subjectHalf.z, goalHalf.z, shrinkRate, dt);
  }

  static const double _subjectGrowRate = 6.0;

  /// Widens quickly, tightens slowly, so the frame never chases a block
  /// that twitches.
  static double _easeSize(
    double value,
    double goal,
    double shrinkRate,
    double dt,
  ) {
    final rate = goal > value ? _subjectGrowRate : shrinkRate;
    return value + (goal - value) * (1 - math.exp(-rate * dt));
  }

  // ---------------------------------------------------------------- modes

  /// Changes the mode. The camera blends from the pose it has now to the
  /// new mode's pose; with [snap] the next [update] jumps there instead.
  void setMode(CameraMode mode, {bool snap = false}) {
    if (snap) _snapNextUpdate = true;
    if (mode == _mode) return;
    _fromEye.setFrom(eye);
    _fromTarget.setFrom(target);
    _fromFovDeg = fovDeg;
    _blendElapsedSeconds = 0;
    _blendSeconds = _blendSecondsFor(_mode, mode);
    if (mode == CameraMode.follow) {
      _releaseYawDeg = aimYawDeg;
      _flightProgress = 0;
    }
    _mode = mode;
    _modeSeconds = 0;
  }

  static double _blendSecondsFor(CameraMode from, CameraMode to) =>
      switch (to) {
        CameraMode.menu => 1.8,
        CameraMode.intro => 0.9,
        CameraMode.aim =>
          from == CameraMode.intro ? 0.0 : Tuning.aimReturnSeconds,
        CameraMode.follow => 0.3,
        CameraMode.hold => from == CameraMode.follow ? 0.45 : 0.8,
        CameraMode.celebrate => 2.0,
      };

  /// Adds camera shake, 0 to 1.
  void addShake(double amount) => _shake.addTrauma(amount);

  /// Half the field of view, in degrees, at which [Tuning.shakeTurn] is
  /// used as it is.
  static const int _shakeReferenceHalfFovDeg = 24;

  /// The shake to apply on top of the look-at this frame, as a local
  /// transform. Call once per frame.
  vm.Matrix4 shakeTransform(double dt) {
    // A long lens magnifies a turn of the camera: scale the turning part
    // so the same hit moves the picture by the same share of the frame.
    final lensScale =
        math.tan(fovDeg * math.pi / 360) /
        math.tan(_shakeReferenceHalfFovDeg * _radiansPerDegree);
    _shake.maxRotation.setValues(
      Tuning.shakeTurn * lensScale,
      Tuning.shakeTurn * lensScale,
      Tuning.shakeTurn * 0.7 * lensScale,
    );
    return _shake.update(dt).toMatrix4();
  }

  /// Advances by [dt] real seconds.
  void update(double dt) {
    if (!_isAimRigSolved) _solveAimRig();
    _modeSeconds += dt;
    _totalSeconds += dt;
    _updateSubject(dt);
    final easeRate = _computeWantedPose();
    _moveTowardWantedPose(dt, easeRate);
    _keepEyeClear();
  }

  /// Works out the pose the current mode asks for, into [_wantedEye],
  /// [_wantedTarget] and [_wantedFovDeg]. Returns how quickly the camera
  /// should close in on it (see [_ease]).
  double _computeWantedPose() {
    switch (_mode) {
      case CameraMode.menu:
        _computeMenuPose();
        return 2;
      case CameraMode.intro:
        _computeIntroPose();
        return 14;
      case CameraMode.aim:
        _computeAimPose(_wantedEye, _wantedTarget, aimYawDeg, pull, pouch);
        _wantedFovDeg = _aimFovDeg;
        return 10;
      case CameraMode.follow:
        _computeFollowPose();
        return 12;
      case CameraMode.hold:
        _computeHoldPose(_wantedEye, _wantedTarget);
        _wantedFovDeg = _holdFovDeg();
        return 5;
      case CameraMode.celebrate:
        _computeCelebratePose();
        return 3;
    }
  }

  /// Moves the real pose toward the wanted one: at once after a snap, along
  /// the blend while a mode change is under way, and easing otherwise.
  void _moveTowardWantedPose(double dt, double easeRate) {
    if (_snapNextUpdate) {
      _snapNextUpdate = false;
      _blendSeconds = 0;
      eye.setFrom(_wantedEye);
      target.setFrom(_wantedTarget);
      fovDeg = _wantedFovDeg;
    } else if (_blendElapsedSeconds < _blendSeconds) {
      _blendElapsedSeconds += dt;
      final progress = (_blendElapsedSeconds / _blendSeconds).clamp(0.0, 1.0);
      final share = _smootherStep(progress);
      _mix(eye, _fromEye, _wantedEye, share);
      _mix(target, _fromTarget, _wantedTarget, share);
      fovDeg = _fromFovDeg + (_wantedFovDeg - _fromFovDeg) * share;
    } else {
      _ease(eye, _wantedEye, easeRate, dt);
      _ease(target, _wantedTarget, easeRate, dt);
      fovDeg += (_wantedFovDeg - fovDeg) * (1 - math.exp(-easeRate * dt));
    }
  }

  // ------------------------------------------------- frame and world

  /// Where [world] falls in the frame of the current pose: x and y run
  /// from -1 to 1 across it (x to the right, y up). False when the point
  /// is behind the camera.
  bool project(vm.Vector3 world, vm.Vector2 out) =>
      projectWith(eye, target, fovDeg, _aspect, world, out);

  /// Shorter than this, a vector has no direction to speak of.
  static const double _minDirectionLength = 1e-6;

  /// Anything nearer to the eye than this (or behind it) is not projected.
  static const double _minProjectDepth = 0.1;

  static bool projectWith(
    vm.Vector3 eye,
    vm.Vector3 target,
    double fovDeg,
    double aspect,
    vm.Vector3 world,
    vm.Vector2 out,
  ) {
    var forwardX = target.x - eye.x;
    var forwardY = target.y - eye.y;
    var forwardZ = target.z - eye.z;
    final forwardLength = math.sqrt(
      forwardX * forwardX + forwardY * forwardY + forwardZ * forwardZ,
    );
    if (forwardLength < _minDirectionLength) return false;
    forwardX /= forwardLength;
    forwardY /= forwardLength;
    forwardZ /= forwardLength;
    // right = forward x up, up = right x forward.
    var rightX = -forwardZ;
    var rightZ = forwardX;
    final rightLength = math.sqrt(rightX * rightX + rightZ * rightZ);
    if (rightLength < _minDirectionLength) return false;
    rightX /= rightLength;
    rightZ /= rightLength;
    final upX = -rightZ * forwardY;
    final upY = rightZ * forwardX - rightX * forwardZ;
    final upZ = rightX * forwardY;
    final offsetX = world.x - eye.x;
    final offsetY = world.y - eye.y;
    final offsetZ = world.z - eye.z;
    final depth = offsetX * forwardX + offsetY * forwardY + offsetZ * forwardZ;
    if (depth < _minProjectDepth) return false;
    final halfFovTan = math.tan(fovDeg * math.pi / 360);
    out
      ..x =
          (offsetX * rightX + offsetZ * rightZ) / depth / (halfFovTan * aspect)
      ..y =
          (offsetX * upX + offsetY * upY + offsetZ * upZ) / depth / halfFovTan;
    return true;
  }

  /// The other way round: the direction (unit length, into [out]) of the
  /// ray from [eye] through the point of the frame at ([x], [y]), both from
  /// -1 to 1 as in [projectWith].
  static bool rayWith(
    vm.Vector3 eye,
    vm.Vector3 target,
    double fovDeg,
    double aspect,
    double x,
    double y,
    vm.Vector3 out,
  ) {
    var forwardX = target.x - eye.x;
    var forwardY = target.y - eye.y;
    var forwardZ = target.z - eye.z;
    final forwardLength = math.sqrt(
      forwardX * forwardX + forwardY * forwardY + forwardZ * forwardZ,
    );
    if (forwardLength < _minDirectionLength) return false;
    forwardX /= forwardLength;
    forwardY /= forwardLength;
    forwardZ /= forwardLength;
    // right = forward x up, up = right x forward.
    var rightX = -forwardZ;
    var rightZ = forwardX;
    final rightLength = math.sqrt(rightX * rightX + rightZ * rightZ);
    if (rightLength < _minDirectionLength) return false;
    rightX /= rightLength;
    rightZ /= rightLength;
    final upX = -rightZ * forwardY;
    final upY = rightZ * forwardX - rightX * forwardZ;
    final upZ = rightX * forwardY;
    final halfFovTan = math.tan(fovDeg * math.pi / 360);
    final alongRight = x * halfFovTan * aspect;
    final alongUp = y * halfFovTan;
    out
      ..setValues(
        forwardX + rightX * alongRight + upX * alongUp,
        forwardY + upY * alongUp,
        forwardZ + rightZ * alongRight + upZ * alongUp,
      )
      ..normalize();
    return true;
  }

  /// The ray through ([x], [y]) of the current pose.
  bool ray(double x, double y, vm.Vector3 out) =>
      rayWith(eye, target, fovDeg, _aspect, x, y, out);

  // ----------------------------------------------------------------- math

  static double _halfFovTanOf(double fovDeg) =>
      math.tan(fovDeg * _radiansPerDegree / 2);

  static double _fovDegOf(double halfFovTan) =>
      2 * math.atan(halfFovTan) / _radiansPerDegree;

  /// Moves [value] part of the way to [goal]: the higher [rate], the larger
  /// the part, and the same motion whatever the frame rate.
  static void _ease(vm.Vector3 value, vm.Vector3 goal, double rate, double dt) {
    final share = 1 - math.exp(-rate * dt);
    value.x += (goal.x - value.x) * share;
    value.y += (goal.y - value.y) * share;
    value.z += (goal.z - value.z) * share;
  }

  /// Sets [out] to the point [share] of the way from [from] to [to].
  static void _mix(
    vm.Vector3 out,
    vm.Vector3 from,
    vm.Vector3 to,
    double share,
  ) {
    out.setValues(
      from.x + (to.x - from.x) * share,
      from.y + (to.y - from.y) * share,
      from.z + (to.z - from.z) * share,
    );
  }

  /// Progress from 0 to 1 that starts and ends gently.
  static double _smoothStep(double progress) {
    final t = progress.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Like [_smoothStep] but gentler still at both ends. Expects [progress]
  /// from 0 to 1.
  static double _smootherStep(double progress) =>
      progress * progress * progress * (progress * (progress * 6 - 15) + 10);

  /// Angle of a point above the horizon as seen from [from].
  static double _elevation(vm.Vector3 from, double x, double y, double z) {
    final dx = x - from.x;
    final dz = z - from.z;
    return math.atan2(y - from.y, math.sqrt(dx * dx + dz * dz));
  }

  /// Heading of a point as seen from [from]: 0 is downrange (-Z), positive
  /// to the right (+X).
  static double _bearing(vm.Vector3 from, double x, double z) =>
      math.atan2(x - from.x, -(z - from.z));

  /// Sets [out] to the unit vector that points along [yaw] and [pitch].
  static void _setDirection(vm.Vector3 out, double yaw, double pitch) {
    final flat = math.cos(pitch);
    out.setValues(math.sin(yaw) * flat, math.sin(pitch), -math.cos(yaw) * flat);
  }

  /// Sets [outTarget] to the point [reach] away from [from] along [yaw] and
  /// [pitch]: what a camera at [from] facing that way looks at.
  void _lookAlong(
    vm.Vector3 from,
    double yaw,
    double pitch,
    double reach,
    vm.Vector3 outTarget,
  ) {
    final direction = _scratchDirection;
    _setDirection(direction, yaw, pitch);
    outTarget.setValues(
      from.x + direction.x * reach,
      from.y + direction.y * reach,
      from.z + direction.z * reach,
    );
  }

  /// A spot [back] behind the pouch's rest, [side] to its right and
  /// [height] up, for a rig that faces [yaw].
  void _placeRigEye(
    vm.Vector3 out,
    double yaw,
    double back,
    double side,
    double height,
  ) {
    final sinYaw = math.sin(yaw);
    final cosYaw = math.cos(yaw);
    out.setValues(
      slingRest.x - sinYaw * back + cosYaw * side,
      height,
      slingRest.z + cosYaw * back + sinYaw * side,
    );
  }

  /// Aims a camera at [from] so that [subject] lands at ([frameX],
  /// [frameY]) in the frame, for a lens of [halfFovTan].
  void _lookAtWithOffset(
    vm.Vector3 from,
    vm.Vector3 subject,
    double halfFovTan,
    double frameX,
    double frameY,
    vm.Vector3 outTarget,
  ) {
    final yaw =
        _bearing(from, subject.x, subject.z) -
        math.atan(frameX * halfFovTan * _aspect);
    final pitch =
        _elevation(from, subject.x, subject.y, subject.z) -
        math.atan(frameY * halfFovTan);
    _lookAlong(from, yaw, pitch, from.distanceTo(subject), outTarget);
  }

  // How far the eye keeps from the things it must not end up in.
  static const double _cliffClearance = 1.5;
  static const double _cliffOverflyHeight = 1.2;
  static const double _slingshotOverflyHeight = 1.3;
  static const double _slingshotClearRadius = 2.4;
  static const double _structureClearance = 1.5;

  /// Never under the ground, in the scenery, in a cliff, in the structure
  /// or in the slingshot.
  void _keepEyeClear() {
    if (eye.y < Tuning.cameraMinHeight) eye.y = Tuning.cameraMinHeight;
    // The fences run at x = +-16.2 with trees behind them.
    if (eye.x > Tuning.cameraMaxX) eye.x = Tuning.cameraMaxX;
    if (eye.x < -Tuning.cameraMaxX) eye.x = -Tuning.cameraMaxX;
    for (final cliff in _cliffs) {
      final clearRadius = cliff.radius + _cliffClearance;
      if (eye.y > cliff.top + _cliffOverflyHeight) continue;
      _pushEyeOutOfCylinder(cliff.x, cliff.z, clearRadius);
    }
    if (eye.y < slingRest.y + _slingshotOverflyHeight) {
      _pushEyeOutOfCylinder(
        slingRest.x,
        slingRest.z - _forkAheadOfRest,
        _slingshotClearRadius,
      );
    }
    const pad = _structureClearance;
    final isInsideStructureBox =
        eye.x > contentMin.x - pad &&
        eye.x < contentMax.x + pad &&
        eye.z > contentMin.z - pad &&
        eye.z < contentMax.z + pad &&
        eye.y < contentMax.y + pad;
    if (isInsideStructureBox) eye.y = contentMax.y + pad;
  }

  /// Moves the eye sideways out of the upright cylinder around ([x], [z]).
  void _pushEyeOutOfCylinder(double x, double z, double radius) {
    final dx = eye.x - x;
    final dz = eye.z - z;
    final distanceSquared = dx * dx + dz * dz;
    if (distanceSquared >= radius * radius) return;
    if (distanceSquared < 1e-6) {
      // Dead center: there is no way out to prefer, so step back.
      eye.z = z + radius;
      return;
    }
    final scale = radius / math.sqrt(distanceSquared);
    eye
      ..x = x + dx * scale
      ..z = z + dz * scale;
  }

  // ------------------------------------------------------------ aiming view

  /// Works out the aiming rig for this level: how high the eye sits, how far
  /// the view is tilted and how long the lens is.
  ///
  /// The eye stands [Tuning.aimBack] behind the pouch and [Tuning.aimSide]
  /// beside it. It is raised until the fork's tips sit below the foot of
  /// everything in the level, so the slingshot is never drawn over a target.
  /// Then the lens is made as long as it can be with the drawn pouch near
  /// the bottom of the frame and the top of the structure near the top.
  void _solveAimRig() {
    _isAimRigSolved = true;
    _aimBearing = math.atan2(focus.x - slingRest.x, -(focus.z - slingRest.z));
    _aimHeight = _lowestEyeHeightClearingFork();

    // The two things the frame is hung between, seen from where the eye is
    // at a typical pull.
    final rigEye = _scratchA;
    const fitPull = Tuning.aimFitPull;
    _placeRigEye(
      rigEye,
      _aimBearing,
      Tuning.aimBack + Tuning.aimPullBack * fitPull,
      Tuning.aimSide,
      _aimHeight + Tuning.aimPullRise * fitPull,
    );
    final bottom = _drawnPouchElevation(rigEye, fitPull);
    final top = _highestElevationWithHeadroom(rigEye, bottom);

    final halfFovTan = _aimLensBetween(rigEye, bottom, top);
    _aimHalfFovTan = halfFovTan;
    // With the lens settled, the slingshot keeps its place at the bottom;
    // only a structure too tall for the longest lens moves it down.
    final pitchForPouch =
        bottom + math.atan(Tuning.aimBottomAnchor * halfFovTan);
    final pitchForTop = top - math.atan(Tuning.aimTopLimit * halfFovTan);
    _aimPitch = math.max(pitchForPouch, pitchForTop);

    // Turn the view so the focus sits where it should across the frame,
    // although the eye stands to one side of the slingshot.
    _placeRigEye(
      rigEye,
      _aimBearing,
      Tuning.aimBack,
      Tuning.aimSide,
      _aimHeight,
    );
    _aimToeIn =
        _bearing(rigEye, focus.x, focus.z) -
        _aimBearing -
        math.atan(Tuning.aimFocusScreenX * halfFovTan * _aspect);
  }

  /// Raises the rig's eye from its lowest place until the slingshot's fork
  /// is seen at least [Tuning.aimForkGapDeg] below the foot of everything
  /// in the level, and returns that height.
  double _lowestEyeHeightClearingFork() {
    const forkRise = 0.15;
    const heightStep = 0.1;
    final rigEye = _scratchA;
    final gap = Tuning.aimForkGapDeg * _radiansPerDegree;
    var height = slingRest.y + Tuning.aimMinRise;
    while (height < Tuning.aimMaxHeight) {
      _placeRigEye(rigEye, _aimBearing, Tuning.aimBack, Tuning.aimSide, height);
      final forkElevation = _elevation(
        rigEye,
        slingRest.x,
        slingRest.y + forkRise,
        slingRest.z - _forkAheadOfRest,
      );
      var lowestFootElevation = double.infinity;
      for (final spot in _spots) {
        final footElevation = _elevation(rigEye, spot.x, spot.bottom, spot.z);
        if (footElevation < lowestFootElevation) {
          lowestFootElevation = footElevation;
        }
      }
      if (lowestFootElevation - forkElevation >= gap) break;
      height += heightStep;
    }
    return height;
  }

  /// Elevation, seen from [rigEye], of the underside of a rock in the pouch
  /// when the sling is drawn to [pull] at the default pitch, straight at
  /// the focus.
  double _drawnPouchElevation(vm.Vector3 rigEye, double pull) {
    final pullDirection = _scratchDirection;
    _setDirection(
      pullDirection,
      _aimBearing,
      Tuning.defaultPitchDeg * _radiansPerDegree,
    );
    final stretch = Tuning.maxStretch * pull;
    return _elevation(
      rigEye,
      slingRest.x - pullDirection.x * stretch,
      slingRest.y - pullDirection.y * stretch - rockRadius,
      slingRest.z - pullDirection.z * stretch,
    );
  }

  /// Elevation, seen from [rigEye], of the highest thing in the level with
  /// [Tuning.aimHeadroom] above it. Never less than a sliver above
  /// [bottom], so there is always something to hang the frame between.
  double _highestElevationWithHeadroom(vm.Vector3 rigEye, double bottom) {
    const minSpan = 0.05;
    var top = bottom + minSpan;
    for (final spot in _spots) {
      final elevation = _elevation(
        rigEye,
        spot.x,
        spot.top + Tuning.aimHeadroom,
        spot.z,
      );
      if (elevation > top) top = elevation;
    }
    return top;
  }

  /// The longest lens (as its half-height) that still shows the elevation
  /// [top] at [Tuning.aimTopAnchor] of the frame and [bottom] at
  /// [Tuning.aimBottomAnchor], widened if need be to take in the level's
  /// focus sphere, within the limits for the aiming lens.
  double _aimLensBetween(vm.Vector3 rigEye, double bottom, double top) {
    const topAnchor = Tuning.aimTopAnchor;
    const bottomAnchor = Tuning.aimBottomAnchor;
    // Find, by halving, the pitch at which the top and the bottom ask for
    // the same lens.
    var lowPitch = bottom;
    var highPitch = top;
    for (var i = 0; i < 40; i++) {
      final pitch = (lowPitch + highPitch) / 2;
      final topNeedsWiderLens =
          math.tan(top - pitch) * bottomAnchor >
          math.tan(pitch - bottom) * topAnchor;
      if (topNeedsWiderLens) {
        lowPitch = pitch;
      } else {
        highPitch = pitch;
      }
    }
    var halfFovTan = math.tan(top - (lowPitch + highPitch) / 2) / topAnchor;
    // Wide enough for the level's focus sphere, whatever its height.
    final reach = rigEye.distanceTo(focus);
    final sphereTan = math.tan(math.asin(math.min(0.95, focusRadius / reach)));
    halfFovTan = math.max(
      halfFovTan,
      sphereTan / (Tuning.aimSphereFill * _aspect),
    );
    return halfFovTan.clamp(
      _halfFovTanOf(Tuning.aimFovMinDeg),
      _halfFovTanOf(Tuning.aimFovMaxDeg),
    );
  }

  /// The aiming pose for a sling turned to [yawDeg] and drawn to [pull],
  /// with the pouch at [pouch] (null when nothing is drawn).
  void _computeAimPose(
    vm.Vector3 outEye,
    vm.Vector3 outTarget,
    double yawDeg,
    double pull,
    vm.Vector3? pouch,
  ) {
    // The rig turns about the pouch's rest, so the slingshot keeps its
    // place in the frame while the world swings to bring the aim toward
    // the middle. It follows only part of the way, and never so far that
    // the level's focus leaves the frame.
    final engaged = _smoothStep(pull / Tuning.aimYawPullFull);
    var turn = yawDeg * _radiansPerDegree - _aimBearing;
    turn *= Tuning.aimYawFollow * engaged;
    final maxTurn = math.atan(
      Tuning.aimYawKeepFocus * _aimHalfFovTan * _aspect,
    );
    turn = turn.clamp(-maxTurn, maxTurn);
    final yaw = _aimBearing + turn;
    _placeRigEye(
      outEye,
      yaw,
      Tuning.aimBack + Tuning.aimPullBack * pull,
      Tuning.aimSide,
      _aimHeight + Tuning.aimPullRise * pull,
    );
    final pitch = pouch == null
        ? _aimPitch
        : _aimPitchFollowingPouch(outEye, yaw, pouch);
    _lookAlong(
      outEye,
      yaw + _aimToeIn,
      pitch,
      outEye.distanceTo(focus),
      outTarget,
    );
  }

  /// A deep or steep pull takes the pouch down the frame: tilt after it,
  /// but not so far that the top of the structure goes up behind the goal
  /// counter. Past that the pouch sinks toward the bottom edge.
  double _aimPitchFollowingPouch(
    vm.Vector3 rigEye,
    double yaw,
    vm.Vector3 pouch,
  ) {
    final pouchElevation = _elevation(
      rigEye,
      pouch.x,
      pouch.y - rockRadius,
      pouch.z,
    );
    // Each of these is the pitch that puts something on a line of the
    // frame: the pouch on its floor, the top of the structure on its hold
    // line, the pouch on the bottom edge.
    final pitchForPouchFloor =
        pouchElevation + math.atan(Tuning.aimPouchFloor * _aimHalfFovTan);
    if (_aimPitch > pitchForPouchFloor) {
      _measureSpan(rigEye, yaw + _aimToeIn);
      final pitchForTopHold =
          _spanTop - math.atan(Tuning.aimTopHold * _aimHalfFovTan);
      final pitchForPouchEdge =
          pouchElevation + math.atan(Tuning.aimPouchEdge * _aimHalfFovTan);
      return math.min(
        _aimPitch,
        math.min(
          pitchForPouchEdge,
          math.max(pitchForPouchFloor, pitchForTopHold),
        ),
      );
    }
    return _aimPitch;
  }

  // -------------------------------------------------------- stand-off views

  /// Stands off from the box at [center] toward the slingshot, swung
  /// [swing] to the right and raised [elevation], just far enough for the
  /// box to fill the given shares of a frame seen through a lens of
  /// [halfFovTan].
  ///
  /// With [distance] it stands exactly that far off instead. Returns the
  /// distance it stands at.
  double _placeStandOffEye(
    vm.Vector3 outEye,
    vm.Vector3 center,
    vm.Vector3 half,
    double swing,
    double elevation,
    double halfFovTan, {
    double fillWidth = Tuning.holdFillWidth,
    double fillHeight = Tuning.holdFillHeight,
    double? distance,
  }) {
    var towardSlingX = slingRest.x - center.x;
    var towardSlingZ = slingRest.z - center.z;
    final flatLength = math.max(
      1e-3,
      math.sqrt(towardSlingX * towardSlingX + towardSlingZ * towardSlingZ),
    );
    towardSlingX /= flatLength;
    towardSlingZ /= flatLength;
    final cosSwing = math.cos(swing);
    final sinSwing = math.sin(swing);
    final directionX = towardSlingX * cosSwing + towardSlingZ * sinSwing;
    final directionZ = -towardSlingX * sinSwing + towardSlingZ * cosSwing;
    final radius = math.sqrt(half.x * half.x + half.z * half.z);
    final cosElevation = math.cos(elevation);
    final sinElevation = math.sin(elevation);
    final distanceForWidth =
        (radius + Tuning.holdPad) / (halfFovTan * _aspect * fillWidth);
    final distanceForHeight =
        (half.y * cosElevation + radius * sinElevation + Tuning.holdPad) /
        (halfFovTan * fillHeight);
    final standOff =
        distance ??
        math
            .max(distanceForWidth, distanceForHeight)
            .clamp(Tuning.holdMinDistance, Tuning.holdMaxDistance);
    outEye.setValues(
      center.x + directionX * cosElevation * standOff,
      center.y + sinElevation * standOff,
      center.z + directionZ * cosElevation * standOff,
    );
    return standOff;
  }

  /// A thing this far off to the side counts as no farther: without the
  /// limit, the correction in [_measureSpan] would blow up toward the edge
  /// of the view.
  static const double _minForwardShare = 0.3;

  /// The highest and the lowest thing of the level (blocks, villagers and
  /// the feet of the cliffs) as elevations seen from [from], left in
  /// [_spanTop] and [_spanBottom].
  ///
  /// With [heading], the way the camera faces, they are the elevations
  /// that put a thing straight ahead as high in the frame as it will be
  /// where it stands: things off to the side sit farther from the middle
  /// of a flat picture, up and down too.
  void _measureSpan(vm.Vector3 from, [double? heading]) {
    var top = -math.pi;
    var bottom = math.pi;
    for (final spot in _spots) {
      var topElevation = _elevation(from, spot.x, spot.top, spot.z);
      var bottomElevation = _elevation(from, spot.x, spot.bottom, spot.z);
      if (heading != null) {
        final forwardShare = math.max(
          _minForwardShare,
          math.cos(_bearing(from, spot.x, spot.z) - heading),
        );
        topElevation = math.atan(math.tan(topElevation) / forwardShare);
        bottomElevation = math.atan(math.tan(bottomElevation) / forwardShare);
      }
      if (topElevation > top) top = topElevation;
      if (bottomElevation < bottom) bottom = bottomElevation;
    }
    for (final cliff in _cliffs) {
      final footHeight = math.max(0.0, cliff.top - platformCliffDepth);
      final footElevation = _elevation(from, cliff.x, footHeight, cliff.z);
      if (footElevation < bottom) bottom = footElevation;
    }
    _spanTop = top;
    _spanBottom = bottom;
  }

  /// The lens (as its half-height) through which things [span] radians
  /// apart, one above the other, sit at [yBottom] and [yTop] of the frame.
  /// Found by halving between a very long and a very wide lens.
  static double _halfFovTanSpanning(double span, double yBottom, double yTop) {
    var low = 0.02;
    var high = 1.5;
    for (var i = 0; i < 24; i++) {
      final mid = (low + high) / 2;
      if (math.atan(yTop * mid) - math.atan(yBottom * mid) < span) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return (low + high) / 2;
  }

  /// The pitch that puts the middle of the last measured span (see
  /// [_measureSpan]) in the middle of the band of the frame from [yBottom]
  /// to [yTop].
  double _pitchCenteringSpanInBand(
    double yBottom,
    double yTop,
    double halfFovTan,
  ) =>
      (_spanTop + _spanBottom) / 2 -
      math.atan((yTop + yBottom) / 2 * halfFovTan);

  double _holdFovDeg() =>
      spotlight != null ? Tuning.spotlightFovDeg : Tuning.holdFovDeg;

  void _computeHoldPose(vm.Vector3 outEye, vm.Vector3 outTarget) {
    _placeStandOffEye(
      outEye,
      _subjectCenter,
      _subjectHalf,
      _holdSide * Tuning.holdSwingDeg * _radiansPerDegree,
      Tuning.holdElevationDeg * _radiansPerDegree,
      _halfFovTanOf(Tuning.holdFovDeg),
    );
    outTarget.setFrom(_subjectCenter);
  }

  // The camera's move is timed against the ground from the slingshot to a
  // little short of the action, and against no less than this much ground.
  static const double _followStopShort = 1.5;
  static const double _followMinGround = 4.0;

  void _computeFollowPose() {
    // From the aiming spot to the stand-off spot as the rock covers the
    // ground between the slingshot and what it is about to hit, so the
    // camera arrives as the rock does.
    final aimEye = _scratchA;
    final aimTarget = _scratchB;
    final holdEye = _scratchC;
    final holdTarget = _scratchD;
    _computeAimPose(aimEye, aimTarget, _releaseYawDeg, 0, null);
    _computeHoldPose(holdEye, holdTarget);
    final rockPosition = rock;
    if (rockPosition != null) _advanceFlightProgress(rockPosition);
    final progress = _flightProgress;
    final eased = _smoothStep(progress);
    // 0 at both ends of the flight, 1 in the middle.
    final arc = math.sin(math.pi * progress);
    _mix(_wantedEye, aimEye, holdEye, eased);
    _wantedEye.y += Tuning.followLift * arc;
    _mix(_wantedTarget, aimTarget, holdTarget, eased);
    if (rockPosition != null) {
      // Lean the view toward the rock while it is in the air.
      final lean = Tuning.followLookAtRock * arc;
      _wantedTarget
        ..x += (rockPosition.x - _wantedTarget.x) * lean
        ..y += (rockPosition.y - _wantedTarget.y) * lean
        ..z += (rockPosition.z - _wantedTarget.z) * lean;
    }
    final aimLensDeg = _aimFovDeg;
    // The lens opens up mid-flight, which is what sells the speed.
    _wantedFovDeg =
        aimLensDeg +
        (Tuning.holdFovDeg - aimLensDeg) * eased +
        Tuning.followFovKick * arc;
  }

  void _advanceFlightProgress(vm.Vector3 rockPosition) {
    final coveredX = rockPosition.x - slingRest.x;
    final coveredZ = rockPosition.z - slingRest.z;
    final toSubjectX = _subjectCenter.x - slingRest.x;
    final toSubjectZ = _subjectCenter.z - slingRest.z;
    final groundToCover = math.max(
      _followMinGround,
      math.sqrt(toSubjectX * toSubjectX + toSubjectZ * toSubjectZ) -
          _followStopShort,
    );
    final progress =
        math.sqrt(coveredX * coveredX + coveredZ * coveredZ) / groundToCover;
    // Never backwards: a rock that bounces back must not rewind the move.
    if (progress > _flightProgress) {
      _flightProgress = progress.clamp(0.0, 1.0);
    }
  }

  void _computeCelebratePose() {
    // Sweep across the front of the structure and back.
    final sweep = 0.5 - 0.5 * math.cos(_modeSeconds * Tuning.celebrateRate);
    final swing =
        _holdSide *
        (Tuning.holdSwingDeg - Tuning.celebrateSweepDeg * sweep) *
        _radiansPerDegree;
    final levelCenter = _scratchA;
    final levelHalf = _scratchB;
    _copyContentBox(levelCenter, levelHalf);
    _applyMinimumSubjectSize(levelHalf);
    _placeStandOffEye(
      _wantedEye,
      levelCenter,
      levelHalf,
      swing,
      Tuning.celebrateElevationDeg * _radiansPerDegree,
      _halfFovTanOf(Tuning.celebrateFovDeg),
    );
    _wantedTarget.setFrom(levelCenter);
    _wantedFovDeg = Tuning.celebrateFovDeg;
  }

  // ------------------------------------------------------- intro and menu

  /// The share of the frame's width the stage may fill in the establishing
  /// shot.
  static const double _showcaseFillWidth = 0.84;

  /// The establishing shot: the whole stage (structure and cliffs) from the
  /// front, low in the frame so the level's name card can sit above it.
  /// [driftProgress] runs from 0 as the camera drifts across the front.
  void _computeShowcasePose(
    vm.Vector3 outEye,
    vm.Vector3 outTarget,
    double driftProgress,
  ) {
    var halfFovTan = _halfFovTanOf(Tuning.introFovDeg);
    final stageCenter = _scratchC;
    final stageHalf = _scratchD;
    _setCenterAndHalf(_stageMin, _stageMax, stageCenter, stageHalf);
    final swing =
        (Tuning.introSwingFromDeg +
            (Tuning.introSwingToDeg - Tuning.introSwingFromDeg) *
                driftProgress) *
        _radiansPerDegree;
    const elevation = Tuning.introElevationDeg * _radiansPerDegree;
    // The band of the frame the stage may fill: the name card covers
    // everything above it for as long as the intro lasts.
    const yTop = Tuning.introBandTop;
    const yBottom = Tuning.introBandBottom;
    final bandAngle =
        math.atan(yTop * halfFovTan) - math.atan(yBottom * halfFovTan);
    // No closer than the stage's width allows; then as far off as it takes
    // for its top and its foot to span the band.
    final radius = math.sqrt(
      stageHalf.x * stageHalf.x + stageHalf.z * stageHalf.z,
    );
    final minDistance = math.max(
      Tuning.holdMinDistance,
      (radius + Tuning.holdPad) / (halfFovTan * _aspect * _showcaseFillWidth),
    );
    var distance = minDistance;
    // Each pass measures the stage from where the last one stood and
    // corrects the distance; a few passes settle it.
    for (var pass = 0; pass < 4; pass++) {
      _placeStandOffEye(
        outEye,
        stageCenter,
        stageHalf,
        swing,
        elevation,
        halfFovTan,
        distance: distance,
      );
      _measureSpan(outEye);
      distance = (distance * (_spanTop - _spanBottom) / bandAngle).clamp(
        minDistance,
        math.max(minDistance, Tuning.introMaxDistance),
      );
    }
    _placeStandOffEye(
      outEye,
      stageCenter,
      stageHalf,
      swing,
      elevation,
      halfFovTan,
      distance: distance,
    );
    _measureSpan(outEye);
    // A stage too tall for that gets a wider lens instead of more distance.
    final stageAngle = _spanTop - _spanBottom;
    if (stageAngle > bandAngle) {
      halfFovTan = math.min(
        _halfFovTanSpanning(stageAngle, yBottom, yTop),
        _halfFovTanOf(Tuning.introFovMaxDeg),
      );
    }
    _showcaseFovDeg = _fovDegOf(halfFovTan);
    // In the middle of the band, and with the top under the card whatever
    // the lens could not fit.
    final pitchCentered = _pitchCenteringSpanInBand(yBottom, yTop, halfFovTan);
    final pitchWithTopUnderCard = _spanTop - math.atan(yTop * halfFovTan);
    _lookAlong(
      outEye,
      _bearing(outEye, stageCenter.x, stageCenter.z),
      math.max(pitchCentered, pitchWithTopUnderCard),
      outEye.distanceTo(stageCenter),
      outTarget,
    );
  }

  /// How much wider than the aiming lens, in degrees, a retry's drop-in
  /// starts.
  static const int _retryIntroExtraFovDeg = 3;

  void _computeIntroPose() {
    final progress = (_modeSeconds / introSeconds).clamp(0.0, 1.0);
    final aimEye = _scratchA;
    final aimTarget = _scratchB;
    _computeAimPose(
      aimEye,
      aimTarget,
      _aimBearing / _radiansPerDegree,
      0,
      null,
    );
    final aimLensDeg = _aimFovDeg;
    if (!introShowcase) {
      // A retry: drop in from a little above and behind the aiming spot.
      final remaining = 1 - _smoothStep(progress);
      _wantedEye.setValues(
        aimEye.x - math.sin(_aimBearing) * Tuning.introRetryBack * remaining,
        aimEye.y + Tuning.introRetryRise * remaining,
        aimEye.z + math.cos(_aimBearing) * Tuning.introRetryBack * remaining,
      );
      _wantedTarget.setFrom(aimTarget);
      _wantedFovDeg = aimLensDeg + _retryIntroExtraFovDeg * remaining;
      return;
    }
    const showcaseShare = Tuning.introShowcaseShare;
    // Drift across the front of the structure. The drift carries on
    // through the pull back, so the camera never stands still.
    _computeShowcasePose(_wantedEye, _wantedTarget, progress / showcaseShare);
    _wantedFovDeg = _showcaseFovDeg;
    if (progress <= showcaseShare) return;
    // Then pull back over the meadow and land behind the slingshot.
    final pullBackProgress = (progress - showcaseShare) / (1 - showcaseShare);
    final pullBack = _smootherStep(pullBackProgress);
    _mix(_wantedEye, _wantedEye, aimEye, pullBack);
    _wantedEye.y += Tuning.introLift * math.sin(math.pi * pullBack);
    _mix(_wantedTarget, _wantedTarget, aimTarget, pullBack);
    _wantedFovDeg = _showcaseFovDeg + (aimLensDeg - _showcaseFovDeg) * pullBack;
  }

  void _computeMenuPose() {
    // Behind the slingshot and off to its left, drifting slowly: the
    // slingshot stands in the lower right of the frame and the structure in
    // the clear band between the title and the Play button. The three
    // drifts run at different paces, so the motion does not visibly repeat.
    final seconds = _totalSeconds;
    final backDrift = 0.8 * math.sin(seconds * 0.11);
    final sideDrift = Tuning.menuSway * math.sin(seconds * 0.16);
    final heightDrift = 0.3 * math.sin(seconds * 0.09 + 1);
    _placeRigEye(
      _wantedEye,
      _aimBearing,
      Tuning.menuBack + backDrift,
      Tuning.menuSide + sideDrift,
      Tuning.menuHeight + heightDrift,
    );
    final levelCenter = _scratchA;
    _copyContentBox(levelCenter, _scratchB);
    // A lens that fits the structure, top to foot, into the band between
    // the title and the Play button, and gives the focus sphere no more
    // than its share of the width.
    const yTop = Tuning.menuBandTop;
    const yBottom = Tuning.menuBandBottom;
    _measureSpan(_wantedEye);
    final toFocusX = focus.x - slingRest.x;
    final toFocusZ = focus.z - slingRest.z;
    final reach =
        math.sqrt(toFocusX * toFocusX + toFocusZ * toFocusZ) + Tuning.menuBack;
    final halfFovTan = math
        .max(
          _halfFovTanSpanning(_spanTop - _spanBottom, yBottom, yTop),
          focusRadius / reach / Tuning.menuSphereFill / _aspect,
        )
        .clamp(
          _halfFovTanOf(Tuning.menuFovMinDeg),
          _halfFovTanOf(Tuning.menuFovMaxDeg),
        );
    final pitch = _pitchCenteringSpanInBand(yBottom, yTop, halfFovTan);
    // Where in the frame, up or down, that pitch leaves the level's center.
    final centerFrameY =
        math.tan(
          _elevation(_wantedEye, levelCenter.x, levelCenter.y, levelCenter.z) -
              pitch,
        ) /
        halfFovTan;
    _lookAtWithOffset(
      _wantedEye,
      levelCenter,
      halfFovTan,
      Tuning.menuScreenX,
      centerFrameY,
      _wantedTarget,
    );
    _wantedFovDeg = _fovDegOf(halfFovTan);
  }
}
