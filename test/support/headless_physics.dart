// Headless physics harness for `flutter test`: no window, no GPU.
//
// It drives the same Node / RigidBody / Collider components the game uses
// against the real Rapier backend, so structure stability can be tuned in
// tests. Scene() itself needs a GPU context, so the root here is a bare Node
// mounted into an empty RenderScene, which is how flutter_scene tests itself.
// That needs one `src/` import and a few members the engine marks internal.
//
// ignore_for_file: implementation_imports, depend_on_referenced_packages
// ignore_for_file: invalid_use_of_internal_member
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:scene3d/src/render/render_scene.dart' show RenderScene;
import 'package:vector_math/vector_math.dart' as vm;

class HeadlessPhysics {
  HeadlessPhysics({vm.Vector3? gravity})
    : world = PhysicsWorld(
        RapierWorld(gravity: gravity ?? vm.Vector3(0, -9.81, 0)),
      ) {
    // A mounted root makes add()/addComponent()/remove() behave exactly as
    // they do under a live Scene (components mount and unmount themselves).
    root.debugMountInto(RenderScene());
    root.addComponent(world);
  }

  /// Stands in for scene.root. Add nodes with root.add(node).
  final Node root = Node(name: 'root');
  final PhysicsWorld world;

  /// Simulated seconds stepped so far.
  double time = 0;

  double get fixedTimestep => world.fixedTimestep;

  /// Yields to the event loop once. Two things in the engine are asynchronous
  /// and need this in a test: a component's fixedUpdate/update only start
  /// running one turn after it mounts (so a kinematic body ignores its node
  /// until then), and collision events are delivered on a stream.
  Future<void> pump() => Future<void>.delayed(Duration.zero);

  /// Advances exactly [steps] fixed steps (fixedUpdate, then the solver), then
  /// writes the final poses to the nodes.
  void step([int steps = 1]) {
    final dt = world.fixedTimestep;
    for (var i = 0; i < steps; i++) {
      root.sceneFixedPass(dt);
      world.step(dt);
      time += dt;
    }
    world.interpolateTransforms(1.0);
  }

  /// Advances by [seconds] of simulated time, rounded to whole fixed steps.
  void advance(double seconds) => step((seconds / world.fixedTimestep).round());

  /// Every dynamic RigidBody under [root].
  Iterable<RigidBody> get dynamicBodies sync* {
    final pending = <Node>[root];
    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      for (final body in node.getComponents<RigidBody>()) {
        if (body.type == BodyType.dynamic_) yield body;
      }
      pending.addAll(node.children);
    }
  }

  /// True when every dynamic body is asleep.
  bool get isAtRest => dynamicBodies.every((body) => body.isSleeping);

  /// Steps until [isAtRest] and returns the simulated seconds it took, or
  /// null when the world was still moving after [maxSeconds].
  double? advanceUntilRest({double maxSeconds = 20}) {
    final start = time;
    while (time - start < maxSeconds) {
      step();
      if (isAtRest) return time - start;
    }
    return null;
  }

  /// A static box whose top face is at y = 0.
  Node addFloor({double halfSize = 50, PhysicsMaterial? material}) {
    final floor = Node(name: 'floor');
    floor.addComponent(
      Collider(
        shape: BoxShape(halfExtents: vm.Vector3(halfSize, 0.5, halfSize)),
        material: material ?? PhysicsMaterial.defaultMaterial,
        localPose: vm.Matrix4.translation(vm.Vector3(0, -0.5, 0)),
      ),
    );
    root.add(floor);
    return floor;
  }

  /// A body with one collider at [position]. Returns the node; read the body
  /// back with the [HeadlessNode.body] extension.
  Node addBody(
    Shape shape,
    vm.Vector3 position, {
    String name = '',
    BodyType type = BodyType.dynamic_,
    PhysicsMaterial material = PhysicsMaterial.defaultMaterial,
    bool ccd = false,
    vm.Vector3? linearVelocity,
  }) {
    final node = Node(
      name: name,
      localTransform: vm.Matrix4.translation(position),
    );
    node.addComponent(
      RigidBody(type: type, ccdEnabled: ccd, linearVelocity: linearVelocity),
    );
    node.addComponent(Collider(shape: shape, material: material));
    root.add(node);
    return node;
  }

  /// Releases the native world.
  void dispose() => root.removeComponent(world);
}

extension HeadlessNode on Node {
  RigidBody get body => getComponent<RigidBody>()!;

  /// World position straight from the solver (not the interpolated node).
  vm.Vector3 get simPosition => body.readSimulationPose().$1;
}
