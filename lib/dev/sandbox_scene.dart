import 'package:flutter/widgets.dart' hide BoxShape;
import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'asset_probe.dart';
import 'capture.dart';

/// A plain physics sandbox used to prove the engine foundation: ground, one
/// shadow-casting sun, a stack of dynamic boxes, and a ball that is launched
/// from the slingshot position (the world origin) toward -Z one simulated
/// second after start.
///
/// Scenarios (--scenario=NAME):
///   (empty) / stack   a dozen boxes
///   perf150           150 boxes, for the frame-rate sanity check
///   probe             the stack plus the Blender asset pipeline probe
///
/// Follows the imperative Game-class pattern: this class owns the Scene and
/// the state, [SandboxView] is a thin widget that forwards ticks.
class SandboxGame {
  SandboxGame({this.scenario = '', this.timeScale = 1.0});

  final String scenario;

  /// Simulation speed. 1 is real time, 0.25 is slow motion, 0 is paused.
  double timeScale;

  final Scene scene = Scene();
  late final PhysicsWorld physics;

  /// Simulated seconds since the scene became ready.
  double simTime = 0;

  final List<RigidBody> _boxes = [];
  RigidBody? _ball;
  bool _hasLaunched = false;
  bool _hasReportedRest = false;
  int _loggedHitCount = 0;

  static const double _launchAtSimSeconds = 1.0;

  /// Only the ball's first few hits are logged.
  static const int _maxLoggedHits = 4;

  /// The z of the nearest layer of boxes. The ball starts at z = 0 and the
  /// further layers stand behind this one.
  static const double _stackFrontZ = -20.0;

  Future<void> load() async {
    await Scene.initializeStaticResources();
    await RapierWorld.ensureInitialized();

    physics = PhysicsWorld(RapierWorld(gravity: vm.Vector3(0, -9.81, 0)));
    scene.root.addComponent(physics);

    scene.directionalLight = DirectionalLight(
      direction: vm.Vector3(-0.55, -1.0, -0.35),
      intensity: 3.0,
      castsShadow: true,
      shadowMaxDistance: 80,
    );

    // Gameplay-style camera: on the +Z side looking toward -Z, so world +X is
    // screen-right. Pulled in close to the subject so captures are legible.
    final camera = Node(name: 'camera')
      ..addComponent(CameraComponent(activateOnMount: true));
    scene.add(camera);

    _buildGround();
    if (scenario == 'probe') {
      camera.lookAtFrom(vm.Vector3(2.2, 2.4, 4.5), vm.Vector3(0, 0.7, -1));
      await runAssetProbe(scene);
    } else {
      camera.lookAtFrom(
        vm.Vector3(5, 4.5, -5),
        vm.Vector3(0, 1.5, _stackFrontZ),
      );
      if (scenario == 'perf150') {
        _buildStack(columns: 5, rows: 6, layers: 5);
      } else {
        // A dozen boxes: a 2 x 2 tower, three high.
        _buildStack(columns: 2, rows: 3, layers: 2);
      }
      _buildBall();
      physics.collisions.listen(_onCollision);
    }
    debugPrint(
      '[sandbox] loaded scenario "$scenario": ${_boxes.length} boxes, '
      'backend ${physics.backendName}, fixed step ${physics.fixedTimestep}',
    );
  }

  void _buildGround() {
    final material = PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(0.30, 0.42, 0.22, 1)
      ..metallicFactor = 0
      ..roughnessFactor = 0.9;
    final ground = Node(
      name: 'ground',
      localTransform: vm.Matrix4.translation(vm.Vector3(0, 0, -15)),
      mesh: Mesh(PlaneGeometry(width: 120, depth: 120), material),
    );
    // A collider with no RigidBody is static environment geometry. The slab's
    // top face sits at y = 0.
    ground.addComponent(
      Collider(
        shape: BoxShape(halfExtents: vm.Vector3(60, 0.5, 60)),
        localPose: vm.Matrix4.translation(vm.Vector3(0, -0.5, 0)),
      ),
    );
    scene.add(ground);
  }

  void _buildStack({
    required int columns,
    required int rows,
    required int layers,
  }) {
    // One geometry and two materials shared by every box.
    final geometry = CuboidGeometry(vm.Vector3(1, 1, 1));
    final shape = BoxShape(halfExtents: vm.Vector3.all(0.5));
    final checkerMaterials = [
      PhysicallyBasedMaterial()
        ..baseColorFactor = vm.Vector4(0.80, 0.45, 0.18, 1)
        ..metallicFactor = 0
        ..roughnessFactor = 0.7,
      PhysicallyBasedMaterial()
        ..baseColorFactor = vm.Vector4(0.85, 0.75, 0.50, 1)
        ..metallicFactor = 0
        ..roughnessFactor = 0.7,
    ];
    for (var layer = 0; layer < layers; layer++) {
      for (var row = 0; row < rows; row++) {
        for (var column = 0; column < columns; column++) {
          final position = vm.Vector3(
            column - (columns - 1) / 2,
            0.5 + row,
            _stackFrontZ - layer,
          );
          final box = Node(
            name: 'box_${layer}_${row}_$column',
            localTransform: vm.Matrix4.translation(position),
            mesh: Mesh(geometry, checkerMaterials[(row + column + layer) % 2]),
          );
          // The body goes on before the collider.
          final body = RigidBody(type: BodyType.dynamic_);
          box.addComponent(body);
          box.addComponent(Collider(shape: shape));
          scene.add(box);
          _boxes.add(body);
        }
      }
    }
  }

  void _buildBall() {
    final material = PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(0.35, 0.35, 0.38, 1)
      ..metallicFactor = 0
      ..roughnessFactor = 0.6;
    final ball = Node(
      name: 'ball',
      localTransform: vm.Matrix4.translation(vm.Vector3(0, 1.5, 0)),
      mesh: Mesh(SphereGeometry(radius: 0.5), material),
    );
    // Held in place as a kinematic body until launch; CCD keeps the fast
    // projectile from tunnelling through the boxes.
    final body = RigidBody(type: BodyType.kinematic, ccdEnabled: true);
    _ball = body;
    ball.addComponent(body);
    ball.addComponent(
      Collider(
        shape: const SphereShape(radius: 0.5),
        // Density 20 makes the ball about 10 kg against 1 kg boxes.
        material: const PhysicsMaterial(density: 20, restitution: 0.2),
      ),
    );
    scene.add(ball);
  }

  void _launch(RigidBody ball) {
    _hasLaunched = true;
    ball.type = BodyType.dynamic_;
    // 20 m to the stack in 0.8 s, with enough lift to arrive at launch height.
    ball.linearVelocity = vm.Vector3(0, 3.6, -25);
    debugPrint('[sandbox] launched ball at t=${simTime.toStringAsFixed(2)}');
  }

  void _onCollision(CollisionEvent event) {
    if (event is! CollisionBegan || _loggedHitCount >= _maxLoggedHits) return;
    final ballNode = _ball?.node;
    final isBallNodeA = identical(event.nodeA, ballNode);
    final isBallNodeB = identical(event.nodeB, ballNode);
    if (!isBallNodeA && !isBallNodeB) return;
    final otherNode = isBallNodeA ? event.nodeB : event.nodeA;
    var totalImpulse = 0.0;
    for (final contact in event.contacts) {
      totalImpulse += contact.impulse;
    }
    _loggedHitCount++;
    debugPrint(
      '[sandbox] ball hit ${otherNode.name} at '
      't=${simTime.toStringAsFixed(2)}: '
      '${event.contacts.length} contacts, normal impulse '
      '${totalImpulse.toStringAsFixed(1)} N*s',
    );
  }

  int get awakeBoxCount {
    var awakeCount = 0;
    for (final body in _boxes) {
      if (!body.isSleeping) awakeCount++;
    }
    return awakeCount;
  }

  String get statusLine =>
      'SANDBOX ${scenario.isEmpty ? 'stack' : scenario}   '
      't=${simTime.toStringAsFixed(1)}s   '
      'awake $awakeBoxCount/${_boxes.length}   x$timeScale';

  /// Advances the game by [dt] wall-clock seconds. Called once per frame from
  /// SceneView.onTick. Calling scene.update here makes the engine skip its own
  /// implicit wall-clock tick, which is what lets [timeScale] work.
  void tick(double dt) {
    // A long hitch should not turn into a huge physics catch-up.
    final step = (dt > 0.1 ? 0.1 : dt) * timeScale;
    simTime += step;
    final ball = _ball;
    final isTimeToLaunch = !_hasLaunched && simTime >= _launchAtSimSeconds;
    if (ball != null && isTimeToLaunch) _launch(ball);
    scene.update(step);
    if (ball != null && _hasLaunched && !_hasReportedRest) {
      _reportRestOnce(ball);
    }
  }

  /// Logs, once, the moment the boxes and the ball have all gone to sleep.
  /// It starts looking one simulated second after the launch.
  void _reportRestOnce(RigidBody ball) {
    final isAtRest =
        simTime > _launchAtSimSeconds + 1 &&
        awakeBoxCount == 0 &&
        ball.isSleeping;
    if (!isAtRest) return;
    _hasReportedRest = true;
    debugPrint('[sandbox] world at rest at t=${simTime.toStringAsFixed(2)}');
  }
}

/// Thin widget: builds the game, forwards ticks, renders the scene, and
/// overlays a line of ordinary Flutter text (a stand-in for the HUD).
class SandboxView extends StatefulWidget {
  const SandboxView({super.key, required this.args});

  final DevArgs args;

  @override
  State<SandboxView> createState() => _SandboxViewState();
}

class _SandboxViewState extends State<SandboxView> {
  late final SandboxGame _game = SandboxGame(
    scenario: widget.args.scenario,
    timeScale: widget.args.timeScale,
  );
  final ValueNotifier<String> _status = ValueNotifier('loading');
  bool _isLoaded = false;
  bool _isFirstTick = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _game.load().then(
      (_) {
        if (mounted) setState(() => _isLoaded = true);
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('[sandbox] load failed: $error\n$stack');
        if (mounted) setState(() => _error = error);
      },
    );
  }

  @override
  void dispose() {
    _status.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed, double dt) {
    if (_isFirstTick) {
      _isFirstTick = false;
      CaptureHarness.markSceneReady();
    }
    _game.tick(dt);
    _status.value = _game.statusLine;
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Text('Load failed: $_error'));
    if (!_isLoaded) return const SizedBox.expand();
    return Stack(
      fit: StackFit.expand,
      children: [
        SceneView(_game.scene, onTick: _onTick),
        Positioned(
          left: 24,
          top: 20,
          child: ValueListenableBuilder<String>(
            valueListenable: _status,
            builder: (context, value, _) => Text(
              value,
              style: const TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 28,
                fontWeight: FontWeight.w700,
                shadows: [Shadow(blurRadius: 4, color: Color(0xCC000000))],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
