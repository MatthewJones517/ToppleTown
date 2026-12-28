// The cameras are pure math over the level's data, so they can be checked
// without a window: where the villagers and the slingshot fall in the frame
// while aiming, that the eye never ends up in the ground, a cliff or the
// structure, and that no mode change makes the picture jump.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/camera_director.dart';
import 'package:topple_town/game/camera_fixtures.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/levels.dart';
import 'package:topple_town/game/sling.dart';
import 'package:topple_town/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

const double _dt = 1 / 60;
const double _villagerHalfHeight = 0.45;

/// The tests measure sizes on a screen 900 pixels tall; the frame runs from
/// -1 to 1 over that height.
const int _halfScreenHeightPixels = 450;

/// The goal counter sits at the top center of the frame, from this height
/// up.
const double _goalCounterBottom = 0.78;

/// Where the intro's name card ends, as a share of the frame from its
/// middle: 570 of 900 pixels down. The card stays up for the whole intro.
const double _cardBottom = -0.27;

/// The registered levels, the off-menu test levels and the camera fixtures:
/// low and near, wide and far, on a cliff, and a ten meter keep.
List<LevelSpec> _allLevels() => [
  ...Levels.all(),
  Levels.testMeadow(),
  Levels.testCliff(),
  Levels.testTnt(),
  Levels.stress(),
  ...CameraFixtures.all(),
];

CameraDirector _createDirector(
  LevelSpec spec, {
  CameraMode mode = CameraMode.aim,
}) {
  final director = CameraDirector()
    ..aspect = 16 / 9
    ..setLevel(spec)
    ..setMode(mode, snap: true)
    ..update(_dt);
  return director;
}

void _runFor(
  CameraDirector director,
  double seconds, [
  void Function()? afterEachFrame,
]) {
  for (var t = 0.0; t < seconds; t += _dt) {
    director.update(_dt);
    afterEachFrame?.call();
  }
}

vm.Vector2 _framePositionOf(CameraDirector director, vm.Vector3 world) {
  final out = vm.Vector2.zero();
  expect(director.project(world, out), isTrue, reason: 'behind the camera');
  return out;
}

vm.Vector2 _framePositionOfXyz(
  CameraDirector director,
  double x,
  double y,
  double z,
) => _framePositionOf(director, vm.Vector3(x, y, z));

vm.Vector3 _head(VillagerSpec villager) => vm.Vector3(
  villager.position.x,
  villager.position.y + _villagerHalfHeight,
  villager.position.z,
);

vm.Vector3 _feet(VillagerSpec villager) => vm.Vector3(
  villager.position.x,
  villager.position.y - _villagerHalfHeight,
  villager.position.z,
);

/// Height of a villager on a 900 pixel tall screen.
double _heightInPixels(CameraDirector director, VillagerSpec villager) =>
    (_framePositionOf(director, _head(villager)).y -
        _framePositionOf(director, _feet(villager)).y) *
    _halfScreenHeightPixels;

/// The eye is above the grass, inside the fences, outside every cliff and
/// outside the box the structure stands in.
void _expectEyeIsClear(CameraDirector director, LevelSpec spec, String when) {
  final eye = director.eye;
  final where = '${spec.id} $when: eye $eye';
  expect(eye.x.isFinite && eye.y.isFinite && eye.z.isFinite, isTrue);
  expect(director.target.distanceTo(eye), greaterThan(1), reason: where);
  expect(director.fovDeg, inInclusiveRange(18, 60), reason: where);
  expect(
    eye.y,
    greaterThanOrEqualTo(Tuning.cameraMinHeight - 1e-6),
    reason: where,
  );
  expect(
    eye.x.abs(),
    lessThanOrEqualTo(Tuning.cameraMaxX + 1e-6),
    reason: where,
  );
  for (final staticSpec in spec.statics) {
    if (staticSpec.kind != StaticKind.platformCliff) continue;
    final flat = math.sqrt(
      math.pow(eye.x - staticSpec.position.x, 2) +
          math.pow(eye.z - staticSpec.position.z, 2),
    );
    expect(
      flat > platformCliffRadius + 0.5 || eye.y > staticSpec.position.y + 1,
      isTrue,
      reason: '$where is in the cliff at ${staticSpec.position}',
    );
  }
  final min = director.contentMin;
  final max = director.contentMax;
  final inside =
      eye.x > min.x &&
      eye.x < max.x &&
      eye.y > min.y &&
      eye.y < max.y &&
      eye.z > min.z &&
      eye.z < max.z;
  expect(inside, isFalse, reason: '$where is inside the structure');
}

/// Plays a whole round through the director the way the game drives it and
/// calls [afterEachFrame] after every frame.
void _playRound(
  CameraDirector director,
  LevelSpec spec,
  void Function(String when) afterEachFrame,
) {
  final rest = Sling.defaultRest;
  director.setMode(CameraMode.menu, snap: true);
  _runFor(director, 12, () => afterEachFrame('menu'));

  director
    ..introShowcase = true
    ..introSeconds = Tuning.introSeconds
    ..setMode(CameraMode.intro);
  _runFor(director, Tuning.introSeconds, () => afterEachFrame('intro'));

  for (final villager in spec.villagers) {
    final aim =
        Sling.aimAt(villager.position) ??
        Sling.aimAt(villager.position, pitchDeg: 32) ??
        const SlingAim(yawDeg: 0, pitchDeg: 20, power: 0.7);
    director
      ..clearAction()
      ..rock = null
      ..setMode(CameraMode.aim);
    // Pull back over half a second, hold, let go.
    for (var t = 0.0; t < 1.6; t += _dt) {
      final drawnShare = math.min(1.0, t / 0.5);
      final drawn = SlingAim(
        yawDeg: aim.yawDeg * drawnShare,
        pitchDeg: aim.pitchDeg,
        power: aim.power * drawnShare,
      );
      director
        ..aimYawDeg = drawn.yawDeg
        ..pull = drawn.power
        ..pouch = Sling.pouchPosition(rest, drawn)
        ..update(_dt);
      afterEachFrame('aim');
    }
    final from = Sling.pouchPosition(rest, aim);
    final velocity = Sling.velocity(aim);
    director
      ..pouch = null
      ..pull = 0
      ..expectAction(villager.position)
      ..setMode(CameraMode.follow);
    final rock = vm.Vector3.copy(from);
    for (var t = 0.0; t < 3; t += _dt) {
      rock
        ..x = from.x + velocity.x * t
        ..y = from.y + velocity.y * t - 0.5 * Tuning.gravity * t * t
        ..z = from.z + velocity.z * t;
      if (rock.y < 0.3 || rock.distanceTo(villager.position) < 0.6) break;
      director
        ..rock = rock
        ..update(_dt);
      afterEachFrame('follow');
    }
    final low = vm.Vector3(
      villager.position.x - 1.5,
      math.max(0, villager.position.y - 2),
      villager.position.z - 1.5,
    );
    final high = vm.Vector3(
      villager.position.x + 1.5,
      villager.position.y + 1,
      villager.position.z + 1.5,
    );
    director
      ..rock = null
      ..setAction(low, high)
      ..setMode(CameraMode.hold);
    _runFor(director, 2.5, () => afterEachFrame('hold'));
    // The slow-motion beat on a knock-out.
    director.spotlight = villager.position;
    _runFor(director, 1.2, () => afterEachFrame('spotlight'));
    director.spotlight = null;
  }
  director.setMode(CameraMode.celebrate);
  _runFor(director, 14, () => afterEachFrame('celebrate'));
}

void main() {
  group('aiming', () {
    for (final spec in _allLevels()) {
      test('${spec.id}: villagers and slingshot are in the frame', () {
        final director = _createDirector(spec);
        final rest = Sling.defaultRest;
        _runFor(director, 1);

        var lowestFeet = double.infinity;
        for (final villager in spec.villagers) {
          final head = _framePositionOf(director, _head(villager));
          final feet = _framePositionOf(director, _feet(villager));
          final who =
              '${spec.id} ${villager.kind.name} at ${villager.position}';
          // Clear of the screen edges and of the goal counter (top center).
          expect(head.x.abs(), lessThan(0.9), reason: who);
          expect(head.y, lessThan(_goalCounterBottom), reason: who);
          expect(feet.y, greaterThan(-0.55), reason: who);
          lowestFeet = math.min(lowestFeet, feet.y);
        }
        // The slingshot: pouch and both fork tips, low in the frame.
        final pouch = _framePositionOf(director, rest);
        final left = _framePositionOfXyz(
          director,
          rest.x - 0.75,
          rest.y + 0.1,
          0,
        );
        final right = _framePositionOfXyz(
          director,
          rest.x + 0.75,
          rest.y + 0.1,
          0,
        );
        for (final point in [pouch, left, right]) {
          expect(
            point.x.abs(),
            lessThan(0.9),
            reason: '${spec.id} sling $point',
          );
          expect(
            point.y,
            inInclusiveRange(-0.95, -0.1),
            reason: '${spec.id} sling $point',
          );
          // No fork tip stands in front of a villager.
          expect(
            point.y,
            lessThan(lowestFeet),
            reason: '${spec.id} sling $point',
          );
        }
        // The slingshot is off to the right, not on the line of sight.
        expect(
          pouch.x,
          greaterThan(_framePositionOf(director, director.focus).x),
        );
      });

      test('${spec.id}: villagers are big enough to read', () {
        final director = _createDirector(spec);
        _runFor(director, 1);
        // The old fixed 48 degree lens from (0, 5, 8): the same villager's
        // height on screen, for comparison.
        final old = vm.Vector2.zero();
        final oldEye = vm.Vector3(0, 5, 8);
        for (final villager in spec.villagers) {
          final now = _heightInPixels(director, villager);
          CameraDirector.projectWith(
            oldEye,
            spec.focus,
            48,
            16 / 9,
            _head(villager),
            old,
          );
          final top = old.y;
          CameraDirector.projectWith(
            oldEye,
            spec.focus,
            48,
            16 / 9,
            _feet(villager),
            old,
          );
          final before = (top - old.y) * _halfScreenHeightPixels;
          expect(
            now,
            greaterThan(24),
            reason: '${spec.id} ${villager.kind.name}',
          );
          expect(
            now,
            greaterThan(before * 1.15),
            reason: '${spec.id} ${villager.kind.name}',
          );
        }
      });

      test('${spec.id}: the view turns with the aim', () {
        final rest = Sling.defaultRest;
        for (final villager in spec.villagers) {
          final aim = Sling.aimAt(villager.position);
          if (aim == null) continue;
          final director = _createDirector(spec);
          _runFor(director, 0.5);
          final before = _framePositionOf(director, villager.position).x;
          director
            ..aimYawDeg = aim.yawDeg
            ..pull = aim.power
            ..pouch = Sling.pouchPosition(rest, aim);
          _runFor(director, 1.5);
          final who = '${spec.id} ${villager.kind.name}';
          final after = _framePositionOf(director, villager.position);
          expect(after.x.abs(), lessThan(0.85), reason: who);
          expect(after.y, lessThan(0.85), reason: who);
          if (before.abs() > 0.25) {
            expect(after.x.abs(), lessThan(before.abs()), reason: who);
          }
          // The pulled pouch and the level's focus are still on screen.
          final pouch = _framePositionOf(director, director.pouch!);
          expect(pouch.x.abs(), lessThan(0.95), reason: who);
          expect(pouch.y, greaterThan(-0.97), reason: who);
          expect(
            _framePositionOf(director, spec.focus).x.abs(),
            lessThan(0.95),
            reason: who,
          );
        }
      });

      test('${spec.id}: the steepest, deepest pull hides nobody', () {
        final rest = Sling.defaultRest;
        final yaw = Sling.aimAt(spec.focus)?.yawDeg ?? 0;
        for (final turn in [-12.0, 0.0, 12.0]) {
          final aim = SlingAim(
            yawDeg: yaw + turn,
            pitchDeg: Tuning.maxPitchDeg,
            power: 1,
          );
          final director = _createDirector(spec);
          director
            ..aimYawDeg = aim.yawDeg
            ..pull = aim.power
            ..pouch = Sling.pouchPosition(rest, aim);
          _runFor(director, 1.5);
          for (final villager in spec.villagers) {
            // The view tilts down after the pouch, but not so far that a
            // villager goes off the top or up behind the goal counter,
            // which is above 0.78 and 0.13 wide either side of the middle.
            final head = _framePositionOf(director, _head(villager));
            final who = '${spec.id} ${villager.kind.name} turned $turn';
            expect(head.y, lessThan(0.9), reason: who);
            if (head.x.abs() < 0.17) {
              expect(head.y, lessThan(_goalCounterBottom), reason: who);
            }
          }
          final pouch = _framePositionOf(director, director.pouch!);
          expect(pouch.y, greaterThan(-0.97), reason: '${spec.id} $turn');
        }
      });
    }
  });

  group('a whole round', () {
    for (final spec in _allLevels()) {
      test('${spec.id}: the eye stays out of ground, cliff and structure', () {
        final director = _createDirector(spec, mode: CameraMode.menu);
        _playRound(
          director,
          spec,
          (when) => _expectEyeIsClear(director, spec, when),
        );
      });

      test('${spec.id}: no mode change makes the picture jump', () {
        final director = _createDirector(spec, mode: CameraMode.menu);
        final lastEye = vm.Vector3.zero();
        final lastDirection = vm.Vector3.zero();
        final direction = vm.Vector3.zero();
        var lastFov = 0.0;
        var first = true;
        _playRound(director, spec, (when) {
          direction
            ..setFrom(director.target)
            ..sub(director.eye)
            ..normalize();
          if (!first) {
            final where = '${spec.id} $when';
            // 90 m/s, 300 degrees/s and 150 degrees/s of lens: far beyond
            // any eased move, far below a cut.
            expect(
              director.eye.distanceTo(lastEye),
              lessThan(1.5),
              reason: where,
            );
            final turn = math.acos(
              direction.dot(lastDirection).clamp(-1.0, 1.0),
            );
            expect(turn * 180 / math.pi, lessThan(5), reason: where);
            expect(
              (director.fovDeg - lastFov).abs(),
              lessThan(2.5),
              reason: where,
            );
          }
          first = false;
          lastEye.setFrom(director.eye);
          lastDirection.setFrom(direction);
          lastFov = director.fovDeg;
        });
      });
    }
  });

  group('watching the hit', () {
    for (final spec in _allLevels()) {
      test('${spec.id}: the stand-off view is closer than the aiming view', () {
        for (final villager in spec.villagers) {
          final director = _createDirector(spec);
          _runFor(director, 0.5);
          final aiming = _heightInPixels(director, villager);
          final low = vm.Vector3(
            villager.position.x - 1.2,
            math.max(0, villager.position.y - 1.5),
            villager.position.z - 1.2,
          );
          final high = vm.Vector3(
            villager.position.x + 1.2,
            villager.position.y + 1,
            villager.position.z + 1.2,
          );
          director
            ..expectAction(villager.position)
            ..setAction(low, high)
            ..setMode(CameraMode.hold);
          _runFor(director, 2.5);
          final who = '${spec.id} ${villager.kind.name}';
          final at = _framePositionOf(director, villager.position);
          expect(at.x.abs(), lessThan(0.6), reason: who);
          expect(at.y.abs(), lessThan(0.6), reason: who);
          final held = _heightInPixels(director, villager);
          expect(held, greaterThan(aiming * 1.3), reason: who);
        }
      });

      test('${spec.id}: the view widens when debris spreads', () {
        final director = _createDirector(spec);
        final hit = spec.villagers.first.position;
        director
          ..expectAction(hit)
          ..setMode(CameraMode.hold);
        _runFor(director, 1.5);
        // Something rolls nine meters off to the right and four toward us.
        final low = vm.Vector3(hit.x - 1, math.max(0, hit.y - 2), hit.z - 1);
        final high = vm.Vector3(hit.x + 9, hit.y + 1, hit.z + 4);
        director.setAction(low, high);
        _runFor(director, 2);
        for (final corner in [
          vm.Vector3(low.x, low.y, high.z),
          vm.Vector3(high.x, low.y, high.z),
          vm.Vector3(low.x, high.y, low.z),
          vm.Vector3(high.x, high.y, low.z),
        ]) {
          final point = _framePositionOf(director, corner);
          expect(point.x.abs(), lessThan(1), reason: '${spec.id} $corner');
          expect(point.y.abs(), lessThan(1), reason: '${spec.id} $corner');
        }
      });
    }

    test('the slow-motion beat closes in on the villager', () {
      final spec = Levels.testMeadow();
      final villager = spec.villagers[1];
      final director = _createDirector(spec);
      director
        ..expectAction(villager.position)
        ..setMode(CameraMode.hold);
      _runFor(director, 2);
      final wide = _heightInPixels(director, villager);
      director.spotlight = villager.position;
      _runFor(director, 1.2);
      final at = _framePositionOf(director, villager.position);
      expect(at.x.abs(), lessThan(0.3));
      expect(at.y.abs(), lessThan(0.4));
      expect(_heightInPixels(director, villager), greaterThan(wide));
    });
  });

  group('intro', () {
    for (final spec in _allLevels()) {
      test('${spec.id}: shows the structure under the name card, then lands '
          'on the aiming view', () {
        final director = _createDirector(spec, mode: CameraMode.menu);
        director
          ..introShowcase = true
          ..introSeconds = Tuning.introSeconds
          ..setMode(CameraMode.intro);
        // Once the blend from the menu is over and until the pull back.
        const from = 1.0;
        const to = Tuning.introSeconds * Tuning.introShowcaseShare;
        for (var t = 0.0; t < Tuning.introSeconds; t += _dt) {
          director.update(_dt);
          if (t < from || t > to) continue;
          for (final villager in spec.villagers) {
            final head = _framePositionOf(director, _head(villager));
            final who =
                '${spec.id} ${villager.kind.name} at ${t.toStringAsFixed(2)}';
            expect(head.x.abs(), lessThan(0.95), reason: who);
            // Under the card, above the bottom edge.
            expect(head.y, lessThan(_cardBottom), reason: who);
            expect(head.y, greaterThan(-0.97), reason: who);
          }
        }
        expect(director.introDone, isTrue);
        final eye = vm.Vector3.copy(director.eye);
        final target = vm.Vector3.copy(director.target);
        director
          ..setMode(CameraMode.aim)
          ..update(_dt);
        expect(director.eye.distanceTo(eye), lessThan(0.3), reason: spec.id);
        expect(
          director.target.distanceTo(target),
          lessThan(1.0),
          reason: spec.id,
        );
      });
    }

    test('a retry drops straight in behind the slingshot', () {
      final spec = Levels.testMeadow();
      final director = _createDirector(spec);
      _runFor(director, 1);
      final aim = vm.Vector3.copy(director.eye);
      director
        ..introShowcase = false
        ..introSeconds = Tuning.introRetrySeconds
        ..setMode(CameraMode.intro);
      for (var t = 0.0; t < Tuning.introRetrySeconds; t += _dt) {
        director.update(_dt);
        expect(director.eye.distanceTo(aim), lessThan(7));
      }
      expect(director.introDone, isTrue);
      expect(director.eye.distanceTo(aim), lessThan(0.3));
    });
  });

  group('menu', () {
    for (final spec in Levels.all()) {
      test('${spec.id}: the structure sits between the title and Play', () {
        final director = _createDirector(spec, mode: CameraMode.menu);
        // The gap between the title and the Play button is a third of the
        // frame. A structure thirty meters away fits it only up to six or
        // seven meters of height, even through the menu's widest lens; a
        // taller one is centered on the gap and runs behind both.
        // The app only ever puts the first level behind the menu, so that
        // one has to fit.
        final fits = director.fovDeg < Tuning.menuFovMaxDeg - 0.5;
        if (spec.id == Levels.all().first.id) {
          expect(fits, isTrue, reason: 'the menu backdrop does not fit');
        }
        if (!fits) {
          expect(
            director.contentMax.y - director.contentMin.y,
            greaterThan(7),
            reason: '${spec.id} is short enough to fit',
          );
        }
        // A full minute of drift.
        for (var t = 0.0; t < 60; t += _dt) {
          director.update(_dt);
          var rightmost = -1.0;
          var highest = -1.0;
          var lowest = 1.0;
          for (final villager in spec.villagers) {
            final point = _framePositionOf(director, villager.position);
            final who =
                '${spec.id} ${villager.kind.name} at ${t.toStringAsFixed(1)}';
            // The title ends at y = +0.08, the Play button starts at -0.59
            // and is 0.25 wide either side of the middle.
            expect(point.x.abs(), lessThan(0.75), reason: who);
            if (fits) {
              expect(point.y, lessThan(0.05), reason: who);
              expect(point.y, greaterThan(-0.56), reason: who);
            }
            rightmost = math.max(rightmost, point.x);
            highest = math.max(highest, point.y);
            lowest = math.min(lowest, point.y);
          }
          if (!fits) {
            // Centered on the gap: as far over one end as over the other.
            expect(
              (highest + lowest) / 2,
              closeTo(-0.26, 0.12),
              reason: '${spec.id} at ${t.toStringAsFixed(1)}',
            );
          }
          // The slingshot stands in the lower right, beside the structure.
          final pouch = _framePositionOf(director, Sling.defaultRest);
          expect(pouch.x, inInclusiveRange(0.3, 0.92), reason: spec.id);
          expect(pouch.y, inInclusiveRange(-0.8, 0.0), reason: spec.id);
        }
      });
    }
  });

  test('project puts the target in the middle of the frame', () {
    final out = vm.Vector2.zero();
    final eye = vm.Vector3(1, 2, 3);
    final target = vm.Vector3(-4, 5, -20);
    expect(
      CameraDirector.projectWith(eye, target, 30, 16 / 9, target, out),
      isTrue,
    );
    expect(out.x, closeTo(0, 1e-6));
    expect(out.y, closeTo(0, 1e-6));
    // A point one meter above the target, 30 degree lens.
    final up = vm.Vector3(-4, 6, -20);
    CameraDirector.projectWith(eye, target, 30, 16 / 9, up, out);
    expect(out.y, greaterThan(0));
    // Behind the eye.
    expect(
      CameraDirector.projectWith(
        eye,
        target,
        30,
        16 / 9,
        vm.Vector3(6, -1, 26),
        out,
      ),
      isFalse,
    );
  });
}
