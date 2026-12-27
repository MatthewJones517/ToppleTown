# Engine notes: flutter_scene 0.25.1 + Rapier on Windows

Verified facts for agents building the slingshot game. Everything here was run on this machine
(Windows 11, Flutter 3.50.4, 1920x1080 at 144 Hz, 100% scaling) unless it is marked **unverified** or
**from source**. The runnable proof is `lib/dev/` (sandbox + capture harness) and `test/` (headless
physics). Shell snippets are Git Bash, run from the project root.

## World conventions

- Units are meters, +Y up, right-handed. The slingshot base is at the world origin. Shots travel toward -Z. Target structures stand roughly at z between -18 and -34, x between -8 and 8. The gameplay camera sits behind the slingshot on the +Z side looking toward -Z, so world +X is screen-right.
- Planned source layout: lib/game (simulation and rules), lib/render (lighting, materials, vfx, asset loading), lib/ui (Flutter HUD and menus), lib/dev (dev harnesses), assets/models (*.glb), assets/materials (*.fmat), assets/audio, tools/blender, tools/audio.

## Commands

```sh
flutter analyze                         # clean as of these notes
flutter test                            # 18 tests, about 15-25 s wall including compile
flutter test test/physics_smoke_test.dart

flutter build windows --debug           # 20-40 s; also --profile, --release
flutter run -d windows --enable-flutter-gpu            # interactive, hot reload
flutter run -d windows --enable-flutter-gpu -a --scenario=perf150 -a --log-fps
```

Built exes (re-run with different arguments, no rebuild):
`build/windows/x64/runner/{Debug,Profile,Release}/slingshot.exe`. The runner enables Flutter GPU
itself (`windows/runner/main.cpp`), so the exe needs no flag.

Capture frames and console to files (`captures/` is gitignored):

```sh
D=C:/Users/mail/OneDrive/Desktop/slingshot/captures/mine; mkdir -p $D
build/windows/x64/runner/Debug/slingshot.exe --capture-dir=$D --capture-at=0.5,2.0,6.0 \
    --exit-after-capture --log-fps > $D/console.log 2>&1
```

This writes `frame_00_0.50s.png` ... (1600x900, the whole app frame: 3D view plus every Flutter
widget over it), `console.log` (stdout and stderr, native engine lines included) and `app.log`
(every `print`/`debugPrint` and uncaught error, written by the app itself, so it exists whatever
the shell does). Then open the PNGs with the image Read tool. PowerShell redirection of the exe is
**unverified**; `app.log` does not depend on it.

Dev arguments (parsed in `lib/dev/dev_args.dart`, available anywhere as `DevArgs.current`):

| Argument | Meaning |
| --- | --- |
| `--scenario=NAME` | free-form; sandbox knows `stack` (default), `perf150`, `probe` |
| `--capture-dir=ABS_DIR` | where PNGs and `app.log` go |
| `--capture-at=1.0,2.5` | wall seconds after `CaptureHarness.markSceneReady()`; `:` also separates |
| `--exit-after-capture` | `exit(0)` after the last scheduled capture |
| `--log-file=ABS_PATH` | override the `app.log` location |
| `--log-fps` | one `[fps]` line per second (fps, UI-thread ms, raster ms, worst frame) |
| `--time-scale=X` | sandbox simulation speed (0.25 slow motion, 0 paused) |

Game code hooks: call `CaptureHarness.markSceneReady()` on the first tick of a scene (starts the
capture clock), and `await CaptureHarness.captureNow('name')` for a scripted capture. Keep
`runWithDevHarness` and the `CaptureHarness` widget around the app in `lib/main.dart`.

## Capture: how it works

`CaptureHarness` wraps the app in a `RepaintBoundary` and calls
`RenderRepaintBoundary.toImage` then `toByteData(format: png)`. On Windows this does capture the
flutter_scene view together with overlaid widgets (checked in debug, profile and release; the PNGs
show lit boxes, the sun shadow, and the HUD text). No window-capture script is needed.

## App structure that works

`lib/dev/sandbox_scene.dart` is the reference: a plain `SandboxGame` class owns the `Scene` and
state; a thin widget shows `SceneView(game.scene, onTick: ...)` inside a `Stack` with widgets on top.

```dart
import 'package:flutter/widgets.dart' hide BoxShape;          // physics has its own BoxShape
import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:vector_math/vector_math.dart' as vm;          // prefix: widgets.dart exports the _64 Matrix4

await Scene.initializeStaticResources();
await RapierWorld.ensureInitialized();
physics = PhysicsWorld(RapierWorld(gravity: vm.Vector3(0, -9.81, 0)));
scene.root.addComponent(physics);
scene.directionalLight = DirectionalLight(
  direction: vm.Vector3(-0.55, -1.0, -0.35), intensity: 3.0,
  castsShadow: true, shadowMaxDistance: 80,
);
final camera = Node(name: 'camera')
  ..addComponent(CameraComponent(activateOnMount: true))
  ..lookAtFrom(vm.Vector3(5, 4.5, -5), vm.Vector3(0, 1.5, -20));
scene.add(camera);

// Static ground: a Collider with no RigidBody. Top face at y = 0.
ground.addComponent(Collider(
  shape: BoxShape(halfExtents: vm.Vector3(60, 0.5, 60)),
  localPose: vm.Matrix4.translation(vm.Vector3(0, -0.5, 0)),
));

// Dynamic box: body first, then collider. Geometry, shape and materials are shared.
final box = Node(name: 'box', localTransform: vm.Matrix4.translation(position),
    mesh: Mesh(geometry, material));
box.addComponent(RigidBody(type: BodyType.dynamic_));
box.addComponent(Collider(shape: shape));
scene.add(box);
```

### Frame loop, pause and slow motion

`SceneView` owns a ticker. Each frame it calls `onTick(elapsed, deltaSeconds)` and repaints;
`Scene.render` then ticks the scene itself with a wall-clock delta **unless** `scene.update(dt)` was
already called that frame. So drive time yourself from `onTick`:

```dart
void tick(double dt) {                       // called from SceneView.onTick
  final step = (dt > 0.1 ? 0.1 : dt) * timeScale;   // 1 real time, 0.25 slow motion, 0 paused
  simTime += step;
  scene.update(step);                        // steps physics + components; render skips its own tick
}
```

Verified with `--time-scale=0.25` (4 s of wall time showed sim t=1.0) and `--time-scale=0`.
`scene.update` adds `dt` to an accumulator and runs whole fixed steps (`physics.fixedTimestep`,
default 1/60, settable; at most `maxSubsteps` = 8 per frame, extra time is dropped), calling every
component's `fixedUpdate` before each solver step. Rendering interpolates: a dynamic body's node
transform is blended between the last two solver poses, so it lags the solver by up to one step.
Read `body.readSimulationPose()` when the exact pose matters. At 144 Hz most frames run zero steps.
From source: only a `PhysicsWorld` on `scene.root` is stepped by the scene.

## Headless physics (works)

Rapier steps inside `flutter test` with no window and no GPU. Use `test/support/headless_physics.dart`:

```dart
final physics = HeadlessPhysics();            // root Node + PhysicsWorld(RapierWorld)
physics.addFloor();                           // static, top at y = 0
final box = physics.addBody(BoxShape(halfExtents: vm.Vector3.all(0.5)), vm.Vector3(0, 3, 0));
physics.advance(2.0);                         // 120 fixed steps
expect(box.simPosition.y, closeTo(0.5, 0.01));
final seconds = physics.advanceUntilRest();   // null if still moving after 20 s
physics.dispose();
```

Cost: 2 simulated seconds of one box in about 30 ms; 150 stacked boxes for 5 simulated seconds in
about 220 ms. `physics.root` stands in for `scene.root`: `root.add(node)`, `root.remove(node)`,
`node.detach()` and `addComponent` mount and unmount components exactly as under a live `Scene`.

Constraints that shape the game code:

- `Scene()` and every geometry (`CuboidGeometry(...)`) throw in `flutter test` (no Impeller).
  `Node`, `RigidBody`, `Collider`, shapes, `PhysicallyBasedMaterial()` and `MeshData` are fine. So
  write level builders as a function of `(Node root, ...)` that adds physics nodes, with meshes
  attached in a separate step the test can skip. That is what lets the level designer tune stability.
- After adding nodes, `await physics.pump()` once before stepping if the test uses kinematic bodies
  or custom components (see trap 4), and after stepping to receive collision events (trap 5).
- The harness imports `package:scene3d/src/render/render_scene.dart` and uses members the engine
  marks internal or visible-for-testing; the `ignore_for_file` lines at its top are deliberate. Keep
  it under `test/`.

## Physics API (verified in test/physics_api_test.dart unless noted)

| Need | How | Measured |
| --- | --- | --- |
| Mass | `PhysicsMaterial(density:)` on the collider; default 1.0, so a 1 m cube is 1 kg | 12 N*s impulse: 12 m/s at density 1, 3 m/s at density 4 |
| Impulse | `body.applyImpulse(v, atWorldPoint: p)`, `applyAngularImpulse`, `applyForce`, `applyTorque` | off-centre impulse adds spin |
| Velocity | `body.linearVelocity` / `angularVelocity` get and set, live from the solver | exact round trip |
| Launch | create the ball `BodyType.kinematic`, then `body.type = BodyType.dynamic_` and set `linearVelocity` | used by the sandbox |
| Type switch | `body.type = ...` at any time: fixed, kinematic, dynamic_ in any order | all transitions take effect next step |
| Kinematic motion | set the node transform each frame; it pushes dynamic bodies | pushed a box 1.6 m |
| Teleport a dynamic body | `physics.simulation.setBodyPose(body.handle!, pos, rot)`; velocity is kept, zero it too | see trap 3 |
| CCD | `RigidBody(ccdEnabled: true)` or `body.ccdEnabled = true` | 100 m/s ball vs 0.1 m wall: passes through without, stops with |
| Friction | `PhysicsMaterial(friction:)`, averaged between the two colliders | 5 m/s slide on a 0.5 floor: 4.24 m at 0.1, 1.81 m at 0.9 |
| Restitution | `PhysicsMaterial(restitution:)`, averaged | 2 m drop: 0.30 m rebound at 0.8 against a 0.0 floor |
| Convex hull | `ConvexHullShape(points: Float32List xyz...)`, or `MeshData.build(...).toConvexHullShape()` | pyramid rests flat |
| Compound | `CompoundShape(children: [CompoundChild(shape:, localPose:)])`, or several `Collider` components on one node | identical rest pose both ways |
| Sleep | `body.isSleeping`, `wakeUp()`, `putToSleep()`; an impulse wakes a body | asleep about 2 s after motion stops |
| Remove | `node.detach()` or `parent.remove(node)`; `body.handle` becomes null | bodies resting on it wake and fall; safe inside a collision listener; node can be re-added |
| Queries | `physics.raycast`, `overlapSphere`, `overlapBox`, `shapeCast` | **from source, not run** |

### Collision events and the damage model

`physics.collisions` is a `Stream<CollisionEvent>`: `CollisionBegan`, `CollisionEnded`,
`TriggerEntered`, `TriggerExited`, each with `nodeA`, `nodeB`, `colliderA`, `colliderB`.

```dart
physics.collisions.listen((event) {
  if (event is! CollisionBegan) return;
  var impulse = 0.0;
  for (final contact in event.contacts) {
    impulse += contact.impulse;          // also worldPosition, worldNormal (A into B), separation
  }
});
```

- **`CollisionBegan` carries the solver's normal impulse in N*s** for the step in which the pair
  first touched. Measured: 1.047 kg ball into the floor at 5 / 10 / 20 m/s reported 5.75 / 10.81 /
  21.29 N*s (m*v is 5.24 / 10.47 / 20.94); 2 kg ball at 20 m/s into a resting 1 kg box reported
  13.93 N*s and the box gained 13.06 m/s. Use the summed impulse as hit damage; divide by the
  victim's mass for a mass-independent "delta v".
- There is nothing after first contact: no force events, no per-step contact data. A body that is
  already touching and then gets crushed or squeezed produces no event for that pair. For crush and
  fall damage, sample each body's velocity in a component's `fixedUpdate` and use the change between
  consecutive steps, or use height lost. This proxy is **unverified** as a damage model; the velocity
  reads it relies on are verified.
- Events are delivered asynchronously, after the step that produced them returns (never inside
  it), so mutating the scene in a listener is safe. Velocities read in a listener are post-impact.
- A pair's order (`nodeA`/`nodeB`) is unspecified; test both.

### Telling that the world is at rest

Every dynamic body asleep is the reliable signal (`HeadlessPhysics.isAtRest`, or loop over your
bodies' `isSleeping`). It arrives about 2 s after the last motion (a box dropped from 2 m lands at
0.55 s and sleeps at 2.6 s; the 150-box sandbox logged rest 5 s after impact). For a snappier
end-of-shot, add your own speed threshold over a short window (**unverified**) and keep sleep as the
backstop. A stray box rolling away keeps the world awake, so also cap by time or distance.

## Asset pipeline (Blender 5.3.1 -> GLB -> loadScene)

Probe: `tools/dev/make_probe.py` writes `assets/models/dev_probe.glb`; `--scenario=probe` loads it
and logs `[probe]` lines (`lib/dev/asset_probe.dart`).

```sh
"C:/Program Files (x86)/Steam/steamapps/common/Blender/blender.exe" --background --factory-startup \
    --python tools/dev/make_probe.py -- assets/models/dev_probe.glb
```

A `.glb` anywhere under `assets/` is converted by the build hook on the next build or run, with no
pubspec entry, and loads by source path: `await loadScene('assets/models/dev_probe.glb')`.

| Question | Answer |
| --- | --- |
| Child names | Survive. `getChildByName('ProbeBody')` searches the whole subtree |
| Returned root | A synthesized node named `root`; the Blender top object is its child |
| Empty | Survives as a mesh-less node with its position and rotation |
| Material names | Survive: `primitive.material.name == 'ProbeMatBlue'`, type `PhysicallyBasedMaterial`, base colour factor intact |
| Vertex colours | Render (multiplied into base colour) and read back via `geometry.extractMeshData().colors`. The exporter wrote `COLOR_0` with the attribute wired into the material (Color Attribute node into Base Color) |
| Facing | Blender -Y (front view) becomes +Z: toward the gameplay camera. Blender (x, y, z) becomes (x, z, -y) |
| Cloning | `node.clone()` took 15-30 microseconds each for 200; clones keep names and share geometry and materials |
| Repeated `loadScene` | A fresh instance each call; the second call took about 1 ms (first 60-90 ms) |

Replacing a material at runtime: assign the primitive slot. Clones own their slots, so this changes
one instance only (`replaceMaterialByName` in `lib/dev/asset_probe.dart` does it by name):

```dart
for (final primitive in node.mesh!.primitives) {
  if (primitive.material.name == 'ProbeMatBlue') primitive.material = replacement;
}
```

For the art pipeline: Blender exports every material as `doubleSided: true` unless backface culling
is enabled on it. `Node.clone()` does not copy `RigidBody`/`Collider` (from source: they have no
`cloneFor`); add physics components per instance.

## Performance sanity check

`--scenario=perf150 --log-fps`: 150 dynamic boxes (all awake after the hit), one shadow-casting sun,
1600x900, default GPU (the Intel UHD integrated GPU).

| Build | Frame rate | UI-thread time per frame |
| --- | --- | --- |
| Debug | 132-150 fps | 2.5-5.5 ms |
| Profile | 144-152 fps | 1.1-2.1 ms |
| Release | 144-152 fps | 1.1-1.7 ms |

All three are capped by the 144 Hz display, so these show headroom, not a ceiling. flutter_scene
encodes its draws on the UI thread, so its cost is in the "build" figure; GPU time is not measured.
The first second of every run has one 2.7-3.2 s frame while pipelines compile;
`SceneView(warmUp: true)` is the engine's answer (**unverified**).

The app runs on the integrated GPU by default. Adding
`project.set_gpu_preference(flutter::GpuPreference::HighPerformancePreference);` next to
`set_enable_flutter_gpu` in `windows/runner/main.cpp` moved it to the RTX 4050 (confirmed with
`nvidia-smi`); it is not enabled in the committed runner.

## Traps hit while building this

1. **`RigidBody(mass: m)` adds `m` to the collider-derived mass.** A density-1 cube with `mass: 3`
   is 4 kg. Set mass through `PhysicsMaterial(density:)` and leave `mass` null.
2. **`frictionCombine` / `restitutionCombine` are ignored by the Rapier backend**; both values are
   always averaged. A bouncy ball on a dead floor gets half its restitution.
3. **Writing a dynamic body's node transform does nothing** (the next step overwrites it), despite
   the engine doc comment calling it a teleport. Use `simulation.setBodyPose`, or switch the body to
   kinematic, move the node, and switch back.
4. **A component's `update`/`fixedUpdate` start one event-loop turn after it mounts.** In the app
   that is invisible; in a synchronous test a kinematic body ignores its node until you
   `await physics.pump()`.
5. **Collision events are asynchronous.** In tests, `await physics.pump()` after stepping.
6. **`vm.Quaternion.rotated(v)` rotates the opposite way** from `q.asRotationMatrix() * v` and from
   the node. Use `node.right` / `node.up` / `node.forward` (forward is local -Z) or the matrix.
7. **`flutter run -a` splits values at commas**: `-a --capture-at=1,2.5` arrives as two arguments.
   `DevArgs` re-joins bare numbers after `--capture-at`; for any new list argument use `:`.
8. **`flutter run` hung for about 2.5 minutes** when the app exited (capture at 0.5 s) before the
   tool had attached. With captures at 4 s and later it exits at once. Use the built exe for captures.
9. **Sleep lags rest by about 2 s**; see "Telling that the world is at rest".
10. **Import clashes** (analyzer `ambiguous_import`): `BoxShape` exists in both Flutter painting and
    physics, and `flutter/widgets.dart` (so also `material_ui`) exports the `vector_math_64`
    `Matrix4`. In any file that imports Flutter widgets, use `hide BoxShape` and `as vm`.
11. The stock `test/widget_test.dart` was removed (it pumped the counter app). Widget tests that
    build a `Scene` cannot run; test game logic through `HeadlessPhysics`.
12. `hooks` and `vector_math` are direct dependencies on purpose (imported by `hook/build.dart` and
    by all scene code); removing either brings analyzer infos back.

No OneDrive file-lock failure occurred in about a dozen builds. `flutter test` once printed
"File modified during build. Build must be rerun." and still passed.

## Where the engine's own docs and sources are

Under `C:/Users/mail/AppData/Local/Pub/Cache/hosted/pub.dev/`:

- `flutter_scene-0.25.1/skills/`: read `flutter_scene-idioms/SKILL.md` and its `references/`
  (`architecture.md`, `traps.md`, `what-exists.md`) before writing scene code;
  `flutter_scene-verification-loop` for the look-at-the-frame loop; `flutter_scene-kit` for
  `CameraShake`, `SpringArmComponent`, `DebugDraw.colliders`; `flutter_scene-looks`,
  `-performance`, `-procedural`, `-audio` for those topics.
- `scene3d-0.25.0/lib/src/`: the engine (`scene.dart`, `node.dart`, `light.dart`,
  `physics/rigid_body.dart`, `physics/collider.dart`, `physics/physics_world.dart`).
- `scene-0.5.0/lib/src/physics/`: shapes, `PhysicsMaterial`, the `PhysicsSimulation` contract.
- `flutter_scene_rapier-0.5.3/`: `lib/src/rapier_world.dart`, `native/src/lib.rs` (what the backend
  really forwards), `test/` (usage examples for joints, queries, triggers).
- `flutter_scene-0.25.1/lib/src/widgets/scene_view.dart`: `SceneView` and its tick.

Grep these for any API; the skill docs still describe 0.22.0 in places.
