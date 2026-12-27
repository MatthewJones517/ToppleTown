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
      size0 = Float32List(capacity),
      size1 = Float32List(capacity),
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

  final Float32List px, py, pz;
  final Float32List vx, vy, vz;

  /// Seconds lived, and seconds to live; a slot is free when life is 0.
  final Float32List age, life;
  final Float32List size0, size1;

  /// Downward acceleration in m/s² (negative floats upward).
  final Float32List gravity;

  /// Velocity lost per second, as a rate.
  final Float32List drag;

  /// Share of vertical speed kept when hitting the ground; 0 passes through.
  final Float32List bounce;

  final Float32List axisX, axisY, axisZ;
  final Float32List angle, spin;
  final Float32List red, green, blue, alpha;

  /// 1 when the particle's alpha fades to 0 over its life.
  final Uint8List fade;

  /// Index into [SizeCurve.values].
  final Uint8List curve;

  int _next = 0;
  int _alive = 0;

  int get aliveCount => _alive;

  /// Claims a slot and gives it defaults; the caller then fills in the
  /// fields it cares about. Never fails: a full pool recycles its oldest.
  int spawn({
    required double x,
    required double y,
    required double z,
    required double lifetime,
    required double size,
  }) {
    final i = _next;
    _next = (_next + 1) % capacity;
    if (life[i] <= 0) _alive++;
    px[i] = x;
    py[i] = y;
    pz[i] = z;
    vx[i] = 0;
    vy[i] = 0;
    vz[i] = 0;
    age[i] = 0;
    life[i] = lifetime;
    size0[i] = size;
    size1[i] = size;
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
    if (_alive == 0) return;
    for (var i = 0; i < capacity; i++) {
      final l = life[i];
      if (l <= 0) continue;
      final a = age[i] + dt;
      if (a >= l) {
        life[i] = 0;
        _alive--;
        continue;
      }
      age[i] = a;
      vy[i] -= gravity[i] * dt;
      final keep = 1.0 / (1.0 + drag[i] * dt);
      vx[i] *= keep;
      vy[i] *= keep;
      vz[i] *= keep;
      px[i] += vx[i] * dt;
      py[i] += vy[i] * dt;
      pz[i] += vz[i] * dt;
      angle[i] += spin[i] * dt;
      final b = bounce[i];
      if (b > 0) {
        final floor = sizeAt(i) * 0.5;
        if (py[i] < floor && vy[i] < 0) {
          py[i] = floor;
          vy[i] = -vy[i] * b;
          vx[i] *= 0.6;
          vz[i] *= 0.6;
          spin[i] *= 0.55;
          // Too slow to hop again: lie still.
          if (vy[i] < 0.6) {
            vy[i] = 0;
            gravity[i] = 0;
            vx[i] = 0;
            vz[i] = 0;
            spin[i] = 0;
            bounce[i] = 0;
          }
        }
      }
    }
  }

  /// Current size of particle [i] (its mesh is scaled uniformly by this).
  double sizeAt(int i) {
    final t = age[i] / life[i];
    switch (curve[i]) {
      case 0:
        // Out-back ease over the first sixth, shrink over the last half.
        final u = math.min(t / 0.16, 1.0) - 1.0;
        final popIn = 1.0 + 2.4 * u * u * u + 1.4 * u * u;
        final v = ((t - 0.5) / 0.5).clamp(0.0, 1.0);
        return (size0[i] + (size1[i] - size0[i]) * t) * popIn * (1.0 - v * v);
      case 1:
        final v = ((t - 0.72) / 0.28).clamp(0.0, 1.0);
        return size0[i] * (1.0 - v * v);
      default:
        final u = 1.0 - t;
        return size0[i] + (size1[i] - size0[i]) * (1.0 - u * u * u);
    }
  }

  /// Current alpha of particle [i].
  double alphaAt(int i) {
    if (fade[i] == 0) return alpha[i];
    final u = 1.0 - age[i] / life[i];
    return alpha[i] * u * u;
  }

  /// Kills every particle.
  void clear() {
    life.fillRange(0, capacity, 0);
    _alive = 0;
  }
}

/// Draws a [ParticleSim] as one instanced mesh: one draw call however many
/// particles are alive, and no per-frame allocation.
class ParticlePool {
  ParticlePool(
    String name,
    int capacity, {
    required Geometry geometry,
    required Material material,
    this.spins = true,
  }) : sim = ParticleSim(capacity),
       mesh = InstancedMesh(geometry: geometry, material: material),
       node = Node(name: name) {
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
  bool _idle = true;

  /// A throwaway node that draws one particle with this pool's geometry and
  /// material, for compiling its pipeline ahead of first use (the pool
  /// itself draws nothing while empty).
  Node warmUpNode() {
    final probe = InstancedMesh(geometry: mesh.geometry, material: mesh.material)
      ..addInstance(vm.Matrix4.identity());
    return Node(name: '${node.name}_warm')
      ..addComponent(InstancedMeshComponent(probe))
      ..shadowCastingMode = ShadowCastingMode.off;
  }

  /// Call after spawning so the pool starts drawing again.
  void wake() {
    if (_idle) {
      _idle = false;
      node.visible = true;
    }
  }

  /// Writes the spawn-time color of particle [i] to its instance.
  void commitColor(int i) {
    _color.setValues(sim.red[i], sim.green[i], sim.blue[i], sim.alpha[i]);
    mesh.setInstanceColor(i, _color);
  }

  void update(double dt) {
    if (_idle) return;
    sim.step(dt);
    final s = sim;
    mesh.updateInstanceTransforms((transforms) {
      for (var i = 0; i < s.capacity; i++) {
        final m = transforms[i].storage;
        if (s.life[i] <= 0) {
          m[0] = 0;
          m[1] = 0;
          m[2] = 0;
          m[4] = 0;
          m[5] = 0;
          m[6] = 0;
          m[8] = 0;
          m[9] = 0;
          m[10] = 0;
          continue;
        }
        final size = s.sizeAt(i);
        if (spins) {
          // Rotation about the particle's axis by its angle (Rodrigues).
          final x = s.axisX[i], y = s.axisY[i], z = s.axisZ[i];
          final c = math.cos(s.angle[i]), sn = math.sin(s.angle[i]);
          final t = 1.0 - c;
          m[0] = (t * x * x + c) * size;
          m[1] = (t * x * y + sn * z) * size;
          m[2] = (t * x * z - sn * y) * size;
          m[4] = (t * x * y - sn * z) * size;
          m[5] = (t * y * y + c) * size;
          m[6] = (t * y * z + sn * x) * size;
          m[8] = (t * x * z + sn * y) * size;
          m[9] = (t * y * z - sn * x) * size;
          m[10] = (t * z * z + c) * size;
        } else {
          m[0] = size;
          m[1] = 0;
          m[2] = 0;
          m[4] = 0;
          m[5] = size;
          m[6] = 0;
          m[8] = 0;
          m[9] = 0;
          m[10] = size;
        }
        m[3] = 0;
        m[7] = 0;
        m[11] = 0;
        m[12] = s.px[i];
        m[13] = s.py[i];
        m[14] = s.pz[i];
        m[15] = 1;
      }
    }, recomputeWinding: false);
    for (var i = 0; i < s.capacity; i++) {
      if (s.life[i] > 0 && s.fade[i] != 0) {
        _color.setValues(s.red[i], s.green[i], s.blue[i], s.alphaAt(i));
        mesh.setInstanceColor(i, _color);
      }
    }
    if (s.aliveCount == 0) {
      _idle = true;
      node.visible = false;
    }
  }
}

/// Builds a flat-shaded mesh from [points] and triangles ([faces] holds
/// three point indices per triangle, counter-clockwise seen from outside).
MeshGeometry buildFacetedGeometry(List<vm.Vector3> points, List<int> faces) {
  final count = faces.length;
  final positions = Float32List(count * 3);
  final normals = Float32List(count * 3);
  for (var f = 0; f < count; f += 3) {
    final a = points[faces[f]], b = points[faces[f + 1]], c = points[faces[f + 2]];
    final n = (b - a).cross(c - a)..normalize();
    for (var k = 0; k < 3; k++) {
      final p = points[faces[f + k]];
      final o = (f + k) * 3;
      positions[o] = p.x;
      positions[o + 1] = p.y;
      positions[o + 2] = p.z;
      normals[o] = n.x;
      normals[o + 1] = n.y;
      normals[o + 2] = n.z;
    }
  }
  return MeshGeometry.fromArrays(positions: positions, normals: normals);
}
