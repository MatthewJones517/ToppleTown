import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'kit_assets.dart';
import 'outline.dart';
import 'toon_materials.dart';

/// Asset ids whose meshes never get an outline hull: distant backdrop and
/// tiny scattered things, where a line would only add noise.
const Set<String> _noOutlineAssets = {
  'cloud_a',
  'cloud_b',
  'cloud_c',
  'hill_a',
  'hill_b',
  'mountain_far',
  'grass_tuft',
  'flower_a',
  'flower_b',
};

/// One drawable piece of a kit model.
class KitPart {
  KitPart(this.geometry, this.material, this.transform, {required this.isOutline});

  final Geometry geometry;
  final Material material;

  /// Placement relative to the model's root.
  final vm.Matrix4 transform;

  /// Whether this piece is the dark outline hull of another piece.
  final bool isOutline;
}

/// The art kit, loaded once: every model as a template whose materials have
/// been replaced by the toon materials (keyed on the kit's material names)
/// and whose meshes carry an outline hull. Instances are cheap clones that
/// share geometry and materials.
class KitLibrary {
  KitLibrary(this.materials);

  final ToonMaterials materials;
  final Map<String, Node> _templates = {};

  /// Whether new templates get outline hulls. Set before [load].
  bool outlines = true;

  bool has(String id) => _templates.containsKey(id);

  Iterable<String> get ids => _templates.keys;

  /// Loads every kit model and prepares its materials. A model that fails
  /// to load is logged and left out; callers fall back to a primitive.
  Future<void> load({void Function(double progress)? onProgress}) async {
    await materials.load();
    var done = 0;
    final total = kitLoaders.length;
    await Future.wait([
      for (final entry in kitLoaders.entries)
        entry
            .value()
            .then<void>(
              (node) => _templates[entry.key] = node,
              onError: (Object error) {
                debugPrint(
                  '[render] WARNING: model "${entry.key}" did not load '
                  '($error); a primitive stands in for it',
                );
              },
            )
            .whenComplete(() {
              done++;
              onProgress?.call(0.8 * done / total);
            }),
    ]);

    // One toon material per kit material name, colored from the models.
    final colors = <String, vm.Vector4>{};
    for (final template in _templates.values) {
      _visitPrimitives(template, (node, primitive) {
        final source = primitive.material;
        final color = source is PhysicallyBasedMaterial
            ? source.baseColorFactor
            : source is UnlitMaterial
            ? source.baseColorFactor
            : vm.Vector4(1, 1, 1, 1);
        colors.putIfAbsent(_materialKey(source), () => color.clone());
      });
    }
    var made = 0;
    for (final entry in colors.entries) {
      await materials.ensure(entry.key, entry.value);
      made++;
      onProgress?.call(0.8 + 0.2 * made / colors.length);
    }

    for (final entry in _templates.entries) {
      _prepare(entry.key, entry.value);
    }
    debugPrint(
      '[render] kit loaded: ${_templates.length}/$total models, '
      '${colors.length} materials',
    );
  }

  static String _materialKey(Material material) =>
      material.name.isEmpty ? 'mat_unnamed' : material.name;

  static void _visitPrimitives(
    Node node,
    void Function(Node node, MeshPrimitive primitive) visit,
  ) {
    final mesh = node.mesh;
    if (mesh != null) {
      for (final primitive in mesh.primitives) {
        visit(node, primitive);
      }
    }
    for (final child in node.children) {
      _visitPrimitives(child, visit);
    }
  }

  void _prepare(String id, Node template) {
    final wantsOutline = outlines && !_noOutlineAssets.contains(id);
    void walk(Node node) {
      final mesh = node.mesh;
      if (mesh != null) {
        final outlined = <MeshPrimitive>[];
        for (final primitive in mesh.primitives) {
          final key = _materialKey(primitive.material);
          final toon = materials[key];
          if (toon == null) continue;
          primitive.material = toon;
          if (wantsOutline && recipeFor(key).outlined) outlined.add(primitive);
        }
        if (outlined.isNotEmpty) {
          bakeOutlineNormals(mesh);
          for (final primitive in outlined) {
            mesh.primitives.add(
              MeshPrimitive(primitive.geometry, materials.outline)
                ..castsShadow = false,
            );
          }
        }
      }
      for (final child in node.children) {
        walk(child);
      }
    }

    walk(template);
  }

  /// A new instance of model [id], or null when the model is missing.
  ///
  /// The result is a fresh node at identity that parents the cloned model,
  /// so the caller owns its transform outright.
  Node? instance(String id, {String? name}) {
    final template = _templates[id];
    if (template == null) return null;
    final clone = template.clone();
    _fixOutlineFlags(clone);
    return Node(name: name ?? id)..add(clone);
  }

  // Node.clone() copies a mesh's primitives without their flags, so the
  // outline hulls of a clone would cast shadows again.
  void _fixOutlineFlags(Node node) {
    final mesh = node.mesh;
    if (mesh != null) {
      for (final primitive in mesh.primitives) {
        if (identical(primitive.material, materials.outline)) {
          primitive.castsShadow = false;
        }
      }
    }
    for (final child in node.children) {
      _fixOutlineFlags(child);
    }
  }

  /// Every drawable piece of model [id] with its transform relative to the
  /// instance root, for callers that draw a model instanced. Empty when the
  /// model is missing.
  List<KitPart> parts(String id) {
    final template = _templates[id];
    if (template == null) return const [];
    final out = <KitPart>[];
    void walk(Node node, vm.Matrix4 parent) {
      final world = parent * node.localTransform;
      final mesh = node.mesh;
      if (mesh != null) {
        for (final primitive in mesh.primitives) {
          out.add(
            KitPart(
              primitive.geometry,
              primitive.material,
              world,
              isOutline: identical(primitive.material, materials.outline),
            ),
          );
        }
      }
      for (final child in node.children) {
        walk(child, world);
      }
    }

    walk(template, vm.Matrix4.identity());
    return out;
  }

  /// The first mesh found under model [id]'s template, for callers that
  /// draw a model instanced. Null when the model is missing.
  Mesh? firstMesh(String id) {
    final template = _templates[id];
    if (template == null) return null;
    Mesh? found;
    void walk(Node node) {
      if (found != null) return;
      found = node.mesh;
      if (found != null) return;
      for (final child in node.children) {
        walk(child);
      }
    }

    walk(template);
    return found;
  }

  /// World transform of the first mesh node under model [id]'s template,
  /// relative to the template root.
  vm.Matrix4 firstMeshTransform(String id) {
    final template = _templates[id];
    if (template == null) return vm.Matrix4.identity();
    vm.Matrix4? found;
    void walk(Node node, vm.Matrix4 parent) {
      if (found != null) return;
      final world = parent * node.localTransform;
      if (node.mesh != null) {
        found = world;
        return;
      }
      for (final child in node.children) {
        walk(child, world);
      }
    }

    walk(template, vm.Matrix4.identity());
    return found ?? vm.Matrix4.identity();
  }
}
