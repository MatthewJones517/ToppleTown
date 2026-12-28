import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/catalog.dart';
import 'particles.dart';

/// The materials the effects draw with. Loaded up front.
class EffectMaterials {
  late final FmatMaterial puff;
  late final FmatMaterial debris;
  late final FmatMaterial shard;
  late final FmatMaterial glow;
  late final FmatMaterial paper;
  late final FmatMaterial fire;
  late final FmatMaterial flash;
  late final FmatMaterial ring;

  Future<void> load() async {
    Future<FmatMaterial> loadToon(String name) async =>
        (await loadFmatMaterial('assets/materials/toon.fmat'))..name = name;

    // Smoke and dust: round, soft, barely banded.
    puff = await loadToon('fx_puff');
    // Mostly self-lit, so overlapping blobs merge into one cloud shape
    // with only a hint of shade underneath.
    puff.parameters
      ..setFloat('glow', 0.5)
      ..setFloat('terminator', -0.3)
      ..setFloat('softness', 0.4)
      ..setFloat('band2', 0.06)
      ..setFloat('rim_strength', 0.0)
      ..setVec3('shadow_tint', vm.Vector3(1.0, 0.98, 1.15));

    debris = await loadToon('fx_debris');
    debris.parameters
      ..setFloat('band2', 0.2)
      ..setFloat('rim_strength', 0.2);

    // Glass shards: bright, glinting, a little self-lit so they sparkle
    // even in shadow.
    shard = await loadToon('fx_shard');
    shard.parameters
      ..setFloat('glow', 0.45)
      ..setFloat('spec_strength', 3.0)
      ..setFloat('spec_size', 0.9)
      ..setFloat('rim_strength', 0.6);
    shard.doubleSided = true;

    glow = await loadFmatMaterial('assets/materials/fx_glow.fmat')
      ..name = 'fx_glow';
    glow.parameters.setFloat('intensity', 1.25);

    // Confetti stays at paper brightness so its colors do not wash out.
    paper = await loadFmatMaterial('assets/materials/fx_glow.fmat')
      ..name = 'fx_paper';
    paper.parameters.setFloat('intensity', 0.95);

    // Bright enough to bloom, not so bright that orange clips to white.
    fire = await loadFmatMaterial('assets/materials/fx_glow.fmat')
      ..name = 'fx_fire';
    fire.parameters
      ..setFloat('intensity', 1.25)
      ..setFloat('core', 0.7);

    flash = await loadFmatMaterial('assets/materials/fx_glow_add.fmat')
      ..name = 'fx_flash';
    flash.parameters
      ..setFloat('intensity', 2.5)
      ..setFloat('core', 2.0)
      ..setFloat('edge_fade', 1.0);

    ring = await loadFmatMaterial('assets/materials/fx_glow_alpha.fmat')
      ..name = 'fx_ring';
    ring.parameters.setFloat('intensity', 1.4);
  }
}

/// One-shot effects, all pooled: a fixed set of instanced meshes created up
/// front, so a big collapse spawns hundreds of pieces without allocating or
/// creating anything on the GPU.
class Effects {
  Effects(this.materials) {
    puffs = ParticlePool(
      'fx_puffs',
      capacity: 420,
      geometry: _ballGeometry(),
      material: materials.puff,
      spins: false,
    );
    chips = ParticlePool(
      'fx_chips',
      capacity: 220,
      geometry: _chipGeometry(),
      material: materials.debris,
    );
    splinters = ParticlePool(
      'fx_splinters',
      capacity: 220,
      geometry: CuboidGeometry(vm.Vector3(1.0, 0.16, 0.24)),
      material: materials.debris,
    );
    shards = ParticlePool(
      'fx_shards',
      capacity: 220,
      geometry: _shardGeometry(),
      material: materials.shard,
    );
    stars = ParticlePool(
      'fx_stars',
      capacity: 64,
      geometry: _starGeometry(),
      material: materials.glow,
    );
    confetti = ParticlePool(
      'fx_confetti',
      capacity: 420,
      geometry: _confettiGeometry(),
      material: materials.paper,
    );
    fire = ParticlePool(
      'fx_fire',
      capacity: 72,
      geometry: _ballGeometry(),
      material: materials.fire,
      spins: false,
    );
    flashes = ParticlePool(
      'fx_flashes',
      capacity: 16,
      geometry: _ballGeometry(),
      material: materials.flash,
      spins: false,
    );
    rings = ParticlePool(
      'fx_rings',
      capacity: 16,
      geometry: _ringGeometry(),
      material: materials.ring,
    );
    _pools = [
      puffs,
      chips,
      splinters,
      shards,
      stars,
      confetti,
      fire,
      flashes,
      rings,
    ];
    for (final pool in _pools) {
      root.add(pool.node);
    }

    // The explosion's light lives in the scene the whole time at zero
    // brightness, so going off never changes what the shaders must handle.
    _blastLight = PointLight(
      color: vm.Vector3(1.0, 0.62, 0.25),
      intensity: 0,
      range: 14,
    );
    _blastLightNode = Node(name: 'fx_blast_light')
      ..addComponent(PointLightComponent(_blastLight));
    root.add(_blastLightNode);
    root.addComponent(_EffectsDriver(this));
  }

  final EffectMaterials materials;

  /// Parent of every effect. Add it to the scene once.
  final Node root = Node(name: 'effects');

  late final ParticlePool puffs,
      chips,
      splinters,
      shards,
      stars,
      confetti,
      fire,
      flashes,
      rings;
  late final List<ParticlePool> _pools;

  late final PointLight _blastLight;
  late final Node _blastLightNode;

  /// How long the explosion's light takes to die away.
  static const double _blastFadeSeconds = 0.4;

  /// Seconds since the last explosion. Starts past the fade: no blast yet.
  double _blastAgeSeconds = 1;
  double _blastPeakIntensity = 0;

  final math.Random _random = math.Random(7);

  // Impact particles allowed per frame; a collapse reports hundreds of
  // contacts at once and most of them add nothing but mud.
  static const int _impactBudgetPerFrame = 28;
  int _impactBudget = _impactBudgetPerFrame;

  /// Contacts slower than this (m/s) raise no dust at all.
  static const double _quietImpactSpeed = 1.5;

  /// This much faster than [_quietImpactSpeed] (m/s), an impact is at full
  /// strength.
  static const double _impactSpeedRange = 18.0;

  /// Impact strength (0 to 1) above which pieces chip off the block, and
  /// above which the impact also flashes.
  static const double _chippingImpactStrength = 0.22;
  static const double _flashingImpactStrength = 0.55;

  // Rocks in flight, puffing a dotted smoke trail behind them.
  static const int _maxTrackedRocks = 4;
  static const double _rockTrailSeconds = 2.2;
  static const double _rockPuffIntervalSeconds = 0.045;
  final List<Node?> _trackedRocks = List.filled(_maxTrackedRocks, null);
  final List<double> _rockTrackedSeconds = List.filled(_maxTrackedRocks, 0);
  final List<double> _rockSecondsToNextPuff = List.filled(_maxTrackedRocks, 0);
  final vm.Vector3 _rockPosition = vm.Vector3.zero();

  // Bursts scheduled for later (confetti volleys).
  static const int _maxScheduledBursts = 12;
  static const int _confettiPiecesPerBurst = 52;
  final List<_ScheduledBurst> _bursts = List.generate(
    _maxScheduledBursts,
    (_) => _ScheduledBurst(),
  );

  static final vm.Vector3 _groundDust = vm.Vector3(0.62, 0.52, 0.34);
  static final vm.Vector3 _woodDust = vm.Vector3(0.86, 0.66, 0.40);
  static final vm.Vector3 _stoneDust = vm.Vector3(0.74, 0.78, 0.86);
  static final vm.Vector3 _glassDust = vm.Vector3(0.75, 1.0, 0.92);
  static final vm.Vector3 _tntDust = vm.Vector3(0.80, 0.30, 0.22);
  static final vm.Vector3 _wood = vm.Vector3(0.80, 0.50, 0.22);
  static final vm.Vector3 _woodDark = vm.Vector3(0.52, 0.28, 0.10);
  static final vm.Vector3 _stone = vm.Vector3(0.55, 0.62, 0.76);
  static final vm.Vector3 _glass = vm.Vector3(0.45, 0.95, 0.78);
  static final vm.Vector3 _tnt = vm.Vector3(0.85, 0.08, 0.05);
  static final vm.Vector3 _smokeWhite = vm.Vector3(1.0, 0.98, 1.0);
  static final vm.Vector3 _smokeDark = vm.Vector3(0.10, 0.09, 0.11);
  static final vm.Vector3 _smokeGray = vm.Vector3(0.30, 0.26, 0.26);
  static final vm.Vector3 _starYellow = vm.Vector3(1.0, 0.66, 0.04);

  // Linear values: deep enough that they stay saturated on screen.
  static const List<List<double>> _confettiColors = [
    [0.90, 0.02, 0.04],
    [1.0, 0.50, 0.0],
    [0.02, 0.32, 1.0],
    [0.08, 0.62, 0.04],
    [0.62, 0.03, 0.70],
    [1.0, 1.0, 1.0],
  ];

  static vm.Vector3 _dustColorOf(BlockMaterial? material) => switch (material) {
    null => _groundDust,
    BlockMaterial.wood => _woodDust,
    BlockMaterial.stone => _stoneDust,
    BlockMaterial.glass => _glassDust,
    BlockMaterial.tnt => _tntDust,
  };

  double _randomBetween(double min, double max) =>
      min + (max - min) * _random.nextDouble();

  /// Throwaway nodes that draw one piece of every effect, for warm-up.
  List<Node> warmUpNodes() => [for (final pool in _pools) pool.warmUpNode()];

  // ---- Spawners -----------------------------------------------------
  //
  // Each claims one particle slot in a pool and sets that particle up.
  // Speeds are in m/s, sizes in meters, lifetimes in seconds.

  /// A soft blob of smoke or dust that drifts out from [position].
  ///
  /// [upwardShare] is its upward speed as a share of [speed], [lift] how
  /// hard it floats upward afterwards, [spread] how far from [position] it
  /// may start, and [shadeVariation] how much lighter or darker than
  /// [color] it may be.
  void _spawnPuff(
    vm.Vector3 position,
    vm.Vector3 color, {
    required double speed,
    required double size,
    required double lifetime,
    double upwardShare = 0.5,
    double lift = 0.6,
    double spread = 0.2,
    double shadeVariation = 0.12,
  }) {
    final heading = _randomBetween(0, math.pi * 2);
    final sim = puffs.sim;
    final slot = sim.spawn(
      x: position.x + math.cos(heading) * spread * _randomBetween(0, 1),
      y: position.y + _randomBetween(0, spread),
      z: position.z + math.sin(heading) * spread * _randomBetween(0, 1),
      lifetime: lifetime * _randomBetween(0.75, 1.2),
      size: size * 0.5,
    );
    sim.endSize[slot] = size * _randomBetween(0.8, 1.25);
    final outwardSpeed = speed * _randomBetween(0.45, 1.0);
    sim.vx[slot] = math.cos(heading) * outwardSpeed;
    sim.vz[slot] = math.sin(heading) * outwardSpeed;
    sim.vy[slot] = speed * upwardShare * _randomBetween(0.3, 1.0);
    sim.drag[slot] = 3.2;
    // Negative gravity: smoke rises.
    sim.gravity[slot] = -lift;
    _setShadedColor(sim, slot, color, shadeVariation);
    puffs.commitColor(slot);
    puffs.wake();
  }

  /// A solid piece from [pool] thrown out of [position]: it falls, bounces,
  /// tumbles and shrinks away.
  ///
  /// [pushX] and [pushZ] are added to its sideways velocity; the other
  /// options are as for [_spawnPuff].
  void _spawnDebris(
    ParticlePool pool,
    vm.Vector3 position,
    vm.Vector3 color, {
    required double speed,
    required double size,
    double lifetime = 1.6,
    double upwardShare = 0.9,
    double shadeVariation = 0.18,
    double pushX = 0,
    double pushZ = 0,
  }) {
    final heading = _randomBetween(0, math.pi * 2);
    final sim = pool.sim;
    final slot = sim.spawn(
      x: position.x,
      y: position.y,
      z: position.z,
      lifetime: lifetime * _randomBetween(0.7, 1.3),
      size: size * _randomBetween(0.6, 1.3),
    );
    final outwardSpeed = speed * _randomBetween(0.35, 1.0);
    sim.vx[slot] = math.cos(heading) * outwardSpeed + pushX;
    sim.vz[slot] = math.sin(heading) * outwardSpeed + pushZ;
    sim.vy[slot] = speed * upwardShare * _randomBetween(0.4, 1.1);
    sim.gravity[slot] = 14.0;
    sim.drag[slot] = 0.25;
    sim.bounce[slot] = 0.38;
    sim.curve[slot] = SizeCurve.shrinkLate.index;
    _setRandomTumble(sim, slot, maxSpin: 14);
    _setShadedColor(sim, slot, color, shadeVariation);
    pool.commitColor(slot);
    pool.wake();
  }

  /// A ball of light that swells to [size] and fades out.
  void _spawnFlash(
    vm.Vector3 position, {
    required double size,
    required double lifetime,
    required vm.Vector3 color,
  }) {
    final sim = flashes.sim;
    final slot = sim.spawn(
      x: position.x,
      y: position.y,
      z: position.z,
      lifetime: lifetime,
      size: size * 0.25,
    );
    sim.endSize[slot] = size;
    sim.curve[slot] = SizeCurve.grow.index;
    sim.fade[slot] = 1;
    _setColor(sim, slot, color);
    flashes.commitColor(slot);
    flashes.wake();
  }

  /// A shock ring on the ground that widens to [size] and fades out.
  void _spawnRing(
    vm.Vector3 position, {
    required double size,
    required double lifetime,
    required vm.Vector3 color,
    required double alpha,
  }) {
    final sim = rings.sim;
    // Just above the ground so it never shares the ground's plane.
    final slot = sim.spawn(
      x: position.x,
      y: math.max(position.y, 0.0) + 0.04,
      z: position.z,
      lifetime: lifetime,
      size: size * 0.15,
    );
    sim.endSize[slot] = size;
    sim.curve[slot] = SizeCurve.grow.index;
    sim.fade[slot] = 1;
    _setColor(sim, slot, color);
    sim.alpha[slot] = alpha;
    rings.commitColor(slot);
    rings.wake();
  }

  /// A yellow star tossed up out of [position], spinning as it falls.
  void _spawnStar(
    vm.Vector3 position, {
    required double speed,
    required double size,
  }) {
    final heading = _randomBetween(0, math.pi * 2);
    final sim = stars.sim;
    final slot = sim.spawn(
      x: position.x,
      y: position.y,
      z: position.z,
      lifetime: _randomBetween(0.7, 1.0),
      size: size,
    );
    sim.vx[slot] = math.cos(heading) * speed * _randomBetween(0.5, 1.0);
    sim.vz[slot] = math.sin(heading) * speed * _randomBetween(0.5, 1.0) * 0.4;
    sim.vy[slot] = speed * _randomBetween(0.9, 1.5);
    sim.gravity[slot] = 9.0;
    sim.drag[slot] = 1.2;
    sim.curve[slot] = SizeCurve.pop.index;
    // Spin in the plane facing down the field, toward the player.
    sim.axisX[slot] = 0;
    sim.axisY[slot] = 0;
    sim.axisZ[slot] = 1;
    sim.angle[slot] = _randomBetween(0, 6.28);
    sim.spin[slot] = _randomBetween(-9, 9);
    _setColor(sim, slot, _starYellow);
    stars.commitColor(slot);
    stars.wake();
  }

  /// [pieceCount] pieces of paper shot up out of [position] to flutter
  /// down, with a few stars.
  void _spawnConfettiBurst(vm.Vector3 position, int pieceCount) {
    final sim = confetti.sim;
    for (var piece = 0; piece < pieceCount; piece++) {
      final heading = _randomBetween(0, math.pi * 2);
      final slot = sim.spawn(
        x: position.x,
        y: position.y,
        z: position.z,
        lifetime: _randomBetween(2.2, 3.6),
        size: _randomBetween(0.14, 0.26),
      );
      final outwardSpeed = _randomBetween(1.5, 6.5);
      sim.vx[slot] = math.cos(heading) * outwardSpeed;
      sim.vz[slot] = math.sin(heading) * outwardSpeed;
      sim.vy[slot] = _randomBetween(8, 15);
      sim.gravity[slot] = 7.0;
      sim.drag[slot] = 1.7;
      sim.curve[slot] = SizeCurve.shrinkLate.index;
      // A nearly level axis: the paper flips over instead of spinning flat.
      _setRandomTumble(sim, slot, maxAxisY: 0.3, maxSpin: 16);
      final color = _confettiColors[_random.nextInt(_confettiColors.length)];
      sim.red[slot] = color[0];
      sim.green[slot] = color[1];
      sim.blue[slot] = color[2];
      confetti.commitColor(slot);
    }
    confetti.wake();
    for (var star = 0; star < 3; star++) {
      _spawnStar(position, speed: 7.0, size: 0.5);
    }
  }

  /// Sets particle [slot] turning about a random axis, from a random angle,
  /// at up to [maxSpin] radians per second either way. [maxAxisY] below 1
  /// keeps the axis closer to level.
  void _setRandomTumble(
    ParticleSim sim,
    int slot, {
    double maxAxisY = 1,
    required double maxSpin,
  }) {
    final axisX = _randomBetween(-1, 1);
    final axisY = _randomBetween(-maxAxisY, maxAxisY);
    final axisZ = _randomBetween(-1, 1);
    // The tiny extra length keeps an all-zero axis from dividing by zero.
    final length =
        math.sqrt(axisX * axisX + axisY * axisY + axisZ * axisZ) + 1e-6;
    sim.axisX[slot] = axisX / length;
    sim.axisY[slot] = axisY / length;
    sim.axisZ[slot] = axisZ / length;
    sim.angle[slot] = _randomBetween(0, 6.28);
    sim.spin[slot] = _randomBetween(-maxSpin, maxSpin);
  }

  static void _setColor(ParticleSim sim, int slot, vm.Vector3 color) {
    sim.red[slot] = color.x;
    sim.green[slot] = color.y;
    sim.blue[slot] = color.z;
  }

  /// Gives particle [slot] the [color], randomly lighter or darker by up to
  /// [shadeVariation], so a cloud of pieces does not look stamped out.
  void _setShadedColor(
    ParticleSim sim,
    int slot,
    vm.Vector3 color,
    double shadeVariation,
  ) {
    final brightness = 1.0 + _randomBetween(-shadeVariation, shadeVariation);
    sim.red[slot] = color.x * brightness;
    sim.green[slot] = color.y * brightness;
    sim.blue[slot] = color.z * brightness;
  }

  // ---- The game's events ---------------------------------------------

  /// Something hit something at [position] with closing [speed] in m/s.
  void impact(vm.Vector3 position, double speed, BlockMaterial? material) {
    if (speed < _quietImpactSpeed || _impactBudget <= 0) return;
    // 0 for the gentlest impact that shows, 1 for the hardest.
    final strength = ((speed - _quietImpactSpeed) / _impactSpeedRange).clamp(
      0.0,
      1.0,
    );
    _spawnImpactDust(position, strength, material);
    if (strength > _chippingImpactStrength &&
        material != null &&
        _impactBudget > 0) {
      _spawnImpactDebris(position, strength, material);
    }
    if (strength > _flashingImpactStrength) {
      _spawnFlash(
        position,
        size: 0.9 + strength * 0.9,
        lifetime: 0.12,
        color: _smokeWhite,
      );
      if (material == null) {
        _spawnRing(
          position,
          size: 2.0 + strength * 2.0,
          lifetime: 0.35,
          color: _smokeWhite,
          alpha: 0.5,
        );
      }
    }
  }

  void _spawnImpactDust(
    vm.Vector3 position,
    double strength,
    BlockMaterial? material,
  ) {
    final dustColor = _dustColorOf(material);
    final puffCount = math.min(3 + (strength * 8).round(), _impactBudget);
    for (var puff = 0; puff < puffCount; puff++) {
      _spawnPuff(
        position,
        dustColor,
        speed: 1.0 + strength * 3.6,
        size: 0.26 + strength * 0.42,
        lifetime: 0.45 + strength * 0.4,
        upwardShare: material == null ? 0.35 : 0.5,
        spread: 0.12 + strength * 0.2,
      );
    }
    _impactBudget -= puffCount;
  }

  void _spawnImpactDebris(
    vm.Vector3 position,
    double strength,
    BlockMaterial material,
  ) {
    final pieceCount = math.min((strength * 5).round(), _impactBudget);
    for (var piece = 0; piece < pieceCount; piece++) {
      switch (material) {
        case BlockMaterial.wood:
          _spawnDebris(
            splinters,
            position,
            _randomBetween(0, 1) < 0.5 ? _wood : _woodDark,
            speed: 2 + strength * 5,
            size: 0.22,
          );
        case BlockMaterial.stone:
          _spawnDebris(
            chips,
            position,
            _stone,
            speed: 2 + strength * 4,
            size: 0.14,
          );
        case BlockMaterial.glass:
          _spawnDebris(
            shards,
            position,
            _glass,
            speed: 2 + strength * 5,
            size: 0.16,
          );
        case BlockMaterial.tnt:
          _spawnDebris(
            splinters,
            position,
            _tnt,
            speed: 2 + strength * 5,
            size: 0.2,
          );
      }
    }
    _impactBudget -= pieceCount;
  }

  /// A block of [kind] at [worldTransform] broke apart.
  void blockShattered(BlockKind kind, vm.Matrix4 worldTransform) {
    final halfSize = kind.size * 0.5;
    // Count by the block's largest face, so a thin pane still makes plenty.
    final size = kind.size;
    final largestFaceArea = math.max(
      size.x * size.y,
      math.max(size.y * size.z, size.x * size.z),
    );
    final pieceCount = (12 + largestFaceArea * 14).clamp(12, 36).round();
    final center = worldTransform.getTranslation();

    final point = vm.Vector3.zero();
    void movePointToRandomSpotInBlock() {
      point.setValues(
        _randomBetween(-halfSize.x, halfSize.x),
        _randomBetween(-halfSize.y, halfSize.y),
        _randomBetween(-halfSize.z, halfSize.z),
      );
      worldTransform.transform3(point);
    }

    for (var piece = 0; piece < pieceCount; piece++) {
      movePointToRandomSpotInBlock();
      // Pieces fly away from the middle of the block.
      final pushX = (point.x - center.x) * 3.0;
      final pushZ = (point.z - center.z) * 3.0;
      switch (kind.material) {
        case BlockMaterial.glass:
          _spawnDebris(
            shards,
            point,
            _glass,
            speed: 3.2,
            size: 0.26,
            lifetime: 1.5,
            pushX: pushX,
            pushZ: pushZ,
            shadeVariation: 0.25,
          );
        case BlockMaterial.wood:
          _spawnDebris(
            splinters,
            point,
            piece.isEven ? _wood : _woodDark,
            speed: 3.0,
            size: 0.34,
            lifetime: 1.7,
            pushX: pushX,
            pushZ: pushZ,
          );
        case BlockMaterial.stone:
          _spawnDebris(
            chips,
            point,
            _stone,
            speed: 2.6,
            size: 0.24,
            lifetime: 1.7,
            pushX: pushX,
            pushZ: pushZ,
          );
        case BlockMaterial.tnt:
          _spawnDebris(
            splinters,
            point,
            piece.isEven ? _tnt : _woodDark,
            speed: 6.0,
            size: 0.3,
            lifetime: 1.6,
            pushX: pushX,
            pushZ: pushZ,
          );
      }
    }

    final dustColor = _dustColorOf(kind.material);
    for (var puff = 0; puff < 9; puff++) {
      movePointToRandomSpotInBlock();
      _spawnPuff(point, dustColor, speed: 1.8, size: 0.5, lifetime: 0.6);
    }
    if (kind.material == BlockMaterial.glass) {
      _spawnFlash(center, size: 1.6, lifetime: 0.14, color: _glassDust);
    }
  }

  /// A little person vanished from [position]: a burst of white smoke with
  /// a few stars thrown up out of it.
  void villagerPoof(vm.Vector3 position) {
    for (var puff = 0; puff < 12; puff++) {
      _spawnPuff(
        position,
        _smokeWhite,
        speed: 4.2,
        size: 0.62,
        lifetime: 0.7,
        upwardShare: 0.6,
        lift: 1.4,
        spread: 0.15,
        shadeVariation: 0.05,
      );
    }
    for (var star = 0; star < 5; star++) {
      _spawnStar(position, speed: 4.2, size: 0.34);
    }
    _spawnFlash(position, size: 1.5, lifetime: 0.14, color: _smokeWhite);
    _spawnRing(
      position,
      size: 2.6,
      lifetime: 0.4,
      color: _smokeWhite,
      alpha: 0.55,
    );
  }

  /// A TNT crate went off at [position], reaching [radius] meters.
  void explosion(vm.Vector3 position, double radius) {
    // How big the fire, smoke and debris are next to a 3 m blast's.
    final scale = (radius / 3.0).clamp(0.6, 2.5);
    _spawnFlash(
      position,
      size: radius * 1.5,
      lifetime: 0.2,
      color: vm.Vector3(1.0, 0.85, 0.55),
    );
    _spawnFlash(
      position,
      size: radius * 0.8,
      lifetime: 0.3,
      color: vm.Vector3(1.0, 0.6, 0.2),
    );
    _spawnRing(
      position,
      size: radius * 2.2,
      lifetime: 0.5,
      color: vm.Vector3(1.0, 0.9, 0.7),
      alpha: 0.7,
    );
    _spawnFireball(position, scale);
    _spawnBlastSmoke(position, scale);
    _spawnBlastDebris(position, scale);
    _lightBlast(position, radius, scale);
  }

  // Hot blobs that swell and vanish fast.
  void _spawnFireball(vm.Vector3 position, double scale) {
    final sim = fire.sim;
    for (var blob = 0; blob < 14; blob++) {
      final heading = _randomBetween(0, math.pi * 2);
      final upwardShare = _randomBetween(-0.2, 1.0);
      final slot = sim.spawn(
        x: position.x,
        y: position.y,
        z: position.z,
        lifetime: _randomBetween(0.28, 0.5),
        size: 0.5 * scale,
      );
      sim.endSize[slot] = _randomBetween(1.1, 1.9) * scale;
      final outwardSpeed = _randomBetween(3, 8) * scale;
      sim.vx[slot] = math.cos(heading) * outwardSpeed;
      sim.vz[slot] = math.sin(heading) * outwardSpeed;
      sim.vy[slot] = upwardShare * outwardSpeed;
      sim.drag[slot] = 5.0;
      // From deep orange (0) to yellow (1).
      final heat = _randomBetween(0, 1);
      sim.red[slot] = 1.0;
      sim.green[slot] = 0.30 + heat * 0.45;
      sim.blue[slot] = 0.03 + heat * 0.12;
      fire.commitColor(slot);
    }
    fire.wake();
  }

  // Dark puffs that billow out and climb.
  void _spawnBlastSmoke(vm.Vector3 position, double scale) {
    for (var puff = 0; puff < 16; puff++) {
      _spawnPuff(
        position,
        puff % 3 == 0 ? _smokeGray : _smokeDark,
        speed: 6.5 * scale,
        size: 1.25 * scale,
        lifetime: 1.25,
        upwardShare: 0.7,
        lift: 2.6,
        spread: 0.5 * scale,
        shadeVariation: 0.3,
      );
    }
  }

  void _spawnBlastDebris(vm.Vector3 position, double scale) {
    for (var piece = 0; piece < 14; piece++) {
      _spawnDebris(
        chips,
        position,
        piece.isEven ? _smokeDark : _tnt,
        speed: 10 * scale,
        size: 0.22,
        lifetime: 1.9,
        upwardShare: 1.0,
      );
    }
    for (var piece = 0; piece < 8; piece++) {
      _spawnDebris(
        splinters,
        position,
        _woodDark,
        speed: 9 * scale,
        size: 0.3,
        lifetime: 1.9,
        upwardShare: 1.0,
      );
    }
  }

  // Turns the explosion's light on at [position]; [update] fades it out.
  void _lightBlast(vm.Vector3 position, double radius, double scale) {
    _blastLightNode.position = position;
    _blastLight.range = radius * 5;
    _blastPeakIntensity = 60.0 * scale;
    _blastAgeSeconds = 0;
  }

  /// [rock] just left the sling: it trails smoke dots for a short while.
  void trackRock(Node rock) {
    final slot = _slotForNewRock();
    _trackedRocks[slot] = rock;
    _rockTrackedSeconds[slot] = 0;
    _rockSecondsToNextPuff[slot] = 0;
  }

  // The first free slot, or else the slot of the rock tracked the longest.
  int _slotForNewRock() {
    var longestTracked = 0;
    for (var slot = 0; slot < _trackedRocks.length; slot++) {
      if (_trackedRocks[slot] == null) return slot;
      if (_rockTrackedSeconds[slot] > _rockTrackedSeconds[longestTracked]) {
        longestTracked = slot;
      }
    }
    return longestTracked;
  }

  /// The level was won: volleys of confetti around [position].
  void celebrate(vm.Vector3 position) {
    // For each volley: how far to the side of [position] it goes off, in
    // meters, and how long from now, in seconds.
    const volleys = [
      (-5.0, 0.0),
      (5.0, 0.15),
      (0.0, 0.3),
      (-8.0, 0.55),
      (8.0, 0.7),
      (-2.5, 0.95),
      (2.5, 1.1),
    ];
    for (final (sideways, delaySeconds) in volleys) {
      final burst = _firstFreeBurst();
      if (burst == null) continue;
      burst
        ..isWaiting = true
        ..secondsLeft = delaySeconds
        ..position.setValues(
          position.x + sideways,
          math.max(position.y - 1.0, 0.3),
          position.z + 1.5,
        );
    }
  }

  _ScheduledBurst? _firstFreeBurst() {
    for (final burst in _bursts) {
      if (!burst.isWaiting) return burst;
    }
    return null;
  }

  // ---- Per frame -------------------------------------------------------

  /// Advances every effect by [dt] seconds of game time.
  void update(double dt) {
    _impactBudget = _impactBudgetPerFrame;
    _fireDueBursts(dt);
    _trailTrackedRocks(dt);
    _fadeBlastLight(dt);
    for (final pool in _pools) {
      pool.update(dt);
    }
  }

  void _fireDueBursts(double dt) {
    for (final burst in _bursts) {
      if (!burst.isWaiting) continue;
      burst.secondsLeft -= dt;
      if (burst.secondsLeft <= 0) {
        burst.isWaiting = false;
        _spawnConfettiBurst(burst.position, _confettiPiecesPerBurst);
      }
    }
  }

  void _trailTrackedRocks(double dt) {
    for (var slot = 0; slot < _trackedRocks.length; slot++) {
      final rock = _trackedRocks[slot];
      if (rock == null) continue;
      _rockTrackedSeconds[slot] += dt;
      final wasRemovedFromScene = rock.parent == null;
      if (wasRemovedFromScene ||
          _rockTrackedSeconds[slot] > _rockTrailSeconds) {
        _trackedRocks[slot] = null;
        continue;
      }
      _rockSecondsToNextPuff[slot] -= dt;
      if (_rockSecondsToNextPuff[slot] <= 0) {
        _rockSecondsToNextPuff[slot] = _rockPuffIntervalSeconds;
        _spawnTrailDot(rock);
      }
    }
  }

  // A small white dot of smoke left where [rock] is now; it stays put and
  // shrinks away.
  void _spawnTrailDot(Node rock) {
    // Entries 12 to 14 of a transform's storage are its position.
    final transform = rock.globalTransform.storage;
    _rockPosition.setValues(transform[12], transform[13], transform[14]);
    final sim = puffs.sim;
    final slot = sim.spawn(
      x: _rockPosition.x,
      y: _rockPosition.y,
      z: _rockPosition.z,
      lifetime: 0.55,
      size: 0.2,
    );
    sim.endSize[slot] = 0.07;
    sim.red[slot] = 1.0;
    sim.green[slot] = 1.0;
    sim.blue[slot] = 1.0;
    puffs.commitColor(slot);
    puffs.wake();
  }

  void _fadeBlastLight(double dt) {
    if (_blastAgeSeconds < _blastFadeSeconds) {
      _blastAgeSeconds += dt;
      final brightnessLeft = (1.0 - _blastAgeSeconds / _blastFadeSeconds).clamp(
        0.0,
        1.0,
      );
      _blastLight.intensity =
          _blastPeakIntensity * brightnessLeft * brightnessLeft;
    } else if (_blastLight.intensity != 0) {
      _blastLight.intensity = 0;
    }
  }

  // ---- Shapes ----------------------------------------------------------
  //
  // Each is about 1 across, so a particle's size is its width in meters.
  // The index lists name three points per triangle (see
  // [buildFacetedGeometry]).

  // The round blob of puffs, fire and flashes.
  static Geometry _ballGeometry() =>
      IcosphereGeometry(radius: 0.5, subdivisions: 2);

  // A lumpy little stone: an uneven double pyramid.
  static MeshGeometry _chipGeometry() {
    final points = [
      vm.Vector3(0.0, 0.52, 0.05), // top
      vm.Vector3(0.55, 0.02, 0.38),
      vm.Vector3(-0.42, 0.08, 0.48),
      vm.Vector3(-0.5, -0.05, -0.4),
      vm.Vector3(0.45, 0.0, -0.5),
      vm.Vector3(0.05, -0.45, 0.0), // bottom
    ];
    return buildFacetedGeometry(points, const [
      0, 2, 1, 0, 3, 2, 0, 4, 3, 0, 1, 4, //
      5, 1, 2, 5, 2, 3, 5, 3, 4, 5, 4, 1,
    ]);
  }

  // A glass shard: a thin, pointed triangular sliver.
  static MeshGeometry _shardGeometry() {
    const halfThickness = 0.05;
    final points = [
      vm.Vector3(-0.42, -0.3, halfThickness),
      vm.Vector3(0.38, -0.36, halfThickness),
      vm.Vector3(0.1, 0.62, halfThickness),
      vm.Vector3(-0.42, -0.3, -halfThickness),
      vm.Vector3(0.38, -0.36, -halfThickness),
      vm.Vector3(0.1, 0.62, -halfThickness),
    ];
    return buildFacetedGeometry(points, const [
      0, 1, 2, 5, 4, 3, //
      0, 3, 4, 0, 4, 1, 1, 4, 5, 1, 5, 2, 2, 5, 3, 2, 3, 0,
    ]);
  }

  // A flat five-pointed star facing +Z.
  static MeshGeometry _starGeometry() {
    // Five tips with five notches between them, around a center point.
    const cornerCount = 10;
    const tipRadius = 0.5;
    const notchRadius = 0.22;
    const center = 0;
    final points = <vm.Vector3>[vm.Vector3.zero()];
    for (var corner = 0; corner < cornerCount; corner++) {
      final radius = corner.isEven ? tipRadius : notchRadius;
      final angle = math.pi / 2 + corner * math.pi / 5;
      points.add(
        vm.Vector3(math.cos(angle) * radius, math.sin(angle) * radius, 0),
      );
    }
    final faces = <int>[];
    for (var corner = 0; corner < cornerCount; corner++) {
      faces
        ..add(center)
        ..add(1 + corner)
        ..add(1 + (corner + 1) % cornerCount);
    }
    return buildFacetedGeometry(points, faces);
  }

  // A paper rectangle, slightly bent so it catches the eye as it tumbles.
  static MeshGeometry _confettiGeometry() {
    final points = [
      vm.Vector3(-0.5, -0.3, 0.06),
      vm.Vector3(0.0, -0.3, -0.04),
      vm.Vector3(0.5, -0.3, 0.06),
      vm.Vector3(-0.5, 0.3, 0.06),
      vm.Vector3(0.0, 0.3, -0.04),
      vm.Vector3(0.5, 0.3, 0.06),
    ];
    return buildFacetedGeometry(points, const [
      0, 1, 4, 0, 4, 3, //
      1, 2, 5, 1, 5, 4,
    ]);
  }

  // A flat ring lying on the ground, facing up; outer diameter 1.
  static MeshGeometry _ringGeometry() {
    const segments = 40;
    const outerRadius = 0.5;
    const innerRadius = 0.41;
    // Two points per segment: one on the outer edge, one on the inner.
    final points = <vm.Vector3>[];
    for (var segment = 0; segment < segments; segment++) {
      final angle = segment * math.pi * 2 / segments;
      points
        ..add(
          vm.Vector3(
            math.cos(angle) * outerRadius,
            0,
            math.sin(angle) * outerRadius,
          ),
        )
        ..add(
          vm.Vector3(
            math.cos(angle) * innerRadius,
            0,
            math.sin(angle) * innerRadius,
          ),
        );
    }
    final faces = <int>[];
    for (var segment = 0; segment < segments; segment++) {
      final outer = segment * 2;
      final inner = outer + 1;
      final nextOuter = ((segment + 1) % segments) * 2;
      final nextInner = nextOuter + 1;
      faces
        ..addAll([outer, inner, nextOuter])
        ..addAll([nextOuter, inner, nextInner]);
    }
    return buildFacetedGeometry(points, faces);
  }
}

/// A confetti burst waiting for its moment.
class _ScheduledBurst {
  bool isWaiting = false;
  double secondsLeft = 0;
  final vm.Vector3 position = vm.Vector3.zero();
}

// Runs the effects on the scene's clock, so slow motion slows them too.
class _EffectsDriver extends Component {
  _EffectsDriver(this.effects);

  final Effects effects;

  @override
  void update(double deltaSeconds) => effects.update(deltaSeconds);
}
