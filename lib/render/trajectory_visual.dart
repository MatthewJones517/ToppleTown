import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/visuals.dart';

/// The aiming arc: a string of glowing dots that march along the predicted
/// path, shrinking and fading toward its far end.
class StylizedTrajectory implements TrajectoryVisual {
  StylizedTrajectory(Material material)
    : _mesh = InstancedMesh(
        geometry: IcosphereGeometry(radius: 0.5, subdivisions: 2),
        material: material,
      ) {
    final zero = vm.Matrix4.zero();
    for (var i = 0; i < _dots; i++) {
      _mesh.addInstance(zero);
    }
    node
      ..addComponent(InstancedMeshComponent(_mesh))
      ..shadowCastingMode = ShadowCastingMode.off
      ..visible = false;
  }

  static const int _dots = 40;

  /// Dots per second that pass any point of the arc.
  static const double _marchRate = 2.2;

  final Node node = Node(name: 'trajectory');
  final InstancedMesh _mesh;
  final List<vm.Vector3> _points = [];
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

  /// Marches the dots; [dt] in real seconds.
  void update(double dt) {
    if (!_shown) return;
    _phase = (_phase + dt * _marchRate) % 1.0;
    _write();
  }

  void _write() {
    final last = _count - 1;
    // One dot per path point, capped; each slides toward the next point.
    final step = math.max(1.0, last / (_dots - 1));
    _mesh.updateInstanceTransforms((transforms) {
      for (var i = 0; i < _dots; i++) {
        final m = transforms[i].storage;
        final f = (i + _phase) * step;
        if (f >= last) {
          m[0] = 0;
          m[5] = 0;
          m[10] = 0;
          continue;
        }
        final k = f.floor();
        final u = f - k;
        final a = _points[k], b = _points[k + 1];
        final t = f / last;
        // Grow in at the pouch, shrink along the arc.
        final grow = math.min(1.0, f / step);
        final size = (0.22 - 0.15 * t) * grow;
        m[0] = size;
        m[5] = size;
        m[10] = size;
        m[12] = a.x + (b.x - a.x) * u;
        m[13] = a.y + (b.y - a.y) * u;
        m[14] = a.z + (b.z - a.z) * u;
        m[15] = 1;
      }
    }, recomputeWinding: false);
    for (var i = 0; i < _dots; i++) {
      final t = ((i + _phase) * step / last).clamp(0.0, 1.0);
      final fade = 1.0 - t;
      _color.a = (0.95 * fade * (2.0 - fade)).clamp(0.0, 1.0);
      _mesh.setInstanceColor(i, _color);
    }
  }
}
