import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../render/kit_library.dart';
import '../render/toon_materials.dart';
import 'dev_args.dart';

/// Content and cameras of the look harness.
///
/// Scenarios (--scenario=NAME):
///   kit        every model of the art kit on a grid
class LookScene {
  LookScene(this.args);

  final DevArgs args;
  final Scene scene = Scene();
  late PerspectiveCamera camera;
  final KitLibrary kit = KitLibrary(ToonMaterials());
  double time = 0;

  Future<void> load({void Function(double progress)? onProgress}) async {
    await Scene.initializeStaticResources();
    await kit.load(onProgress: onProgress);
    scene.directionalLight = DirectionalLight(
      direction: vm.Vector3(0.45, -1.0, -0.6),
      intensity: 3.0,
      castsShadow: true,
      shadowMaxDistance: 80,
    );
    final ground = Node(
      name: 'ground',
      mesh: Mesh(
        PlaneGeometry(width: 200, depth: 200),
        PhysicallyBasedMaterial()
          ..baseColorFactor = vm.Vector4(0.25, 0.45, 0.15, 1)
          ..metallicFactor = 0
          ..roughnessFactor = 1,
      ),
    );
    scene.add(ground);
    _buildKit();
  }

  void _buildKit() {
    final ids = kit.ids.toList()..sort();
    var x = -14.0;
    var z = 0.0;
    var rowDepth = 0.0;
    for (final id in ids) {
      final node = kit.instance(id)!;
      final bounds = node.combinedLocalBounds;
      final width = bounds == null ? 1.0 : bounds.max.x - bounds.min.x;
      final depth = bounds == null ? 1.0 : bounds.max.z - bounds.min.z;
      final minY = bounds == null ? 0.0 : bounds.min.y;
      if (width > 15) continue;
      if (x + width > 16) {
        x = -14.0;
        z -= rowDepth + 1.0;
        rowDepth = 0;
      }
      node.position = vm.Vector3(x + width / 2, -minY, z);
      scene.add(node);
      x += width + 0.6;
      if (depth > rowDepth) rowDepth = depth;
    }
    final sub = args.extra.firstWhere(
      (e) => e.startsWith('--view='),
      orElse: () => '--view=0',
    );
    final view = int.tryParse(sub.substring(7)) ?? 0;
    final views = [
      (vm.Vector3(0, 9, 14), vm.Vector3(0, 0, -6)),
      (vm.Vector3(-8, 3, 5), vm.Vector3(-8, 0.5, 0)),
      (vm.Vector3(4, 3, 5), vm.Vector3(4, 0.5, 0)),
      (vm.Vector3(-8, 4, 1), vm.Vector3(-8, 0.5, -5)),
      (vm.Vector3(4, 4, 1), vm.Vector3(4, 0.5, -5)),
      (vm.Vector3(0, 8, -2), vm.Vector3(0, 2, -14)),
    ];
    final (eye, target) = views[view.clamp(0, views.length - 1)];
    camera = PerspectiveCamera(position: eye, target: target);
    debugPrint('[look] kit grid ends at z=$z');
  }

  void onFirstFrame() {}

  void tick(double dt) {
    time += dt;
    scene.update(dt);
  }
}
