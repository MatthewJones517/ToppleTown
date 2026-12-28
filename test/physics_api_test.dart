// Executable notes on the physics API: each test pins down one behaviour the
// gameplay code relies on, and prints the measured numbers quoted in
// CLAUDE.md. Headless (no window, no GPU); see support/headless_physics.dart.
//
// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member

import 'dart:typed_data';

import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'support/headless_physics.dart';

BoxShape unitBox() => BoxShape(halfExtents: vm.Vector3.all(0.5));

void note(String message) => print('[physics-api] $message');

void main() {
  setUpAll(RapierWorld.ensureInitialized);

  test('mass: density sets it, RigidBody.mass is added on top', () {
    final physics = HeadlessPhysics(gravity: vm.Vector3.zero());
    double speedAfterImpulse({double density = 1, double? mass}) {
      // Each box gets a spot of its own, 10 m from the last one.
      final ownSpotZ = physics.root.children.length * 10.0;
      final node = Node(
        localTransform: vm.Matrix4.translation(vm.Vector3(0, 0, ownSpotZ)),
      );
      node.addComponent(RigidBody(mass: mass));
      node.addComponent(
        Collider(
          shape: unitBox(),
          material: PhysicsMaterial(density: density),
        ),
      );
      physics.root.add(node);
      node.body.applyImpulse(vm.Vector3(12, 0, 0));
      physics.step();
      return node.body.linearVelocity.x;
    }

    final density1 = speedAfterImpulse();
    final density4 = speedAfterImpulse(density: 4);
    final density1Mass3 = speedAfterImpulse(mass: 3);
    note(
      '12 N*s impulse on a 1 m^3 box: density 1 -> $density1 m/s, '
      'density 4 -> $density4 m/s, density 1 + RigidBody(mass: 3) -> '
      '$density1Mass3 m/s',
    );
    expect(density1, closeTo(12, 1e-3)); // 1 kg
    expect(density4, closeTo(3, 1e-3)); // 4 kg
    expect(density1Mass3, closeTo(3, 1e-3)); // 1 + 3 = 4 kg, NOT 3 kg
    physics.dispose();
  });

  test('velocity: set, read back, impulse at a point adds spin', () {
    final physics = HeadlessPhysics(gravity: vm.Vector3.zero());
    final box = physics.addBody(unitBox(), vm.Vector3.zero());
    box.body.linearVelocity = vm.Vector3(1, 2, 3);
    box.body.angularVelocity = vm.Vector3(0, 4, 0);
    expect(box.body.linearVelocity.z, closeTo(3, 1e-6));
    physics.advance(1.0);
    expect(box.body.linearVelocity.x, closeTo(1, 1e-3));
    expect(box.body.angularVelocity.y, closeTo(4, 1e-3));
    expect(box.simPosition.z, closeTo(3, 1e-2));

    final spun = physics.addBody(unitBox(), vm.Vector3(20, 0, 0));
    spun.body.applyImpulse(
      vm.Vector3(0, 0, -5),
      atWorldPoint: vm.Vector3(20.5, 0, 0),
    );
    physics.step();
    note(
      'off-centre impulse: linear ${spun.body.linearVelocity}, '
      'angular ${spun.body.angularVelocity}',
    );
    expect(spun.body.linearVelocity.z, closeTo(-5, 1e-3));
    expect(spun.body.angularVelocity.length, greaterThan(1));
    physics.dispose();
  });

  test('collision events: CollisionBegan carries the solver impulse', () async {
    for (final speed in [5.0, 10.0, 20.0]) {
      final physics = HeadlessPhysics();
      physics.addFloor();
      final events = <CollisionEvent>[];
      final subscription = physics.world.collisions.listen(events.add);
      // Radius 0.5, density 2 -> mass 1.047 kg.
      final ball = physics.addBody(
        const SphereShape(radius: 0.5),
        vm.Vector3(0, 0.6, 0),
        name: 'ball',
        material: const PhysicsMaterial(density: 2),
        linearVelocity: vm.Vector3(0, -speed, 0),
      );
      // The volume of the ball (4/3 pi r^3, with r^3 = 0.125) times its
      // density.
      const mass = 4.0 / 3.0 * 3.141592653589793 * 0.125 * 2;

      var stepsUntilEvent = 0;
      var deliveredSynchronously = false;
      while (events.isEmpty && stepsUntilEvent < 60) {
        physics.step();
        stepsUntilEvent++;
        if (events.isNotEmpty) deliveredSynchronously = true;
        await physics.pump();
      }
      final began = events.whereType<CollisionBegan>().first;
      var impulse = 0.0;
      for (final contact in began.contacts) {
        impulse += contact.impulse;
      }
      final contact = began.contacts.first;
      note(
        'ball ${mass.toStringAsFixed(3)} kg hits floor at $speed m/s: '
        '${began.contacts.length} contact(s), impulse '
        '${impulse.toStringAsFixed(2)} N*s (m*v = '
        '${(mass * speed).toStringAsFixed(2)}), normal ${contact.worldNormal}, '
        'A=${began.nodeA.name} B=${began.nodeB.name}, synchronous: '
        '$deliveredSynchronously',
      );
      expect(deliveredSynchronously, isFalse);
      expect(impulse, closeTo(mass * speed, mass * speed * 0.25));

      // Resting contact produces no further events.
      final before = events.length;
      physics.advance(2.0);
      await physics.pump();
      expect(events.length, before);
      expect(
        identical(began.nodeA, ball) || identical(began.nodeB, ball),
        isTrue,
      );
      await subscription.cancel();
      physics.dispose();
    }
  });

  test('collision events: a slow settle versus a hard hit on a box', () async {
    final physics = HeadlessPhysics();
    physics.addFloor();
    final target = physics.addBody(
      unitBox(),
      vm.Vector3(0, 0.5, 0),
      name: 'target',
    );
    physics.advance(1.0);
    final impulses = <String, double>{};
    final subscription = physics.world.collisions.listen((event) {
      if (event is! CollisionBegan) return;
      final other = identical(event.nodeA, target) ? event.nodeB : event.nodeA;
      var total = 0.0;
      for (final contact in event.contacts) {
        total += contact.impulse;
      }
      impulses[other.name] = total;
    });
    // 2 kg ball at 20 m/s straight into the side of the 1 kg box.
    final ball = physics.addBody(
      const SphereShape(radius: 0.3),
      vm.Vector3(3, 0.5, 0),
      name: 'ball',
      material: const PhysicsMaterial(density: 17.68),
      ccd: true,
      linearVelocity: vm.Vector3(-20, 0, 0),
    );
    final speedChanges = <double>[];
    for (var i = 0; i < 30; i++) {
      final speedBefore = target.body.linearVelocity.length;
      physics.step();
      speedChanges.add((target.body.linearVelocity.length - speedBefore).abs());
      await physics.pump();
    }
    final largestStepChange = speedChanges.reduce((a, b) => a > b ? a : b);
    note(
      '2 kg ball at 20 m/s into a resting 1 kg box: event impulse '
      '${impulses['ball']?.toStringAsFixed(2)} N*s, largest one-step speed '
      'change of the box ${largestStepChange.toStringAsFixed(2)} m/s, ball '
      'ends at ${ball.body.linearVelocity.x.toStringAsFixed(2)} m/s',
    );
    expect(impulses['ball'], greaterThan(5));
    await subscription.cancel();
    physics.dispose();
  });

  test('ccd: a fast ball tunnels through a thin wall unless ccdEnabled', () {
    double finalZ({required bool ccd}) {
      final physics = HeadlessPhysics(gravity: vm.Vector3.zero());
      physics.addBody(
        BoxShape(halfExtents: vm.Vector3(5, 5, 0.05)),
        vm.Vector3(0, 0, -10),
        type: BodyType.fixed,
      );
      final ball = physics.addBody(
        const SphereShape(radius: 0.2),
        vm.Vector3.zero(),
        ccd: ccd,
        linearVelocity: vm.Vector3(0, 0, -100),
      );
      physics.advance(0.5);
      final z = ball.simPosition.z;
      physics.dispose();
      return z;
    }

    final withoutCcd = finalZ(ccd: false);
    final withCcd = finalZ(ccd: true);
    note(
      '100 m/s ball vs 0.1 m wall at z=-10 after 0.5 s: z=$withoutCcd without '
      'CCD, z=$withCcd with CCD',
    );
    expect(withoutCcd, lessThan(-10.5)); // went through
    expect(withCcd, greaterThan(-10)); // stopped by the wall
  });

  test('sleeping: bodies fall asleep, and that is the at-rest signal', () {
    final physics = HeadlessPhysics();
    physics.addFloor();
    final box = physics.addBody(unitBox(), vm.Vector3(0, 2, 0));
    expect(box.body.isSleeping, isFalse);
    final restAfter = physics.advanceUntilRest();
    note(
      'box dropped from 2 m is asleep after ${restAfter?.toStringAsFixed(2)} s '
      '(lands at about 0.55 s)',
    );
    expect(restAfter, isNotNull);
    expect(physics.isAtRest, isTrue);

    box.body.wakeUp();
    expect(box.body.isSleeping, isFalse);
    box.body.putToSleep();
    expect(box.body.isSleeping, isTrue);
    // An impulse wakes a sleeping body.
    box.body.applyImpulse(vm.Vector3(0, 3, 0));
    physics.step();
    expect(box.body.isSleeping, isFalse);
    physics.dispose();
  });

  test('removal: removing a node mid-simulation wakes what rested on it', () {
    final physics = HeadlessPhysics();
    physics.addFloor();
    final bottom = physics.addBody(unitBox(), vm.Vector3(0, 0.5, 0));
    final top = physics.addBody(unitBox(), vm.Vector3(0, 1.5, 0));
    expect(physics.advanceUntilRest(), isNotNull);
    expect(top.body.isSleeping, isTrue);

    final body = bottom.body;
    physics.root.remove(bottom);
    expect(body.handle, isNull);
    expect(body.isMounted, isFalse);
    physics.advance(1.5);
    note(
      'after removing the sleeping box underneath, the top box is at '
      'y=${top.simPosition.y.toStringAsFixed(3)}',
    );
    expect(top.simPosition.y, closeTo(0.5, 0.02));

    // A removed node can be added back; it gets a fresh body at its transform.
    bottom.position = vm.Vector3(3, 0.5, 0);
    physics.root.add(bottom);
    expect(bottom.body.handle, isNotNull);
    physics.advance(0.5);
    expect(bottom.simPosition.x, closeTo(3, 0.01));
    physics.dispose();
  });

  test(
    'removal: a node can be removed from inside a collision listener',
    () async {
      final physics = HeadlessPhysics();
      physics.addFloor();
      final target = physics.addBody(
        unitBox(),
        vm.Vector3(0, 0.5, 0),
        name: 'target',
      );
      final ball = physics.addBody(
        const SphereShape(radius: 0.3),
        vm.Vector3(0, 3, 0),
        name: 'ball',
      );
      var removed = false;
      final subscription = physics.world.collisions.listen((event) {
        if (event is! CollisionBegan || removed) return;
        final names = {event.nodeA.name, event.nodeB.name};
        if (names.contains('ball') && names.contains('target')) {
          removed = true;
          target.detach(); // same as physics.root.remove(target)
        }
      });
      for (var i = 0; i < 120; i++) {
        physics.step();
        await physics.pump();
      }
      expect(removed, isTrue);
      expect(target.parent, isNull);
      expect(target.body.handle, isNull);
      // With the box gone the ball ends up on the floor.
      expect(ball.simPosition.y, closeTo(0.3, 0.02));
      await subscription.cancel();
      physics.dispose();
    },
  );

  test('body type can be switched while simulating', () async {
    final physics = HeadlessPhysics();
    physics.addFloor();
    final box = physics.addBody(
      unitBox(),
      vm.Vector3(0, 5, 0),
      type: BodyType.fixed,
    );
    await physics.pump();
    physics.advance(0.5);
    expect(box.simPosition.y, closeTo(5, 1e-6));

    box.body.type = BodyType.dynamic_;
    physics.advance(0.5);
    final fallen = box.simPosition.y;
    expect(fallen, lessThan(4.5));

    box.body.type = BodyType.fixed;
    physics.advance(0.5);
    expect(box.simPosition.y, closeTo(fallen, 1e-6));

    // Kinematic: driven by the node transform, then released with a velocity.
    box.body.type = BodyType.kinematic;
    box.position = vm.Vector3(0, 3, 0);
    physics.advance(0.2);
    expect(box.simPosition.y, closeTo(3, 1e-3));
    box.body.type = BodyType.dynamic_;
    box.body.linearVelocity = vm.Vector3(4, 0, 0);
    physics.advance(0.25);
    note(
      'fixed -> dynamic -> fixed -> kinematic -> dynamic all took effect; '
      'released box is at ${box.simPosition}',
    );
    expect(box.simPosition.x, closeTo(1, 0.05));
    physics.dispose();
  });

  test(
    'kinematic bodies push dynamic ones; teleporting a dynamic body',
    () async {
      final physics = HeadlessPhysics();
      physics.addFloor();
      final pusher = physics.addBody(
        unitBox(),
        vm.Vector3(-3, 0.5, 0),
        type: BodyType.kinematic,
      );
      final box = physics.addBody(unitBox(), vm.Vector3(0, 0.5, 0));
      // Without this turn of the event loop the kinematic body's fixedUpdate
      // has not started running and it would ignore its node.
      await physics.pump();
      for (var i = 0; i < 120; i++) {
        pusher.position = vm.Vector3(-3 + (i + 1) * 0.03, 0.5, 0);
        physics.step();
      }
      note(
        'kinematic box moved from x=-3 to x=0.6, pushed the dynamic box to '
        'x=${box.simPosition.x.toStringAsFixed(2)}',
      );
      expect(box.simPosition.x, greaterThan(1.0));

      // Writing the node transform of a dynamic body does NOT move the body:
      // the next step writes the solver pose straight back over it.
      final beforeX = box.simPosition.x;
      box.position = vm.Vector3(10, 4, 0);
      physics.step();
      final viaNode = box.simPosition.clone();
      expect(viaNode.x, closeTo(beforeX, 0.1));
      expect(box.position.x, closeTo(beforeX, 0.1));
      // The explicit teleport on the simulation.
      physics.world.simulation.setBodyPose(
        box.body.handle!,
        vm.Vector3(-10, 4, 0),
        vm.Quaternion.identity(),
      );
      physics.step();
      final viaSim = box.simPosition.clone();
      note(
        'dynamic body after node.position = (10,4,0): sim at $viaNode; after '
        'simulation.setBodyPose(-10,4,0): sim at $viaSim',
      );
      // setBodyPose moves the body but keeps its velocity (here the ~1.7 m/s it
      // had from being pushed), so zero the velocities too when resetting.
      expect(viaSim.x, closeTo(-10, 0.1));
      expect(viaSim.y, closeTo(4, 0.1));
      physics.dispose();
    },
  );

  test('friction and restitution', () {
    double slideDistance(double friction) {
      final physics = HeadlessPhysics();
      physics.addFloor();
      final box = physics.addBody(
        unitBox(),
        vm.Vector3(0, 0.5, 0),
        material: PhysicsMaterial(friction: friction),
        linearVelocity: vm.Vector3(5, 0, 0),
      );
      physics.advance(6);
      final x = box.simPosition.x;
      physics.dispose();
      return x;
    }

    double bounceHeight(PhysicsMaterial material) {
      final physics = HeadlessPhysics();
      physics.addFloor();
      final ball = physics.addBody(
        const SphereShape(radius: 0.5),
        vm.Vector3(0, 2.5, 0),
        material: material,
      );
      // The ball's radius is 0.5, so on the floor its center is at y = 0.5.
      var hasLanded = false;
      var peakAfterLanding = 0.0;
      for (var i = 0; i < 240; i++) {
        physics.step();
        final y = ball.simPosition.y;
        if (!hasLanded && y < 0.56) hasLanded = true;
        if (hasLanded && y > peakAfterLanding) peakAfterLanding = y;
      }
      physics.dispose();
      return peakAfterLanding - 0.5;
    }

    final slippery = slideDistance(0.1);
    final grippy = slideDistance(0.9);
    final dead = bounceHeight(const PhysicsMaterial());
    final averaged = bounceHeight(const PhysicsMaterial(restitution: 0.8));
    final maxed = bounceHeight(
      const PhysicsMaterial(
        restitution: 0.8,
        restitutionCombine: CombineRule.max,
      ),
    );
    note(
      'box sliding at 5 m/s on the default floor (friction 0.5): stops after '
      '${slippery.toStringAsFixed(2)} m with friction 0.1, '
      '${grippy.toStringAsFixed(2)} m with friction 0.9',
    );
    note(
      'ball dropped 2 m: rebounds ${dead.toStringAsFixed(2)} m with '
      'restitution 0, ${averaged.toStringAsFixed(2)} m with 0.8 (averaged '
      'with the floor 0.0), ${maxed.toStringAsFixed(2)} m with 0.8 and '
      'CombineRule.max',
    );
    expect(slippery, greaterThan(grippy * 1.5));
    expect(dead, lessThan(0.05));
    expect(averaged, closeTo(0.32, 0.05)); // (0.8 + 0.0) / 2 = 0.4, squared
    // The Rapier backend does not forward the combine rules: it always
    // averages. If this starts failing the backend learned to honour them.
    expect(maxed, closeTo(averaged, 0.01));
  });

  test('convex hulls and compound shapes', () {
    final physics = HeadlessPhysics();
    physics.addFloor();

    // A square pyramid: base 1 x 1 at y = 0, apex at y = 1.
    final pyramid = physics.addBody(
      ConvexHullShape(
        points: Float32List.fromList([
          -0.5, 0, -0.5, 0.5, 0, -0.5, 0.5, 0, 0.5, -0.5, 0, 0.5, 0, 1, 0, //
        ]),
      ),
      vm.Vector3(0, 1, 0),
    );

    // An L block as one compound collider.
    final compound = physics.addBody(
      CompoundShape(
        children: [
          CompoundChild(
            shape: BoxShape(halfExtents: vm.Vector3(1, 0.25, 0.25)),
            localPose: vm.Matrix4.identity(),
          ),
          CompoundChild(
            shape: BoxShape(halfExtents: vm.Vector3(0.25, 0.75, 0.25)),
            localPose: vm.Matrix4.translation(vm.Vector3(-0.75, 1.0, 0)),
          ),
        ],
      ),
      vm.Vector3(5, 1, 0),
    );

    // The same L block as two Collider components on one body.
    final twoColliders = Node(
      localTransform: vm.Matrix4.translation(vm.Vector3(10, 1, 0)),
    );
    twoColliders.addComponent(RigidBody());
    twoColliders.addComponent(
      Collider(shape: BoxShape(halfExtents: vm.Vector3(1, 0.25, 0.25))),
    );
    twoColliders.addComponent(
      Collider(
        shape: BoxShape(halfExtents: vm.Vector3(0.25, 0.75, 0.25)),
        localPose: vm.Matrix4.translation(vm.Vector3(-0.75, 1.0, 0)),
      ),
    );
    physics.root.add(twoColliders);

    physics.advance(3);
    note(
      'at rest: pyramid y=${pyramid.simPosition.y.toStringAsFixed(3)}, '
      'compound L y=${compound.simPosition.y.toStringAsFixed(3)} '
      '(${compound.getComponent<Collider>()!.handles.length} handle(s)), '
      'two-collider L y=${twoColliders.simPosition.y.toStringAsFixed(3)}',
    );
    expect(pyramid.simPosition.y, closeTo(0, 0.02));
    expect(compound.simPosition.y, closeTo(0.25, 0.02));
    expect(twoColliders.simPosition.y, closeTo(0.25, 0.02));

    // A hull from render-mesh data, no GPU needed.
    final hull = MeshData.build(
      positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1]),
      indices: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3],
    ).toConvexHullShape();
    expect(hull.points.length, 12);
    physics.dispose();
  });

  test('fixed timestep, substeps and render interpolation', () {
    final physics = HeadlessPhysics();
    final world = physics.world;
    expect(world.fixedTimestep, closeTo(1 / 60, 1e-12));
    expect(world.maxSubsteps, 8);

    final box = physics.addBody(unitBox(), vm.Vector3(0, 100, 0));
    var steps = 0;
    double drive(double frameDt, double accumulator) => Scene.advancePhysics(
      world: world,
      fixedUpdateWalk: (dt) {
        steps++;
        physics.root.sceneFixedPass(dt);
      },
      accumulator: accumulator,
      frameDt: frameDt,
    );

    // One 144 Hz frame is less than a step: nothing is simulated.
    var accumulator = drive(1 / 144, 0);
    expect(steps, 0);
    // 2.5 steps of time: two steps run, half a step stays in the accumulator
    // and the node is drawn halfway between the last two solver poses.
    steps = 0;
    accumulator = drive(2.5 / 60 - 1 / 144, accumulator);
    expect(steps, 2);
    expect(world.interpolationAlpha, closeTo(0.5, 1e-6));
    final simY = box.simPosition.y;
    final nodeY = box.position.y;
    note(
      'after 2 steps + half a step left over: solver y=$simY, node (drawn) '
      'y=$nodeY, alpha ${world.interpolationAlpha}',
    );
    expect(nodeY, greaterThan(simY));

    // A long hitch is clamped to maxSubsteps and the rest is dropped.
    steps = 0;
    accumulator = drive(1.0, 0);
    expect(steps, 8);
    expect(accumulator, 0);

    // The step length is configurable.
    world.fixedTimestep = 1 / 120;
    steps = 0;
    drive(1 / 30, 0);
    expect(steps, 4);
    physics.dispose();
  });
}
