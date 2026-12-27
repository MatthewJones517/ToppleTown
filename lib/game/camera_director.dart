/// Decides where the camera is and what it looks at, for every phase of
/// the game. Pure math over vectors; the game applies the result to the
/// camera node.
library;

import 'dart:math' as math;

import 'package:flutter_scene/kit.dart' show CameraShake;
import 'package:vector_math/vector_math.dart' as vm;

import 'tuning.dart';

enum CameraMode {
  /// Slow drift around the whole scene, behind the menus.
  menu,

  /// Fly over the structure and land behind the slingshot.
  intro,

  /// Behind and a little above the slingshot.
  aim,

  /// Trail the rock toward the structure.
  follow,

  /// Stand off and watch the structure.
  hold,

  /// Slow orbit around the structure after a win.
  celebrate,
}

class CameraDirector {
  /// Where the camera is this frame, before shake.
  final vm.Vector3 eye = vm.Vector3(9, 6, 14);

  /// What it looks at this frame.
  final vm.Vector3 target = vm.Vector3(0, 2, -20);

  // Inputs, set by the game.
  final vm.Vector3 slingRest = vm.Vector3(
    Tuning.slingRestX,
    Tuning.slingRestY,
    Tuning.slingRestZ,
  );
  final vm.Vector3 focus = vm.Vector3(0, 2, -24);
  double focusRadius = 8;

  /// Current aim, so the camera leans with the sling and eases back as the
  /// pull grows.
  double aimYawDeg = 0;
  double pull = 0;

  /// Position of the rock in flight, or null.
  vm.Vector3? rock;

  double introSeconds = Tuning.introSeconds;

  final CameraShake _shake = CameraShake(
    decayRate: 1.8,
    frequency: 26,
    maxTranslation: vm.Vector3(0.28, 0.28, 0.1),
    maxRotation: vm.Vector3(0.022, 0.022, 0.016),
  );

  CameraMode _mode = CameraMode.menu;
  double _modeTime = 0;
  double _clock = 0;
  bool _snap = true;
  double _holdSide = 1;
  double _celebrateAngle = 0;

  final vm.Vector3 _wantEye = vm.Vector3.zero();
  final vm.Vector3 _wantTarget = vm.Vector3.zero();
  final vm.Vector3 _a = vm.Vector3.zero();
  final vm.Vector3 _b = vm.Vector3.zero();
  final vm.Vector3 _c = vm.Vector3.zero();

  CameraMode get mode => _mode;

  /// Seconds (real time) spent in the current mode.
  double get modeTime => _modeTime;

  bool get introDone => _mode != CameraMode.intro || _modeTime >= introSeconds;

  static double get _halfFovTan =>
      math.tan(Tuning.cameraFovDeg * math.pi / 360);

  void setLevel(vm.Vector3 levelFocus, double radius) {
    focus.setFrom(levelFocus);
    focusRadius = radius;
    // Watch from the side the structure leans away from, for variety.
    _holdSide = levelFocus.x > 0.5 ? -1 : 1;
  }

  void setMode(CameraMode mode, {bool snap = false}) {
    if (snap) _snap = true;
    if (mode == _mode) return;
    if (mode == CameraMode.celebrate) {
      _celebrateAngle = math.atan2(eye.x - focus.x, eye.z - focus.z);
    }
    _mode = mode;
    _modeTime = 0;
  }

  /// Adds camera shake, 0 to 1.
  void addShake(double amount) => _shake.addTrauma(amount);

  /// The shake to apply on top of the look-at this frame, as a local
  /// transform. Call once per frame.
  vm.Matrix4 shakeTransform(double dt) => _shake.update(dt).toMatrix4();

  /// Advances by [dt] real seconds.
  void update(double dt) {
    _modeTime += dt;
    _clock += dt;
    var eyeRate = 4.0;
    var targetRate = 5.0;
    switch (_mode) {
      case CameraMode.menu:
        _menuPose();
        eyeRate = 1.5;
        targetRate = 1.5;
      case CameraMode.intro:
        _introPose();
        eyeRate = 6;
        targetRate = 6;
      case CameraMode.aim:
        _aimPose(_wantEye, _wantTarget, aimYawDeg, pull);
        eyeRate = 5;
        targetRate = 6;
      case CameraMode.follow:
        _followPose();
        eyeRate = 3.2;
        targetRate = 7;
      case CameraMode.hold:
        _holdPose(_wantEye, _wantTarget);
        eyeRate = 2.4;
        targetRate = 3;
      case CameraMode.celebrate:
        _celebratePose(dt);
        eyeRate = 2;
        targetRate = 2.5;
    }
    if (_snap) {
      _snap = false;
      eye.setFrom(_wantEye);
      target.setFrom(_wantTarget);
    } else {
      _ease(eye, _wantEye, eyeRate, dt);
      _ease(target, _wantTarget, targetRate, dt);
    }
    _keepClear();
  }

  static void _ease(vm.Vector3 value, vm.Vector3 goal, double rate, double dt) {
    final k = 1 - math.exp(-rate * dt);
    value.x += (goal.x - value.x) * k;
    value.y += (goal.y - value.y) * k;
    value.z += (goal.z - value.z) * k;
  }

  /// Never under the ground, never inside the structure.
  void _keepClear() {
    if (eye.y < 0.9) eye.y = 0.9;
    final dx = eye.x - focus.x;
    final dy = eye.y - focus.y;
    final dz = eye.z - focus.z;
    final distance = math.sqrt(dx * dx + dy * dy + dz * dz);
    final clear = focusRadius + 2.5;
    if (distance < clear && distance > 1e-3) {
      final push = clear / distance;
      eye.setValues(
        focus.x + dx * push,
        focus.y + dy * push,
        focus.z + dz * push,
      );
      if (eye.y < 0.9) eye.y = 0.9;
    }
  }

  void _menuPose() {
    // Orbit a point between the slingshot and the structure.
    final cx = slingRest.x + (focus.x - slingRest.x) * 0.72;
    final cz = slingRest.z + (focus.z - slingRest.z) * 0.72;
    final angle = 0.75 + _clock * 0.06;
    final radius = focusRadius * 1.5 + 13;
    _wantEye.setValues(
      cx + math.sin(angle) * radius,
      5.5 + 1.5 * math.sin(_clock * 0.13),
      cz + math.cos(angle) * radius,
    );
    _wantTarget.setValues(cx, 1.6 + focus.y * 0.4, cz);
  }

  void _aimPose(
    vm.Vector3 outEye,
    vm.Vector3 outTarget,
    double yawDeg,
    double pull,
  ) {
    // Lean with the aim, but less, so the fork keeps framing the shot.
    final yaw = yawDeg * 0.45 * math.pi / 180;
    final fx = math.sin(yaw);
    final fz = -math.cos(yaw);
    final back = 6.2 + 3.0 * pull;
    outEye.setValues(
      slingRest.x - fx * back,
      slingRest.y + 1.45 + 0.2 * pull,
      slingRest.z - fz * back,
    );
    // Look at a point between "straight ahead" and the structure.
    final range = math.max(
      16.0,
      math.sqrt(
        (focus.x - slingRest.x) * (focus.x - slingRest.x) +
            (focus.z - slingRest.z) * (focus.z - slingRest.z),
      ),
    );
    final ax = slingRest.x + fx * range;
    final az = slingRest.z + fz * range;
    outTarget.setValues(
      ax + (focus.x - ax) * 0.5,
      math.max(1.6, focus.y * 0.75 + 0.8) - 1.3 * pull,
      az + (focus.z - az) * 0.5,
    );
  }

  void _holdPose(vm.Vector3 outEye, vm.Vector3 outTarget) {
    // Stand off toward the slingshot, swung to one side and raised, far
    // enough for the whole focus sphere to fit.
    var tx = slingRest.x - focus.x;
    var tz = slingRest.z - focus.z;
    final flat = math.sqrt(tx * tx + tz * tz);
    tx /= flat;
    tz /= flat;
    final swing = 24 * math.pi / 180 * _holdSide;
    final c = math.cos(swing);
    final s = math.sin(swing);
    final dx = tx * c + tz * s;
    final dz = -tx * s + tz * c;
    final distance = math.min(
      focusRadius / _halfFovTan * 0.82 + 3,
      flat * 0.92,
    );
    const elevation = 15 * math.pi / 180;
    outEye.setValues(
      focus.x + dx * distance * math.cos(elevation),
      focus.y + distance * math.sin(elevation) + 1,
      focus.z + dz * distance * math.cos(elevation),
    );
    outTarget.setValues(focus.x, focus.y + focusRadius * 0.08, focus.z);
  }

  void _followPose() {
    final rockAt = rock;
    _holdPose(_b, _c);
    if (rockAt == null) {
      _wantEye.setFrom(_b);
      _wantTarget.setFrom(_c);
      return;
    }
    _aimPose(_a, _wantTarget, aimYawDeg, 0);
    // How far along the way to the structure the rock is.
    final total = (focus.z - slingRest.z).abs() - focusRadius * 0.5;
    final gone = (rockAt.z - slingRest.z).abs();
    final p = (gone / math.max(total, 1)).clamp(0.0, 1.0);
    final s = p * p * (3 - 2 * p);
    // Drift from the aiming spot toward the stand-off spot, lifted a little
    // so the arc stays in frame, and keep the eye on the rock.
    _wantEye.setValues(
      _a.x + (_b.x - _a.x) * s * 0.8,
      _a.y + (_b.y - _a.y) * s * 0.8 + 1.2 * math.sin(math.pi * p),
      _a.z + (_b.z - _a.z) * s * 0.8,
    );
    final lead = 0.25 + 0.5 * s;
    _wantTarget.setValues(
      rockAt.x + (_c.x - rockAt.x) * lead,
      rockAt.y + (_c.y - rockAt.y) * lead,
      rockAt.z + (_c.z - rockAt.z) * lead,
    );
  }

  void _introPose() {
    final u = (_modeTime / introSeconds).clamp(0.0, 1.0);
    final e = u * u * (3 - 2 * u);
    final r = focusRadius;
    // Start high behind the structure, sweep over it, land at the sling.
    _a.setValues(focus.x - r * 1.0, focus.y + r * 0.7 + 3, focus.z - r * 0.9);
    _b.setValues(focus.x + r * 0.9, focus.y + r * 1.0 + 5, focus.z + r * 1.6);
    _aimPose(_c, _wantTarget, 0, 0);
    final k0 = (1 - e) * (1 - e);
    final k1 = 2 * e * (1 - e);
    final k2 = e * e;
    _wantEye.setValues(
      _a.x * k0 + _b.x * k1 + _c.x * k2,
      _a.y * k0 + _b.y * k1 + _c.y * k2,
      _a.z * k0 + _b.z * k1 + _c.z * k2,
    );
    // Watch the structure for the first half, then settle on the aim view.
    final w = ((u - 0.4) / 0.6).clamp(0.0, 1.0);
    final t = w * w * (3 - 2 * w);
    _wantTarget.setValues(
      focus.x + (_wantTarget.x - focus.x) * t,
      focus.y + (_wantTarget.y - focus.y) * t,
      focus.z + (_wantTarget.z - focus.z) * t,
    );
  }

  void _celebratePose(double dt) {
    _celebrateAngle += dt * 0.28;
    final distance = focusRadius / _halfFovTan * 0.8 + 3;
    const elevation = 17 * math.pi / 180;
    _wantEye.setValues(
      focus.x + math.sin(_celebrateAngle) * distance * math.cos(elevation),
      focus.y + distance * math.sin(elevation) + 1,
      focus.z + math.cos(_celebrateAngle) * distance * math.cos(elevation),
    );
    _wantTarget.setValues(focus.x, focus.y + focusRadius * 0.1, focus.z);
  }
}
