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

enum KoCause {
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
    required this.villager,
    required this.kind,
    required this.cause,
    required this.time,
    required this.shot,
  });

  /// Index into [LevelSpec.villagers].
  final int villager;
  final VillagerKind kind;
  final KoCause cause;

  /// Simulated seconds since the level was loaded.
  final double time;

  /// 1 for the first rock; 0 if it happened before any rock was fired
  /// (which the rules do not allow, so 0 means a bug).
  final int shot;

  @override
  String toString() =>
      'villager $villager (${kind.name}) by ${cause.name} '
      'at ${time.toStringAsFixed(2)}s, shot $shot';
}

enum VillagerState { standing, knockedOut, gone }

class SimVillager {
  SimVillager._(
    this.index,
    this.spec,
    this.node,
    this.body,
    this.visual,
    this.mass,
  ) : startY = spec.position.y;

  final int index;
  final VillagerSpec spec;
  final Node node;
  final RigidBody body;
  final VillagerVisual? visual;
  final double mass;
  final double startY;

  VillagerState state = VillagerState.standing;
  VillagerFace face = VillagerFace.idle;
  KoCause? cause;

  final vm.Vector3 _prevVelocity = vm.Vector3.zero();
  double _koTimer = 0;
  double _tippedTime = 0;
  double _lowTime = 0;

  bool get isStanding => state == VillagerState.standing;

  /// World position straight from the solver.
  vm.Vector3 get position => body.readSimulationPose().$1;
}

class SimBlock {
  SimBlock._(this.index, this.spec, this.node, this.body, this.mass);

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

  final vm.Vector3 _prevVelocity = vm.Vector3.zero();
  final vm.Vector3 _shotStart = vm.Vector3.zero();
  double _fuse = -1;

  vm.Vector3 get position => body.readSimulationPose().$1;
}

class SimRock {
  SimRock._(this.node, this.body, this.variant);

  final Node node;
  final RigidBody body;
  final int variant;

  /// Sitting in the pouch (kinematic).
  bool loaded = true;
  bool flying = false;
  bool hasHit = false;

  final vm.Vector3 _prevVelocity = vm.Vector3.zero();
  double _age = 0;
  double _sinceHit = 0;
  double _slowTime = 0;
  double _linger = 0;

  vm.Vector3 get position => body.readSimulationPose().$1;
}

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
    _collisions = physics.collisions.listen(_onCollision);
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
  /// yet; [SimPhase.won] follows about [Tuning.koBeat] later).
  void Function(vm.Vector3 position)? onLastVillagerDown;

  /// Maps a world point to view coordinates for [GameEvent.screenPosition].
  Offset? Function(vm.Vector3 world)? projectToScreen;

  StreamSubscription<CollisionEvent>? _collisions;
  final Map<Node, Object> _entities = Map<Node, Object>.identity();
  final Map<BlockKind, Shape> _blockShapes = {};
  static const CapsuleShape _villagerShape = CapsuleShape(
    radius: villagerRadius,
    halfHeight: villagerHeight / 2 - villagerRadius,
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
      4 /
      3 *
      math.pi *
      rockRadius *
      rockRadius *
      rockRadius *
      Tuning.rock.density;

  Node? _ground;
  Node? _levelNode;
  LevelSpec? _spec;
  int _levelIndex = 0;
  math.Random _random = math.Random(1);

  final List<SimBlock> _blocks = [];
  final List<SimBlock> _watched = [];
  final List<SimVillager> _villagers = [];
  final List<SimRock> _spentRocks = [];
  final List<Knockout> _knockouts = [];
  SimRock? _rock;

  SimPhase _phase = SimPhase.idle;
  double _time = 0;
  double _phaseTime = 0;
  double _checkTimer = 0;
  double _quietTime = 0;
  double _threatQuietTime = 0;

  /// Where the standing villagers are (x, z pairs), for [_threatMoving].
  final List<double> _standingXz = [];
  bool _armed = false;
  int _shotsUsed = 0;
  int _score = 0;
  int _standing = 0;
  int _remaining = 0;
  int _pendingKo = 0;
  int _pendingFuses = 0;
  int _glassBroken = 0;
  int _tntDetonated = 0;
  int _rocksMade = 0;
  double _lastShotRestTime = 0;
  double _shotStartTime = 0;
  LevelResult? _result;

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
  final List<SimVillager> _heardEarly = [];

  /// True while the flying rock has struck glass hard enough to break it
  /// and the rules have not heard yet. Its [SimRock._prevVelocity] is left
  /// alone meanwhile, so that the event, when it comes, still finds the
  /// speed the rock came in with and not the speed it was left with.
  bool _rockAtUnheardGlass = false;

  /// How far apart the rock and something it has just struck can be one
  /// step later: they bounce apart at no more than a tenth of the closing
  /// speed (the restitution), 2.5 cm a step at full pull. Twice that.
  static const double _touchSlack = 0.05;

  /// The share of the momentum a body picked up in one step that must have
  /// come out of the rock for the rock to count as what struck it. Alone it
  /// would be all of it; half leaves room for whatever else was pushing.
  static const double _struckShare = 0.5;

  // ------------------------------------------------------------ read side

  SimPhase get phase => _phase;
  LevelSpec? get level => _spec;
  int get levelIndex => _levelIndex;

  /// Simulated seconds since the level was loaded.
  double get time => _time;
  double get phaseTime => _phaseTime;
  int get shotsUsed => _shotsUsed;

  /// Running score, before the clear bonus.
  int get score => _score;

  /// Villagers that have not been knocked out.
  int get standingCount => _standing;

  /// Villagers that have not gone poof yet (what the HUD counts).
  int get villagersRemaining => _remaining;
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
  double get lastShotRestTime => _lastShotRestTime;

  // --------------------------------------------------------------- levels

  void _buildGround() {
    final ground = Node(name: 'ground_collider');
    ground.addComponent(
      Collider(
        shape: BoxShape(halfExtents: vm.Vector3(80, 0.5, 80)),
        material: Tuning.ground,
        localPose: vm.Matrix4.translation(vm.Vector3(0, -0.5, -15)),
      ),
    );
    root.add(ground);
    _ground = ground;
  }

  /// Removes the current level and everything fired at it.
  void clearLevel() {
    final levelNode = _levelNode;
    if (levelNode != null) root.remove(levelNode);
    _levelNode = null;
    _entities.clear();
    _blocks.clear();
    _watched.clear();
    _villagers.clear();
    _spentRocks.clear();
    _knockouts.clear();
    _rock = null;
    _spec = null;
    _armed = false;
    _shotsUsed = 0;
    _score = 0;
    _standing = 0;
    _remaining = 0;
    _pendingKo = 0;
    _pendingFuses = 0;
    _glassBroken = 0;
    _tntDetonated = 0;
    _rocksMade = 0;
    _time = 0;
    _lastShotRestTime = 0;
    _result = null;
    _effectWindowStart = 0;
    _effectsInWindow = 0;
    _soundsInWindow = 0;
    _heardEarly.clear();
    _rockAtUnheardGlass = false;
    _setPhase(SimPhase.idle);
  }

  /// Builds [spec] from scratch. The level then settles ([SimPhase
  /// .settlingIn]) and becomes [SimPhase.ready].
  void loadLevel(LevelSpec spec, {int index = 0}) {
    clearLevel();
    _spec = spec;
    _levelIndex = index;
    _random = math.Random(7 + index);
    final levelNode = Node(name: 'level_${spec.id}');
    root.add(levelNode);
    _levelNode = levelNode;

    for (final static in spec.statics) {
      levelNode.add(_buildStatic(static));
    }
    for (var i = 0; i < spec.blocks.length; i++) {
      final block = _buildBlock(i, spec.blocks[i]);
      _blocks.add(block);
      if (block.material == BlockMaterial.glass ||
          block.material == BlockMaterial.tnt) {
        _watched.add(block);
      }
      _entities[block.node] = block;
      levelNode.add(block.node);
    }
    for (var i = 0; i < spec.villagers.length; i++) {
      final villager = _buildVillager(i, spec.villagers[i]);
      _villagers.add(villager);
      _entities[villager.node] = villager;
      levelNode.add(villager.node);
    }
    _standing = _villagers.length;
    _remaining = _villagers.length;
    _setPhase(SimPhase.settlingIn);
    onChanged?.call();
  }

  static final vm.Vector3 _one = vm.Vector3(1, 1, 1);
  static final vm.Vector3 _up = vm.Vector3(0, 1, 0);

  Node _buildStatic(StaticSpec spec) {
    final node = visuals?.createStatic(spec.kind) ?? Node(name: spec.kind.name);
    node.localTransform = vm.Matrix4.compose(
      spec.position,
      vm.Quaternion.axisAngle(_up, spec.yawDegrees * math.pi / 180),
      _one,
    );
    switch (spec.kind) {
      case StaticKind.platformCliff:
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

  Shape _shapeFor(BlockKind kind) =>
      _blockShapes[kind] ??= switch (kind.shape) {
        BlockShape.box => BoxShape(halfExtents: kind.halfExtents),
        BlockShape.roofPrism => _roofHull(kind),
      };

  static Shape _roofHull(BlockKind kind) {
    final x = kind.width / 2;
    final y = kind.height / 2;
    final z = kind.depth / 2;
    return ConvexHullShape(
      points: Float32List.fromList([
        -x, -y, -z, x, -y, -z, 0, y, -z, //
        -x, -y, z, x, -y, z, 0, y, z,
      ]),
    );
  }

  static double _volumeOf(BlockKind kind) {
    final box = kind.width * kind.height * kind.depth;
    return kind.shape == BlockShape.roofPrism ? box / 2 : box;
  }

  SimBlock _buildBlock(int index, BlockSpec spec) {
    final kind = spec.kind;
    final node = visuals?.createBlock(kind) ?? Node(name: 'block_$index');
    node.localTransform = vm.Matrix4.compose(
      spec.position,
      spec.rotation,
      _one,
    );
    final material = Tuning.blockMaterial(kind.material);
    final body = RigidBody(
      linearDamping: Tuning.blockLinearDamping,
      angularDamping: Tuning.blockAngularDamping,
    );
    node.addComponent(body);
    node.addComponent(Collider(shape: _shapeFor(kind), material: material));
    return SimBlock._(
      index,
      spec,
      node,
      body,
      _volumeOf(kind) * material.density,
    );
  }

  SimVillager _buildVillager(int index, VillagerSpec spec) {
    final visual = visuals?.createVillager(spec.kind);
    final node = visual?.node ?? Node(name: 'villager_$index');
    node.localTransform = vm.Matrix4.compose(
      spec.position,
      vm.Quaternion.axisAngle(_up, spec.yawDegrees * math.pi / 180),
      _one,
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
    const r = villagerRadius;
    final shellVolume =
        math.pi * r * r * (villagerHeight - 2 * r) +
        4 / 3 * math.pi * r * r * r;
    const footVolume =
        8 *
        Tuning.villagerFootHalfWidth *
        Tuning.villagerFootHalfHeight *
        Tuning.villagerFootHalfWidth;
    final mass =
        shellVolume * Tuning.villagerShell.density +
        footVolume * Tuning.villagerFoot.density;
    visual?.setFace(VillagerFace.idle);
    return SimVillager._(index, spec, node, body, visual, mass);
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
    _entities[node] = rock;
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
    _entities.remove(rock.node);
    rock.node.detach();
  }

  /// Fires a rock from [position] with [velocity]. Uses the rock in the
  /// pouch when there is one. Returns false (and does nothing) unless the
  /// sim is [SimPhase.ready].
  bool fire(vm.Vector3 position, vm.Vector3 velocity, {double power = 1}) {
    final spec = _spec;
    if (spec == null || _phase != SimPhase.ready) return false;
    if (_shotsUsed >= spec.maxShots) return false;

    var rock = _rock;
    if (rock != null && rock.loaded) {
      final handle = rock.body.handle;
      if (handle != null) {
        physics.simulation.setBodyPose(
          handle,
          position,
          vm.Quaternion.identity(),
        );
      }
      rock.body.type = BodyType.dynamic_;
      rock.body.linearVelocity = velocity;
    } else {
      rock = _makeRock(position, BodyType.dynamic_, velocity);
      _rock = rock;
    }
    rock.body.angularVelocity = vm.Vector3(
      -6 + _random.nextDouble() * 2,
      _random.nextDouble() * 2 - 1,
      _random.nextDouble() * 2 - 1,
    );
    rock
      ..loaded = false
      ..flying = true
      ..hasHit = false
      .._age = 0
      .._sinceHit = 0
      .._slowTime = 0;
    rock._prevVelocity.setFrom(velocity);

    for (final block in _blocks) {
      if (block.alive) block._shotStart.setFrom(block.position);
    }
    for (final villager in _villagers) {
      villager._prevVelocity.setFrom(villager.body.linearVelocity);
    }
    for (final block in _watched) {
      if (block.alive) block._prevVelocity.setFrom(block.body.linearVelocity);
    }

    _armed = true;
    _shotsUsed++;
    _shotStartTime = _time;
    _setPhase(SimPhase.flying);
    onEvent?.call(ShotFired(shotNumber: _shotsUsed, power: power));
    if (_standing > 0) {
      audio.play(Sfx.villagerScared, volume: 0.7, position: spec.focus);
    }
    onChanged?.call();
    return true;
  }

  /// Makes villagers, glass and TNT vulnerable without firing a rock. The
  /// stability check uses it to prove that a level standing on its own
  /// hurts nobody; the game itself arms on the first shot.
  void arm() => _armed = true;

  /// Blocks that have moved more than [distance] since the last rock was
  /// fired (destroyed ones are not counted).
  int countDisplacedBlocks({double distance = 0.25}) {
    var count = 0;
    final limit = distance * distance;
    for (final block in _blocks) {
      if (!block.alive) {
        if (!block.destroyed) count++;
        continue;
      }
      if (block.position.distanceToSquared(block._shotStart) > limit) count++;
    }
    return count;
  }

  // ------------------------------------------------------------ fixed step

  /// Runs the rules for one fixed step. Call it before each solver step
  /// (the live game does it from a component's fixedUpdate, the headless
  /// runner calls it directly).
  void fixedStep(double dt) {
    if (_phase == SimPhase.idle) return;
    if (_stepsThisTurn++ == 0) {
      // Microtasks run before the event loop turns, and so do the
      // deliveries of the collision events of every step of this turn: by
      // the next first step the rules have heard it all.
      scheduleMicrotask(() => _stepsThisTurn = 0);
      _heardEarly.clear();
      _rockAtUnheardGlass = false;
    } else {
      _hearRockEarly();
    }
    _time += dt;
    _phaseTime += dt;

    _stepRocks(dt);
    _stepVillagers(dt);
    _stepWatchedBlocks(dt);

    _checkTimer += dt;
    final check = _checkTimer >= Tuning.settleCheckInterval;
    if (check) {
      _checkTimer = 0;
      if (_anythingMoving()) {
        _quietTime = 0;
      } else {
        _quietTime += Tuning.settleCheckInterval;
      }
      if (_threatMoving()) {
        _threatQuietTime = 0;
      } else {
        _threatQuietTime += Tuning.settleCheckInterval;
      }
    }

    switch (_phase) {
      case SimPhase.settlingIn:
        if ((_phaseTime >= Tuning.settleInMinTime &&
                _quietTime >= Tuning.settleQuietTime) ||
            _phaseTime >= Tuning.settleInMaxTime) {
          _setPhase(SimPhase.ready);
        }
      case SimPhase.settling:
        final idle = _pendingKo == 0 && _pendingFuses == 0;
        final settled =
            _phaseTime >= Tuning.settleMinTime && _spentRocks.isEmpty;
        final quiet = settled && _quietTime >= Tuning.settleQuietTime;
        final safe = _threatQuietTime >= Tuning.settleQuietTime;
        final bool done;
        if (_shotsUsed < _spec!.maxShots) {
          // More rocks to come: this only decides when the slingshot is
          // handed back, so it does not wait for debris that is nowhere
          // near a villager.
          done =
              quiet ||
              (settled && safe) ||
              _phaseTime >= Tuning.settleReloadMaxTime;
        } else {
          // The last rock: ending the wait with a villager standing is the
          // loss, so everything has to come to rest, and the cap does not
          // cut in while something could still reach a villager.
          done =
              quiet ||
              (_phaseTime >= Tuning.settleMaxTime && safe) ||
              _phaseTime >= Tuning.settleLastMaxTime;
        }
        if (idle && done) {
          _finishShot();
        }
      case SimPhase.idle:
      case SimPhase.ready:
      case SimPhase.flying:
      case SimPhase.won:
      case SimPhase.lost:
        break;
    }
  }

  void _setPhase(SimPhase phase) {
    if (phase == _phase) return;
    final wasFlying = _phase == SimPhase.flying;
    _phase = phase;
    _phaseTime = 0;
    _quietTime = 0;
    // What is near the villagers is watched right through a shot, from the
    // flight into the settle.
    if (phase != SimPhase.settling) _threatQuietTime = 0;
    _checkTimer = 0;
    if (phase == SimPhase.flying) {
      _setFaces(VillagerFace.scared);
    } else if (wasFlying) {
      _setFaces(VillagerFace.idle);
    }
    onPhaseChanged?.call(phase);
  }

  void _setFaces(VillagerFace face) {
    for (final villager in _villagers) {
      if (!villager.isStanding || villager.face == face) continue;
      villager.face = face;
      villager.visual?.setFace(face);
    }
  }

  static bool _outOfBounds(vm.Vector3 p) =>
      p.y < Tuning.boundsYLow ||
      p.x.abs() > Tuning.boundsX ||
      p.z > Tuning.boundsZNear ||
      p.z < Tuning.boundsZFar;

  void _stepRocks(double dt) {
    final rock = _rock;
    if (rock != null && rock.flying) {
      rock._age += dt;
      final velocity = rock.body.linearVelocity;
      var done = rock._age >= Tuning.flightMaxTime;
      if (rock.hasHit) {
        if (rock._sinceHit < Tuning.rockBrakeDelay &&
            rock._sinceHit + dt >= Tuning.rockBrakeDelay) {
          rock.body.linearDamping = Tuning.rockBrakeLinearDamping;
          rock.body.angularDamping = Tuning.rockBrakeAngularDamping;
        }
        rock._sinceHit += dt;
        if (velocity.length2 <
            Tuning.flightSlowSpeed * Tuning.flightSlowSpeed) {
          rock._slowTime += dt;
        } else {
          rock._slowTime = 0;
        }
        if (rock._slowTime >= Tuning.flightSlowTime ||
            rock._sinceHit >= Tuning.flightAfterHitMax) {
          done = true;
        }
      }
      if (!_rockAtUnheardGlass) rock._prevVelocity.setFrom(velocity);
      if (_outOfBounds(rock.position)) {
        rock.flying = false;
        _removeRock(rock);
        _rock = null;
        if (_phase == SimPhase.flying) _setPhase(SimPhase.settling);
      } else if (done) {
        rock.flying = false;
        rock._linger = Tuning.rockLinger;
        _spentRocks.add(rock);
        _rock = null;
        if (_phase == SimPhase.flying) _setPhase(SimPhase.settling);
      }
    }
    for (var i = _spentRocks.length - 1; i >= 0; i--) {
      final spent = _spentRocks[i];
      spent._linger -= dt;
      if (spent._linger <= 0 &&
          (spent._linger < -Tuning.rockLingerMax ||
              spent.body.linearVelocity.length2 <
                  Tuning.flightSlowSpeed * Tuning.flightSlowSpeed)) {
        _removeRock(spent);
        _spentRocks.removeAt(i);
      }
    }
  }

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
    final impulse =
        _rockMass * rock.body.linearVelocity.distanceTo(rock._prevVelocity);
    final at = rock.position;
    var owed = false;
    for (var i = 0; i < _watched.length; i++) {
      final block = _watched[i];
      if (!block.alive || block.material != BlockMaterial.glass) continue;
      if (block.body.isSleeping) continue;
      final jolt = block.body.linearVelocity.distanceTo(block._prevVelocity);
      final struck =
          jolt > Tuning.glassBreakJoltDv &&
          impulse >= _struckShare * block.mass * jolt;
      if (!struck && impulse < Tuning.glassBreakImpulse) continue;
      final half = block.kind.halfExtents;
      if (!_within(at, block.body, half.x, half.y, half.z, rockRadius)) {
        continue;
      }
      if (struck) {
        // The pane is gone before its own event comes (if not here, then
        // to the jolt rule below), so that event is dropped and nothing
        // counts twice.
        _hit(rock, block, impulse, at);
      } else {
        owed = true;
      }
    }
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding || villager.body.isSleeping) continue;
      final jolt = villager.body.linearVelocity.distanceTo(
        villager._prevVelocity,
      );
      // The capsule is its axis plus a radius all round.
      if (jolt > Tuning.joltKoDv &&
          impulse >= _struckShare * villager.mass * jolt &&
          _within(
            at,
            villager.body,
            0,
            villagerHeight / 2 - villagerRadius,
            0,
            villagerRadius + rockRadius,
          )) {
        _heardEarly.add(villager);
        _hit(rock, villager, impulse, at);
      }
    }
    _rockAtUnheardGlass = owed;
  }

  /// Whether [point] is within [reach] (plus [_touchSlack]) of the box
  /// with the given half extents that rides on [body].
  static bool _within(
    vm.Vector3 point,
    RigidBody body,
    double halfX,
    double halfY,
    double halfZ,
    double reach,
  ) {
    final (position, rotation) = body.readSimulationPose();
    final local = rotation.conjugated().rotate(point - position);
    final dx = math.max(local.x.abs() - halfX, 0.0);
    final dy = math.max(local.y.abs() - halfY, 0.0);
    final dz = math.max(local.z.abs() - halfZ, 0.0);
    final limit = reach + _touchSlack;
    return dx * dx + dy * dy + dz * dz <= limit * limit;
  }

  void _stepVillagers(double dt) {
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      switch (villager.state) {
        case VillagerState.gone:
          continue;
        case VillagerState.knockedOut:
          villager._koTimer -= dt;
          if (villager._koTimer <= 0) _poof(villager);
          continue;
        case VillagerState.standing:
          break;
      }
      final body = villager.body;
      if (body.isSleeping) {
        villager._prevVelocity.setZero();
        continue;
      }
      final velocity = body.linearVelocity;
      final previous = villager._prevVelocity;
      if (_armed) {
        final dx = velocity.x - previous.x;
        final dy = velocity.y - previous.y;
        final dz = velocity.z - previous.z;
        if (dx * dx + dy * dy + dz * dz > Tuning.joltKoDv * Tuning.joltKoDv) {
          previous.setFrom(velocity);
          _knockOut(villager, KoCause.jolt);
          continue;
        }
        final (position, rotation) = body.readSimulationPose();
        if (_outOfBounds(position)) {
          _knockOut(villager, KoCause.outOfBounds);
          continue;
        }
        // Y component of the body's up axis.
        final upY = 1 - 2 * (rotation.x * rotation.x + rotation.z * rotation.z);
        if (upY < Tuning.tippedKoCos) {
          villager._tippedTime += dt;
          if (villager._tippedTime >= Tuning.tippedKoTime) {
            _knockOut(villager, KoCause.tipped);
            continue;
          }
        } else {
          villager._tippedTime = 0;
        }
        if (villager.startY - position.y > Tuning.dropKoHeight &&
            velocity.length2 < Tuning.dropKoSpeed * Tuning.dropKoSpeed) {
          villager._lowTime += dt;
          if (villager._lowTime >= Tuning.dropKoTime) {
            _knockOut(villager, KoCause.fall);
            continue;
          }
        } else {
          villager._lowTime = 0;
        }
      }
      previous.setFrom(velocity);
    }
  }

  void _stepWatchedBlocks(double dt) {
    for (var i = 0; i < _watched.length; i++) {
      final block = _watched[i];
      if (!block.alive) continue;
      if (block._fuse >= 0) {
        block._fuse -= dt;
        if (block._fuse < 0) {
          _pendingFuses--;
          _detonate(block);
        }
        continue;
      }
      final body = block.body;
      if (body.isSleeping) {
        block._prevVelocity.setZero();
        continue;
      }
      final velocity = body.linearVelocity;
      if (_armed) {
        final previous = block._prevVelocity;
        final dx = velocity.x - previous.x;
        final dy = velocity.y - previous.y;
        final dz = velocity.z - previous.z;
        final jolt2 = dx * dx + dy * dy + dz * dz;
        if (block.material == BlockMaterial.glass) {
          if (jolt2 > Tuning.glassBreakJoltDv * Tuning.glassBreakJoltDv) {
            _shatter(block);
            continue;
          }
        } else if (jolt2 > Tuning.tntTriggerJoltDv * Tuning.tntTriggerJoltDv) {
          _lightFuse(block, 0);
        }
      }
      block._prevVelocity.setFrom(velocity);
    }
  }

  /// True while anything awake is still moving noticeably. Also sweeps out
  /// blocks that have left the field so they cannot keep the world awake.
  bool _anythingMoving() {
    const linear2 = Tuning.restLinearSpeed * Tuning.restLinearSpeed;
    const angular2 = Tuning.restAngularSpeed * Tuning.restAngularSpeed;
    var moving = false;
    for (var i = 0; i < _blocks.length; i++) {
      final block = _blocks[i];
      if (!block.alive) continue;
      final body = block.body;
      if (body.isSleeping) continue;
      if (body.linearVelocity.length2 > linear2 ||
          body.angularVelocity.length2 > angular2) {
        if (_outOfBounds(block.position)) {
          _removeBlock(block);
          continue;
        }
        moving = true;
      }
    }
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding) continue;
      final body = villager.body;
      if (body.isSleeping) continue;
      if (body.linearVelocity.length2 > linear2 ||
          body.angularVelocity.length2 > angular2) {
        moving = true;
      }
    }
    return moving;
  }

  /// True while something that could still knock a villager out is on the
  /// move: a standing villager itself, or an awake block or rock within
  /// reach of one. Reach is level with the ground and grows with speed, so
  /// debris rolling toward a villager counts before it arrives and debris
  /// under a tower counts however low it is.
  bool _threatMoving() {
    const linear2 = Tuning.restLinearSpeed * Tuning.restLinearSpeed;
    const angular2 = Tuning.restAngularSpeed * Tuning.restAngularSpeed;
    if (_standing == 0) return false;
    _standingXz.clear();
    for (var i = 0; i < _villagers.length; i++) {
      final villager = _villagers[i];
      if (!villager.isStanding) continue;
      final body = villager.body;
      if (!body.isSleeping &&
          (body.linearVelocity.length2 > linear2 ||
              body.angularVelocity.length2 > angular2)) {
        return true;
      }
      final at = villager.position;
      _standingXz
        ..add(at.x)
        ..add(at.z);
    }
    for (var i = 0; i < _blocks.length; i++) {
      final block = _blocks[i];
      if (!block.alive) continue;
      final body = block.body;
      if (body.isSleeping) continue;
      final speed2 = body.linearVelocity.length2;
      if (speed2 > linear2 || body.angularVelocity.length2 > angular2) {
        if (_inReachOfVillager(block.position, speed2)) return true;
      }
    }
    final rock = _rock;
    if (rock != null && rock.flying) {
      if (_inReachOfVillager(rock.position, rock.body.linearVelocity.length2)) {
        return true;
      }
    }
    for (var i = 0; i < _spentRocks.length; i++) {
      final spent = _spentRocks[i];
      final speed2 = spent.body.linearVelocity.length2;
      if (speed2 > linear2 && _inReachOfVillager(spent.position, speed2)) {
        return true;
      }
    }
    return false;
  }

  bool _inReachOfVillager(vm.Vector3 from, double speed2) {
    final reach =
        Tuning.threatReach + math.sqrt(speed2) * Tuning.threatLookahead;
    final reach2 = reach * reach;
    for (var i = 0; i < _standingXz.length; i += 2) {
      final dx = _standingXz[i] - from.x;
      final dz = _standingXz[i + 1] - from.z;
      if (dx * dx + dz * dz <= reach2) return true;
    }
    return false;
  }

  /// Whether something that could still knock a villager out is on the
  /// move right now (see the settle rules in [fixedStep]).
  bool get threatMoving => _threatMoving();

  void _removeBlock(SimBlock block) {
    block.alive = false;
    _entities.remove(block.node);
    block.node.detach();
  }

  void _finishShot() {
    _lastShotRestTime = _time - _shotStartTime;
    final spec = _spec!;
    if (_remaining == 0) {
      _declareWon();
    } else if (_shotsUsed >= spec.maxShots) {
      _declareLost();
    } else {
      _setPhase(SimPhase.ready);
    }
  }

  // ------------------------------------------------------------ collisions

  double _massOf(Object? entity) => switch (entity) {
    SimBlock(:final mass) => mass,
    SimVillager(:final mass) => mass,
    SimRock() => _rockMass,
    _ => double.infinity,
  };

  void _onCollision(CollisionEvent event) {
    if (event is! CollisionBegan || _phase == SimPhase.idle) return;
    final a = _entities[event.nodeA];
    final b = _entities[event.nodeB];
    if (a == null && b == null) return;
    // Old news: the rules were told when it happened.
    if (a is SimRock && _heardEarly.remove(b)) return;
    if (b is SimRock && _heardEarly.remove(a)) return;
    final contacts = event.contacts;
    var impulse = 0.0;
    for (var i = 0; i < contacts.length; i++) {
      impulse += contacts[i].impulse.abs();
    }
    _hit(a, b, impulse, contacts.isEmpty ? null : contacts[0].worldPosition);
  }

  /// What a new contact between [a] and [b] does: damage, then the dust,
  /// the sound and the shake. [point] is where they touched, when known.
  void _hit(Object? a, Object? b, double impulse, vm.Vector3? point) {
    final SimRock? rock = a is SimRock ? a : (b is SimRock ? b : null);
    if (rock != null && rock.flying) rock.hasHit = true;

    if (_armed) {
      _applyHit(a, b, impulse, point?.y);
      _applyHit(b, a, impulse, point?.y);
    }

    if (impulse < 0.12 || point == null) return;
    final massA = _massOf(a);
    final massB = _massOf(b);
    final reduced = massA.isInfinite
        ? massB
        : (massB.isInfinite ? massA : massA * massB / (massA + massB));
    final speed = math.min(impulse / reduced, 40.0);
    if (speed < 1.0) return;
    if (_time - _effectWindowStart > 0.06) {
      _effectWindowStart = _time;
      _effectsInWindow = 0;
      _soundsInWindow = 0;
    }
    // What got hit: the block if there is one (the one that is not the rock).
    final Object? struck = a is SimBlock ? a : (b is SimBlock ? b : null);
    final BlockMaterial? material = struck is SimBlock ? struck.material : null;
    final villagerOnly =
        struck == null &&
        rock == null &&
        (a is SimVillager || b is SimVillager);
    if (_effectsInWindow < 4 && !villagerOnly) {
      _effectsInWindow++;
      visuals?.impact(point, speed, material);
    }
    if (_soundsInWindow < 2 && !villagerOnly && speed >= 1.5) {
      _soundsInWindow++;
      final volume = (speed / 14).clamp(0.08, 1.0);
      final pitch = 0.9 + _random.nextDouble() * 0.2;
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
            volume: volume * 0.6,
            pitch: pitch * 1.5,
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
    if (_armed && (rock != null ? speed > 4 : impulse > 1.5)) {
      onShake?.call((impulse / 5).clamp(0.12, 0.8));
    }
  }

  void _applyHit(
    Object? self,
    Object? other,
    double impulse,
    double? contactY,
  ) {
    if (self is SimVillager) {
      if (!self.isStanding) return;
      final dv = impulse / self.mass;
      if (other is SimRock) {
        if (dv >= Tuning.rockTouchKoDv) _knockOut(self, KoCause.rock);
      } else if (dv >= Tuning.impactKoDv) {
        _knockOut(self, KoCause.impact);
      } else if (other is SimBlock &&
          dv >= Tuning.crushKoDv &&
          contactY != null &&
          contactY > self.position.y + Tuning.crushContactHeight) {
        _knockOut(self, KoCause.crushed);
      }
    } else if (self is SimBlock) {
      if (!self.alive) return;
      if (self.material == BlockMaterial.glass) {
        if (impulse >= Tuning.glassBreakImpulse) {
          _shatter(self);
          if (other is SimRock && other.flying) {
            // Smash through: give the rock back most of what it had.
            other.body.linearVelocity =
                other._prevVelocity * Tuning.rockThroughGlassKeep;
          }
        }
      } else if (self.material == BlockMaterial.tnt) {
        if (impulse >= Tuning.tntTriggerImpulse) _lightFuse(self, 0);
      }
    }
  }

  // ------------------------------------------------------------- outcomes

  void _knockOut(SimVillager villager, KoCause cause) {
    if (!villager.isStanding) return;
    villager
      ..state = VillagerState.knockedOut
      ..cause = cause
      ..face = VillagerFace.ko
      .._koTimer = Tuning.koBeat;
    villager.visual?.setFace(VillagerFace.ko);
    _standing--;
    _pendingKo++;
    _knockouts.add(
      Knockout(
        villager: villager.index,
        kind: villager.spec.kind,
        cause: cause,
        time: _time,
        shot: _shotsUsed,
      ),
    );
    // A little hop and a spin: the comedic beat before the poof.
    final body = villager.body;
    body.angularDamping = 0.3;
    body.wakeUp();
    body.applyImpulse(vm.Vector3(0, villager.mass * Tuning.koHopSpeed, 0));
    body.applyAngularImpulse(
      vm.Vector3(
        (_random.nextDouble() - 0.5) * 0.08,
        (_random.nextDouble() - 0.5) * 0.05,
        (_random.nextDouble() - 0.5) * 0.08,
      ),
    );
    final position = villager.position;
    audio.play(Sfx.villagerOuch, position: position);
    if (_standing == 0) onLastVillagerDown?.call(position);
  }

  void _poof(SimVillager villager) {
    final position = villager.position;
    villager.state = VillagerState.gone;
    _entities.remove(villager.node);
    villager.node.detach();
    _pendingKo--;
    _remaining--;
    _score += Scoring.villager;
    visuals?.villagerPoof(position);
    audio.play(Sfx.poof, position: position);
    onEvent?.call(
      VillagerKnockedOut(
        kind: villager.spec.kind,
        points: Scoring.villager,
        remaining: _remaining,
        screenPosition: projectToScreen?.call(position),
      ),
    );
    onChanged?.call();
    if (_remaining == 0 && _phase != SimPhase.won && _phase != SimPhase.lost) {
      if (_phase == SimPhase.flying || _phase == SimPhase.settling) {
        _lastShotRestTime = _time - _shotStartTime;
      }
      _declareWon();
    }
  }

  void _shatter(SimBlock block) {
    if (!block.alive) return;
    final transform = vm.Matrix4.compose(
      block.position,
      block.body.readSimulationPose().$2,
      _one,
    );
    block.destroyed = true;
    _removeBlock(block);
    final position = transform.getTranslation();
    visuals?.blockShattered(block.kind, transform);
    audio.play(Sfx.glassBreak, position: position);
    // The rubble keeps falling after the result is in, but the tally is
    // final: nothing scores and nothing is announced any more.
    if (_over) return;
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

  void _lightFuse(SimBlock block, double seconds) {
    if (!block.alive || block._fuse >= 0) return;
    block._fuse = seconds;
    _pendingFuses++;
  }

  void _detonate(SimBlock crate) {
    if (!crate.alive) return;
    final center = crate.position;
    crate.destroyed = true;
    _removeBlock(crate);
    final counts = !_over;
    if (counts) {
      _tntDetonated++;
      _score += Scoring.tntDetonated;
    }

    for (final block in _blocks) {
      if (!block.alive) continue;
      final falloff = _blast(block.body, block.position, center, block.mass);
      if (falloff <= 0) continue;
      if (block.material == BlockMaterial.tnt) {
        _lightFuse(block, Tuning.tntChainFuse);
      } else if (block.material == BlockMaterial.glass && falloff > 0.25) {
        _shatter(block);
      }
    }
    for (final villager in _villagers) {
      if (villager.state == VillagerState.gone) continue;
      final position = villager.position;
      _blast(villager.body, position, center, villager.mass);
      if (villager.isStanding &&
          _armed &&
          position.distanceTo(center) <= Tuning.tntKoRadius) {
        // The blast would trip the jolt rule anyway; name the real cause.
        villager._prevVelocity.setFrom(villager.body.linearVelocity);
        _knockOut(villager, KoCause.explosion);
      }
    }
    final rock = _rock;
    if (rock != null && !rock.loaded) {
      _blast(rock.body, rock.position, center, _rockMass);
    }
    for (final spent in _spentRocks) {
      _blast(spent.body, spent.position, center, _rockMass);
    }

    visuals?.explosion(center, Tuning.tntRadius);
    audio.play(Sfx.explosion, position: center);
    onShake?.call(1.0);
    if (!counts) return;
    onEvent?.call(
      BlockDestroyed(
        material: BlockMaterial.tnt,
        points: Scoring.tntDetonated,
        screenPosition: projectToScreen?.call(center),
      ),
    );
    onChanged?.call();
  }

  /// Pushes [body] away from [center]. Returns the falloff, 0 when out of
  /// range.
  double _blast(
    RigidBody body,
    vm.Vector3 position,
    vm.Vector3 center,
    double mass,
  ) {
    final delta = position - center;
    final distance = delta.length;
    if (distance >= Tuning.tntRadius) return 0;
    final falloff = 1 - distance / Tuning.tntRadius;
    if (distance < 1e-3) {
      delta.setValues(0, 1, 0);
    } else {
      delta.scale(1 / distance);
    }
    // Lift it a little so things fly up and out rather than skid.
    delta.y += 0.45;
    delta.normalize();
    final dv = math.min(
      Tuning.tntImpulse * falloff / mass,
      Tuning.tntMaxDv * falloff,
    );
    body.wakeUp();
    body.applyImpulse(delta * (dv * mass));
    return falloff;
  }

  bool get _over => _phase == SimPhase.won || _phase == SimPhase.lost;

  void _declareWon() {
    unloadRock();
    _result = _buildResult(cleared: true);
    _setPhase(SimPhase.won);
    final spec = _spec!;
    visuals?.celebrate(spec.focus);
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
    final spec = _spec!;
    final down = _villagers.length - _remaining;
    final lines = <ScoreLine>[
      if (down > 0) ScoreLine('Villagers x$down', down * Scoring.villager),
      if (_glassBroken > 0)
        ScoreLine('Glass x$_glassBroken', _glassBroken * Scoring.glassBroken),
      if (_tntDetonated > 0)
        ScoreLine('TNT x$_tntDetonated', _tntDetonated * Scoring.tntDetonated),
    ];
    var total = _score;
    if (cleared) {
      final unused = (spec.maxShots - _shotsUsed).clamp(0, spec.maxShots);
      lines.add(const ScoreLine('Level clear', Scoring.levelClear));
      if (unused > 0) {
        lines.add(
          ScoreLine('Rocks saved x$unused', unused * Scoring.unusedShot),
        );
      }
      if (_shotsUsed == 1) {
        lines.add(const ScoreLine('First rock bonus', Scoring.holeInOne));
      }
      total += Scoring.clearBonus(spec, shotsUsed: _shotsUsed);
    }
    return LevelResult(
      levelIndex: _levelIndex,
      cleared: cleared,
      shotsUsed: _shotsUsed,
      shotsAllowed: spec.maxShots,
      villagersDown: down,
      villagersTotal: _villagers.length,
      score: total,
      stars: Scoring.stars(spec, shotsUsed: _shotsUsed, cleared: cleared),
      breakdown: lines,
    );
  }

  void dispose() {
    _collisions?.cancel();
    _collisions = null;
    clearLevel();
    final ground = _ground;
    if (ground != null) root.remove(ground);
    _ground = null;
  }
}
