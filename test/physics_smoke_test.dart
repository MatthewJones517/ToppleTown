// Headless physics smoke test: a box dropped onto a fixed floor comes to rest
// on it. Runs under `flutter test` with no window and no GPU.

import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'support/headless_physics.dart';

void main() {
  setUpAll(RapierWorld.ensureInitialized);

  test('a dropped box rests on the floor', () {
    final clock = Stopwatch()..start();
    final physics = HeadlessPhysics();
    physics.addFloor();
    final box = physics.addBody(
      BoxShape(halfExtents: vm.Vector3.all(0.5)),
      vm.Vector3(0, 3, 0),
      name: 'box',
    );

    physics.advance(2.0);

    // Floor top is y = 0 and the box is 1 m tall, so its centre rests at 0.5.
    expect(box.simPosition.y, closeTo(0.5, 0.01));
    // The node transform is what the renderer reads; it must agree.
    expect(box.position.y, closeTo(0.5, 0.01));
    expect(box.body.linearVelocity.length, lessThan(0.01));
    expect(physics.time, closeTo(2.0, 1e-9));

    physics.dispose();
    // ignore: avoid_print
    print(
      'simulated 2.0 s (${(2.0 / physics.fixedTimestep).round()} steps) in '
      '${clock.elapsedMicroseconds / 1000} ms',
    );
  });

  test('a 150 box stack simulates much faster than real time', () {
    final physics = HeadlessPhysics();
    physics.addFloor();
    final shape = BoxShape(halfExtents: vm.Vector3.all(0.5));
    for (var layer = 0; layer < 5; layer++) {
      for (var row = 0; row < 6; row++) {
        for (var column = 0; column < 5; column++) {
          physics.addBody(
            shape,
            vm.Vector3(column - 2.0, 0.5 + row, -20.0 - layer),
          );
        }
      }
    }
    final clock = Stopwatch()..start();
    physics.advance(5.0);
    final wallMs = clock.elapsedMicroseconds / 1000;
    final restAfter = physics.advanceUntilRest(maxSeconds: 10);

    // An undisturbed, well-built stack must not fall over.
    var highest = 0.0;
    for (final body in physics.dynamicBodies) {
      final y = body.readSimulationPose().$1.y;
      if (y > highest) highest = y;
    }
    expect(highest, closeTo(5.5, 0.05));
    expect(restAfter, isNotNull, reason: 'stack never fell asleep');
    expect(wallMs, lessThan(5000));

    physics.dispose();
    // ignore: avoid_print
    print(
      '150 boxes: simulated 5.0 s in $wallMs ms, asleep '
      '${restAfter!.toStringAsFixed(2)} s later',
    );
  });
}
