import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// How a particle's size changes over its life.
enum SizeCurve {
  /// Pops up with a little overshoot, then shrinks away. Smoke puffs.
  pop,

  /// Full size for most of its life, then shrinks away. Debris.
  shrinkLate,

  /// Grows from its start size to its end size. Flashes and rings.
  grow,
}

/// A fixed-capacity set of simple ballistic particles, stored as flat
/// arrays so that spawning and stepping never allocate. When full, a new
/// particle replaces the oldest one.
///
/// Every array has one entry per particle slot; the index [spawn] returns is
/// the particle's place in all of them.
///
/// This class is plain math with no rendering in it; [ParticlePool] draws
/// one.
class ParticleSim {
  ParticleSim(this.capacity)
    : px = Float32List(capacity),
      py = Float32List(capacity),
      pz = Float32List(capacity),
      vx = Float32List(capacity),
      vy = Float32List(capacity),
      vz = Float32List(capacity),
      age = Float32List(capacity),
      life = Float32List(capacity),
      startSize = Float32List(capacity),
      endSize = Float32List(capacity),
      gravity = Float32List(capacity),
      drag = Float32List(capacity),
      bounce = Float32List(capacity),
      axisX = Float32List(capacity),
      axisY = Float32List(capacity),
      axisZ = Float32List(capacity),
      angle = Float32List(capacity),
      spin = Float32List(capacity),
      red = Float32List(capacity),
      green = Float32List(capacity),
      blue = Float32List(capacity),
      alpha = Float32List(capacity),
      fade = Uint8List(capacity),
      curve = Uint8List(capacity);

  final int capacity;

  /// Position in meters and velocity in m/s, one array per axis.
  final Float32List px, py, pz;
  final Float32List vx, vy, vz;

  /// Seconds lived, and seconds to live; a slot is free when life is 0.
  final Float32List age, life;

  /// Size when spawned, and the size the particle is heading for; its
  /// [curve] decides how it gets from one to the other.
  final Float32List startSize, endSize;

  /// Downward acceleration in m/s² (negative floats upward).
  final Float32List gravity;

  /// Velocity lost per second, as a rate.
  final Float32List drag;

  /// Share of vertical speed kept when hitting the ground; 0 passes through.
  final Float32List bounce;

  /// The unit axis the particle turns about, how far it has turned (radians)
  /// and how fast it turns (radians per second).
  final Float32List axisX, axisY, axisZ;
  final Float32List angle, spin;

  final Float32List red, green, blue, alpha;

  /// 1 when the particle's alpha fades to 0 over its life.
  final Uint8List fade;

  /// Index into [SizeCurve.values].
  final Uint8List curve;

  /// Share of its sideways speed, and of its spin, that a particle keeps
  /// each time it bounces.
  static const double _sidewaysSpeedKeptPerBounce = 0.6;
  static const double _spinKeptPerBounce = 0.55;

  /// A particle that leaves the ground slower than this (m/s) stops bouncing.
  static const double _slowestHopSpeed = 0.6;

  int _nextSlot = 0;
  int _aliveCount = 0;

  int get aliveCount => _aliveCount;

  /// Claims a slot and gives it defaults; the caller then fills in the
  /// fields it cares about. Never fails: a full pool recycles its oldest.
  int spawn({
    required double x,
    required double y,
    required double z,
    required double lifetime,
    required double size,
  }) {
    final i = _nextSlot;
    _nextSlot = (_nextSlot + 1) % capacity;
    if (life[i] <= 0) _aliveCount++;
    px[i] = x;
    py[i] = y;
    pz[i] = z;
    vx[i] = 0;
    vy[i] = 0;
    vz[i] = 0;
    age[i] = 0;
    life[i] = lifetime;
    startSize[i] = size;
    endSize[i] = size;
    gravity[i] = 0;
    drag[i] = 0;
    bounce[i] = 0;
    axisX[i] = 0;
    axisY[i] = 1;
    axisZ[i] = 0;
    angle[i] = 0;
    spin[i] = 0;
    red[i] = 1;
    green[i] = 1;
    blue[i] = 1;
    alpha[i] = 1;
    fade[i] = 0;
    curve[i] = SizeCurve.pop.index;
    return i;
  }

  /// Advances every live particle by [dt] seconds.
  void step(double dt) {
    if (_aliveCount == 0) return;
    for (var i = 0; i < capacity; i++) {
      final lifetime = life[i];
      if (lifetime <= 0) continue;
      final newAge = age[i] + dt;
      if (newAge >= lifetime) {
        life[i] = 0;
        _aliveCount--;
        continue;
      }
      age[i] = newAge;
      vy[i] -= gravity[i] * dt;
      final speedKeptAfterDrag = 1.0 / (1.0 + drag[i] * dt);
      vx[i] *= speedKeptAfterDrag;
      vy[i] *= speedKeptAfterDrag;
      vz[i] *= speedKeptAfterDrag;
      px[i] += vx[i] * dt;
      py[i] += vy[i] * dt;
      pz[i] += vz[i] * dt;
      angle[i] += spin[i] * dt;
      if (bounce[i] > 0) _bounceOffGround(i);
    }
  }

  // The ground is the plane y = 0. A particle that has fallen into it is put
  // back on top and sent upward again, slower.
  void _bounceOffGround(int i) {
    // Lying on the ground, a particle's center is half its size up.
    final restingHeight = sizeAt(i) * 0.5;
    final isFallingIntoGround = py[i] < restingHeight && vy[i] < 0;
    if (!isFallingIntoGround) return;
    py[i] = restingHeight;
    vy[i] = -vy[i] * bounce[i];
    vx[i] *= _sidewaysSpeedKeptPerBounce;
    vz[i] *= _sidewaysSpeedKeptPerBounce;
    spin[i] *= _spinKeptPerBounce;
    if (vy[i] < _slowestHopSpeed) _layToRest(i);
  }

  void _layToRest(int i) {
    vy[i] = 0;
    gravity[i] = 0;
    vx[i] = 0;
    vz[i] = 0;
    spin[i] = 0;
    bounce[i] = 0;
  }

  /// Current size of particle [i] (its mesh is scaled uniformly by this).
  double sizeAt(int i) {
    final lifeFraction = age[i] / life[i];
    final curveIndex = curve[i];
    if (curveIndex == SizeCurve.pop.index) return _popSize(i, lifeFraction);
    if (curveIndex == SizeCurve.shrinkLate.index) {
      return _shrinkLateSize(i, lifeFraction);
    }
    return _growSize(i, lifeFraction);
  }

  double _popSize(int i, double lifeFraction) {
    // Out-back ease over the first sixth, shrink over the last half.
    final ease = math.min(lifeFraction / 0.16, 1.0) - 1.0;
    final popIn = 1.0 + 2.4 * ease * ease * ease + 1.4 * ease * ease;
    final shrink = ((lifeFraction - 0.5) / 0.5).clamp(0.0, 1.0);
    return (startSize[i] + (endSize[i] - startSize[i]) * lifeFraction) *
        popIn *
        (1.0 - shrink * shrink);
  }

  double _shrinkLateSize(int i, double lifeFraction) {
    // Full size until 72% of its life is over.
    final shrink = ((lifeFraction - 0.72) / 0.28).clamp(0.0, 1.0);
    return startSize[i] * (1.0 - shrink * shrink);
  }

  double _growSize(int i, double lifeFraction) {
    // Fast at first, slowing as it nears its end size.
    final lifeLeft = 1.0 - lifeFraction;
    return startSize[i] +
        (endSize[i] - startSize[i]) * (1.0 - lifeLeft * lifeLeft * lifeLeft);
  }

  /// Current alpha of particle [i].
  double alphaAt(int i) {
    if (fade[i] == 0) return alpha[i];
    final lifeLeft = 1.0 - age[i] / life[i];
    return alpha[i] * lifeLeft * lifeLeft;
  }

  /// Kills every particle.
  void clear() {
    life.fillRange(0, capacity, 0);
    _aliveCount = 0;
  }
}

/// Draws a [ParticleSim] as one instanced mesh: one draw call however many
/// particles are alive, and no per-frame allocation.
class ParticlePool {
  ParticlePool(
    String name, {
    required int capacity,
    required Geometry geometry,
    required Material material,
    this.spins = true,
  }) : sim = ParticleSim(capacity),
       mesh = InstancedMesh(geometry: geometry, material: material),
       node = Node(name: name) {
    // One instance per particle slot, for good; a zero matrix draws nothing.
    final zero = vm.Matrix4.zero();
    for (var i = 0; i < capacity; i++) {
      mesh.addInstance(zero);
    }
    node
      ..addComponent(InstancedMeshComponent(mesh))
      ..shadowCastingMode = ShadowCastingMode.off
      ..visible = false;
  }

  final ParticleSim sim;
  final InstancedMesh mesh;
  final Node node;

  /// Whether particles rotate. Round blobs skip the rotation math.
  final bool spins;

  final vm.Vector4 _color = vm.Vector4.zero();
  bool _isIdle = true;

  /// A throwaway node that draws one particle with this pool's geometry and
  /// material, for compiling its pipeline ahead of first use (the pool
  /// itself draws nothing while empty).
  Node warmUpNode() {
    final probe = InstancedMesh(
      geometry: mesh.geometry,
      material: mesh.material,
    )..addInstance(vm.Matrix4.identity());
    return Node(name: '${node.name}_warm')
      ..addComponent(InstancedMeshComponent(probe))
      ..shadowCastingMode = ShadowCastingMode.off;
  }

  /// Call after spawning so the pool starts drawing again.
  void wake() {
    if (_isIdle) {
      _isIdle = false;
      node.visible = true;
    }
  }

  /// Writes the spawn-time color of particle [i] to its instance.
  void commitColor(int i) {
    _color.setValues(sim.red[i], sim.green[i], sim.blue[i], sim.alpha[i]);
    mesh.setInstanceColor(i, _color);
  }

  /// Advances the particles by [dt] seconds and moves their instances.
  void update(double dt) {
    if (_isIdle) return;
    sim.step(dt);
    mesh.updateInstanceTransforms(_writeTransforms, recomputeWinding: false);
    _writeFadingColors();
    if (sim.aliveCount == 0) {
      _isIdle = true;
      node.visible = false;
    }
  }

  // A transform's storage holds a 4x4 matrix column by column: entries 0-2,
  // 4-6 and 8-10 are the X, Y and Z axes (rotation times size), entries
  // 12-14 are the position, and entries 3, 7, 11 and 15 are 0, 0, 0, 1.
  void _writeTransforms(List<vm.Matrix4> transforms) {
    for (var i = 0; i < sim.capacity; i++) {
      final matrix = transforms[i].storage;
      if (sim.life[i] <= 0) {
        _writeZeroSizeAxes(matrix);
        continue;
      }
      final size = sim.sizeAt(i);
      if (spins) {
        _writeTurnedAxes(matrix, i, size);
      } else {
        _writeUprightAxes(matrix, size);
      }
      matrix[3] = 0;
      matrix[7] = 0;
      matrix[11] = 0;
      matrix[12] = sim.px[i];
      matrix[13] = sim.py[i];
      matrix[14] = sim.pz[i];
      matrix[15] = 1;
    }
  }

  // How a dead particle is hidden: scaled to nothing.
  static void _writeZeroSizeAxes(Float32List matrix) {
    matrix[0] = 0;
    matrix[1] = 0;
    matrix[2] = 0;
    matrix[4] = 0;
    matrix[5] = 0;
    matrix[6] = 0;
    matrix[8] = 0;
    matrix[9] = 0;
    matrix[10] = 0;
  }

  // Rotation about the particle's axis by its angle (Rodrigues' formula),
  // scaled by [size].
  void _writeTurnedAxes(Float32List matrix, int i, double size) {
    final x = sim.axisX[i], y = sim.axisY[i], z = sim.axisZ[i];
    final cosine = math.cos(sim.angle[i]), sine = math.sin(sim.angle[i]);
    final oneMinusCosine = 1.0 - cosine;
    matrix[0] = (oneMinusCosine * x * x + cosine) * size;
    matrix[1] = (oneMinusCosine * x * y + sine * z) * size;
    matrix[2] = (oneMinusCosine * x * z - sine * y) * size;
    matrix[4] = (oneMinusCosine * x * y - sine * z) * size;
    matrix[5] = (oneMinusCosine * y * y + cosine) * size;
    matrix[6] = (oneMinusCosine * y * z + sine * x) * size;
    matrix[8] = (oneMinusCosine * x * z + sine * y) * size;
    matrix[9] = (oneMinusCosine * y * z - sine * x) * size;
    matrix[10] = (oneMinusCosine * z * z + cosine) * size;
  }

  static void _writeUprightAxes(Float32List matrix, double size) {
    matrix[0] = size;
    matrix[1] = 0;
    matrix[2] = 0;
    matrix[4] = 0;
    matrix[5] = size;
    matrix[6] = 0;
    matrix[8] = 0;
    matrix[9] = 0;
    matrix[10] = size;
  }

  // Only fading particles change color after they are spawned.
  void _writeFadingColors() {
    for (var i = 0; i < sim.capacity; i++) {
      if (sim.life[i] > 0 && sim.fade[i] != 0) {
        _color.setValues(sim.red[i], sim.green[i], sim.blue[i], sim.alphaAt(i));
        mesh.setInstanceColor(i, _color);
      }
    }
  }
}

/// Builds a flat-shaded mesh from [points] and triangles ([faces] holds
/// three point indices per triangle, counter-clockwise seen from outside).
MeshGeometry buildFacetedGeometry(List<vm.Vector3> points, List<int> faces) {
  // Flat shading needs every triangle to own its three vertices, so that
  // each can carry that triangle's normal.
  final vertexCount = faces.length;
  final positions = Float32List(vertexCount * 3);
  final normals = Float32List(vertexCount * 3);
  for (var triangle = 0; triangle < vertexCount; triangle += 3) {
    final a = points[faces[triangle]];
    final b = points[faces[triangle + 1]];
    final c = points[faces[triangle + 2]];
    final faceNormal = (b - a).cross(c - a)..normalize();
    for (var corner = 0; corner < 3; corner++) {
      final point = points[faces[triangle + corner]];
      final offset = (triangle + corner) * 3;
      positions[offset] = point.x;
      positions[offset + 1] = point.y;
      positions[offset + 2] = point.z;
      normals[offset] = faceNormal.x;
      normals[offset + 1] = faceNormal.y;
      normals[offset + 2] = faceNormal.z;
    }
  }
  return MeshGeometry.fromArrays(positions: positions, normals: normals);
}
