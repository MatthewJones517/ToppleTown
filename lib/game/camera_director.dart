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
    _solved = false;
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

  /// x, z, bottom and top of every block and villager.
  final List<double> _spots = [];

  /// x, z, radius and top of every cliff.
  final List<double> _pillars = [];

  // The aiming rig, solved once per level (see [_solve]).
  bool _solved = false;
  double _aspect = 16 / 9;
  double _aimBearing = 0;
  double _aimHeight = 5;
  double _aimPitch = 0;
  double _aimTan = 0.25;
  double _aimToeIn = 0;

  // What the stand-off view frames: a box, eased toward what the game
  // reports.
  final vm.Vector3 _subject = vm.Vector3.zero();
  final vm.Vector3 _subjectHalf = vm.Vector3.zero();
  final vm.Vector3 _wantSubject = vm.Vector3.zero();
  final vm.Vector3 _wantSubjectHalf = vm.Vector3.zero();
  bool _hasAction = false;
  double _holdSide = -1;

  final CameraShake _shake = CameraShake(
    decayRate: 1.8,
    frequency: 26,
    maxTranslation: vm.Vector3(0.24, 0.24, 0.1),
  );

  CameraMode _mode = CameraMode.menu;
  double _modeTime = 0;
  double _clock = 0;
  bool _snap = true;
  double _releaseYawDeg = 0;
  double _flight = 0;

  // The pose a mode change started from, and how far the blend to the new
  // mode has got.
  final vm.Vector3 _fromEye = vm.Vector3.zero();
  final vm.Vector3 _fromTarget = vm.Vector3.zero();
  double _fromFov = Tuning.cameraFovDeg;
  double _blend = 0;
  double _blendSeconds = 0;

  final vm.Vector3 _wantEye = vm.Vector3.zero();
  final vm.Vector3 _wantTarget = vm.Vector3.zero();
  double _wantFov = Tuning.cameraFovDeg;
  final vm.Vector3 _a = vm.Vector3.zero();
  final vm.Vector3 _b = vm.Vector3.zero();
  final vm.Vector3 _c = vm.Vector3.zero();
  final vm.Vector3 _d = vm.Vector3.zero();
  double _spanTop = 0;
  double _spanBottom = 0;
  double _showcaseFov = Tuning.introFovDeg;
  final vm.Vector3 _dir = vm.Vector3.zero();

  static const double _d2r = math.pi / 180;

  CameraMode get mode => _mode;

  /// Seconds (real time) spent in the current mode.
  double get modeTime => _modeTime;

  bool get introDone => _mode != CameraMode.intro || _modeTime >= introSeconds;

  /// The lens of the aiming view for this level, in degrees.
  double get aimFovDeg {
    if (!_solved) _solve();
    return 2 * math.atan(_aimTan) / _d2r;
  }

  // ---------------------------------------------------------- level data

  /// Takes everything the cameras need from [spec].
  void setLevel(LevelSpec spec) {
    focus.setFrom(spec.focus);
    focusRadius = spec.focusRadius;
    _spots.clear();
    _pillars.clear();
    for (final block in spec.blocks) {
      final m = block.rotation.asRotationMatrix();
      final h = block.kind.halfExtents;
      // Half extents of the turned box along the world axes.
      final hx =
          m.entry(0, 0).abs() * h.x +
          m.entry(0, 1).abs() * h.y +
          m.entry(0, 2).abs() * h.z;
      final hy =
          m.entry(1, 0).abs() * h.x +
          m.entry(1, 1).abs() * h.y +
          m.entry(1, 2).abs() * h.z;
      final hz =
          m.entry(2, 0).abs() * h.x +
          m.entry(2, 1).abs() * h.y +
          m.entry(2, 2).abs() * h.z;
      _addSpot(block.position, hx, hy, hz);
    }
    for (final villager in spec.villagers) {
      _addSpot(
        villager.position,
        villagerRadius,
        villagerHeight / 2,
        villagerRadius,
      );
    }
    if (_spots.isEmpty) {
      final r = focusRadius * 0.5;
      _addSpot(focus, r, math.min(r, focus.y), r);
    }
    _stageMin.setFrom(contentMin);
    _stageMax.setFrom(contentMax);
    for (final static in spec.statics) {
      switch (static.kind) {
        case StaticKind.platformCliff:
          final p = static.position;
          const r = platformCliffRadius;
          _pillars
            ..add(p.x)
            ..add(p.z)
            ..add(r)
            ..add(p.y);
          _grow(
            _stageMin,
            _stageMax,
            p.x - r,
            p.y - platformCliffDepth,
            p.z - r,
          );
          _grow(_stageMin, _stageMax, p.x + r, p.y, p.z + r);
      }
    }
    if (_stageMin.y < 0) _stageMin.y = 0;
    _hasAction = false;
    spotlight = null;
    _holdSide = -1;
    _contentSubject(_subject, _subjectHalf);
    _solved = false;
  }

  void _resetLevel() {
    _spots.clear();
    _pillars.clear();
    final r = focusRadius * 0.5;
    _addSpot(focus, r, math.min(r, focus.y), r);
    _stageMin.setFrom(contentMin);
    _stageMax.setFrom(contentMax);
    _contentSubject(_subject, _subjectHalf);
  }

  void _addSpot(vm.Vector3 p, double hx, double hy, double hz) {
    if (_spots.isEmpty) {
      contentMin.setValues(p.x - hx, p.y - hy, p.z - hz);
      contentMax.setValues(p.x + hx, p.y + hy, p.z + hz);
    } else {
      _grow(contentMin, contentMax, p.x - hx, p.y - hy, p.z - hz);
      _grow(contentMin, contentMax, p.x + hx, p.y + hy, p.z + hz);
    }
    _spots
      ..add(p.x)
      ..add(p.z)
      ..add(p.y - hy)
      ..add(p.y + hy);
  }

  static void _grow(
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

  /// True when a point is close enough to the level to be worth framing.
  /// Debris that flies farther is left to leave the picture.
  bool inArena(double x, double y, double z) {
    final grow = focusRadius * Tuning.holdArenaGrow;
    return x > contentMin.x - grow &&
        x < contentMax.x + grow &&
        z > contentMin.z - grow &&
        z < contentMax.z + grow &&
        y < contentMax.y + grow;
  }

  // ------------------------------------------------------------- subject

  void _contentSubject(vm.Vector3 center, vm.Vector3 half) {
    center
      ..setFrom(contentMin)
      ..add(contentMax)
      ..scale(0.5);
    half
      ..setFrom(contentMax)
      ..sub(contentMin)
      ..scale(0.5);
  }

  /// The rock is about to leave toward [around]: the stand-off view gets
  /// ready to frame that spot, from the side it is on.
  void expectAction(vm.Vector3 around) {
    _hasAction = true;
    final grow = focusRadius * Tuning.holdArenaGrow;
    _wantSubject.setValues(
      around.x.clamp(contentMin.x - grow, contentMax.x + grow),
      around.y.clamp(
        contentMin.y + 1,
        math.max(contentMin.y + 1, contentMax.y),
      ),
      around.z.clamp(contentMin.z - grow, contentMax.z + grow),
    );
    _wantSubjectHalf.setZero();
    _floorSubject(_wantSubjectHalf);
    _subject.setFrom(_wantSubject);
    _subjectHalf.setFrom(_wantSubjectHalf);
    // Watch from the side of the level the shot goes to, so the rest of
    // the structure is behind the action instead of in front of it. A shot
    // down the middle is watched from the sunlit left.
    final ax = focus.x - slingRest.x;
    final az = focus.z - slingRest.z;
    final length = math.max(1e-3, math.sqrt(ax * ax + az * az));
    // Sideways distance of the spot from the line sling to focus, positive
    // to the right of it.
    final side =
        ((around.x - slingRest.x) * -az + (around.z - slingRest.z) * ax) /
        length;
    _holdSide = side > Tuning.holdSideDeadband ? 1 : -1;
  }

  /// What the shot has set in motion, as a box. The stand-off view eases
  /// toward framing it.
  void setAction(vm.Vector3 min, vm.Vector3 max) {
    _hasAction = true;
    _wantSubject
      ..setFrom(min)
      ..add(max)
      ..scale(0.5);
    _wantSubjectHalf
      ..setFrom(max)
      ..sub(min)
      ..scale(0.5);
  }

  /// Back to framing the whole level.
  void clearAction() => _hasAction = false;

  void _floorSubject(vm.Vector3 half) {
    final wide = math.max(
      Tuning.holdMinHalfWidth,
      focusRadius * Tuning.holdMinRadiusShare,
    );
    if (half.x < wide) half.x = wide;
    if (half.z < wide) half.z = wide;
    if (half.y < Tuning.holdMinHalfHeight) half.y = Tuning.holdMinHalfHeight;
  }

  void _updateSubject(double dt) {
    final spot = spotlight;
    var centerRate = 3.5;
    var shrinkRate = 0.8;
    if (spot != null) {
      _a.setFrom(spot);
      _b.setValues(
        Tuning.spotlightHalfWidth,
        Tuning.spotlightHalfHeight,
        Tuning.spotlightHalfWidth,
      );
      centerRate = 4.5;
      shrinkRate = 2.6;
    } else if (_hasAction) {
      _a.setFrom(_wantSubject);
      _b.setFrom(_wantSubjectHalf);
      _floorSubject(_b);
    } else {
      _contentSubject(_a, _b);
      _floorSubject(_b);
    }
    _ease(_subject, _a, centerRate, dt);
    _subjectHalf
      ..x = _easeSize(_subjectHalf.x, _b.x, shrinkRate, dt)
      ..y = _easeSize(_subjectHalf.y, _b.y, shrinkRate, dt)
      ..z = _easeSize(_subjectHalf.z, _b.z, shrinkRate, dt);
  }

  /// Widens quickly, tightens slowly, so the frame never chases a block
  /// that twitches.
  static double _easeSize(double value, double goal, double shrink, double dt) {
    final rate = goal > value ? 6.0 : shrink;
    return value + (goal - value) * (1 - math.exp(-rate * dt));
  }

  // ---------------------------------------------------------------- modes

  void setMode(CameraMode mode, {bool snap = false}) {
    if (snap) _snap = true;
    if (mode == _mode) return;
    _fromEye.setFrom(eye);
    _fromTarget.setFrom(target);
    _fromFov = fovDeg;
    _blend = 0;
    _blendSeconds = _blendFor(_mode, mode);
    if (mode == CameraMode.follow) {
      _releaseYawDeg = aimYawDeg;
      _flight = 0;
    }
    _mode = mode;
    _modeTime = 0;
  }

  static double _blendFor(CameraMode from, CameraMode to) => switch (to) {
    CameraMode.menu => 1.8,
    CameraMode.intro => 0.9,
    CameraMode.aim => from == CameraMode.intro ? 0.0 : Tuning.aimReturnSeconds,
    CameraMode.follow => 0.3,
    CameraMode.hold => from == CameraMode.follow ? 0.45 : 0.8,
    CameraMode.celebrate => 2.0,
  };

  /// Adds camera shake, 0 to 1.
  void addShake(double amount) => _shake.addTrauma(amount);

  /// The shake to apply on top of the look-at this frame, as a local
  /// transform. Call once per frame.
  vm.Matrix4 shakeTransform(double dt) {
    // A long lens magnifies a turn of the camera: scale the turning part
    // so the same hit moves the picture by the same share of the frame.
    final lens = math.tan(fovDeg * math.pi / 360) / math.tan(24 * _d2r);
    _shake.maxRotation.setValues(
      Tuning.shakeTurn * lens,
      Tuning.shakeTurn * lens,
      Tuning.shakeTurn * 0.7 * lens,
    );
    return _shake.update(dt).toMatrix4();
  }

  /// Advances by [dt] real seconds.
  void update(double dt) {
    if (!_solved) _solve();
    _modeTime += dt;
    _clock += dt;
    _updateSubject(dt);
    var rate = 10.0;
    switch (_mode) {
      case CameraMode.menu:
        _menuPose();
        rate = 2;
      case CameraMode.intro:
        _introPose();
        rate = 14;
      case CameraMode.aim:
        _aimPose(_wantEye, _wantTarget, aimYawDeg, pull, pouch);
        _wantFov = 2 * math.atan(_aimTan) / _d2r;
        rate = 10;
      case CameraMode.follow:
        _followPose();
        rate = 12;
      case CameraMode.hold:
        _holdPose(_wantEye, _wantTarget);
        _wantFov = _holdFov();
        rate = 5;
      case CameraMode.celebrate:
        _celebratePose();
        rate = 3;
    }
    if (_snap) {
      _snap = false;
      _blendSeconds = 0;
      eye.setFrom(_wantEye);
      target.setFrom(_wantTarget);
      fovDeg = _wantFov;
    } else if (_blend < _blendSeconds) {
      _blend += dt;
      final u = (_blend / _blendSeconds).clamp(0.0, 1.0);
      final k = u * u * u * (u * (u * 6 - 15) + 10);
      _mix(eye, _fromEye, _wantEye, k);
      _mix(target, _fromTarget, _wantTarget, k);
      fovDeg = _fromFov + (_wantFov - _fromFov) * k;
    } else {
      _ease(eye, _wantEye, rate, dt);
      _ease(target, _wantTarget, rate, dt);
      fovDeg += (_wantFov - fovDeg) * (1 - math.exp(-rate * dt));
    }
    _keepClear();
  }

  /// Where [world] falls in the frame of the current pose: x and y run
  /// from -1 to 1 across it (x to the right, y up). False when the point
  /// is behind the camera.
  bool project(vm.Vector3 world, vm.Vector2 out) =>
      projectWith(eye, target, fovDeg, _aspect, world, out);

  static bool projectWith(
    vm.Vector3 eye,
    vm.Vector3 target,
    double fovDeg,
    double aspect,
    vm.Vector3 world,
    vm.Vector2 out,
  ) {
    var fx = target.x - eye.x;
    var fy = target.y - eye.y;
    var fz = target.z - eye.z;
    final fl = math.sqrt(fx * fx + fy * fy + fz * fz);
    if (fl < 1e-6) return false;
    fx /= fl;
    fy /= fl;
    fz /= fl;
    // right = forward x up, up = right x forward.
    var rx = -fz;
    var rz = fx;
    final rl = math.sqrt(rx * rx + rz * rz);
    if (rl < 1e-6) return false;
    rx /= rl;
    rz /= rl;
    final ux = -rz * fy;
    final uy = rz * fx - rx * fz;
    final uz = rx * fy;
    final ox = world.x - eye.x;
    final oy = world.y - eye.y;
    final oz = world.z - eye.z;
    final depth = ox * fx + oy * fy + oz * fz;
    if (depth < 0.1) return false;
    final t = math.tan(fovDeg * math.pi / 360);
    out
      ..x = (ox * rx + oz * rz) / depth / (t * aspect)
      ..y = (ox * ux + oy * uy + oz * uz) / depth / t;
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
    var fx = target.x - eye.x;
    var fy = target.y - eye.y;
    var fz = target.z - eye.z;
    final fl = math.sqrt(fx * fx + fy * fy + fz * fz);
    if (fl < 1e-6) return false;
    fx /= fl;
    fy /= fl;
    fz /= fl;
    var rx = -fz;
    var rz = fx;
    final rl = math.sqrt(rx * rx + rz * rz);
    if (rl < 1e-6) return false;
    rx /= rl;
    rz /= rl;
    final ux = -rz * fy;
    final uy = rz * fx - rx * fz;
    final uz = rx * fy;
    final t = math.tan(fovDeg * math.pi / 360);
    final sx = x * t * aspect;
    final sy = y * t;
    out
      ..setValues(fx + rx * sx + ux * sy, fy + uy * sy, fz + rz * sx + uz * sy)
      ..normalize();
    return true;
  }

  /// The ray through ([x], [y]) of the current pose.
  bool ray(double x, double y, vm.Vector3 out) =>
      rayWith(eye, target, fovDeg, _aspect, x, y, out);

  // ----------------------------------------------------------------- math

  static void _ease(vm.Vector3 value, vm.Vector3 goal, double rate, double dt) {
    final k = 1 - math.exp(-rate * dt);
    value.x += (goal.x - value.x) * k;
    value.y += (goal.y - value.y) * k;
    value.z += (goal.z - value.z) * k;
  }

  static void _mix(vm.Vector3 out, vm.Vector3 a, vm.Vector3 b, double k) {
    out.setValues(
      a.x + (b.x - a.x) * k,
      a.y + (b.y - a.y) * k,
      a.z + (b.z - a.z) * k,
    );
  }

  static double _smooth(double u) {
    final t = u.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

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

  static void _direction(vm.Vector3 out, double yaw, double pitch) {
    final flat = math.cos(pitch);
    out.setValues(math.sin(yaw) * flat, math.sin(pitch), -math.cos(yaw) * flat);
  }

  /// A spot [back] behind the pouch's rest, [side] to its right and
  /// [height] up, for a rig that faces [yaw].
  void _rigEye(
    vm.Vector3 out,
    double yaw,
    double back,
    double side,
    double height,
  ) {
    final s = math.sin(yaw);
    final c = math.cos(yaw);
    out.setValues(
      slingRest.x - s * back + c * side,
      height,
      slingRest.z + c * back + s * side,
    );
  }

  /// Aims a camera at [from] so that [subject] lands at ([sx], [sy]) in the
  /// frame (-1 to 1, x right, y up), for a lens of half-height [fovTan].
  void _lookWithOffset(
    vm.Vector3 from,
    vm.Vector3 subject,
    double fovTan,
    double sx,
    double sy,
    vm.Vector3 outTarget,
  ) {
    final yaw =
        _bearing(from, subject.x, subject.z) - math.atan(sx * fovTan * _aspect);
    final pitch =
        _elevation(from, subject.x, subject.y, subject.z) -
        math.atan(sy * fovTan);
    _direction(_dir, yaw, pitch);
    final reach = from.distanceTo(subject);
    outTarget.setValues(
      from.x + _dir.x * reach,
      from.y + _dir.y * reach,
      from.z + _dir.z * reach,
    );
  }

  /// Never under the ground, in the scenery, in a cliff, in the structure
  /// or in the slingshot.
  void _keepClear() {
    if (eye.y < Tuning.cameraMinHeight) eye.y = Tuning.cameraMinHeight;
    // The fences run at x = +-16.2 with trees behind them.
    if (eye.x > Tuning.cameraMaxX) eye.x = Tuning.cameraMaxX;
    if (eye.x < -Tuning.cameraMaxX) eye.x = -Tuning.cameraMaxX;
    for (var i = 0; i < _pillars.length; i += 4) {
      final clear = _pillars[i + 2] + 1.5;
      if (eye.y > _pillars[i + 3] + 1.2) continue;
      _pushOut(_pillars[i], _pillars[i + 1], clear);
    }
    if (eye.y < slingRest.y + 1.3) {
      _pushOut(slingRest.x, slingRest.z - 0.32, 2.4);
    }
    const pad = 1.5;
    if (eye.x > contentMin.x - pad &&
        eye.x < contentMax.x + pad &&
        eye.z > contentMin.z - pad &&
        eye.z < contentMax.z + pad &&
        eye.y < contentMax.y + pad) {
      eye.y = contentMax.y + pad;
    }
  }

  /// Moves the eye sideways out of an upright cylinder.
  void _pushOut(double x, double z, double radius) {
    final dx = eye.x - x;
    final dz = eye.z - z;
    final d2 = dx * dx + dz * dz;
    if (d2 >= radius * radius) return;
    if (d2 < 1e-6) {
      eye.z = z + radius;
      return;
    }
    final k = radius / math.sqrt(d2);
    eye
      ..x = x + dx * k
      ..z = z + dz * k;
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
  void _solve() {
    _solved = true;
    _aimBearing = math.atan2(focus.x - slingRest.x, -(focus.z - slingRest.z));

    const forkRise = 0.15;
    const forkAhead = 0.32;
    final gap = Tuning.aimForkGapDeg * _d2r;
    var height = slingRest.y + Tuning.aimMinRise;
    while (height < Tuning.aimMaxHeight) {
      _rigEye(_a, _aimBearing, Tuning.aimBack, Tuning.aimSide, height);
      final fork = _elevation(
        _a,
        slingRest.x,
        slingRest.y + forkRise,
        slingRest.z - forkAhead,
      );
      var foot = double.infinity;
      for (var i = 0; i < _spots.length; i += 4) {
        final e = _elevation(_a, _spots[i], _spots[i + 2], _spots[i + 1]);
        if (e < foot) foot = e;
      }
      if (foot - fork >= gap) break;
      height += 0.1;
    }
    _aimHeight = height;

    // The two things the frame is hung between, seen from where the eye is
    // at a typical pull.
    const fit = Tuning.aimFitPull;
    _rigEye(
      _a,
      _aimBearing,
      Tuning.aimBack + Tuning.aimPullBack * fit,
      Tuning.aimSide,
      height + Tuning.aimPullRise * fit,
    );
    _direction(_dir, _aimBearing, Tuning.defaultPitchDeg * _d2r);
    const stretch = Tuning.maxStretch * fit;
    final bottom = _elevation(
      _a,
      slingRest.x - _dir.x * stretch,
      slingRest.y - _dir.y * stretch - rockRadius,
      slingRest.z - _dir.z * stretch,
    );
    var top = bottom + 0.05;
    for (var i = 0; i < _spots.length; i += 4) {
      final e = _elevation(
        _a,
        _spots[i],
        _spots[i + 3] + Tuning.aimHeadroom,
        _spots[i + 1],
      );
      if (e > top) top = e;
    }
    const kt = Tuning.aimTopAnchor;
    const kb = Tuning.aimBottomAnchor;
    var lo = bottom;
    var hi = top;
    for (var i = 0; i < 40; i++) {
      final mid = (lo + hi) / 2;
      if (math.tan(top - mid) * kb > math.tan(mid - bottom) * kt) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    var t = math.tan(top - (lo + hi) / 2) / kt;
    // Wide enough for the level's focus sphere, whatever its height.
    final reach = _a.distanceTo(focus);
    final sphere = math.tan(math.asin(math.min(0.95, focusRadius / reach)));
    t = math.max(t, sphere / (Tuning.aimSphereFill * _aspect));
    t = t.clamp(
      math.tan(Tuning.aimFovMinDeg * _d2r / 2),
      math.tan(Tuning.aimFovMaxDeg * _d2r / 2),
    );
    _aimTan = t;
    // With the lens settled, the slingshot keeps its place at the bottom;
    // only a structure too tall for the longest lens moves it down.
    final pitchForPouch = bottom + math.atan(kb * t);
    final pitchForTop = top - math.atan(Tuning.aimTopLimit * t);
    _aimPitch = math.max(pitchForPouch, pitchForTop);

    // Turn the view so the focus sits where it should across the frame,
    // although the eye stands to one side of the slingshot.
    _rigEye(_a, _aimBearing, Tuning.aimBack, Tuning.aimSide, height);
    _aimToeIn =
        _bearing(_a, focus.x, focus.z) -
        _aimBearing -
        math.atan(Tuning.aimFocusScreenX * t * _aspect);
  }

  void _aimPose(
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
    final engaged = _smooth(pull / Tuning.aimYawPullFull);
    var turn = yawDeg * _d2r - _aimBearing;
    turn *= Tuning.aimYawFollow * engaged;
    final limit = math.atan(Tuning.aimYawKeepFocus * _aimTan * _aspect);
    turn = turn.clamp(-limit, limit);
    final yaw = _aimBearing + turn;
    _rigEye(
      outEye,
      yaw,
      Tuning.aimBack + Tuning.aimPullBack * pull,
      Tuning.aimSide,
      _aimHeight + Tuning.aimPullRise * pull,
    );
    var pitch = _aimPitch;
    if (pouch != null) {
      // A deep or steep pull takes the pouch down the frame: tilt after it,
      // but not so far that the top of the structure goes up behind the
      // goal counter. Past that the pouch sinks toward the bottom edge.
      final low = _elevation(outEye, pouch.x, pouch.y - rockRadius, pouch.z);
      final floor = low + math.atan(Tuning.aimPouchFloor * _aimTan);
      if (pitch > floor) {
        _span(outEye, yaw + _aimToeIn);
        final hold = _spanTop - math.atan(Tuning.aimTopHold * _aimTan);
        final edge = low + math.atan(Tuning.aimPouchEdge * _aimTan);
        pitch = math.min(pitch, math.min(edge, math.max(floor, hold)));
      }
    }
    _direction(_dir, yaw + _aimToeIn, pitch);
    final reach = outEye.distanceTo(focus);
    outTarget.setValues(
      outEye.x + _dir.x * reach,
      outEye.y + _dir.y * reach,
      outEye.z + _dir.z * reach,
    );
  }

  // -------------------------------------------------------- stand-off views

  /// Stands off from the box at [center] toward the slingshot, swung
  /// [swing] to the right and raised [elevation], just far enough for the
  /// box to fill the given shares of a frame of half-height [fovTan].
  ///
  /// With [distance] it stands exactly that far off instead. Returns the
  /// distance it stands at.
  double _framePose(
    vm.Vector3 outEye,
    vm.Vector3 center,
    vm.Vector3 half,
    double swing,
    double elevation,
    double fovTan, {
    double fillWidth = Tuning.holdFillWidth,
    double fillHeight = Tuning.holdFillHeight,
    double? distance,
  }) {
    var tx = slingRest.x - center.x;
    var tz = slingRest.z - center.z;
    final flat = math.max(1e-3, math.sqrt(tx * tx + tz * tz));
    tx /= flat;
    tz /= flat;
    final c = math.cos(swing);
    final s = math.sin(swing);
    final dx = tx * c + tz * s;
    final dz = -tx * s + tz * c;
    final radius = math.sqrt(half.x * half.x + half.z * half.z);
    final ce = math.cos(elevation);
    final se = math.sin(elevation);
    final forWidth = (radius + Tuning.holdPad) / (fovTan * _aspect * fillWidth);
    final forHeight =
        (half.y * ce + radius * se + Tuning.holdPad) / (fovTan * fillHeight);
    final off =
        distance ??
        math
            .max(forWidth, forHeight)
            .clamp(Tuning.holdMinDistance, Tuning.holdMaxDistance);
    outEye.setValues(
      center.x + dx * ce * off,
      center.y + se * off,
      center.z + dz * ce * off,
    );
    return off;
  }

  /// The highest and the lowest thing of the level (blocks, villagers and
  /// the feet of the cliffs) as elevations seen from [from], left in
  /// [_spanTop] and [_spanBottom].
  ///
  /// With [heading], the way the camera faces, they are the elevations
  /// that put a thing straight ahead as high in the frame as it will be
  /// where it stands: things off to the side sit farther from the middle
  /// of a flat picture, up and down too.
  void _span(vm.Vector3 from, [double? heading]) {
    var top = -math.pi;
    var bottom = math.pi;
    for (var i = 0; i < _spots.length; i += 4) {
      var t = _elevation(from, _spots[i], _spots[i + 3], _spots[i + 1]);
      var b = _elevation(from, _spots[i], _spots[i + 2], _spots[i + 1]);
      if (heading != null) {
        final aside = math.max(
          0.3,
          math.cos(_bearing(from, _spots[i], _spots[i + 1]) - heading),
        );
        t = math.atan(math.tan(t) / aside);
        b = math.atan(math.tan(b) / aside);
      }
      if (t > top) top = t;
      if (b < bottom) bottom = b;
    }
    for (var i = 0; i < _pillars.length; i += 4) {
      final foot = math.max(0.0, _pillars[i + 3] - platformCliffDepth);
      final b = _elevation(from, _pillars[i], foot, _pillars[i + 1]);
      if (b < bottom) bottom = b;
    }
    _spanTop = top;
    _spanBottom = bottom;
  }

  /// Half-height of the lens through which things [span] radians apart, one
  /// above the other, sit at [yBottom] and [yTop] of the frame.
  static double _lensFor(double span, double yBottom, double yTop) {
    var lo = 0.02;
    var hi = 1.5;
    for (var i = 0; i < 24; i++) {
      final mid = (lo + hi) / 2;
      if (math.atan(yTop * mid) - math.atan(yBottom * mid) < span) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return (lo + hi) / 2;
  }

  double _holdFov() =>
      spotlight != null ? Tuning.spotlightFovDeg : Tuning.holdFovDeg;

  void _holdPose(vm.Vector3 outEye, vm.Vector3 outTarget) {
    _framePose(
      outEye,
      _subject,
      _subjectHalf,
      _holdSide * Tuning.holdSwingDeg * _d2r,
      Tuning.holdElevationDeg * _d2r,
      math.tan(Tuning.holdFovDeg * _d2r / 2),
    );
    outTarget.setFrom(_subject);
  }

  void _followPose() {
    // From the aiming spot to the stand-off spot as the rock covers the
    // ground between the slingshot and what it is about to hit, so the
    // camera arrives as the rock does.
    _aimPose(_a, _b, _releaseYawDeg, 0, null);
    _holdPose(_c, _d);
    final at = rock;
    if (at != null) {
      final gx = at.x - slingRest.x;
      final gz = at.z - slingRest.z;
      final sx = _subject.x - slingRest.x;
      final sz = _subject.z - slingRest.z;
      final total = math.max(4.0, math.sqrt(sx * sx + sz * sz) - 1.5);
      final p = math.sqrt(gx * gx + gz * gz) / total;
      // Never backwards: a rock that bounces back must not rewind the move.
      if (p > _flight) _flight = p.clamp(0.0, 1.0);
    }
    final p = _flight;
    final s = _smooth(p);
    final arc = math.sin(math.pi * p);
    _mix(_wantEye, _a, _c, s);
    _wantEye.y += Tuning.followLift * arc;
    _mix(_wantTarget, _b, _d, s);
    if (at != null) {
      // Lean the view toward the rock while it is in the air.
      final lean = Tuning.followLookAtRock * arc;
      _wantTarget
        ..x += (at.x - _wantTarget.x) * lean
        ..y += (at.y - _wantTarget.y) * lean
        ..z += (at.z - _wantTarget.z) * lean;
    }
    final aimFov = 2 * math.atan(_aimTan) / _d2r;
    // The lens opens up mid-flight, which is what sells the speed.
    _wantFov =
        aimFov + (Tuning.holdFovDeg - aimFov) * s + Tuning.followFovKick * arc;
  }

  void _celebratePose() {
    // Sweep across the front of the structure and back.
    final sweep = 0.5 - 0.5 * math.cos(_modeTime * Tuning.celebrateRate);
    final swing =
        _holdSide *
        (Tuning.holdSwingDeg - Tuning.celebrateSweepDeg * sweep) *
        _d2r;
    _contentSubject(_a, _b);
    _floorSubject(_b);
    _framePose(
      _wantEye,
      _a,
      _b,
      swing,
      Tuning.celebrateElevationDeg * _d2r,
      math.tan(Tuning.celebrateFovDeg * _d2r / 2),
    );
    _wantTarget.setFrom(_a);
    _wantFov = Tuning.celebrateFovDeg;
  }

  // ------------------------------------------------------- intro and menu

  /// The establishing shot: the whole stage (structure and cliffs) from the
  /// front, low in the frame so the level's name card can sit above it.
  void _showcasePose(vm.Vector3 outEye, vm.Vector3 outTarget, double u) {
    var fovTan = math.tan(Tuning.introFovDeg * _d2r / 2);
    _c
      ..setFrom(_stageMin)
      ..add(_stageMax)
      ..scale(0.5);
    _d
      ..setFrom(_stageMax)
      ..sub(_stageMin)
      ..scale(0.5);
    final swing =
        (Tuning.introSwingFromDeg +
            (Tuning.introSwingToDeg - Tuning.introSwingFromDeg) * u) *
        _d2r;
    const elevation = Tuning.introElevationDeg * _d2r;
    // The band of the frame the stage may fill: the name card covers
    // everything above it for as long as the intro lasts.
    const yTop = Tuning.introBandTop;
    const yBottom = Tuning.introBandBottom;
    final want = math.atan(yTop * fovTan) - math.atan(yBottom * fovTan);
    // No closer than the stage's width allows; then as far off as it takes
    // for its top and its foot to span the band.
    final radius = math.sqrt(_d.x * _d.x + _d.z * _d.z);
    final least = math.max(
      Tuning.holdMinDistance,
      (radius + Tuning.holdPad) / (fovTan * _aspect * 0.84),
    );
    var distance = least;
    for (var i = 0; i < 4; i++) {
      _framePose(outEye, _c, _d, swing, elevation, fovTan, distance: distance);
      _span(outEye);
      distance = (distance * (_spanTop - _spanBottom) / want).clamp(
        least,
        math.max(least, Tuning.introMaxDistance),
      );
    }
    _framePose(outEye, _c, _d, swing, elevation, fovTan, distance: distance);
    _span(outEye);
    // A stage too tall for that gets a wider lens instead of more distance.
    final span = _spanTop - _spanBottom;
    if (span > want) {
      fovTan = math.min(
        _lensFor(span, yBottom, yTop),
        math.tan(Tuning.introFovMaxDeg * _d2r / 2),
      );
    }
    _showcaseFov = 2 * math.atan(fovTan) / _d2r;
    // In the middle of the band, and with the top under the card whatever
    // the lens could not fit.
    final centered =
        (_spanTop + _spanBottom) / 2 - math.atan((yTop + yBottom) / 2 * fovTan);
    final under = _spanTop - math.atan(yTop * fovTan);
    _direction(_dir, _bearing(outEye, _c.x, _c.z), math.max(centered, under));
    final reach = outEye.distanceTo(_c);
    outTarget.setValues(
      outEye.x + _dir.x * reach,
      outEye.y + _dir.y * reach,
      outEye.z + _dir.z * reach,
    );
  }

  void _introPose() {
    final u = (_modeTime / introSeconds).clamp(0.0, 1.0);
    _aimPose(_a, _b, _aimBearing / _d2r, 0, null);
    final aimFov = 2 * math.atan(_aimTan) / _d2r;
    if (!introShowcase) {
      // A retry: drop in from a little above and behind the aiming spot.
      final k = 1 - _smooth(u);
      _wantEye.setValues(
        _a.x - math.sin(_aimBearing) * Tuning.introRetryBack * k,
        _a.y + Tuning.introRetryRise * k,
        _a.z + math.cos(_aimBearing) * Tuning.introRetryBack * k,
      );
      _wantTarget.setFrom(_b);
      _wantFov = aimFov + 3 * k;
      return;
    }
    const share = Tuning.introShowcaseShare;
    // Drift across the front of the structure. The drift carries on
    // through the pull back, so the camera never stands still.
    _showcasePose(_wantEye, _wantTarget, u / share);
    _wantFov = _showcaseFov;
    if (u <= share) return;
    // Then pull back over the meadow and land behind the slingshot.
    final ub = (u - share) / (1 - share);
    final s = ub * ub * ub * (ub * (ub * 6 - 15) + 10);
    _mix(_wantEye, _wantEye, _a, s);
    _wantEye.y += Tuning.introLift * math.sin(math.pi * s);
    _mix(_wantTarget, _wantTarget, _b, s);
    _wantFov = _showcaseFov + (aimFov - _showcaseFov) * s;
  }

  void _menuPose() {
    // Behind the slingshot and off to its left, drifting slowly: the
    // slingshot stands in the lower right of the frame and the structure in
    // the clear band between the title and the Play button.
    final t = _clock;
    _rigEye(
      _wantEye,
      _aimBearing,
      Tuning.menuBack + 0.8 * math.sin(t * 0.11),
      Tuning.menuSide + Tuning.menuSway * math.sin(t * 0.16),
      Tuning.menuHeight + 0.3 * math.sin(t * 0.09 + 1),
    );
    _contentSubject(_a, _b);
    // A lens that fits the structure, top to foot, into the band between
    // the title and the Play button, and gives the focus sphere no more
    // than its share of the width.
    const yTop = Tuning.menuBandTop;
    const yBottom = Tuning.menuBandBottom;
    _span(_wantEye);
    final fx = focus.x - slingRest.x;
    final fz = focus.z - slingRest.z;
    final reach = math.sqrt(fx * fx + fz * fz) + Tuning.menuBack;
    final fovTan = math
        .max(
          _lensFor(_spanTop - _spanBottom, yBottom, yTop),
          focusRadius / reach / Tuning.menuSphereFill / _aspect,
        )
        .clamp(
          math.tan(Tuning.menuFovMinDeg * _d2r / 2),
          math.tan(Tuning.menuFovMaxDeg * _d2r / 2),
        );
    final pitch =
        (_spanTop + _spanBottom) / 2 - math.atan((yTop + yBottom) / 2 * fovTan);
    _lookWithOffset(
      _wantEye,
      _a,
      fovTan,
      Tuning.menuScreenX,
      math.tan(_elevation(_wantEye, _a.x, _a.y, _a.z) - pitch) / fovTan,
      _wantTarget,
    );
    _wantFov = 2 * math.atan(fovTan) / _d2r;
  }
}
