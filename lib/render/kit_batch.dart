import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'kit_library.dart';

/// Many copies of one kit model drawn with one draw call per material:
/// the way set dressing (trees, fences, grass) is put on screen.
///
/// Copies are placed once and never move. Scale them uniformly only.
class KitBatch {
  KitBatch(
    KitLibrary kit,
    this.id, {
    bool castsShadows = true,
    bool outlines = true,
  }) : node = Node(name: 'batch_$id') {
    final parts = kit.parts(id);
    if (parts.isEmpty) {
      debugPrint(
        '[render] WARNING: no model "$id"; leaving it out of the stage',
      );
    }
    for (final part in parts) {
      if (part.isOutline && !outlines) continue;
      final mesh = InstancedMesh(
        geometry: part.geometry,
        material: part.material,
      );
      final child = Node(name: '${id}_${_parts.length}')
        ..addComponent(InstancedMeshComponent(mesh))
        ..shadowStatic = true
        ..shadowCastingMode = castsShadows && !part.isOutline
            ? ShadowCastingMode.on
            : ShadowCastingMode.off;
      node.add(child);
      _parts.add((mesh, part.transform));
    }
  }

  final String id;

  /// Parent of the batch's draws. Add it to the scene once.
  final Node node;

  /// One instanced draw per piece of the model, with that piece's placement
  /// inside the model.
  final List<(InstancedMesh, vm.Matrix4)> _parts = [];
  int _copyCount = 0;

  /// How many copies have been added.
  int get count => _copyCount;

  bool get isEmpty => _parts.isEmpty;

  /// Adds one copy at [transform], tinted by [color] (linear, multiplies the
  /// model's own colors).
  void add(vm.Matrix4 transform, {vm.Vector4? color}) {
    for (final (mesh, placementInModel) in _parts) {
      mesh.addInstance(transform * placementInModel, color: color);
    }
    _copyCount++;
  }

  /// Adds one copy standing at ([x], [y], [z]), turned by [yaw] radians
  /// about the vertical and scaled uniformly by [scale].
  void place(
    double x,
    double y,
    double z, {
    double yaw = 0,
    double scale = 1,
    vm.Vector4? color,
  }) {
    final transform = vm.Matrix4.compose(
      vm.Vector3(x, y, z),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), yaw),
      vm.Vector3.all(scale),
    );
    add(transform, color: color);
  }
}
