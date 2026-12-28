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
  KitPart(
    this.geometry,
    this.material,
    this.transform, {
    required this.isOutline,
  });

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

  /// How [load] splits its progress: reading the models comes first, making
  /// their materials second.
  static const double _modelsProgressShare = 0.8;
  static const double _materialsProgressShare = 0.2;

  bool has(String id) => _templates.containsKey(id);

  Iterable<String> get ids => _templates.keys;

  /// Loads every kit model and prepares its materials. A model that fails
  /// to load is logged and left out; callers fall back to a primitive.
  Future<void> load({void Function(double progress)? onProgress}) async {
    await materials.load();
    await _loadTemplates(onProgress);
    final colors = _collectMaterialColors();
    await _createToonMaterials(colors, onProgress);
    for (final MapEntry(key: id, value: template) in _templates.entries) {
      _prepareTemplate(id, template);
    }
    debugPrint(
      '[render] kit loaded: ${_templates.length}/${kitLoaders.length} models, '
      '${colors.length} materials',
    );
  }

  Future<void> _loadTemplates(
    void Function(double progress)? onProgress,
  ) async {
    var doneCount = 0;
    final totalCount = kitLoaders.length;
    await Future.wait([
      for (final MapEntry(key: id, value: loadModel) in kitLoaders.entries)
        loadModel()
            .then<void>(
              (node) => _templates[id] = node,
              onError: (Object error) {
                debugPrint(
                  '[render] WARNING: model "$id" did not load '
                  '($error); a primitive stands in for it',
                );
              },
            )
            .whenComplete(() {
              doneCount++;
              onProgress?.call(_modelsProgressShare * doneCount / totalCount);
            }),
    ]);
  }

  // The base color the models give each kit material name. The first model
  // to use a name decides.
  Map<String, vm.Vector4> _collectMaterialColors() {
    final colors = <String, vm.Vector4>{};
    for (final template in _templates.values) {
      _visitMeshes(template, (mesh) {
        for (final primitive in mesh.primitives) {
          final source = primitive.material;
          final color = _baseColorOf(source);
          colors.putIfAbsent(_kitMaterialName(source), () => color.clone());
        }
      });
    }
    return colors;
  }

  static vm.Vector4 _baseColorOf(Material material) {
    if (material is PhysicallyBasedMaterial) return material.baseColorFactor;
    if (material is UnlitMaterial) return material.baseColorFactor;
    // Any other kind of material has no base color to read: use white.
    return vm.Vector4(1, 1, 1, 1);
  }

  // One toon material per kit material name, colored from the models.
  Future<void> _createToonMaterials(
    Map<String, vm.Vector4> colors,
    void Function(double progress)? onProgress,
  ) async {
    var madeCount = 0;
    for (final MapEntry(key: name, value: color) in colors.entries) {
      await materials.ensure(name, color);
      madeCount++;
      onProgress?.call(
        _modelsProgressShare +
            _materialsProgressShare * madeCount / colors.length,
      );
    }
  }

  static String _kitMaterialName(Material material) =>
      material.name.isEmpty ? 'mat_unnamed' : material.name;

  // Calls [visit] for the mesh of [node], if it has one, and then for the
  // meshes of everything below it.
  static void _visitMeshes(Node node, void Function(Mesh mesh) visit) {
    final mesh = node.mesh;
    if (mesh != null) visit(mesh);
    for (final child in node.children) {
      _visitMeshes(child, visit);
    }
  }

  void _prepareTemplate(String id, Node template) {
    final wantsOutline = outlines && !_noOutlineAssets.contains(id);
    _visitMeshes(
      template,
      (mesh) => _swapInToonMaterials(mesh, wantsOutline: wantsOutline),
    );
  }

  // Replaces the materials the model came with by their toon versions and,
  // when [wantsOutline], adds an outline hull for each primitive whose
  // material is drawn outlined.
  void _swapInToonMaterials(Mesh mesh, {required bool wantsOutline}) {
    final outlinedPrimitives = <MeshPrimitive>[];
    for (final primitive in mesh.primitives) {
      final name = _kitMaterialName(primitive.material);
      final toon = materials[name];
      if (toon == null) continue;
      primitive.material = toon;
      if (wantsOutline && recipeFor(name).isOutlined) {
        outlinedPrimitives.add(primitive);
      }
    }
    if (outlinedPrimitives.isEmpty) return;

    // A hull is the same geometry drawn once more with the outline material.
    bakeOutlineNormals(mesh);
    for (final primitive in outlinedPrimitives) {
      mesh.primitives.add(
        MeshPrimitive(primitive.geometry, materials.outline)
          ..castsShadow = false,
      );
    }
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
    _visitMeshes(node, (mesh) {
      for (final primitive in mesh.primitives) {
        if (identical(primitive.material, materials.outline)) {
          primitive.castsShadow = false;
        }
      }
    });
  }

  /// Every drawable piece of model [id] with its transform relative to the
  /// instance root, for callers that draw a model instanced. Empty when the
  /// model is missing.
  List<KitPart> parts(String id) {
    final template = _templates[id];
    if (template == null) return const [];
    final parts = <KitPart>[];
    void collect(Node node, vm.Matrix4 parentTransform) {
      final transformInModel = parentTransform * node.localTransform;
      final mesh = node.mesh;
      if (mesh != null) {
        for (final primitive in mesh.primitives) {
          parts.add(
            KitPart(
              primitive.geometry,
              primitive.material,
              transformInModel,
              isOutline: identical(primitive.material, materials.outline),
            ),
          );
        }
      }
      for (final child in node.children) {
        collect(child, transformInModel);
      }
    }

    collect(template, vm.Matrix4.identity());
    return parts;
  }

  /// The first mesh found under model [id]'s template, for callers that
  /// draw a model instanced. Null when the model is missing.
  Mesh? firstMesh(String id) {
    final template = _templates[id];
    if (template == null) return null;
    Mesh? found;
    void search(Node node) {
      if (found != null) return;
      found = node.mesh;
      if (found != null) return;
      for (final child in node.children) {
        search(child);
      }
    }

    search(template);
    return found;
  }

  /// World transform of the first mesh node under model [id]'s template,
  /// relative to the template root.
  vm.Matrix4 firstMeshTransform(String id) {
    final template = _templates[id];
    if (template == null) return vm.Matrix4.identity();
    vm.Matrix4? found;
    void search(Node node, vm.Matrix4 parentTransform) {
      if (found != null) return;
      final transformInModel = parentTransform * node.localTransform;
      if (node.mesh != null) {
        found = transformInModel;
        return;
      }
      for (final child in node.children) {
        search(child, transformInModel);
      }
    }

    search(template, vm.Matrix4.identity());
    return found ?? vm.Matrix4.identity();
  }
}
