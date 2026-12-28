/// The simulation core: physics bodies for one level plus the rules of the
/// game (shots, damage, knock-outs, breaking glass, TNT, settling, win and
/// lose, score).
///
/// It needs only a root [Node] with a [PhysicsWorld] on it, so it runs under
/// `flutter test` with no window and no GPU (see
/// test/support/level_runner.dart). It builds no geometry: every node it
/// simulates either comes from the optional [GameVisuals] or is a bare node.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter_scene/physics.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'contract/audio.dart';
import 'contract/catalog.dart';
import 'contract/hud.dart';
import 'contract/level_spec.dart';
import 'contract/scoring.dart';
import 'contract/visuals.dart';
import 'tuning.dart';

/// Where the simulation is in the life of a level.
enum SimPhase {
  /// No level loaded.
  idle,

  /// A level was just built and is coming to rest. Nothing can be hurt.
  settlingIn,

  /// Standing still, waiting for a rock to be fired.
  ready,

  /// A rock is in the air or still doing damage.
  flying,

  /// The rock is spent; waiting for everything to stop.
  settling,

  won,
  lost,
}

/// Why a villager was knocked out ("KO").
enum KnockoutCause {
  /// Touched by the rock.
  rock,

  /// Something hit it hard, or it landed hard.
  impact,

  /// A block came down on its head.
  crushed,

  /// Its velocity jumped between two steps (slammed through a contact that
  /// already existed).
  jolt,

  /// Ended up well below where it started.
  fall,

  /// Lying over for too long (usually pinned under debris).
  tipped,

  outOfBounds,
  explosion,
}

/// One knock-out, for reports and tests.
class Knockout {
  const Knockout({
    required this.villagerIndex,
    required this.kind,
    required this.cause,
    required this.time,
    required this.shot,
  });

  /// Index into [LevelSpec.villagers].
  final int villagerIndex;
  final VillagerKind kind;
  final KnockoutCause cause;

  /// Simulated seconds since the level was loaded.
  final double time;

  /// 1 for the first rock; 0 if it happened before any rock was fired
  /// (which the rules do not allow, so 0 means a bug).
  final int shot;

  @override
  String toString() =>
      'villager $villagerIndex (${kind.name}) by ${cause.name} '
      'at ${time.toStringAsFixed(2)}s, shot $shot';
}

/// A villager stands until something knocks it out, tumbles for
/// [Tuning.knockoutBeat] seconds, then goes poof and is gone.
enum VillagerState { standing, knockedOut, gone }

/// One villager of the level: its physics body and how it is doing.
class SimVillager {
  SimVillager._(
    this.index,
    this.spec,
    this.node,
    this.body,
    this.visual,
    this.mass,
  ) : startY = spec.position.y;

  /// Index into [LevelSpec.villagers].
  final int index;
  final VillagerSpec spec;
  final Node node;
  final RigidBody body;
  final VillagerVisual? visual;
  final double mass;

  /// Height of its center when the level was built.
  final double startY;

  VillagerState state = VillagerState.standing;
  VillagerFace face = VillagerFace.idle;

  /// What knocked it out; null while it stands.
  KnockoutCause? cause;

  /// Its velocity one fixed step ago, to tell when it jumps (a jolt).
  final vm.Vector3 _previousVelocity = vm.Vector3.zero();

  /// Counts down from the knock-out to the poof.
  double _secondsUntilPoof = 0;

  /// How long it has been lying over without a break.
  double _tippedSeconds = 0;

  /// How long it has sat, nearly still, well below where it started.
  double _fallenSeconds = 0;

  bool get isStanding => state == VillagerState.standing;

  /// World position straight from the solver.
  vm.Vector3 get position => body.readSimulationPose().$1;
}

/// One block of the level: its physics body and whether it is still there.
class SimBlock {
  SimBlock._(this.index, this.spec, this.node, this.body, this.mass);

  /// Index into [LevelSpec.blocks].
  final int index;
  final BlockSpec spec;
  final Node node;
  final RigidBody body;
  final double mass;

  BlockKind get kind => spec.kind;
  BlockMaterial get material => spec.kind.material;

  /// False once shattered, exploded or removed for leaving the field.
  bool alive = true;

  /// True when it was destroyed by the rules (glass broken, TNT set off).
  bool destroyed = false;

  /// Its velocity one fixed step ago, to tell when it jumps (a jolt). Only
  /// kept up to date for glass and TNT.
  final vm.Vector3 _previousVelocity = vm.Vector3.zero();

  /// Where it was when the last rock was fired.
  final vm.Vector3 _positionAtShotStart = vm.Vector3.zero();

  static const double _unlitFuse = -1;

  /// Seconds until a TNT crate goes off, or [_unlitFuse].
  double _fuseSeconds = _unlitFuse;

  bool get _isFuseLit => _fuseSeconds >= 0;

  /// The two materials the rules can destroy: glass shatters, TNT goes off.
  bool get _isGlassOrTnt =>
      material == BlockMaterial.glass || material == BlockMaterial.tnt;

  /// World position straight from the solver.
  vm.Vector3 get position => body.readSimulationPose().$1;
}

/// A rock: in the pouch, in flight, or spent and about to be cleared away.
class SimRock {
  SimRock._(this.node, this.body, this.variant);

  final Node node;
  final RigidBody body;

  /// Which of the [rockVariantCount] rock models it is.
  final int variant;

  /// Sitting in the pouch (kinematic).
  bool loaded = true;

  /// Fired and not yet spent.
  bool flying = false;

  /// True once the fired rock has touched anything.
  bool hasHit = false;

  /// Its velocity one fixed step ago: the speed it came in with, for a hit
  /// the rules hear of a step late.
  final vm.Vector3 _previousVelocity = vm.Vector3.zero();

  /// Seconds since it was fired.
  double _flightSeconds = 0;

  /// Seconds since [hasHit] became true.
  double _secondsSinceFirstHit = 0;

  /// How long, after a hit, it has stayed under [Tuning.flightSlowSpeed].
  double _slowSeconds = 0;

  /// For a spent rock: seconds left before it may be cleared away. Goes
  /// negative while the rock is still rolling.
  double _lingerSeconds = 0;

  /// World position straight from the solver.
  vm.Vector3 get position => body.readSimulationPose().$1;
}

/// Runs one level: builds its bodies, takes the shots, applies the rules
/// every fixed step and reports what happened through the hooks below.
class GameSim {
  GameSim({
    required this.root,
    required this.physics,
    this.visuals,
    GameAudio? audio,
  }) : audio = audio ?? const SilentAudio() {
    physics.fixedTimestep = Tuning.fixedTimestep;
    physics.maxSubsteps = Tuning.maxSubsteps;
    physics.gravity = vm.Vector3(0, -Tuning.gravity, 0);
    _buildGround();
    _collisionSubscription = physics.collisions.listen(_onCollision);
  }

  /// Stands in for scene.root: everything is added under it.
  final Node root;
  final PhysicsWorld physics;
  final GameVisuals? visuals;
  final GameAudio audio;

  // Hooks for whoever drives the sim. All optional.
  void Function(SimPhase phase)? onPhaseChanged;

  /// Score, shots or villager counts changed.
  void Function()? onChanged;
  void Function(GameEvent event)? onEvent;

  /// A hit worth a camera shake, strength 0 to 1.
  void Function(double strength)? onShake;

  /// The last standing villager was just knocked out (it has not gone poof
  /// yet; [SimPhase.won] follows about [Tuning.knockoutBeat] later).
  void Function(vm.Vector3 position)? onLastVillagerDown;

  /// Maps a world point to view coordinates for [GameEvent.screenPosition].
  Offset? Function(vm.Vector3 world)? projectToScreen;

  StreamSubscription<CollisionEvent>? _collisionSubscription;

  /// What each simulated node is (a [SimBlock], [SimVillager] or
  /// [SimRock]): collision events name nodes. The ground and the cliffs
  /// are not in it.
  final Map<Node, Object> _entitiesByNode = Map<Node, Object>.identity();
  final Map<BlockKind, Shape> _blockShapes = {};

  /// A capsule is a straight axis with a radius all round it; this is how
  /// far the axis runs each way from the villager's center.
  static const double _villagerAxisHalfLength =
      villagerHeight / 2 - villagerRadius;
  static const CapsuleShape _villagerShape = CapsuleShape(
    radius: villagerRadius,
    halfHeight: _villagerAxisHalfLength,
  );
  static final BoxShape _footShape = BoxShape(
    halfExtents: vm.Vector3(
      Tuning.villagerFootHalfWidth,
      Tuning.villagerFootHalfHeight,
      Tuning.villagerFootHalfWidth,
    ),
  );
  static const SphereShape _rockShape = SphereShape(radius: rockRadius);
  static final double _rockMass =
      _sphereVolume(rockRadius) * Tuning.rock.density;

  Node? _groundNode;
  Node? _levelNode;
  LevelSpec? _levelSpec;
  int _levelIndex = 0;

  /// Random numbers for the rock's spin, a knocked-out villager's tumble
  /// and the pitch of impact sounds. Seeded from the level's index in
  /// [loadLevel], so the same level and shots always play out the same way.
  math.Random _random = math.Random(1);
  static const int _levelSeedOffset = 7;

  final List<SimBlock> _blocks = [];

  /// The blocks the rules have to watch every step.
  final List<SimBlock> _glassAndTntBlocks = [];
  final List<SimVillager> _villagers = [];

  /// Rocks whose flight is over, still lying about until they are cleared
  /// away.
  final List<SimRock> _spentRocks = [];
  final List<Knockout> _knockouts = [];

  /// The rock in the pouch or in the air, if any.
  SimRock? _rock;

  SimPhase _phase = SimPhase.idle;
  double _simulatedSeconds = 0;
  double _secondsInPhase = 0;

  // Whether the world is at rest is looked at once every
  // [Tuning.settleCheckInterval], not every step.
  double _secondsSinceSettleCheck = 0;

  /// How long, at the last look, nothing at all had been moving.
  double _quietSeconds = 0;

  /// How long, at the last look, nothing that could still knock a villager
  /// out had been moving (see [_isThreatMoving]).
  double _threatQuietSeconds = 0;

  /// Where the standing villagers are (x, z pairs), for [_isThreatMoving].
  final List<double> _standingVillagerXz = [];

  /// True once the first rock has been fired; nothing can be hurt before.
  bool _armed = false;
  int _shotsUsed = 0;
  int _score = 0;

  /// Villagers that have not been knocked out.
  int _standingCount = 0;

  /// Villagers that have not gone poof yet.
  int _villagersRemaining = 0;

  /// Villagers knocked out and still tumbling toward their poof.
  int _villagersAwaitingPoof = 0;

  /// TNT crates whose fuse is burning.
  int _litFuseCount = 0;
  int _glassBroken = 0;
  int _tntDetonated = 0;
  int _rocksMade = 0;
  double _lastShotRestSeconds = 0;

  /// What [time] was when the last rock was fired.
  double _shotFiredAtSeconds = 0;
  LevelResult? _result;

  // A collapse is hundreds of contacts within a few steps. Only the first
  // few in each short window of time get dust and a sound.
  static const double _effectWindowSeconds = 0.06;
  static const int _maxEffectsPerWindow = 4;
  static const int _maxSoundsPerWindow = 2;
  double _effectWindowStart = 0;
  int _effectsInWindow = 0;
  int _soundsInWindow = 0;

  /// Fixed steps run since the event loop last turned.
  ///
  /// Collision events travel on streams, so they reach [_onCollision] only
  /// after whoever called [fixedStep] has gone back to the event loop. The
  /// engine runs every step a frame owes back to back (two on a 60 Hz
  /// display), so from the second one on the rules run before they have
  /// heard what the step before hit. That is the case whenever this is
  /// above zero at the top of [fixedStep]; see [_hearRockEarly].
  int _stepsThisTurn = 0;

  /// The villagers [_hearRockEarly] has already told the rules the rock
  /// hit. Their collision events are still to come and must not count
  /// twice.
  final List<SimVillager> _villagersHeardEarly = [];

  /// True while the flying rock has struck glass hard enough to break it
  /// and the rules have not heard yet. Its [SimRock._previousVelocity] is
  /// left alone meanwhile, so that the event, when it comes, still finds
  /// the speed the rock came in with and not the speed it was left with.
  bool _rockAtUnheardGlass = false;

  /// How far apart the rock and something it has just struck can be one
  /// step later: they bounce apart at no more than a tenth of the closing
  /// speed (the restitution), 2.5 cm a step at full pull. Twice that.
  static const double _touchSlack = 0.05;

  /// The share of the momentum a body picked up in one step that must have
  /// come out of the rock for the rock to count as what struck it. Alone it
  /// would be all of it; half leaves room for whatever else was pushing.
  static const double _struckShare = 0.5;

  // Squares of speed limits, to compare against squared speeds.
  static const double _restLinearSpeedSquared =
      Tuning.restLinearSpeed * Tuning.restLinearSpeed;
  static const double _restAngularSpeedSquared =
      Tuning.restAngularSpeed * Tuning.restAngularSpeed;
  static const double _flightSlowSpeedSquared =
      Tuning.flightSlowSpeed * Tuning.flightSlowSpeed;

  // ------------------------------------------------------------ read side

  SimPhase get phase => _phase;
  LevelSpec? get level => _levelSpec;
  int get levelIndex => _levelIndex;

  /// Simulated seconds since the level was loaded.
  double get time => _simulatedSeconds;

  /// Simulated seconds since [phase] last changed.
  double get phaseTime => _secondsInPhase;
  int get shotsUsed => _shotsUsed;

  /// Running score, before the clear bonus.
  int get score => _score;

  /// Villagers that have not been knocked out.
  int get standingCount => _standingCount;

  /// Villagers that have not gone poof yet (what the HUD counts).
  int get villagersRemaining => _villagersRemaining;
  int get villagersTotal => _villagers.length;
  int get glassBroken => _glassBroken;
  int get tntDetonated => _tntDetonated;

  /// True once the first rock has been fired; nothing can be hurt before.
  bool get armed => _armed;

  /// Set when [phase] is [SimPhase.won] or [SimPhase.lost].
  LevelResult? get result => _result;
  List<SimBlock> get blocks => _blocks;
  List<SimVillager> get villagers => _villagers;
  List<Knockout> get knockouts => _knockouts;

  /// The rock in the pouch or in the air, if any.
  SimRock? get rock => _rock;

  /// Seconds the last finished shot took from release to rest.
  double get lastShotRestTime => _lastShotRestSeconds;

  // --------------------------------------------------------------- levels

  // The ground is one big fixed box whose top face is the plane y = 0.
  static const double _groundHalfWidth = 80;
  static const double _groundHalfThickness = 0.5;
  static const double _groundCenterZ = -15;

  void _buildGround() {
    final ground = Node(name: 'ground_collider');
    ground.addComponent(
      Collider(
        shape: BoxShape(
          halfExtents: vm.Vector3(
            _groundHalfWidth,
            _groundHalfThickness,
            _groundHalfWidth,
          ),
        ),
        material: Tuning.ground,
        localPose: vm.Matrix4.translation(
          vm.Vector3(0, -_groundHalfThickness, _groundCenterZ),
        ),
      ),
    );
    root.add(ground);
    _groundNode = ground;
  }

  /// Removes the current level and everything fired at it.
  void clearLevel() {
    final levelNode = _levelNode;
    if (levelNode != null) root.remove(levelNode);
    _levelNode = null;
    _entitiesByNode.clear();
    _blocks.clear();
    _glassAndTntBlocks.clear();
    _villagers.clear();
    _spentRocks.clear();
    _knockouts.clear();
    _rock = null;
    _levelSpec = null;
    _armed = false;
    _shotsUsed = 0;
    _score = 0;
    _standingCount = 0;
    _villagersRemaining = 0;
    _villagersAwaitingPoof = 0;
    _litFuseCount = 0;
    _glassBroken = 0;
    _tntDetonated = 0;
    _rocksMade = 0;
    _simulatedSeconds = 0;
    _lastShotRestSeconds = 0;
    _result = null;
    _effectWindowStart = 0;
    _effectsInWindow = 0;
    _soundsInWindow = 0;
    _villagersHeardEarly.clear();
    _rockAtUnheardGlass = false;
    _setPhase(SimPhase.idle);
  }

  /// Builds [spec] from scratch. The level then settles ([SimPhase
  /// .settlingIn]) and becomes [SimPhase.ready].
  void loadLevel(LevelSpec spec, {int index = 0}) {
    clearLevel();
    _levelSpec = spec;
    _levelIndex = index;
    _random = math.Random(_levelSeedOffset + index);
    final levelNode = Node(name: 'level_${spec.id}');
    root.add(levelNode);
    _levelNode = levelNode;

    for (final static in spec.statics) {
      levelNode.add(_buildStatic(static));
    }
    for (var i = 0; i < spec.blocks.length; i++) {
      final block = _buildBlock(i, spec.blocks[i]);
      _blocks.add(block);
      if (block._isGlassOrTnt) _glassAndTntBlocks.add(block);
      _entitiesByNode[block.node] = block;
      levelNode.add(block.node);
    }
    for (var i = 0; i < spec.villagers.length; i++) {
      final villager = _buildVillager(i, spec.villagers[i]);
      _villagers.add(villager);
      _entitiesByNode[villager.node] = villager;
      levelNode.add(villager.node);
    }
    _standingCount = _villagers.length;
    _villagersRemaining = _villagers.length;
    _setPhase(SimPhase.settlingIn);
    onChanged?.call();
  }

  static final vm.Vector3 _unitScale = vm.Vector3(1, 1, 1);
  static final vm.Vector3 _upAxis = vm.Vector3(0, 1, 0);

  /// A turn of [yawDegrees] about the upright axis.
  static vm.Quaternion _yawRotation(double yawDegrees) =>
      vm.Quaternion.axisAngle(_upAxis, yawDegrees * math.pi / 180);

  Node _buildStatic(StaticSpec spec) {
    final node = visuals?.createStatic(spec.kind) ?? Node(name: spec.kind.name);
    node.localTransform = vm.Matrix4.compose(
      spec.position,
      _yawRotation(spec.yawDegrees),
      _unitScale,
    );
    switch (spec.kind) {
      case StaticKind.platformCliff:
        // The node's origin is the middle of the cliff's flat top, so the
        // drum hangs below it.
        node.addComponent(
          Collider(
            shape: const CylinderShape(
              radius: platformCliffRadius,
              halfHeight: platformCliffDepth / 2,
            ),
            material: Tuning.ground,
            localPose: vm.Matrix4.translation(
              vm.Vector3(0, -platformCliffDepth / 2, 0),
            ),
          ),
        );
    }
    return node;
  }

  /// The collider shape for [kind], made once and shared by every block of
  /// that kind.
  Shape _shapeFor(BlockKind kind) =>
      _blockShapes[kind] ??= switch (kind.shape) {
        BlockShape.box => BoxShape(halfExtents: kind.halfExtents),
        BlockShape.roofPrism => _roofHull(kind),
      };

  /// The hull of a roof's six corners: a triangle (base down, apex up) at
  /// the front and the same triangle at the back.
  static Shape _roofHull(BlockKind kind) {
    final halfWidth = kind.width / 2;
    final halfHeight = kind.height / 2;
    final halfDepth = kind.depth / 2;
    return ConvexHullShape(
      points: Float32List.fromList([
        -halfWidth, -halfHeight, -halfDepth, //
        halfWidth, -halfHeight, -halfDepth, //
        0, halfHeight, -halfDepth, //
        -halfWidth, -halfHeight, halfDepth, //
        halfWidth, -halfHeight, halfDepth, //
        0, halfHeight, halfDepth,
      ]),
    );
  }

  static double _volumeOf(BlockKind kind) {
    final boundingBoxVolume = kind.width * kind.height * kind.depth;
    // A roof prism fills half of its bounding box.
    return kind.shape == BlockShape.roofPrism
        ? boundingBoxVolume / 2
        : boundingBoxVolume;
  }

  static double _sphereVolume(double radius) =>
      4 / 3 * math.pi * radius * radius * radius;

  SimBlock _buildBlock(int index, BlockSpec spec) {
    final kind = spec.kind;
    final node = visuals?.createBlock(kind) ?? Node(name: 'block_$index');
    node.localTransform = vm.Matrix4.compose(
      spec.position,
      spec.rotation,
      _unitScale,
    );
    final material = Tuning.blockMaterial(kind.material);
    final body = RigidBody(
      linearDamping: Tuning.blockLinearDamping,
      angularDamping: Tuning.blockAngularDamping,
    );
    node.addComponent(body);
    node.addComponent(Collider(shape: _shapeFor(kind), material: material));
    final mass = _volumeOf(kind) * material.density;
    return SimBlock._(index, spec, node, body, mass);
  }

  SimVillager _buildVillager(int index, VillagerSpec spec) {
    final visual = visuals?.createVillager(spec.kind);
    final node = visual?.node ?? Node(name: 'villager_$index');
    node.localTransform = vm.Matrix4.compose(
      spec.position,
      _yawRotation(spec.yawDegrees),
      _unitScale,
    );
    final body = RigidBody(
      linearDamping: Tuning.villagerLinearDamping,
      angularDamping: Tuning.villagerAngularDamping,
    );
    node.addComponent(body);
    node.addComponent(
      Collider(shape: _villagerShape, material: Tuning.villagerShell),
    );
    // The flat foot (see Tuning.villagerShell).
    node.addComponent(
      Collider(
        shape: _footShape,
        material: Tuning.villagerFoot,
        localPose: vm.Matrix4.translation(
          vm.Vector3(0, -villagerHeight / 2 + Tuning.villagerFootHalfHeight, 0),
        ),
      ),
    );
    visual?.setFace(VillagerFace.idle);
    return SimVillager._(index, spec, node, body, visual, _villagerMass());
  }

  /// What a villager weighs: the volume of each of its two colliders (the
  /// capsule shell and the foot box) times that collider's density.
  static double _villagerMass() {
    const radius = villagerRadius;
    final shellVolume =
        math.pi * radius * radius * (villagerHeight - 2 * radius) +
        _sphereVolume(radius);
    const footVolume =
        8 *
        Tuning.villagerFootHalfWidth *
        Tuning.villagerFootHalfHeight *
        Tuning.villagerFootHalfWidth;
    return shellVolume * Tuning.villagerShell.density +
        footVolume * Tuning.villagerFoot.density;
  }

  // ----------------------------------------------------------------- rock

  /// Puts a rock in the pouch at [position]. It follows
  /// [moveLoadedRock] until [fire] or [unloadRock].
  SimRock loadRock(vm.Vector3 position) {
    unloadRock();
    final rock = _makeRock(position, BodyType.kinematic, null);
    _rock = rock;
    return rock;
  }

  SimRock _makeRock(vm.Vector3 position, BodyType type, vm.Vector3? velocity) {
    final variant = _rocksMade++ % rockVariantCount;
    final node = visuals?.createRock(variant) ?? Node(name: 'rock');
    node.localTransform = vm.Matrix4.translation(position);
    final body = RigidBody(
      type: type,
      ccdEnabled: true,
      linearVelocity: velocity,
      linearDamping: Tuning.rockLinearDamping,
      angularDamping: Tuning.rockAngularDamping,
    );
    node.addComponent(body);
    node.addComponent(Collider(shape: _rockShape, material: Tuning.rock));
    final rock = SimRock._(node, body, variant);
    _entitiesByNode[node] = rock;
    (_levelNode ?? root).add(node);
    return rock;
  }

  void moveLoadedRock(vm.Vector3 position) {
    final rock = _rock;
    if (rock == null || !rock.loaded) return;
    rock.node.localTransform = vm.Matrix4.translation(position);
  }

  /// Takes the rock out of the pouch without firing it.
  void unloadRock() {
    final rock = _rock;
    if (rock == null || !rock.loaded) return;
    _removeRock(rock);
    _rock = null;
  }

  void _removeRock(SimRock rock) {
    _entitiesByNode.remove(rock.node);
    rock.node.detach();
  }

  /// Fires a rock from [position] with [velocity]. Uses the rock in the
  /// pouch when there is one. Returns false (and does nothing) unless the
  /// sim is [SimPhase.ready].
  bool fire(vm.Vector3 position, vm.Vector3 velocity, {double power = 1}) {
    final level = _levelSpec;
    if (level == null || _phase != SimPhase.ready) return false;
    if (_shotsUsed >= level.maxShots) return false;

    final rock = _releaseRock(position, velocity);
    rock.body.angularVelocity = _randomLaunchSpin();
    rock
      ..loaded = false
      ..flying = true
      ..hasHit = false
      .._flightSeconds = 0
      .._secondsSinceFirstHit = 0
      .._slowSeconds = 0;
    rock._previousVelocity.setFrom(velocity);
    _rememberWorldAtShotStart();

    _armed = true;
    _shotsUsed++;
    _shotFiredAtSeconds = _simulatedSeconds;
    _setPhase(SimPhase.flying);
    onEvent?.call(ShotFired(shotNumber: _shotsUsed, power: power));
    if (_standingCount > 0) {
      audio.play(Sfx.villagerScared, volume: 0.7, position: level.focus);
    }
    onChanged?.call();
    return true;
  }

  /// Sets the rock in the pouch free at [position] with [velocity], or
  /// makes a rock there when the pouch is empty.
  SimRock _releaseRock(vm.Vector3 position, vm.Vector3 velocity) {
    final pouchRock = _rock;
    if (pouchRock == null || !pouchRock.loaded) {
      final rock = _makeRock(position, BodyType.dynamic_, velocity);
      _rock = rock;
      return rock;
    }
    final handle = pouchRock.body.handle;
    if (handle != null) {
      physics.simulation.setBodyPose(
        handle,
        position,
        vm.Quaternion.identity(),
      );
    }
    pouchRock.body.type = BodyType.dynamic_;
    pouchRock.body.linearVelocity = velocity;
    return pouchRock;
  }

  /// The spin a rock leaves with, in radians a second: a forward tumble of
  /// 4 to 6 about the X axis, and up to 1 either way about the other two.
  vm.Vector3 _randomLaunchSpin() => vm.Vector3(
    -6 + _random.nextDouble() * 2,
    _random.nextDouble() * 2 - 1,
    _random.nextDouble() * 2 - 1,
  );

  /// Notes where every block is, for [countDisplacedBlocks], and how fast
  /// everything the jolt rules watch is moving, so that the first step of
  /// the flight is compared with now and not with the end of the last shot.
  void _rememberWorldAtShotStart() {
    for (final block in _blocks) {
      if (block.alive) block._positionAtShotStart.setFrom(block.position);
    }
    for (final villager in _villagers) {
      villager._previousVelocity.setFrom(villager.body.linearVelocity);
    }
    for (final block in _glassAndTntBlocks) {
      if (block.alive) {
        block._previousVelocity.setFrom(block.body.linearVelocity);
      }
    }
  }

  /// Makes villagers, glass and TNT vulnerable without firing a rock. The
  /// stability check uses it to prove that a level standing on its own
  /// hurts nobody; the game itself arms on the first shot.
  void arm() => _armed = true;

  /// Blocks that have moved more than [distance] since the last rock was
  /// fired (destroyed ones are not counted).
  int countDisplacedBlocks({double distance = 0.25}) {
    var count = 0;
    final distanceSquared = distance * distance;
    for (final block in _blocks) {
      if (!block.alive) {
        // Swept out for leaving the field: that is as displaced as it gets.
        if (!block.destroyed) count++;
        continue;
      }
      final movedSquared = block.position.distanceToSquared(
        block._positionAtShotStart,
      );
      if (movedSquared > distanceSquared) count++;
    }
    return count;
  }

  // ------------------------------------------------------------ fixed step

  /// Runs the rules for one fixed step of [dt] seconds. Call it before each
  /// solver step (the live game does it from a component's fixedUpdate, the
  /// headless runner calls it directly).
  void fixedStep(double dt) {
    if (_phase == SimPhase.idle) return;
    final isFirstStepOfTurn = _stepsThisTurn++ == 0;
    if (isFirstStepOfTurn) {
      // Microtasks run before the event loop turns, and so do the
      // deliveries of the collision events of every step of this turn: by
      // the next first step the rules have heard it all.
      scheduleMicrotask(() => _stepsThisTurn = 0);
      _villagersHeardEarly.clear();
      _rockAtUnheardGlass = false;
    } else {
      _hearRockEarly();
    }
    _simulatedSeconds += dt;
    _secondsInPhase += dt;

    _stepRocks(dt);
    _stepVillagers(dt);
    _stepGlassAndTntBlocks(dt);
    _updateQuietTimers(dt);
    _advancePhaseWhenSettled();
  }

  /// Once every [Tuning.settleCheckInterval], looks at what is still moving
  /// and keeps count of how long it has been quiet.
  void _updateQuietTimers(double dt) {
    _secondsSinceSettleCheck += dt;
    final isCheckDue = _secondsSinceSettleCheck >= Tuning.settleCheckInterval;
    if (!isCheckDue) return;
    _secondsSinceSettleCheck = 0;
    if (_isAnythingMoving()) {
      _quietSeconds = 0;
    } else {
      _quietSeconds += Tuning.settleCheckInterval;
    }
    if (_isThreatMoving()) {
      _threatQuietSeconds = 0;
    } else {
      _threatQuietSeconds += Tuning.settleCheckInterval;
    }
  }

  void _advancePhaseWhenSettled() {
    switch (_phase) {
      case SimPhase.settlingIn:
        if (_hasLevelSettledIn()) _setPhase(SimPhase.ready);
      case SimPhase.settling:
        if (_hasShotSettled()) _finishShot();
      case SimPhase.idle:
      case SimPhase.ready:
      case SimPhase.flying:
      case SimPhase.won:
      case SimPhase.lost:
        break;
    }
  }

  bool _hasLevelSettledIn() =>
      (_secondsInPhase >= Tuning.settleInMinTime &&
          _quietSeconds >= Tuning.settleQuietTime) ||
      _secondsInPhase >= Tuning.settleInMaxTime;

  /// Whether the wait after a spent rock is over.
  bool _hasShotSettled() {
    final isNothingPending = _villagersAwaitingPoof == 0 && _litFuseCount == 0;
    // Never before the minimum wait, nor with a spent rock still lying about.
    final mayEnd =
        _secondsInPhase >= Tuning.settleMinTime && _spentRocks.isEmpty;
    final isAllQuiet = mayEnd && _quietSeconds >= Tuning.settleQuietTime;
    final areVillagersSafe = _threatQuietSeconds >= Tuning.settleQuietTime;
    final bool hasWaitedLongEnough;
    if (_shotsUsed < _levelSpec!.maxShots) {
      // More rocks to come: this only decides when the slingshot is
      // handed back, so it does not wait for debris that is nowhere
      // near a villager.
      hasWaitedLongEnough =
          isAllQuiet ||
          (mayEnd && areVillagersSafe) ||
          _secondsInPhase >= Tuning.settleReloadMaxTime;
    } else {
      // The last rock: ending the wait with a villager standing is the
      // loss, so everything has to come to rest, and the cap does not
      // cut in while something could still reach a villager.
      hasWaitedLongEnough =
          isAllQuiet ||
          (_secondsInPhase >= Tuning.settleMaxTime && areVillagersSafe) ||
          _secondsInPhase >= Tuning.settleLastMaxTime;
    }
    return isNothingPending && hasWaitedLongEnough;
  }

  void _setPhase(SimPhase phase) {
    if (phase == _phase) return;
    final wasFlying = _phase == SimPhase.flying;
    _phase = phase;
    _secondsInPhase = 0;
    _quietSeconds = 0;
    // What is near the villagers is watched right through a shot, from the
    // flight into the settle.
    if (phase != SimPhase.settling) _threatQuietSeconds = 0;
    _secondsSinceSettleCheck = 0;
    if (phase == SimPhase.flying) {
      _setStandingVillagerFaces(VillagerFace.scared);
    } else if (wasFlying) {
      _setStandingVillagerFaces(VillagerFace.idle);
    }
    onPhaseChanged?.call(phase);
  }

  void _setStandingVillagerFaces(VillagerFace face) {
    for (final villager in _villagers) {
      if (!villager.isStanding || villager.face == face) continue;
      villager.face = face;
      villager.visual?.setFace(face);
    }
  }

  static bool _isOutOfBounds(vm.Vector3 position) =>
      position.y < Tuning.boundsYLow ||
      position.x.abs() > Tuning.boundsX ||
      position.z > Tuning.boundsZNear ||
      position.z < Tuning.boundsZFar;

  void _stepRocks(double dt) {
    final rock = _rock;
    if (rock != null && rock.flying) _stepFlyingRock(rock, dt);
    _clearAwaySpentRocks(dt);
  }

  /// Ends the flight when the rock is spent (see [Tuning.flightSlowSpeed])
  /// or has left the field.
  void _stepFlyingRock(SimRock rock, double dt) {
    rock._flightSeconds += dt;
    final velocity = rock.body.linearVelocity;
    var isSpent = rock._flightSeconds >= Tuning.flightMaxTime;
    if (rock.hasHit) {
      final isBrakeDueThisStep =
          rock._secondsSinceFirstHit < Tuning.rockBrakeDelay &&
          rock._secondsSinceFirstHit + dt >= Tuning.rockBrakeDelay;
      if (isBrakeDueThisStep) {
        rock.body.linearDamping = Tuning.rockBrakeLinearDamping;
        rock.body.angularDamping = Tuning.rockBrakeAngularDamping;
      }
      rock._secondsSinceFirstHit += dt;
      if (velocity.length2 < _flightSlowSpeedSquared) {
        rock._slowSeconds += dt;
      } else {
        rock._slowSeconds = 0;
      }
      if (rock._slowSeconds >= Tuning.flightSlowTime ||
          rock._secondsSinceFirstHit >= Tuning.flightAfterHitMax) {
        isSpent = true;
      }
    }
    if (!_rockAtUnheardGlass) rock._previousVelocity.setFrom(velocity);

    final hasLeftField = _isOutOfBounds(rock.position);
    if (!hasLeftField && !isSpent) return;
    rock.flying = false;
    if (hasLeftField) {
      _removeRock(rock);
    } else {
      rock._lingerSeconds = Tuning.rockLinger;
      _spentRocks.add(rock);
    }
    _rock = null;
    if (_phase == SimPhase.flying) _setPhase(SimPhase.settling);
  }

  void _clearAwaySpentRocks(double dt) {
    for (var i = _spentRocks.length - 1; i >= 0; i--) {
      final spent = _spentRocks[i];
      spent._lingerSeconds -= dt;
      if (_hasLingeredLongEnough(spent)) {
        _removeRock(spent);
        _spentRocks.removeAt(i);
      }
    }
  }

  /// A spent rock goes once its linger is up and it is nearly still (it
  /// never vanishes mid-bounce), or [Tuning.rockLingerMax] after that
  /// whatever it is doing.
  static bool _hasLingeredLongEnough(SimRock spent) =>
      spent._lingerSeconds <= 0 &&
      (spent._lingerSeconds < -Tuning.rockLingerMax ||
          spent.body.linearVelocity.length2 < _flightSlowSpeedSquared);

  /// Tells the rules what the flying rock hit in the step just solved,
  /// while that step's collision events are still on their way (see
  /// [_stepsThisTurn]).
  ///
  /// The rules below watch for velocities that jump. A pane the rock has
  /// just struck jumps, so they would shatter it now, and the engine drops
  /// the collision event of a collider that is gone: the rock would never
  /// be given its speed back and the hit would never count. A villager the
  /// rock struck would be put down to a jolt. So whatever those rules are
  /// about to act on hears of the rock first, here, with what the event
  /// would have said worked out from what the rock itself lost. This runs
  /// before anything else in the step, which is when the event comes in
  /// with one step to a frame, so both go the same way from here.
  ///
  /// Glass that did not jump is left for its event, which comes a step
  /// late; [_rockAtUnheardGlass] keeps the rock's incoming speed for it.
  /// So is TNT: a crate is still there when its event comes, and all it
  /// loses is that one step.
  void _hearRockEarly() {
    final rock = _rock;
    if (rock == null || !rock.flying || !_armed) return;
    // The momentum the step took out of the rock. Gravity's share of it is
    // 0.02 N*s, nothing next to a hit.
    final rockImpulse =
        _rockMass * rock.body.linearVelocity.distanceTo(rock._previousVelocity);
    final rockPosition = rock.position;
    final isGlassOwedItsEvent = _hearStruckGlassEarly(
      rock,
      rockImpulse,
      rockPosition,
    );
    _hearStruckVillagersEarly(rock, rockImpulse, rockPosition);
    _rockAtUnheardGlass = isGlassOwedItsEvent;
  }

  /// Breaks, now, the panes the rock made jump. Returns true when the rock
  /// also hit a pane hard enough to break it without making it jump: that
  /// one has to wait for its collision event.
  bool _hearStruckGlassEarly(
    SimRock rock,
    double rockImpulse,
    vm.Vector3 rockPosition,
  ) {
    var isGlassOwedItsEvent = false;
    for (var i = 0; i < _glassAndTntBlocks.length; i++) {
      final block = _glassAndTntBlocks[i];
      if (!block.alive || block.material != BlockMaterial.glass) continue;
      if (block.body.isSleeping) continue;
      final velocityJump = block.body.linearVelocity.distanceTo(
        block._previousVelocity,
      );
      final didRockMakeItJump =
          velocityJump > Tuning.glassBreakJoltDv &&
          rockImpulse >= _struckShare * block.mass * velocityJump;
      if (!didRockMakeItJump && rockImpulse < Tuning.glassBreakImpulse) {
        continue;
      }
      final half = block.kind.halfExtents;
      if (!_isWithinReachOfBox(
        rockPosition,
        block.body,
        half.x,
        half.y,
        half.z,
        rockRadius,
      )) {
        continue;
      }
      if (didRockMakeItJump) {
        // The pane is gone before its own event comes (if not here, then
        // to the jolt rule below), so that event is dropped and nothing
        // counts twice.
        _handleHit(rock, block, rockImpulse, rockPosition);
      } else {
        isGlassOwedItsEvent = true;
      }
    }
    return isGlassOwedItsEvent;
  }

  /// Puts the villagers the rock made jump down to the rock, before the
  /// jolt rule can claim them.
  void _hearStruckVillagersEarly(
    SimRock rock,
    double rockImpulse,
    vm.Vector3 rockPosition,
  ) {
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding || villager.body.isSleeping) continue;
      final velocityJump = villager.body.linearVelocity.distanceTo(
        villager._previousVelocity,
      );
      // The capsule is its axis plus a radius all round: a box with no
      // width or depth, reached from a radius farther off.
      if (velocityJump > Tuning.joltKnockoutDv &&
          rockImpulse >= _struckShare * villager.mass * velocityJump &&
          _isWithinReachOfBox(
            rockPosition,
            villager.body,
            0,
            _villagerAxisHalfLength,
            0,
            villagerRadius + rockRadius,
          )) {
        _villagersHeardEarly.add(villager);
        _handleHit(rock, villager, rockImpulse, rockPosition);
      }
    }
  }

  /// Whether [point] is within [reach] (plus [_touchSlack]) of the box
  /// with the given half extents that rides on [body].
  static bool _isWithinReachOfBox(
    vm.Vector3 point,
    RigidBody body,
    double halfX,
    double halfY,
    double halfZ,
    double reach,
  ) {
    final (position, rotation) = body.readSimulationPose();
    final local = rotation.conjugated().rotate(point - position);
    // How far outside the box the point is along each of the box's axes.
    final outsideX = math.max(local.x.abs() - halfX, 0.0);
    final outsideY = math.max(local.y.abs() - halfY, 0.0);
    final outsideZ = math.max(local.z.abs() - halfZ, 0.0);
    final limit = reach + _touchSlack;
    return outsideX * outsideX + outsideY * outsideY + outsideZ * outsideZ <=
        limit * limit;
  }

  void _stepVillagers(double dt) {
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      switch (villager.state) {
        case VillagerState.gone:
          break;
        case VillagerState.knockedOut:
          villager._secondsUntilPoof -= dt;
          if (villager._secondsUntilPoof <= 0) _poof(villager);
        case VillagerState.standing:
          _stepStandingVillager(villager, dt);
      }
    }
  }

  /// Knocks [villager] out when one of the rules that need no collision
  /// has been broken: a jolt, leaving the field, lying over, a fall.
  void _stepStandingVillager(SimVillager villager, double dt) {
    final body = villager.body;
    final previousVelocity = villager._previousVelocity;
    if (body.isSleeping) {
      previousVelocity.setZero();
      return;
    }
    final velocity = body.linearVelocity;
    if (_armed) {
      final jumpSquared = _velocityJumpSquared(velocity, previousVelocity);
      if (jumpSquared > Tuning.joltKnockoutDv * Tuning.joltKnockoutDv) {
        previousVelocity.setFrom(velocity);
        _knockOut(villager, KnockoutCause.jolt);
        return;
      }
      final (position, rotation) = body.readSimulationPose();
      if (_isOutOfBounds(position)) {
        _knockOut(villager, KnockoutCause.outOfBounds);
        return;
      }
      if (_hasLainOverTooLong(villager, rotation, dt)) {
        _knockOut(villager, KnockoutCause.tipped);
        return;
      }
      if (_hasFallenAndStopped(villager, position, velocity, dt)) {
        _knockOut(villager, KnockoutCause.fall);
        return;
      }
    }
    previousVelocity.setFrom(velocity);
  }

  /// The square of how much a velocity changed from one step to the next.
  static double _velocityJumpSquared(vm.Vector3 velocity, vm.Vector3 previous) {
    final dx = velocity.x - previous.x;
    final dy = velocity.y - previous.y;
    final dz = velocity.z - previous.z;
    return dx * dx + dy * dy + dz * dz;
  }

  /// Keeps count of how long [villager] has been lying over; true once
  /// that is [Tuning.tippedKnockoutTime].
  static bool _hasLainOverTooLong(
    SimVillager villager,
    vm.Quaternion rotation,
    double dt,
  ) {
    // The Y component of the body's own up axis: 1 upright, 0 lying flat.
    final upAxisY = 1 - 2 * (rotation.x * rotation.x + rotation.z * rotation.z);
    if (upAxisY < Tuning.tippedKnockoutCos) {
      villager._tippedSeconds += dt;
      return villager._tippedSeconds >= Tuning.tippedKnockoutTime;
    }
    villager._tippedSeconds = 0;
    return false;
  }

  /// Keeps count of how long [villager] has sat, nearly still, well below
  /// where it started; true once that is [Tuning.dropKnockoutTime].
  static bool _hasFallenAndStopped(
    SimVillager villager,
    vm.Vector3 position,
    vm.Vector3 velocity,
    double dt,
  ) {
    if (villager.startY - position.y > Tuning.dropKnockoutHeight &&
        velocity.length2 <
            Tuning.dropKnockoutSpeed * Tuning.dropKnockoutSpeed) {
      villager._fallenSeconds += dt;
      return villager._fallenSeconds >= Tuning.dropKnockoutTime;
    }
    villager._fallenSeconds = 0;
    return false;
  }

  void _stepGlassAndTntBlocks(double dt) {
    for (var i = 0; i < _glassAndTntBlocks.length; i++) {
      final block = _glassAndTntBlocks[i];
      if (block.alive) _stepGlassOrTntBlock(block, dt);
    }
  }

  /// Burns a lit fuse down; otherwise shatters glass, or lights TNT, whose
  /// velocity has jumped (see [Tuning.glassBreakJoltDv]).
  void _stepGlassOrTntBlock(SimBlock block, double dt) {
    if (block._isFuseLit) {
      block._fuseSeconds -= dt;
      final hasBurntDown = block._fuseSeconds < 0;
      if (hasBurntDown) {
        _litFuseCount--;
        _detonate(block);
      }
      return;
    }
    final body = block.body;
    if (body.isSleeping) {
      block._previousVelocity.setZero();
      return;
    }
    final velocity = body.linearVelocity;
    if (_armed) {
      final jumpSquared = _velocityJumpSquared(
        velocity,
        block._previousVelocity,
      );
      if (block.material == BlockMaterial.glass) {
        if (jumpSquared > Tuning.glassBreakJoltDv * Tuning.glassBreakJoltDv) {
          _shatter(block);
          return;
        }
      } else if (jumpSquared >
          Tuning.tntTriggerJoltDv * Tuning.tntTriggerJoltDv) {
        _lightFuse(block, _shortestFuse);
      }
    }
    block._previousVelocity.setFrom(velocity);
  }

  /// Whether [body] is moving fast enough to count as not at rest.
  static bool _isMovingNoticeably(RigidBody body) =>
      body.linearVelocity.length2 > _restLinearSpeedSquared ||
      body.angularVelocity.length2 > _restAngularSpeedSquared;

  /// True while anything awake is still moving noticeably. Also sweeps out
  /// blocks that have left the field so they cannot keep the world awake.
  bool _isAnythingMoving() {
    var isMoving = false;
    for (var i = 0; i < _blocks.length; i++) {
      final block = _blocks[i];
      if (!block.alive || block.body.isSleeping) continue;
      if (!_isMovingNoticeably(block.body)) continue;
      if (_isOutOfBounds(block.position)) {
        _removeBlock(block);
        continue;
      }
      isMoving = true;
    }
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding || villager.body.isSleeping) continue;
      if (_isMovingNoticeably(villager.body)) isMoving = true;
    }
    return isMoving;
  }

  /// True while something that could still knock a villager out is on the
  /// move: a standing villager itself, or an awake block or rock within
  /// reach of one. Reach is level with the ground and grows with speed, so
  /// debris rolling toward a villager counts before it arrives and debris
  /// under a tower counts however low it is.
  bool _isThreatMoving() {
    if (_standingCount == 0) return false;
    if (_isStandingVillagerMoving()) return true;
    _noteWhereStandingVillagersAre();
    return _isMovingBlockInReachOfVillager() || _isRockInReachOfVillager();
  }

  bool _isStandingVillagerMoving() {
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding) continue;
      final body = villager.body;
      if (!body.isSleeping && _isMovingNoticeably(body)) return true;
    }
    return false;
  }

  void _noteWhereStandingVillagersAre() {
    _standingVillagerXz.clear();
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding) continue;
      final position = villager.position;
      _standingVillagerXz
        ..add(position.x)
        ..add(position.z);
    }
  }

  bool _isMovingBlockInReachOfVillager() {
    for (var i = 0; i < _blocks.length; i++) {
      final block = _blocks[i];
      if (!block.alive) continue;
      final body = block.body;
      if (body.isSleeping) continue;
      final speedSquared = body.linearVelocity.length2;
      final isMoving =
          speedSquared > _restLinearSpeedSquared ||
          body.angularVelocity.length2 > _restAngularSpeedSquared;
      if (isMoving &&
          _isInReachOfStandingVillager(block.position, speedSquared)) {
        return true;
      }
    }
    return false;
  }

  bool _isRockInReachOfVillager() {
    final rock = _rock;
    if (rock != null &&
        rock.flying &&
        _isInReachOfStandingVillager(
          rock.position,
          rock.body.linearVelocity.length2,
        )) {
      return true;
    }
    for (var i = 0; i < _spentRocks.length; i++) {
      final spent = _spentRocks[i];
      final speedSquared = spent.body.linearVelocity.length2;
      if (speedSquared > _restLinearSpeedSquared &&
          _isInReachOfStandingVillager(spent.position, speedSquared)) {
        return true;
      }
    }
    return false;
  }

  /// Whether something at [position] moving at the square root of
  /// [speedSquared] is close enough to a standing villager to be a threat
  /// (see [Tuning.threatReach]). Reads [_standingVillagerXz].
  bool _isInReachOfStandingVillager(vm.Vector3 position, double speedSquared) {
    final reach =
        Tuning.threatReach + math.sqrt(speedSquared) * Tuning.threatLookahead;
    final reachSquared = reach * reach;
    for (var i = 0; i < _standingVillagerXz.length; i += 2) {
      final dx = _standingVillagerXz[i] - position.x;
      final dz = _standingVillagerXz[i + 1] - position.z;
      if (dx * dx + dz * dz <= reachSquared) return true;
    }
    return false;
  }

  /// Whether something that could still knock a villager out is on the
  /// move right now (see the settle rules in [_hasShotSettled]).
  bool get threatMoving => _isThreatMoving();

  void _removeBlock(SimBlock block) {
    block.alive = false;
    _entitiesByNode.remove(block.node);
    block.node.detach();
  }

  void _finishShot() {
    _lastShotRestSeconds = _simulatedSeconds - _shotFiredAtSeconds;
    final level = _levelSpec!;
    if (_villagersRemaining == 0) {
      _declareWon();
    } else if (_shotsUsed >= level.maxShots) {
      _declareLost();
    } else {
      _setPhase(SimPhase.ready);
    }
  }

  // ------------------------------------------------------------ collisions

  /// The mass of whatever a collision event named; the ground and the
  /// cliffs (no entity) cannot be moved at all.
  double _massOf(Object? entity) => switch (entity) {
    SimBlock(:final mass) => mass,
    SimVillager(:final mass) => mass,
    SimRock() => _rockMass,
    _ => double.infinity,
  };

  void _onCollision(CollisionEvent event) {
    if (event is! CollisionBegan || _phase == SimPhase.idle) return;
    final entityA = _entitiesByNode[event.nodeA];
    final entityB = _entitiesByNode[event.nodeB];
    if (entityA == null && entityB == null) return;
    // Old news: the rules were told when it happened.
    if (entityA is SimRock && _villagersHeardEarly.remove(entityB)) return;
    if (entityB is SimRock && _villagersHeardEarly.remove(entityA)) return;
    final contacts = event.contacts;
    var totalImpulse = 0.0;
    for (var i = 0; i < contacts.length; i++) {
      totalImpulse += contacts[i].impulse.abs();
    }
    _handleHit(
      entityA,
      entityB,
      totalImpulse,
      contacts.isEmpty ? null : contacts[0].worldPosition,
    );
  }

  /// What a new contact between [a] and [b] does: damage, then the dust,
  /// the sound and the shake. [point] is where they touched, when known.
  void _handleHit(Object? a, Object? b, double impulse, vm.Vector3? point) {
    final SimRock? rock = a is SimRock ? a : (b is SimRock ? b : null);
    if (rock != null && rock.flying) rock.hasHit = true;

    if (_armed) {
      _applyDamage(a, b, impulse, point?.y);
      _applyDamage(b, a, impulse, point?.y);
    }
    _playImpactFeedback(a, b, rock, impulse, point);
  }

  // What a hit has to amount to before it is seen, heard and felt. Impulses
  // are in N*s, speeds in m/s.

  /// Lighter contacts than this get no feedback at all.
  static const double _minFeedbackImpulse = 0.12;

  /// Nor do slower ones than this; and no hit counts as faster than
  /// [_maxFeedbackSpeed], however light the thing that was hit.
  static const double _minFeedbackSpeed = 1.0;
  static const double _maxFeedbackSpeed = 40.0;

  /// A hit is heard from [_minSoundSpeed] up, at full volume from
  /// [_fullVolumeSpeed] and never quieter than [_minSoundVolume].
  static const double _minSoundSpeed = 1.5;
  static const double _fullVolumeSpeed = 14;
  static const double _minSoundVolume = 0.08;

  /// Each impact sound is played at a random rate from [_minSoundPitch] to
  /// [_minSoundPitch] + [_soundPitchSpread].
  static const double _minSoundPitch = 0.9;
  static const double _soundPitchSpread = 0.2;

  /// Glass that does not break has no sound of its own: it borrows the
  /// stone one, quieter and higher.
  static const double _glassSoundVolumeFactor = 0.6;
  static const double _glassSoundPitchFactor = 1.5;

  /// The camera shakes when the rock lands a hit faster than
  /// [_minRockShakeSpeed], or anything else trades more impulse than
  /// [_minShakeImpulse]. The strength is the impulse over
  /// [_fullShakeImpulse], kept between the two limits.
  static const double _minRockShakeSpeed = 4;
  static const double _minShakeImpulse = 1.5;
  static const double _fullShakeImpulse = 5;
  static const double _minShakeStrength = 0.12;
  static const double _maxShakeStrength = 0.8;

  /// The dust, the sound and the camera shake of a hit, for hits that are
  /// hard enough. They change nothing in the game.
  void _playImpactFeedback(
    Object? a,
    Object? b,
    SimRock? rock,
    double impulse,
    vm.Vector3? point,
  ) {
    if (impulse < _minFeedbackImpulse || point == null) return;
    final closingSpeed = math.min(
      impulse / _reducedMass(a, b),
      _maxFeedbackSpeed,
    );
    if (closingSpeed < _minFeedbackSpeed) return;
    if (_simulatedSeconds - _effectWindowStart > _effectWindowSeconds) {
      _effectWindowStart = _simulatedSeconds;
      _effectsInWindow = 0;
      _soundsInWindow = 0;
    }
    // What got hit: the block if there is one (the one that is not the rock).
    final SimBlock? struckBlock = a is SimBlock
        ? a
        : (b is SimBlock ? b : null);
    final material = struckBlock?.material;
    // A villager bumping the ground or another villager raises no dust and
    // makes no sound.
    final involvesOnlyVillagers =
        struckBlock == null &&
        rock == null &&
        (a is SimVillager || b is SimVillager);
    if (_effectsInWindow < _maxEffectsPerWindow && !involvesOnlyVillagers) {
      _effectsInWindow++;
      visuals?.impact(point, closingSpeed, material);
    }
    if (_soundsInWindow < _maxSoundsPerWindow &&
        !involvesOnlyVillagers &&
        closingSpeed >= _minSoundSpeed) {
      _soundsInWindow++;
      _playImpactSound(material, closingSpeed, point);
    }
    final isWorthAShake = rock != null
        ? closingSpeed > _minRockShakeSpeed
        : impulse > _minShakeImpulse;
    if (_armed && isWorthAShake) {
      onShake?.call(
        (impulse / _fullShakeImpulse).clamp(
          _minShakeStrength,
          _maxShakeStrength,
        ),
      );
    }
  }

  /// The mass that turns the impulse of a contact into the speed the two
  /// closed at: their reduced mass, or, against the ground or a cliff, the
  /// mass of the one that can move.
  double _reducedMass(Object? a, Object? b) {
    final massA = _massOf(a);
    final massB = _massOf(b);
    if (massA.isInfinite) return massB;
    if (massB.isInfinite) return massA;
    return massA * massB / (massA + massB);
  }

  /// [material] is what got hit, or null for the ground.
  void _playImpactSound(
    BlockMaterial? material,
    double closingSpeed,
    vm.Vector3 point,
  ) {
    final volume = (closingSpeed / _fullVolumeSpeed).clamp(
      _minSoundVolume,
      1.0,
    );
    final pitch = _minSoundPitch + _random.nextDouble() * _soundPitchSpread;
    switch (material) {
      case BlockMaterial.wood:
      case BlockMaterial.tnt:
        audio.play(
          Sfx.impactWood,
          volume: volume,
          pitch: pitch,
          position: point,
        );
      case BlockMaterial.stone:
        audio.play(
          Sfx.impactStone,
          volume: volume,
          pitch: pitch,
          position: point,
        );
      case BlockMaterial.glass:
        audio.play(
          Sfx.impactStone,
          volume: volume * _glassSoundVolumeFactor,
          pitch: pitch * _glassSoundPitchFactor,
          position: point,
        );
      case null:
        audio.play(
          Sfx.impactGround,
          volume: volume,
          pitch: pitch,
          position: point,
        );
    }
  }

  /// What a contact that traded [impulse] with [other] does to [victim].
  /// [contactY] is the height of the point where they touched, when known.
  void _applyDamage(
    Object? victim,
    Object? other,
    double impulse,
    double? contactY,
  ) {
    if (victim is SimVillager) {
      _applyDamageToVillager(victim, other, impulse, contactY);
    } else if (victim is SimBlock) {
      _applyDamageToBlock(victim, other, impulse);
    }
  }

  void _applyDamageToVillager(
    SimVillager villager,
    Object? other,
    double impulse,
    double? contactY,
  ) {
    if (!villager.isStanding) return;
    final velocityChange = impulse / villager.mass;
    if (other is SimRock) {
      if (velocityChange >= Tuning.rockTouchKnockoutDv) {
        _knockOut(villager, KnockoutCause.rock);
      }
    } else if (velocityChange >= Tuning.impactKnockoutDv) {
      _knockOut(villager, KnockoutCause.impact);
    } else if (other is SimBlock &&
        velocityChange >= Tuning.crushKnockoutDv &&
        contactY != null &&
        contactY > villager.position.y + Tuning.crushContactHeight) {
      _knockOut(villager, KnockoutCause.crushed);
    }
  }

  void _applyDamageToBlock(SimBlock block, Object? other, double impulse) {
    if (!block.alive) return;
    if (block.material == BlockMaterial.glass) {
      if (impulse >= Tuning.glassBreakImpulse) {
        _shatter(block);
        if (other is SimRock && other.flying) {
          // Smash through: give the rock back most of what it had.
          other.body.linearVelocity =
              other._previousVelocity * Tuning.rockThroughGlassKeep;
        }
      }
    } else if (block.material == BlockMaterial.tnt) {
      if (impulse >= Tuning.tntTriggerImpulse) {
        _lightFuse(block, _shortestFuse);
      }
    }
  }

  // ------------------------------------------------------------- outcomes

  void _knockOut(SimVillager villager, KnockoutCause cause) {
    if (!villager.isStanding) return;
    villager
      ..state = VillagerState.knockedOut
      ..cause = cause
      ..face = VillagerFace.knockedOut
      .._secondsUntilPoof = Tuning.knockoutBeat;
    villager.visual?.setFace(VillagerFace.knockedOut);
    _standingCount--;
    _villagersAwaitingPoof++;
    _knockouts.add(
      Knockout(
        villagerIndex: villager.index,
        kind: villager.spec.kind,
        cause: cause,
        time: _simulatedSeconds,
        shot: _shotsUsed,
      ),
    );
    _hopAndSpin(villager);
    final position = villager.position;
    audio.play(Sfx.villagerOuch, position: position);
    if (_standingCount == 0) onLastVillagerDown?.call(position);
  }

  /// A little hop and a spin: the comedic beat before the poof.
  void _hopAndSpin(SimVillager villager) {
    // Less than a standing villager has, so the spin lasts.
    const tumblingAngularDamping = 0.3;
    // The spin is random, up to half of these either way: about the two
    // level axes (heels over head) and about the upright one.
    const tumbleImpulseSpread = 0.08;
    const twistImpulseSpread = 0.05;
    final body = villager.body;
    body.angularDamping = tumblingAngularDamping;
    body.wakeUp();
    body.applyImpulse(
      vm.Vector3(0, villager.mass * Tuning.knockoutHopSpeed, 0),
    );
    body.applyAngularImpulse(
      vm.Vector3(
        (_random.nextDouble() - 0.5) * tumbleImpulseSpread,
        (_random.nextDouble() - 0.5) * twistImpulseSpread,
        (_random.nextDouble() - 0.5) * tumbleImpulseSpread,
      ),
    );
  }

  /// A knocked-out villager's beat is over: it vanishes and scores.
  void _poof(SimVillager villager) {
    final position = villager.position;
    villager.state = VillagerState.gone;
    _entitiesByNode.remove(villager.node);
    villager.node.detach();
    _villagersAwaitingPoof--;
    _villagersRemaining--;
    _score += Scoring.villagerKnockedOut;
    visuals?.villagerPoof(position);
    audio.play(Sfx.poof, position: position);
    onEvent?.call(
      VillagerKnockedOut(
        kind: villager.spec.kind,
        points: Scoring.villagerKnockedOut,
        remaining: _villagersRemaining,
        screenPosition: projectToScreen?.call(position),
      ),
    );
    onChanged?.call();
    if (_villagersRemaining == 0 && !_isOver) {
      if (_phase == SimPhase.flying || _phase == SimPhase.settling) {
        _lastShotRestSeconds = _simulatedSeconds - _shotFiredAtSeconds;
      }
      _declareWon();
    }
  }

  void _shatter(SimBlock block) {
    if (!block.alive) return;
    final transform = vm.Matrix4.compose(
      block.position,
      block.body.readSimulationPose().$2,
      _unitScale,
    );
    block.destroyed = true;
    _removeBlock(block);
    final position = transform.getTranslation();
    visuals?.blockShattered(block.kind, transform);
    audio.play(Sfx.glassBreak, position: position);
    // The rubble keeps falling after the result is in, but the tally is
    // final: nothing scores and nothing is announced any more.
    if (_isOver) return;
    _glassBroken++;
    _score += Scoring.glassBroken;
    onEvent?.call(
      BlockDestroyed(
        material: BlockMaterial.glass,
        points: Scoring.glassBroken,
        screenPosition: projectToScreen?.call(position),
      ),
    );
    onChanged?.call();
  }

  /// A fuse of no length: the crate goes off in the next fixed step.
  static const double _shortestFuse = 0;

  /// Sets a TNT crate to go off in [seconds]. A fuse already burning is
  /// left as it is.
  void _lightFuse(SimBlock block, double seconds) {
    if (!block.alive || block._isFuseLit) return;
    block._fuseSeconds = seconds;
    _litFuseCount++;
  }

  /// Glass this deep inside a blast shatters: the falloff is 1 at the
  /// center of the blast and 0 at its edge.
  static const double _glassShatterFalloff = 0.25;

  void _detonate(SimBlock crate) {
    if (!crate.alive) return;
    final center = crate.position;
    crate.destroyed = true;
    _removeBlock(crate);
    // The tally is final once the result is in (see [_shatter]).
    final doesScore = !_isOver;
    if (doesScore) {
      _tntDetonated++;
      _score += Scoring.tntDetonated;
    }

    _blastBlocks(center);
    _blastVillagers(center);
    _blastRocks(center);

    visuals?.explosion(center, Tuning.tntRadius);
    audio.play(Sfx.explosion, position: center);
    onShake?.call(1.0);
    if (!doesScore) return;
    onEvent?.call(
      BlockDestroyed(
        material: BlockMaterial.tnt,
        points: Scoring.tntDetonated,
        screenPosition: projectToScreen?.call(center),
      ),
    );
    onChanged?.call();
  }

  /// Throws the blocks near [center] outward, lights the fuses of other
  /// crates in range and shatters the glass that is close.
  void _blastBlocks(vm.Vector3 center) {
    for (final block in _blocks) {
      if (!block.alive) continue;
      final falloff = _pushAwayFromBlast(
        block.body,
        block.position,
        center,
        block.mass,
      );
      if (falloff <= 0) continue;
      if (block.material == BlockMaterial.tnt) {
        _lightFuse(block, Tuning.tntChainFuse);
      } else if (block.material == BlockMaterial.glass &&
          falloff > _glassShatterFalloff) {
        _shatter(block);
      }
    }
  }

  /// Throws the villagers near [center] outward and knocks out the
  /// standing ones within [Tuning.tntKnockoutRadius].
  void _blastVillagers(vm.Vector3 center) {
    for (final villager in _villagers) {
      if (villager.state == VillagerState.gone) continue;
      final position = villager.position;
      _pushAwayFromBlast(villager.body, position, center, villager.mass);
      if (villager.isStanding &&
          _armed &&
          position.distanceTo(center) <= Tuning.tntKnockoutRadius) {
        // The blast would trip the jolt rule anyway; name the real cause.
        villager._previousVelocity.setFrom(villager.body.linearVelocity);
        _knockOut(villager, KnockoutCause.explosion);
      }
    }
  }

  void _blastRocks(vm.Vector3 center) {
    final rock = _rock;
    if (rock != null && !rock.loaded) {
      _pushAwayFromBlast(rock.body, rock.position, center, _rockMass);
    }
    for (final spent in _spentRocks) {
      _pushAwayFromBlast(spent.body, spent.position, center, _rockMass);
    }
  }

  /// Pushes [body] away from a blast at [center]. Returns the falloff: 1
  /// at the center, 0 when out of range.
  double _pushAwayFromBlast(
    RigidBody body,
    vm.Vector3 position,
    vm.Vector3 center,
    double mass,
  ) {
    final direction = position - center;
    final distance = direction.length;
    if (distance >= Tuning.tntRadius) return 0;
    final falloff = 1 - distance / Tuning.tntRadius;
    final isAtCenter = distance < 1e-3;
    if (isAtCenter) {
      // Dead center there is no direction away: straight up.
      direction.setValues(0, 1, 0);
    } else {
      direction.scale(1 / distance);
    }
    // Lift it a little so things fly up and out rather than skid.
    direction.y += 0.45;
    direction.normalize();
    final velocityChange = math.min(
      Tuning.tntImpulse * falloff / mass,
      Tuning.tntMaxDv * falloff,
    );
    body.wakeUp();
    body.applyImpulse(direction * (velocityChange * mass));
    return falloff;
  }

  /// Whether the level has been decided.
  bool get _isOver => _phase == SimPhase.won || _phase == SimPhase.lost;

  void _declareWon() {
    unloadRock();
    _result = _buildResult(cleared: true);
    _setPhase(SimPhase.won);
    final level = _levelSpec!;
    visuals?.celebrate(level.focus);
    // The win and fail stings belong to the results screen (lib/ui), which
    // times them with the stars.
    onChanged?.call();
  }

  void _declareLost() {
    unloadRock();
    // The survivors are safe now: nothing that still topples can knock one
    // out behind the result's back.
    _armed = false;
    _result = _buildResult(cleared: false);
    _setPhase(SimPhase.lost);
    onChanged?.call();
  }

  LevelResult _buildResult({required bool cleared}) {
    final level = _levelSpec!;
    final villagersDown = _villagers.length - _villagersRemaining;
    final lines = <ScoreLine>[
      if (villagersDown > 0)
        ScoreLine(
          'Villagers x$villagersDown',
          villagersDown * Scoring.villagerKnockedOut,
        ),
      if (_glassBroken > 0)
        ScoreLine('Glass x$_glassBroken', _glassBroken * Scoring.glassBroken),
      if (_tntDetonated > 0)
        ScoreLine('TNT x$_tntDetonated', _tntDetonated * Scoring.tntDetonated),
    ];
    var total = _score;
    if (cleared) {
      final unusedShots = (level.maxShots - _shotsUsed).clamp(
        0,
        level.maxShots,
      );
      lines.add(const ScoreLine('Level clear', Scoring.levelClear));
      if (unusedShots > 0) {
        lines.add(
          ScoreLine(
            'Rocks saved x$unusedShots',
            unusedShots * Scoring.unusedShot,
          ),
        );
      }
      if (_shotsUsed == 1) {
        lines.add(const ScoreLine('First rock bonus', Scoring.holeInOne));
      }
      total += Scoring.clearBonus(level, shotsUsed: _shotsUsed);
    }
    return LevelResult(
      levelIndex: _levelIndex,
      cleared: cleared,
      shotsUsed: _shotsUsed,
      shotsAllowed: level.maxShots,
      villagersDown: villagersDown,
      villagersTotal: _villagers.length,
      score: total,
      stars: Scoring.stars(level, shotsUsed: _shotsUsed, cleared: cleared),
      breakdown: lines,
    );
  }

  void dispose() {
    _collisionSubscription?.cancel();
    _collisionSubscription = null;
    clearLevel();
    final ground = _groundNode;
    if (ground != null) root.remove(ground);
    _groundNode = null;
  }
}
