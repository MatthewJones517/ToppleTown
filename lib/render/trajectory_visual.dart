import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/visuals.dart';

/// The aiming arc: a string of glowing dots that march along the predicted
/// path all the way to where the rock is expected to arrive, with one
/// larger dot standing on that spot.
///
/// The camera looks along the arc from behind the slingshot, so dots spaced
/// evenly along the flight would pile into a solid bar at the far end,
/// which is the end the player is judging. They are spaced evenly as the
/// eye sees them instead, and sized by their distance, so the arc reads as
/// the same dotted line from the pouch to the target.
class StylizedTrajectory implements TrajectoryVisual {
  StylizedTrajectory(Material material)
    : _mesh = InstancedMesh(
        geometry: IcosphereGeometry(radius: 0.5, subdivisions: 2),
        material: material,
      ) {
    final zero = vm.Matrix4.zero();
    for (var i = 0; i < _dots; i++) {
      _mesh.addInstance(zero);
      // The colors never change: full strength near the pouch, a little
      // softer toward the far end, and the end marker solid.
      _color.a = i == _dots - 1 ? 1.0 : 0.92;
      _mesh.setInstanceColor(i, _color);
    }
    node
      ..addComponent(InstancedMeshComponent(_mesh))
      ..shadowCastingMode = ShadowCastingMode.off
      ..visible = false;
  }

  static const int _dots = 40;

  /// Gap between dots and width of a dot at the pouch end, at the far end,
  /// and of the end marker, all as angles seen from the eye (radians: 0.01
  /// is about 17 pixels of a 900 pixel view through a 30 degree lens).
  static const double _gap = 0.0165;
  static const double _nearSize = 0.0088;
  static const double _farSize = 0.0064;
  static const double _endSize = 0.0105;

  /// Dots per second that pass any point of the arc.
  static const double _marchRate = 2.2;

  final Node node = Node(name: 'trajectory');
  final InstancedMesh _mesh;
  final List<vm.Vector3> _points = [];

  /// How far along the arc each point is, as the eye sees it (radians).
  Float32List _seen = Float32List(64);
  final vm.Vector3 _eye = vm.Vector3(0, 5, 12);
  int _count = 0;
  double _phase = 0;
  bool _shown = false;
  final vm.Vector4 _color = vm.Vector4(1, 1, 1, 1);

  /// A throwaway node that draws one dot, for compiling the dots' pipeline
  /// ahead of the first aim.
  Node warmUpNode() {
    final probe = InstancedMesh(geometry: _mesh.geometry, material: _mesh.material)
      ..addInstance(vm.Matrix4.identity());
    return Node(name: 'trajectory_warm')
      ..addComponent(InstancedMeshComponent(probe))
      ..shadowCastingMode = ShadowCastingMode.off;
  }

  @override
  void show(List<vm.Vector3> points) {
    // Copy into our own storage; the caller may reuse its list.
    while (_points.length < points.length) {
      _points.add(vm.Vector3.zero());
    }
    if (_seen.length < points.length) _seen = Float32List(points.length);
    _count = points.length;
    for (var i = 0; i < _count; i++) {
      _points[i].setFrom(points[i]);
    }
    _shown = _count >= 2;
    node.visible = _shown;
    if (_shown) _write();
  }

  @override
  void hide() {
    _shown = false;
    node.visible = false;
  }

  /// Marches the dots; [dt] in real seconds, [eye] where the camera is.
  void update(double dt, vm.Vector3 eye) {
    _eye.setFrom(eye);
    if (!_shown) return;
    _phase = (_phase + dt * _marchRate) % 1.0;
    _write();
  }

  void _write() {
    final last = _count - 1;
    final ex = _eye.x, ey = _eye.y, ez = _eye.z;
    // Length of the arc as the eye sees it: the turn of the line of sight
    // from each point to the next, added up.
    var px = 0.0, py = 0.0, pz = 0.0;
    var total = 0.0;
    for (var i = 0; i <= last; i++) {
      final p = _points[i];
      var dx = p.x - ex, dy = p.y - ey, dz = p.z - ez;
      final d = math.sqrt(dx * dx + dy * dy + dz * dz);
      if (d > 1e-6) {
        dx /= d;
        dy /= d;
        dz /= d;
      }
      if (i > 0) {
        final cx = dx - px, cy = dy - py, cz = dz - pz;
        total += math.sqrt(cx * cx + cy * cy + cz * cz);
      }
      _seen[i] = total;
      px = dx;
      py = dy;
      pz = dz;
    }
    // The last instance is the end marker; the rest march along the arc
    // one gap apart (closer when the arc is too long for them all).
    const marching = _dots - 1;
    final gap = math.max(_gap, total / (marching - 1));
    _mesh.updateInstanceTransforms((transforms) {
      var k = 0;
      for (var i = 0; i < marching; i++) {
        final m = transforms[i].storage;
        final s = (i + _phase) * gap;
        if (s >= total) {
          m[0] = 0;
          m[5] = 0;
          m[10] = 0;
          continue;
        }
        while (k < last - 1 && _seen[k + 1] <= s) {
          k++;
        }
        final span = _seen[k + 1] - _seen[k];
        final u = span > 1e-9 ? (s - _seen[k]) / span : 0.0;
        final a = _points[k], b = _points[k + 1];
        final x = a.x + (b.x - a.x) * u;
        final y = a.y + (b.y - a.y) * u;
        final z = a.z + (b.z - a.z) * u;
        final away = math.sqrt(
          (x - ex) * (x - ex) + (y - ey) * (y - ey) + (z - ez) * (z - ez),
        );
        // Grow in at the pouch and melt into the end marker.
        final grow = math.min(1.0, s / gap);
        final land = math.min(1.0, (total - s) / gap);
        final size =
            away *
            (_nearSize + (_farSize - _nearSize) * s / total) *
            grow *
            land;
        m[0] = size;
        m[5] = size;
        m[10] = size;
        m[12] = x;
        m[13] = y;
        m[14] = z;
        m[15] = 1;
      }
      final end = _points[last];
      final away = math.sqrt(
        (end.x - ex) * (end.x - ex) +
            (end.y - ey) * (end.y - ey) +
            (end.z - ez) * (end.z - ez),
      );
      final m = transforms[marching].storage;
      final size = away * _endSize;
      m[0] = size;
      m[5] = size;
      m[10] = size;
      m[12] = end.x;
      m[13] = end.y;
      m[14] = end.z;
      m[15] = 1;
    }, recomputeWinding: false);
  }
}
