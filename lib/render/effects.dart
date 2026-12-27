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
    Future<FmatMaterial> toon(String name) async =>
        (await loadFmatMaterial('assets/materials/toon.fmat'))..name = name;

    // Smoke and dust: round, soft, barely banded.
    puff = await toon('fx_puff');
    // Mostly self-lit, so overlapping blobs merge into one cloud shape
    // with only a hint of shade underneath.
    puff.parameters
      ..setFloat('glow', 0.5)
      ..setFloat('terminator', -0.3)
      ..setFloat('softness', 0.4)
      ..setFloat('band2', 0.06)
      ..setFloat('rim_strength', 0.0)
      ..setVec3('shadow_tint', vm.Vector3(1.0, 0.98, 1.15));

    debris = await toon('fx_debris');
    debris.parameters
      ..setFloat('band2', 0.2)
      ..setFloat('rim_strength', 0.2);

    // Glass shards: bright, glinting, a little self-lit so they sparkle
    // even in shadow.
    shard = await toon('fx_shard');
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
      420,
      geometry: IcosphereGeometry(radius: 0.5, subdivisions: 2),
      material: materials.puff,
      spins: false,
    );
    chips = ParticlePool('fx_chips', 220, geometry: _chipGeometry(), material: materials.debris);
    splinters = ParticlePool(
      'fx_splinters',
      220,
      geometry: CuboidGeometry(vm.Vector3(1.0, 0.16, 0.24)),
      material: materials.debris,
    );
    shards = ParticlePool('fx_shards', 220, geometry: _shardGeometry(), material: materials.shard);
    stars = ParticlePool('fx_stars', 64, geometry: _starGeometry(), material: materials.glow);
    confetti = ParticlePool(
      'fx_confetti',
      420,
      geometry: _confettiGeometry(),
      material: materials.paper,
    );
    fire = ParticlePool(
      'fx_fire',
      72,
      geometry: IcosphereGeometry(radius: 0.5, subdivisions: 2),
      material: materials.fire,
      spins: false,
    );
    flashes = ParticlePool(
      'fx_flashes',
      16,
      geometry: IcosphereGeometry(radius: 0.5, subdivisions: 2),
      material: materials.flash,
      spins: false,
    );
    rings = ParticlePool('fx_rings', 16, geometry: _ringGeometry(), material: materials.ring);
    _pools = [puffs, chips, splinters, shards, stars, confetti, fire, flashes, rings];
    for (final pool in _pools) {
      root.add(pool.node);
    }

    // The explosion's light lives in the scene the whole time at zero
    // brightness, so going off never changes what the shaders must handle.
    _blast = PointLight(color: vm.Vector3(1.0, 0.62, 0.25), intensity: 0, range: 14);
    _blastNode = Node(name: 'fx_blast_light')
      ..addComponent(PointLightComponent(_blast));
    root.add(_blastNode);
    root.addComponent(_EffectsDriver(this));
  }

  final EffectMaterials materials;

  /// Parent of every effect. Add it to the scene once.
  final Node root = Node(name: 'effects');

  late final ParticlePool puffs, chips, splinters, shards, stars, confetti, fire, flashes, rings;
  late final List<ParticlePool> _pools;
  late final PointLight _blast;
  late final Node _blastNode;
  double _blastTime = 1;
  double _blastPeak = 0;

  final math.Random _random = math.Random(7);

  // Impact particles allowed per frame; a collapse reports hundreds of
  // contacts at once and most of them add nothing but mud.
  static const int _impactBudgetPerFrame = 28;
  int _impactBudget = _impactBudgetPerFrame;

  // Rocks in flight, puffing a dotted smoke trail behind them.
  final List<Node?> _rocks = List.filled(4, null);
  final List<double> _rockTime = List.filled(4, 0);
  final List<double> _rockPuff = List.filled(4, 0);

  // Bursts scheduled for later (confetti volleys).
  final List<_Burst> _bursts = List.generate(12, (_) => _Burst());

  static final vm.Vector3 _dust = vm.Vector3(0.62, 0.52, 0.34);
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

  double _r(double a, double b) => a + (b - a) * _random.nextDouble();

  /// Throwaway nodes that draw one piece of every effect, for warm-up.
  List<Node> warmUpNodes() => [for (final pool in _pools) pool.warmUpNode()];

  // ---- Spawners -----------------------------------------------------

  void _puff(
    vm.Vector3 at,
    vm.Vector3 color, {
    required double speed,
    required double size,
    required double life,
    double up = 0.5,
    double lift = 0.6,
    double spread = 0.2,
    double shade = 0.12,
  }) {
    final a = _r(0, math.pi * 2);
    final s = puffs.sim;
    final i = s.spawn(
      x: at.x + math.cos(a) * spread * _r(0, 1),
      y: at.y + _r(0, spread),
      z: at.z + math.sin(a) * spread * _r(0, 1),
      lifetime: life * _r(0.75, 1.2),
      size: size * 0.5,
    );
    s.size1[i] = size * _r(0.8, 1.25);
    final v = speed * _r(0.45, 1.0);
    s.vx[i] = math.cos(a) * v;
    s.vz[i] = math.sin(a) * v;
    s.vy[i] = speed * up * _r(0.3, 1.0);
    s.drag[i] = 3.2;
    s.gravity[i] = -lift;
    final k = 1.0 + _r(-shade, shade);
    s.red[i] = color.x * k;
    s.green[i] = color.y * k;
    s.blue[i] = color.z * k;
    puffs.commitColor(i);
    puffs.wake();
  }

  void _debris(
    ParticlePool pool,
    vm.Vector3 at,
    vm.Vector3 color, {
    required double speed,
    required double size,
    double life = 1.6,
    double up = 0.9,
    double shade = 0.18,
    double dirX = 0,
    double dirZ = 0,
  }) {
    final a = _r(0, math.pi * 2);
    final s = pool.sim;
    final i = s.spawn(
      x: at.x,
      y: at.y,
      z: at.z,
      lifetime: life * _r(0.7, 1.3),
      size: size * _r(0.6, 1.3),
    );
    final v = speed * _r(0.35, 1.0);
    s.vx[i] = math.cos(a) * v + dirX;
    s.vz[i] = math.sin(a) * v + dirZ;
    s.vy[i] = speed * up * _r(0.4, 1.1);
    s.gravity[i] = 14.0;
    s.drag[i] = 0.25;
    s.bounce[i] = 0.38;
    s.curve[i] = SizeCurve.shrinkLate.index;
    final ax = _r(-1, 1), ay = _r(-1, 1), az = _r(-1, 1);
    final len = math.sqrt(ax * ax + ay * ay + az * az) + 1e-6;
    s.axisX[i] = ax / len;
    s.axisY[i] = ay / len;
    s.axisZ[i] = az / len;
    s.angle[i] = _r(0, 6.28);
    s.spin[i] = _r(-14, 14);
    final k = 1.0 + _r(-shade, shade);
    s.red[i] = color.x * k;
    s.green[i] = color.y * k;
    s.blue[i] = color.z * k;
    pool.commitColor(i);
    pool.wake();
  }

  void _flash(vm.Vector3 at, double size, double life, vm.Vector3 color) {
    final s = flashes.sim;
    final i = s.spawn(x: at.x, y: at.y, z: at.z, lifetime: life, size: size * 0.25);
    s.size1[i] = size;
    s.curve[i] = SizeCurve.grow.index;
    s.fade[i] = 1;
    s.red[i] = color.x;
    s.green[i] = color.y;
    s.blue[i] = color.z;
    flashes.commitColor(i);
    flashes.wake();
  }

  void _ring(vm.Vector3 at, double size, double life, vm.Vector3 color, double alpha) {
    final s = rings.sim;
    // Just above the ground so it never shares the ground's plane.
    final i = s.spawn(
      x: at.x,
      y: math.max(at.y, 0.0) + 0.04,
      z: at.z,
      lifetime: life,
      size: size * 0.15,
    );
    s.size1[i] = size;
    s.curve[i] = SizeCurve.grow.index;
    s.fade[i] = 1;
    s.red[i] = color.x;
    s.green[i] = color.y;
    s.blue[i] = color.z;
    s.alpha[i] = alpha;
    rings.commitColor(i);
    rings.wake();
  }

  void _star(vm.Vector3 at, double speed, double size) {
    final a = _r(0, math.pi * 2);
    final s = stars.sim;
    final i = s.spawn(x: at.x, y: at.y, z: at.z, lifetime: _r(0.7, 1.0), size: size);
    s.vx[i] = math.cos(a) * speed * _r(0.5, 1.0);
    s.vz[i] = math.sin(a) * speed * _r(0.5, 1.0) * 0.4;
    s.vy[i] = speed * _r(0.9, 1.5);
    s.gravity[i] = 9.0;
    s.drag[i] = 1.2;
    s.curve[i] = SizeCurve.pop.index;
    // Spin in the plane facing down the field, toward the player.
    s.axisX[i] = 0;
    s.axisY[i] = 0;
    s.axisZ[i] = 1;
    s.angle[i] = _r(0, 6.28);
    s.spin[i] = _r(-9, 9);
    s.red[i] = _starYellow.x;
    s.green[i] = _starYellow.y;
    s.blue[i] = _starYellow.z;
    stars.commitColor(i);
    stars.wake();
  }

  void _confettiBurst(vm.Vector3 at, int count) {
    final s = confetti.sim;
    for (var n = 0; n < count; n++) {
      final a = _r(0, math.pi * 2);
      final i = s.spawn(x: at.x, y: at.y, z: at.z, lifetime: _r(2.2, 3.6), size: _r(0.14, 0.26));
      final out = _r(1.5, 6.5);
      s.vx[i] = math.cos(a) * out;
      s.vz[i] = math.sin(a) * out;
      s.vy[i] = _r(8, 15);
      s.gravity[i] = 7.0;
      s.drag[i] = 1.7;
      s.curve[i] = SizeCurve.shrinkLate.index;
      final ax = _r(-1, 1), ay = _r(-0.3, 0.3), az = _r(-1, 1);
      final len = math.sqrt(ax * ax + ay * ay + az * az) + 1e-6;
      s.axisX[i] = ax / len;
      s.axisY[i] = ay / len;
      s.axisZ[i] = az / len;
      s.angle[i] = _r(0, 6.28);
      s.spin[i] = _r(-16, 16);
      final c = _confettiColors[_random.nextInt(_confettiColors.length)];
      s.red[i] = c[0];
      s.green[i] = c[1];
      s.blue[i] = c[2];
      confetti.commitColor(i);
    }
    confetti.wake();
    for (var n = 0; n < 3; n++) {
      _star(at, 7.0, 0.5);
    }
  }

  // ---- The game's events ---------------------------------------------

  /// Something hit something at [position] with closing [speed] in m/s.
  void impact(vm.Vector3 position, double speed, BlockMaterial? material) {
    if (speed < 1.5 || _impactBudget <= 0) return;
    final k = ((speed - 1.5) / 18.0).clamp(0.0, 1.0);
    final dust = switch (material) {
      null => _dust,
      BlockMaterial.wood => _woodDust,
      BlockMaterial.stone => _stoneDust,
      BlockMaterial.glass => _glassDust,
      BlockMaterial.tnt => _tntDust,
    };
    final puffCount = math.min(3 + (k * 8).round(), _impactBudget);
    for (var n = 0; n < puffCount; n++) {
      _puff(
        position,
        dust,
        speed: 1.0 + k * 3.6,
        size: 0.26 + k * 0.42,
        life: 0.45 + k * 0.4,
        up: material == null ? 0.35 : 0.5,
        spread: 0.12 + k * 0.2,
      );
    }
    _impactBudget -= puffCount;
    if (k > 0.22 && material != null && _impactBudget > 0) {
      final pieces = math.min((k * 5).round(), _impactBudget);
      for (var n = 0; n < pieces; n++) {
        switch (material) {
          case BlockMaterial.wood:
            _debris(splinters, position, _r(0, 1) < 0.5 ? _wood : _woodDark, speed: 2 + k * 5, size: 0.22);
          case BlockMaterial.stone:
            _debris(chips, position, _stone, speed: 2 + k * 4, size: 0.14);
          case BlockMaterial.glass:
            _debris(shards, position, _glass, speed: 2 + k * 5, size: 0.16);
          case BlockMaterial.tnt:
            _debris(splinters, position, _tnt, speed: 2 + k * 5, size: 0.2);
        }
      }
      _impactBudget -= pieces;
    }
    if (k > 0.55) {
      _flash(position, 0.9 + k * 0.9, 0.12, _smokeWhite);
      if (material == null) _ring(position, 2.0 + k * 2.0, 0.35, _smokeWhite, 0.5);
    }
  }

  /// A block of [kind] at [worldTransform] broke apart.
  void blockShattered(BlockKind kind, vm.Matrix4 worldTransform) {
    final half = kind.size * 0.5;
    // Count by the block's largest face, so a thin pane still makes plenty.
    final s = kind.size;
    final face = math.max(s.x * s.y, math.max(s.y * s.z, s.x * s.z));
    final count = (12 + face * 14).clamp(12, 36).round();
    final point = vm.Vector3.zero();
    final center = worldTransform.getTranslation();
    for (var n = 0; n < count; n++) {
      point.setValues(
        _r(-half.x, half.x),
        _r(-half.y, half.y),
        _r(-half.z, half.z),
      );
      worldTransform.transform3(point);
      // Pieces fly away from the middle of the block.
      final ox = (point.x - center.x) * 3.0, oz = (point.z - center.z) * 3.0;
      switch (kind.material) {
        case BlockMaterial.glass:
          _debris(shards, point, _glass, speed: 3.2, size: 0.26, life: 1.5, dirX: ox, dirZ: oz, shade: 0.25);
        case BlockMaterial.wood:
          _debris(splinters, point, n.isEven ? _wood : _woodDark, speed: 3.0, size: 0.34, life: 1.7, dirX: ox, dirZ: oz);
        case BlockMaterial.stone:
          _debris(chips, point, _stone, speed: 2.6, size: 0.24, life: 1.7, dirX: ox, dirZ: oz);
        case BlockMaterial.tnt:
          _debris(splinters, point, n.isEven ? _tnt : _woodDark, speed: 6.0, size: 0.3, life: 1.6, dirX: ox, dirZ: oz);
      }
    }
    final dust = switch (kind.material) {
      BlockMaterial.glass => _glassDust,
      BlockMaterial.wood => _woodDust,
      BlockMaterial.stone => _stoneDust,
      BlockMaterial.tnt => _tntDust,
    };
    for (var n = 0; n < 9; n++) {
      point.setValues(_r(-half.x, half.x), _r(-half.y, half.y), _r(-half.z, half.z));
      worldTransform.transform3(point);
      _puff(point, dust, speed: 1.8, size: 0.5, life: 0.6);
    }
    if (kind.material == BlockMaterial.glass) {
      _flash(center, 1.6, 0.14, _glassDust);
    }
  }

  /// A little person vanished from [position]: a burst of white smoke with
  /// a few stars thrown up out of it.
  void villagerPoof(vm.Vector3 position) {
    for (var n = 0; n < 12; n++) {
      _puff(
        position,
        _smokeWhite,
        speed: 4.2,
        size: 0.62,
        life: 0.7,
        up: 0.6,
        lift: 1.4,
        spread: 0.15,
        shade: 0.05,
      );
    }
    for (var n = 0; n < 5; n++) {
      _star(position, 4.2, 0.34);
    }
    _flash(position, 1.5, 0.14, _smokeWhite);
    _ring(position, 2.6, 0.4, _smokeWhite, 0.55);
  }

  /// A TNT crate went off at [position], reaching [radius] meters.
  void explosion(vm.Vector3 position, double radius) {
    final scale = (radius / 3.0).clamp(0.6, 2.5);
    _flash(position, radius * 1.5, 0.2, vm.Vector3(1.0, 0.85, 0.55));
    _flash(position, radius * 0.8, 0.3, vm.Vector3(1.0, 0.6, 0.2));
    _ring(position, radius * 2.2, 0.5, vm.Vector3(1.0, 0.9, 0.7), 0.7);

    // Fireball: hot blobs that swell and vanish fast.
    final f = fire.sim;
    for (var n = 0; n < 14; n++) {
      final a = _r(0, math.pi * 2);
      final e = _r(-0.2, 1.0);
      final i = f.spawn(
        x: position.x,
        y: position.y,
        z: position.z,
        lifetime: _r(0.28, 0.5),
        size: 0.5 * scale,
      );
      f.size1[i] = _r(1.1, 1.9) * scale;
      final v = _r(3, 8) * scale;
      f.vx[i] = math.cos(a) * v;
      f.vz[i] = math.sin(a) * v;
      f.vy[i] = e * v;
      f.drag[i] = 5.0;
      final hot = _r(0, 1);
      f.red[i] = 1.0;
      f.green[i] = 0.30 + hot * 0.45;
      f.blue[i] = 0.03 + hot * 0.12;
      fire.commitColor(i);
    }
    fire.wake();

    // Smoke: dark puffs that billow out and climb.
    for (var n = 0; n < 16; n++) {
      _puff(
        position,
        n % 3 == 0 ? _smokeGray : _smokeDark,
        speed: 6.5 * scale,
        size: 1.25 * scale,
        life: 1.25,
        up: 0.7,
        lift: 2.6,
        spread: 0.5 * scale,
        shade: 0.3,
      );
    }
    for (var n = 0; n < 14; n++) {
      _debris(chips, position, n.isEven ? _smokeDark : _tnt, speed: 10 * scale, size: 0.22, life: 1.9, up: 1.0);
    }
    for (var n = 0; n < 8; n++) {
      _debris(splinters, position, _woodDark, speed: 9 * scale, size: 0.3, life: 1.9, up: 1.0);
    }

    _blastNode.position = position;
    _blast.range = radius * 5;
    _blastPeak = 60.0 * scale;
    _blastTime = 0;
  }

  /// [rock] just left the sling: it trails smoke dots for a short while.
  void trackRock(Node rock) {
    var slot = 0;
    for (var i = 0; i < _rocks.length; i++) {
      if (_rocks[i] == null) {
        slot = i;
        break;
      }
      if (_rockTime[i] > _rockTime[slot]) slot = i;
    }
    _rocks[slot] = rock;
    _rockTime[slot] = 0;
    _rockPuff[slot] = 0;
  }

  /// The level was won: volleys of confetti around [position].
  void celebrate(vm.Vector3 position) {
    const offsets = [
      (-5.0, 0.0),
      (5.0, 0.15),
      (0.0, 0.3),
      (-8.0, 0.55),
      (8.0, 0.7),
      (-2.5, 0.95),
      (2.5, 1.1),
    ];
    for (final (dx, delay) in offsets) {
      for (final burst in _bursts) {
        if (burst.active) continue;
        burst
          ..active = true
          ..delay = delay
          ..position.setValues(position.x + dx, math.max(position.y - 1.0, 0.3), position.z + 1.5);
        break;
      }
    }
  }

  // ---- Per frame -------------------------------------------------------

  final vm.Vector3 _scratch = vm.Vector3.zero();

  /// Advances every effect by [dt] seconds of game time.
  void update(double dt) {
    _impactBudget = _impactBudgetPerFrame;

    for (final burst in _bursts) {
      if (!burst.active) continue;
      burst.delay -= dt;
      if (burst.delay <= 0) {
        burst.active = false;
        _confettiBurst(burst.position, 52);
      }
    }

    for (var i = 0; i < _rocks.length; i++) {
      final rock = _rocks[i];
      if (rock == null) continue;
      _rockTime[i] += dt;
      if (rock.parent == null || _rockTime[i] > 2.2) {
        _rocks[i] = null;
        continue;
      }
      _rockPuff[i] -= dt;
      if (_rockPuff[i] <= 0) {
        _rockPuff[i] = 0.045;
        final m = rock.globalTransform.storage;
        _scratch.setValues(m[12], m[13], m[14]);
        final s = puffs.sim;
        final p = s.spawn(
          x: _scratch.x,
          y: _scratch.y,
          z: _scratch.z,
          lifetime: 0.55,
          size: 0.2,
        );
        s.size1[p] = 0.07;
        s.red[p] = 1.0;
        s.green[p] = 1.0;
        s.blue[p] = 1.0;
        puffs.commitColor(p);
        puffs.wake();
      }
    }

    if (_blastTime < 0.4) {
      _blastTime += dt;
      final u = (1.0 - _blastTime / 0.4).clamp(0.0, 1.0);
      _blast.intensity = _blastPeak * u * u;
    } else if (_blast.intensity != 0) {
      _blast.intensity = 0;
    }

    for (final pool in _pools) {
      pool.update(dt);
    }
  }

  // ---- Shapes ----------------------------------------------------------

  // A lumpy little stone: an uneven double pyramid.
  static MeshGeometry _chipGeometry() {
    final points = [
      vm.Vector3(0.0, 0.52, 0.05),
      vm.Vector3(0.55, 0.02, 0.38),
      vm.Vector3(-0.42, 0.08, 0.48),
      vm.Vector3(-0.5, -0.05, -0.4),
      vm.Vector3(0.45, 0.0, -0.5),
      vm.Vector3(0.05, -0.45, 0.0),
    ];
    return buildFacetedGeometry(points, const [
      0, 2, 1, 0, 3, 2, 0, 4, 3, 0, 1, 4, //
      5, 1, 2, 5, 2, 3, 5, 3, 4, 5, 4, 1,
    ]);
  }

  // A glass shard: a thin, pointed triangular sliver.
  static MeshGeometry _shardGeometry() {
    const t = 0.05;
    final points = [
      vm.Vector3(-0.42, -0.3, t),
      vm.Vector3(0.38, -0.36, t),
      vm.Vector3(0.1, 0.62, t),
      vm.Vector3(-0.42, -0.3, -t),
      vm.Vector3(0.38, -0.36, -t),
      vm.Vector3(0.1, 0.62, -t),
    ];
    return buildFacetedGeometry(points, const [
      0, 1, 2, 5, 4, 3, //
      0, 3, 4, 0, 4, 1, 1, 4, 5, 1, 5, 2, 2, 5, 3, 2, 3, 0,
    ]);
  }

  // A flat five-pointed star facing +Z.
  static MeshGeometry _starGeometry() {
    final points = <vm.Vector3>[vm.Vector3.zero()];
    for (var k = 0; k < 10; k++) {
      final r = k.isEven ? 0.5 : 0.22;
      final a = math.pi / 2 + k * math.pi / 5;
      points.add(vm.Vector3(math.cos(a) * r, math.sin(a) * r, 0));
    }
    final faces = <int>[];
    for (var k = 0; k < 10; k++) {
      faces
        ..add(0)
        ..add(1 + k)
        ..add(1 + (k + 1) % 10);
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
    return buildFacetedGeometry(points, const [0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4]);
  }

  // A flat ring lying on the ground, facing up; outer diameter 1.
  static MeshGeometry _ringGeometry() {
    const segments = 40;
    final points = <vm.Vector3>[];
    for (var k = 0; k < segments; k++) {
      final a = k * math.pi * 2 / segments;
      points
        ..add(vm.Vector3(math.cos(a) * 0.5, 0, math.sin(a) * 0.5))
        ..add(vm.Vector3(math.cos(a) * 0.41, 0, math.sin(a) * 0.41));
    }
    final faces = <int>[];
    for (var k = 0; k < segments; k++) {
      final o0 = k * 2, i0 = o0 + 1;
      final o1 = ((k + 1) % segments) * 2, i1 = o1 + 1;
      faces
        ..addAll([o0, i0, o1])
        ..addAll([o1, i0, i1]);
    }
    return buildFacetedGeometry(points, faces);
  }
}

class _Burst {
  bool active = false;
  double delay = 0;
  final vm.Vector3 position = vm.Vector3.zero();
}

// Runs the effects on the scene's clock, so slow motion slows them too.
class _EffectsDriver extends Component {
  _EffectsDriver(this.effects);

  final Effects effects;

  @override
  void update(double deltaSeconds) => effects.update(deltaSeconds);
}
