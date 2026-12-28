// Point and pull: the solver that turns an aim point and a pull into a
// shot, the rule for how far a pull is, and what a press picks. All of it
// is plain math, checked here without a window; the last group fires the
// solved shots through the real solver.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/aim.dart';
import 'package:topple_town/game/camera_director.dart';
import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/levels.dart';
import 'package:topple_town/game/scenario.dart';
import 'package:topple_town/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../support/level_runner.dart';

final vm.Vector3 _rest = Sling.defaultRest;

/// Where the rock is [seconds] after leaving with [aim].
vm.Vector3 _flightPoint(SlingAim aim, double seconds) {
  final points = [vm.Vector3.zero(), vm.Vector3.zero()];
  Sling.trajectory(
    Sling.pouchPosition(_rest, aim),
    Sling.velocity(aim),
    seconds,
    points,
  );
  return points[1];
}

/// How close the flight of [aim] comes to [target] before it lands.
double _closestApproach(SlingAim aim, vm.Vector3 target) {
  // Six seconds of flight, a hundredth of a second apart.
  final points = List.generate(600, (_) => vm.Vector3.zero());
  Sling.trajectory(
    Sling.pouchPosition(_rest, aim),
    Sling.velocity(aim),
    0.01,
    points,
  );
  var closest = double.infinity;
  for (final point in points) {
    final hasLanded = point.y < 0;
    if (hasLanded) break;
    closest = math.min(closest, point.distanceTo(target));
  }
  return closest;
}

/// The weakest pull (to a hundredth) whose arc passes through [target].
double? _weakestPull(vm.Vector3 target) {
  for (var power = 0.0; power <= 1.0001; power += 0.01) {
    if (Sling.solve(target, power).onTarget) return power;
  }
  return null;
}

/// A level of just these things, in front of the slingshot.
LevelSpec _tinyLevel(
  List<BlockSpec> blocks,
  List<VillagerSpec> villagers, {
  List<StaticSpec> statics = const [],
}) => LevelSpec(
  id: 'tiny',
  name: 'Tiny',
  blocks: blocks,
  villagers: villagers,
  statics: statics,
  maxShots: 9,
  threeStarShots: 1,
  twoStarShots: 2,
  focus: vm.Vector3(0, 1, -20),
);

VillagerSpec _villagerAt(double x, double y, double z) =>
    VillagerSpec(VillagerKind.farmer, vm.Vector3(x, y, z));

/// The target zone: near, middle and far, left to right, from the ground to
/// the top of a tall structure.
Iterable<vm.Vector3> _targetZone() sync* {
  for (final z in [-18.0, -26.0, -34.0]) {
    for (final x in [-8.0, 0.0, 8.0]) {
      for (final y in [0.3, 3.0, 8.0]) {
        yield vm.Vector3(x, y, z);
      }
    }
  }
}

void main() {
  group('the solver', () {
    test('the arc passes through the aim point at every pull that reaches', () {
      for (final target in _targetZone()) {
        var reached = 0;
        for (var power = 0.0; power <= 1.0001; power += 0.025) {
          final solved = Sling.solve(target, power);
          final who = '$target at pull ${power.toStringAsFixed(3)}';
          expect(
            solved.pitchDeg,
            inInclusiveRange(Tuning.minPitchDeg, Tuning.maxPitchDeg),
            reason: who,
          );
          expect(solved.yawDeg.abs(), lessThanOrEqualTo(Tuning.maxYawDeg));
          expect(solved.power, closeTo(power.clamp(0, 1), 1e-9));
          if (!solved.onTarget) continue;
          reached++;
          expect(
            _flightPoint(solved.aim, solved.flightSeconds).distanceTo(target),
            lessThan(0.002),
            reason: who,
          );
        }
        expect(reached, greaterThan(8), reason: 'pulls that reach $target');
        // A full pull gets everywhere in the zone.
        expect(Sling.solve(target, 1).onTarget, isTrue, reason: '$target');
      }
    });

    test('more pull is a flatter, faster shot; less is a lob', () {
      for (final target in _targetZone()) {
        final weakest = _weakestPull(target)!;
        var lastPitch = double.infinity;
        var lastSeconds = double.infinity;
        for (var power = weakest; power <= 1.0001; power += 0.02) {
          final solved = Sling.solve(target, power);
          expect(solved.onTarget, isTrue, reason: '$target at $power');
          expect(solved.pitchDeg, lessThan(lastPitch), reason: '$target');
          expect(solved.flightSeconds, lessThan(lastSeconds));
          lastPitch = solved.pitchDeg;
          lastSeconds = solved.flightSeconds;
        }
        // The weakest pull that gets there is a proper lob.
        expect(
          Sling.solve(target, weakest).pitchDeg,
          greaterThan(Sling.solve(target, 1).pitchDeg + 15),
          reason: '$target',
        );
      }
    });

    test('the elevation never jumps as the pull grows', () {
      // It does swing quickly just as the pull becomes enough (near its
      // longest reach a rock's range hardly depends on the elevation), but
      // it is one continuous sweep: finer steps, smaller changes.
      for (final target in _targetZone()) {
        var last = Sling.solve(target, 0).pitchDeg;
        for (var power = 0.0001; power <= 1.00001; power += 0.0001) {
          final pitch = Sling.solve(target, power).pitchDeg;
          expect(
            (pitch - last).abs(),
            lessThan(1.0),
            reason: '$target at pull ${power.toStringAsFixed(3)}',
          );
          last = pitch;
        }
      }
    });

    test('too weak a pull falls short, on the arc that gets closest', () {
      for (final target in _targetZone()) {
        final weakest = _weakestPull(target)!;
        expect(weakest, greaterThan(Tuning.cancelPull), reason: '$target');
        for (final power in [0.0, weakest * 0.5, weakest - 0.02]) {
          final solved = Sling.solve(target, power);
          final who = '$target at pull ${power.toStringAsFixed(3)}';
          expect(solved.reach, AimReach.short, reason: who);
          // The arc shown ends on the ground, before the target.
          final end = _flightPoint(solved.aim, solved.flightSeconds);
          expect(end.y, closeTo(rockRadius, 0.002), reason: who);
          // Distances over the ground from the pouch's rest.
          final distanceFlown = math.sqrt(
            math.pow(end.x - _rest.x, 2) + math.pow(end.z - _rest.z, 2),
          );
          final distanceToTarget = math.sqrt(
            math.pow(target.x - _rest.x, 2) + math.pow(target.z - _rest.z, 2),
          );
          if (target.y < 1) {
            expect(distanceFlown, lessThan(distanceToTarget), reason: who);
          } else {
            // A raised target is missed underneath: by the time the rock
            // is that far out, if it ever is, it is below it.
            final speedOverGround =
                Sling.speed(power) * math.cos(solved.pitchDeg * math.pi / 180);
            final rockAtTargetDistance = _flightPoint(
              solved.aim,
              distanceToTarget / speedOverGround,
            );
            expect(rockAtTargetDistance.y, lessThan(target.y), reason: who);
          }
          // No other elevation gets meaningfully closer to the target.
          final solvedMiss = _closestApproach(solved.aim, target);
          var smallestMiss = double.infinity;
          for (
            var pitch = Tuning.minPitchDeg;
            pitch <= Tuning.maxPitchDeg;
            pitch += 0.5
          ) {
            smallestMiss = math.min(
              smallestMiss,
              _closestApproach(
                SlingAim(yawDeg: solved.yawDeg, pitchDeg: pitch, power: power),
                target,
              ),
            );
          }
          expect(
            solvedMiss,
            lessThan(smallestMiss + 0.03 * distanceToTarget + 0.05),
            reason: who,
          );
        }
      }
    });

    test('a target that needs more than the limits allow is marked', () {
      // Hard pull at something close and low: it would have to be fired
      // steeply downward.
      final close = Sling.solve(vm.Vector3(0, 0.3, -7), 1);
      expect(close.reach, AimReach.limited);
      expect(close.pitchDeg, closeTo(Tuning.minPitchDeg, 1e-9));
      // The same spot is fine with a soft pull.
      expect(_weakestPull(vm.Vector3(0, 0.3, -7)), isNotNull);
      // Far off to the side: the heading stops at its limit.
      final aside = Sling.solve(vm.Vector3(30, 1, -20), 0.8);
      expect(aside.reach, isNot(AimReach.onTarget));
      expect(aside.yawDeg, closeTo(Tuning.maxYawDeg, 1e-9));
      // Farther than a full pull carries.
      final far = Sling.solve(vm.Vector3(0, 1, -140), 1);
      expect(far.reach, AimReach.short);
      expect(far.pitchDeg, inInclusiveRange(40, Tuning.maxPitchDeg));
    });

    test('the answer can be written into a reused object', () {
      final into = AimSolution();
      final target = vm.Vector3(3, 2, -24);
      expect(identical(Sling.solve(target, 0.7, into: into), into), isTrue);
      final fresh = Sling.solve(target, 0.7);
      expect(into.pitchDeg, fresh.pitchDeg);
      expect(into.yawDeg, fresh.yawDeg);
      expect(into.flightSeconds, fresh.flightSeconds);
    });
  });

  group('the pull', () {
    const viewHeights = [360.0, 720.0, 900.0, 1080.0, 1440.0];

    test('full power is reachable inside the view from any press point', () {
      for (final height in viewHeights) {
        for (var pressY = 0.0; pressY <= height; pressY += 1) {
          final full = PullRule.pointerYFor(pressY, 1, height);
          final who = 'press at $pressY of $height';
          expect(full, lessThan(height), reason: who);
          expect(PullRule.power(pressY, full, height), closeTo(1, 1e-9));
          // And well before the last pixel: the bottom edge is not needed.
          expect(PullRule.power(pressY, height - 1, height), 1, reason: who);
          expect(
            PullRule.fullDistance(pressY, height),
            greaterThanOrEqualTo(height * Tuning.pullMinFraction - 1e-9),
            reason: who,
          );
        }
      }
    });

    test('with room below, a full pull is a quarter of the view', () {
      for (final height in viewHeights) {
        for (final share in [0.0, 0.2, 0.45, 0.6, 0.7]) {
          expect(
            PullRule.fullDistance(height * share, height),
            closeTo(height * Tuning.pullFullFraction, 1e-9),
          );
        }
        // On the pouch, an eighth of the view above the bottom edge, the
        // pull is what room there is.
        expect(
          PullRule.fullDistance(height * 0.88, height),
          closeTo(height * 0.11, 1e-9),
        );
      }
    });

    test('the pull starts at nothing and only grows downward', () {
      for (final height in viewHeights) {
        final sliver =
            height * (1 - Tuning.pullEdgeFraction - Tuning.pullMinFraction);
        for (var pressY = 0.0; pressY <= sliver; pressY += 7) {
          expect(PullRule.power(pressY, pressY, height), 0);
          expect(PullRule.power(pressY, pressY - 50, height), 0);
          var last = 0.0;
          for (var y = pressY; y <= height; y += 3) {
            final power = PullRule.power(pressY, y, height);
            expect(power, greaterThanOrEqualTo(last));
            last = power;
          }
          expect(last, 1);
        }
      }
    });

    test('half way down the pull is half power', () {
      expect(PullRule.power(300, 300 + 112.5, 900), closeTo(0.5, 1e-9));
      expect(PullRule.pointerYFor(300, 0.5, 900), closeTo(412.5, 1e-9));
    });
  });

  group('scripted input', () {
    test('the recorded shot syntax still reads the same', () {
      final scenario = Scenario.parse('play:2:-4/x/0.7:@1/30:@3:pull=0.5');
      expect(scenario.level, '2');
      expect(scenario.pullSeconds, 0.5);
      expect(scenario.usePointer, isFalse);
      final shots = scenario.shots;
      expect(shots, hasLength(3));
      expect(shots[0].isGesture, isFalse);
      expect(shots[0].villagerIndex, isNull);
      expect(shots[0].yawDeg, -4);
      expect(shots[0].pitchDeg, Tuning.defaultPitchDeg);
      expect(shots[0].power, 0.7);
      expect(shots[1].villagerIndex, 1);
      expect(shots[1].pitchDeg, 30);
      expect(shots[2].villagerIndex, 3);
      expect(shots.any((shot) => shot.isNudge || shot.isGesture), isFalse);
    });

    test('gestures: press on a villager, the sling or a spot, and pull', () {
      final shots = Scenario.parse(
        'play:0:p@2/0.8/0.05:p@sling/1:p0.5x0.4/0:kwd/0.5:w-2:input=pointer',
      ).shots;
      expect(shots, hasLength(5));
      expect(shots[0].isGesture, isTrue);
      expect(shots[0].villagerIndex, 2);
      expect(shots[0].power, 0.8);
      expect(shots[0].slide, 0.05);
      expect(shots[1].isGesture, isTrue);
      expect(shots[1].onSling, isTrue);
      expect(shots[1].power, 1);
      expect(shots[2].pressAt, const Offset(0.5, 0.4));
      expect(shots[2].power, 0);
      expect(shots[3].isNudge, isTrue);
      expect(shots[3].keys, 'wd');
      expect(shots[3].seconds, 0.5);
      expect(shots[4].isNudge, isTrue);
      expect(shots[4].wheel, -2);
      expect(Scenario.parse('play:0:@1:input=pointer').usePointer, isTrue);
    });
  });

  group('the camera ray', () {
    test('goes back through the point it was projected from', () {
      final eye = vm.Vector3(-1.7, 5.2, 11.8);
      final target = vm.Vector3(0.4, 2.1, -24);
      final screen = vm.Vector2.zero();
      final ray = vm.Vector3.zero();
      for (final world in [
        vm.Vector3(0, 0, -20),
        vm.Vector3(-7, 6, -30),
        vm.Vector3(8, 0.5, -18),
        vm.Vector3(0, 2.9, 0.3),
      ]) {
        expect(
          CameraDirector.projectWith(eye, target, 30, 16 / 9, world, screen),
          isTrue,
        );
        expect(
          CameraDirector.rayWith(
            eye,
            target,
            30,
            16 / 9,
            screen.x,
            screen.y,
            ray,
          ),
          isTrue,
        );
        expect(ray.length, closeTo(1, 1e-6));
        final to = (world - eye)..normalize();
        expect(ray.distanceTo(to), lessThan(1e-5), reason: '$world');
      }
    });
  });

  group('a press', () {
    final eye = vm.Vector3(-1.7, 5.0, 11.8);

    vm.Vector3 toward(vm.Vector3 world) => (world - eye)..normalize();

    late LevelRunner runner;
    setUp(() async {
      runner = await LevelRunner.load(
        _tinyLevel(
          [
            BlockSpec.at(BlockKind.woodCube, 3, 0.3, -20),
            BlockSpec.at(BlockKind.stoneBlock, -4, 0.3, -22, yaw: 30),
          ],
          [_villagerAt(0, 0.45, -20), _villagerAt(6, 3.95, -30)],
          statics: [
            StaticSpec(StaticKind.platformCliff, vm.Vector3(6, 3.5, -30)),
          ],
        ),
      );
    });
    tearDown(() => runner.dispose());

    test('on a villager aims at the middle of its body', () {
      final picker = AimPicker();
      for (final at in [
        vm.Vector3(0, 0.45, -20),
        vm.Vector3(0.2, 0.7, -20),
        vm.Vector3(-0.15, 0.2, -20),
      ]) {
        expect(picker.pick(runner.sim, _rest, eye, toward(at)), isTrue);
        expect(picker.kind, AimPickKind.villager);
        expect(picker.villagerIndex, 0);
        expect(picker.point.x, closeTo(0, 0.02));
        expect(picker.point.z, closeTo(-20, 0.02));
        // Somewhere along the straight part of the capsule.
        expect(picker.point.y, inInclusiveRange(0.29, 0.61));
      }
    });

    test('just beside a villager still means the villager', () {
      final picker = AimPicker();
      // Half a body's width outside it.
      expect(
        picker.pick(
          runner.sim,
          _rest,
          eye,
          toward(vm.Vector3(0.45, 0.45, -20)),
        ),
        isTrue,
      );
      expect(picker.kind, AimPickKind.villager);
      expect(picker.villagerIndex, 0);
      // A whole body's width outside is the ground behind.
      expect(
        picker.pick(
          runner.sim,
          _rest,
          eye,
          toward(vm.Vector3(0.95, 0.45, -20)),
        ),
        isTrue,
      );
      expect(picker.kind, AimPickKind.ground);
    });

    test('on a block lands on the face that was pressed', () {
      final picker = AimPicker();
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(3, 0.3, -20))),
        isTrue,
      );
      expect(picker.kind, AimPickKind.block);
      expect(picker.villagerIndex, -1);
      // The near top edge or the front face of a cube 0.6 across.
      expect(picker.point.x, closeTo(3, 0.31));
      expect(picker.point.z, inInclusiveRange(-20.31, -19.69));
      expect(picker.point.y, inInclusiveRange(0, 0.601));
      // A block turned 30 degrees is still hit where it is drawn.
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(-4, 0.3, -22))),
        isTrue,
      );
      expect(picker.kind, AimPickKind.block);
      expect(picker.point.distanceTo(vm.Vector3(-4, 0.3, -22)), lessThan(0.7));
    });

    test('on a cliff or on someone standing on it', () {
      final picker = AimPicker();
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(4.5, 3.5, -29))),
        isTrue,
      );
      expect(picker.kind, AimPickKind.cliff);
      expect(picker.point.y, closeTo(3.5 + rockRadius, 1e-3));
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(6, 2.0, -26.2))),
        isTrue,
      );
      expect(picker.kind, AimPickKind.cliff);
      expect(picker.point.y, inInclusiveRange(0.5, 3.4));
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(6, 3.95, -30))),
        isTrue,
      );
      expect(picker.kind, AimPickKind.villager);
      expect(picker.villagerIndex, 1);
    });

    test('on the ground lands a rock on that spot', () {
      final picker = AimPicker();
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(-5, 0, -15))),
        isTrue,
      );
      expect(picker.kind, AimPickKind.ground);
      expect(picker.point.x, closeTo(-5, 1e-4));
      expect(picker.point.z, closeTo(-15, 1e-4));
      expect(picker.point.y, closeTo(rockRadius, 1e-6));
    });

    test('on the sky or the far meadow is the air over the structure', () {
      final picker = AimPicker();
      for (final at in [vm.Vector3(2, 14, -20), vm.Vector3(-3, 0, -90)]) {
        expect(picker.pick(runner.sim, _rest, eye, toward(at)), isTrue);
        expect(picker.kind, AimPickKind.air);
        // On the upright plane through the focus (0, 1, -20).
        expect(picker.point.z, closeTo(-20, 1e-4));
        expect(picker.point.y, greaterThanOrEqualTo(rockRadius - 1e-6));
      }
    });

    test('at the slingshot\'s feet is no place to aim', () {
      final picker = AimPicker()..point.setValues(1, 2, 3);
      expect(
        picker.pick(runner.sim, _rest, eye, toward(vm.Vector3(0.5, 0, -3))),
        isFalse,
      );
      expect(picker.point, vm.Vector3(1, 2, 3));
      // Straight up, or back over the shoulder.
      expect(picker.pick(runner.sim, _rest, eye, vm.Vector3(0, 1, 0)), isFalse);
      expect(picker.pick(runner.sim, _rest, eye, vm.Vector3(0, 0, 1)), isFalse);
    });
  });

  group('point and pull, end to end', () {
    test('the real flight passes through the aim point', () async {
      for (final (target, power) in [
        (vm.Vector3(0, 2.0, -20), 0.45),
        (vm.Vector3(-6, 5.0, -26), 0.6),
        (vm.Vector3(5, 0.3, -18), 1.0),
        (vm.Vector3(-3, 8.0, -33), 0.85),
        (vm.Vector3(2, 1.0, -30), 0.55),
      ]) {
        // An empty field: the only villager stands far off to the side.
        final runner = await LevelRunner.load(
          _tinyLevel([], [_villagerAt(9, 0.45, -34)]),
        );
        final solved = Sling.solve(target, power);
        expect(solved.onTarget, isTrue, reason: '$target at $power');
        final from = Sling.pouchPosition(_rest, solved.aim);
        expect(runner.sim.fire(from, Sling.velocity(solved.aim)), isTrue);
        final rock = runner.sim.rock!;
        var closest = double.infinity;
        // Up to three seconds, or until the rock lands.
        for (var i = 0; i < 360 && !rock.hasHit; i++) {
          await runner.step();
          closest = math.min(closest, rock.position.distanceTo(target));
        }
        // Sampled every 1/120 s, a rock at 30 m/s moves 25 cm a step.
        expect(
          closest,
          lessThan(0.13),
          reason: '$target at pull $power came within $closest',
        );
        runner.dispose();
      }
    });

    test('pressing a villager and pulling knocks that villager out', () async {
      for (final power in [0.5, 0.75, 1.0]) {
        final runner = await LevelRunner.load(
          _tinyLevel(
            [BlockSpec.at(BlockKind.stoneBlock, 4, 0.3, -24)],
            [_villagerAt(4, 1.05, -24), _villagerAt(-7, 0.45, -30)],
          ),
        );
        // The camera's eye and the press, as the game makes them.
        final director = CameraDirector()
          ..aspect = 16 / 9
          ..setLevel(runner.spec)
          ..setMode(CameraMode.aim, snap: true)
          ..update(1 / 60);
        final screen = vm.Vector2.zero();
        final ray = vm.Vector3.zero();
        final picker = AimPicker();
        final villager = runner.sim.villagers[0];
        expect(director.project(villager.position, screen), isTrue);
        expect(director.ray(screen.x, screen.y, ray), isTrue);
        expect(picker.pick(runner.sim, _rest, director.eye, ray), isTrue);
        expect(picker.kind, AimPickKind.villager);
        expect(picker.villagerIndex, 0);

        final solved = Sling.solve(picker.point, power);
        expect(solved.onTarget, isTrue, reason: 'pull $power');
        final shot = await runner.fireAim(solved.aim);
        expect(
          shot.knockouts.map((knockout) => knockout.villagerIndex),
          contains(0),
          reason: 'pull $power: $shot',
        );
        runner.dispose();
      }
    });

    for (final level in Levels.all()) {
      test('${level.id}: every villager can be pressed and reached', () async {
        final runner = await LevelRunner.load(level);
        final director = CameraDirector()
          ..aspect = 16 / 9
          ..setLevel(level)
          ..setMode(CameraMode.aim, snap: true)
          ..update(1 / 60);
        final screen = vm.Vector2.zero();
        final ray = vm.Vector3.zero();
        final picker = AimPicker();
        var onVillager = 0;
        for (final villager in runner.sim.villagers) {
          final who = '${level.id} villager ${villager.index}';
          expect(director.project(villager.position, screen), isTrue);
          expect(screen.x.abs(), lessThan(1), reason: who);
          expect(screen.y.abs(), lessThan(1), reason: who);
          expect(director.ray(screen.x, screen.y, ray), isTrue);
          expect(
            picker.pick(runner.sim, _rest, director.eye, ray),
            isTrue,
            reason: who,
          );
          // Either the villager, or the block it stands behind.
          expect(
            picker.kind,
            anyOf(AimPickKind.villager, AimPickKind.block),
            reason: who,
          );
          if (picker.kind == AimPickKind.villager) {
            expect(picker.villagerIndex, villager.index, reason: who);
            onVillager++;
          }
          expect(
            picker.point.distanceTo(villager.position),
            lessThan(picker.kind == AimPickKind.villager ? 0.31 : 3.0),
            reason: who,
          );
          // Within reach with pull to spare, and never at the limits.
          final weakest = _weakestPull(picker.point);
          expect(weakest, isNotNull, reason: who);
          expect(weakest!, lessThan(0.8), reason: who);
          expect(Sling.solve(picker.point, 1).onTarget, isTrue, reason: who);
        }
        expect(onVillager, greaterThan(0), reason: level.id);
        runner.dispose();
      });
    }
  });
}
