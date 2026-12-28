import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// How one kit material name is shaded. The names (mat_wood_light, mat_glass,
/// ...) are the contract with the art kit; colors come from the models.
@immutable
class ToonRecipe {
  const ToonRecipe({
    this.terminator = 0.1,
    this.softness = 0.06,
    this.band2 = 0.1,
    this.rimStrength = 0.3,
    this.rimColor = const [1.0, 0.94, 0.8],
    this.shadowTint = const [0.9, 0.92, 1.12],
    this.specStrength = 0.0,
    this.specSize = 0.93,
    this.metal = 0.0,
    this.gloss = 0.0,
    this.glow = 0.0,
    this.depthLayer = 0,
    this.isGlass = false,
    this.opacity = 1.0,
    this.isOutlined = true,
    this.colorScale = 1.0,
  });

  /// Where the lit band starts, as the cosine between normal and light.
  final double terminator;

  /// Half width of the blend between the bands.
  final double softness;

  /// How much darker the middle band is than the brightest one.
  final double band2;

  /// Strength and linear color of the rim light: the bright edge a lit
  /// surface shows where it curves away from the camera.
  final double rimStrength;
  final List<double> rimColor;

  /// Multiplies the sky-lit ambient, which is all a shadowed area gets.
  final List<double> shadowTint;

  /// Strength and tightness (cosine threshold) of the highlight blob.
  final double specStrength;
  final double specSize;

  /// 1 shades with the three-tone cartoon metal reflection.
  final double metal;

  /// How much of the sky's mirror reflection is added.
  final double gloss;

  /// Self-illumination as a multiple of the base color.
  final double glow;

  /// Wins against lower layers where two surfaces share a plane (face
  /// features sit a millimetre off the head).
  final int depthLayer;

  /// Translucent glass body: drawn blended, with a bright fresnel edge.
  final bool isGlass;

  /// How solid a glass body looks away from its edges: 0 is invisible, 1 is
  /// opaque. Only glass uses it.
  final double opacity;

  /// Whether meshes with this material get the dark outline hull.
  final bool isOutlined;

  /// Multiplies the model's base color.
  final double colorScale;
}

const ToonRecipe _standard = ToonRecipe();

const ToonRecipe _foliage = ToonRecipe(
  terminator: -0.05,
  softness: 0.22,
  band2: 0.16,
  rimStrength: 0.22,
  rimColor: [1.0, 1.0, 0.7],
  shadowTint: [0.78, 1.05, 0.95],
);

const ToonRecipe _cloth = ToonRecipe(softness: 0.09, rimStrength: 0.22);

const ToonRecipe _faceFeature = ToonRecipe(
  rimStrength: 0.0,
  band2: 0.0,
  softness: 0.2,
  depthLayer: 1,
  isOutlined: false,
);

const ToonRecipe _metal = ToonRecipe(
  metal: 1.0,
  specStrength: 2.2,
  specSize: 0.9,
  rimStrength: 0.45,
  gloss: 0.25,
  band2: 0.0,
);

/// Recipes by exact material name. Anything not listed falls back by prefix
/// in [recipeFor].
const Map<String, ToonRecipe> _recipes = {
  'mat_skin': ToonRecipe(
    softness: 0.14,
    band2: 0.06,
    rimStrength: 0.35,
    rimColor: [1.0, 0.85, 0.7],
    shadowTint: [1.18, 0.86, 0.9],
  ),
  'mat_blush': ToonRecipe(
    rimStrength: 0.0,
    band2: 0.0,
    softness: 0.2,
    depthLayer: 1,
    isOutlined: false,
    shadowTint: [1.18, 0.86, 0.9],
  ),
  'mat_eye_white': ToonRecipe(
    rimStrength: 0.0,
    band2: 0.0,
    softness: 0.25,
    terminator: -0.2,
    depthLayer: 1,
    isOutlined: false,
  ),
  'mat_eye_black': ToonRecipe(
    rimStrength: 0.0,
    band2: 0.0,
    specStrength: 1.5,
    specSize: 0.97,
    depthLayer: 2,
    isOutlined: false,
  ),
  'mat_brow': ToonRecipe(
    rimStrength: 0.0,
    band2: 0.0,
    depthLayer: 2,
    isOutlined: false,
  ),
  'mat_mouth': _faceFeature,
  'mat_tongue': ToonRecipe(
    rimStrength: 0.0,
    band2: 0.0,
    depthLayer: 2,
    isOutlined: false,
  ),
  'mat_glass': ToonRecipe(
    isGlass: true,
    opacity: 0.38,
    specStrength: 3.0,
    specSize: 0.965,
    rimStrength: 0.0,
    isOutlined: false,
  ),
  'mat_glass_edge': ToonRecipe(
    rimStrength: 0.5,
    specStrength: 2.5,
    specSize: 0.95,
    glow: 0.12,
    band2: 0.05,
  ),
  // The glint streaks float 4 mm over the pane: too close for the depth
  // buffer at structure distance, so they get a layer of their own.
  'mat_glass_shine': ToonRecipe(
    glow: 0.55,
    rimStrength: 0.0,
    band2: 0.0,
    isOutlined: false,
    depthLayer: 1,
  ),
  'mat_gold': ToonRecipe(
    metal: 1.0,
    specStrength: 3.0,
    specSize: 0.9,
    rimStrength: 0.6,
    rimColor: [1.0, 0.9, 0.5],
    gloss: 0.2,
    band2: 0.0,
    shadowTint: [1.15, 0.95, 0.7],
  ),
  'mat_gem_red': ToonRecipe(
    specStrength: 3.0,
    specSize: 0.94,
    glow: 0.35,
    rimStrength: 0.6,
  ),
  'mat_gem_blue': ToonRecipe(
    specStrength: 3.0,
    specSize: 0.94,
    glow: 0.35,
    rimStrength: 0.6,
  ),
  // Lettering lies on the crate's faces: a layer of its own, and no outline
  // hull, which would sit between the letters and the face and fight it.
  'mat_tnt_text': ToonRecipe(
    glow: 0.25,
    rimStrength: 0.0,
    depthLayer: 1,
    isOutlined: false,
  ),
  'mat_window': ToonRecipe(glow: 1.2, rimStrength: 0.0, band2: 0.0),
  'mat_cloud': ToonRecipe(
    terminator: -0.35,
    softness: 0.45,
    band2: 0.08,
    rimStrength: 0.0,
    glow: 0.22,
    shadowTint: [1.0, 0.96, 1.12],
    isOutlined: false,
  ),
  'mat_snow': ToonRecipe(
    rimStrength: 0.2,
    shadowTint: [0.85, 0.95, 1.25],
    isOutlined: false,
  ),
  'mat_mountain': ToonRecipe(
    rimStrength: 0.1,
    shadowTint: [0.85, 0.9, 1.2],
    isOutlined: false,
  ),
  'mat_hill': ToonRecipe(
    terminator: -0.05,
    softness: 0.3,
    band2: 0.12,
    rimStrength: 0.0,
    shadowTint: [0.8, 1.02, 1.0],
    isOutlined: false,
  ),
  'mat_fur': ToonRecipe(softness: 0.2, rimStrength: 0.4, band2: 0.05),
  'mat_straw': ToonRecipe(
    softness: 0.12,
    rimStrength: 0.35,
    rimColor: [1.0, 0.95, 0.6],
  ),
  // The windmill's sail cloth shares a plane with its wooden lattice; the
  // lattice belongs on top.
  'mat_sail': ToonRecipe(softness: 0.09, rimStrength: 0.22, depthLayer: -1),
  'mat_plaster': ToonRecipe(softness: 0.08, rimStrength: 0.2),
};

/// The recipe for a kit material name, by exact name first, then by family.
ToonRecipe recipeFor(String name) {
  final exact = _recipes[name];
  if (exact != null) return exact;
  if (name.startsWith('mat_cloth')) return _cloth;
  if (name.startsWith('mat_metal')) return _metal;
  if (name.startsWith('mat_leaf') ||
      name.startsWith('mat_blossom') ||
      name.startsWith('mat_petal') ||
      name == 'mat_grass' ||
      name == 'mat_moss' ||
      name == 'mat_stem' ||
      name == 'mat_berry' ||
      name == 'mat_flower_center') {
    return _foliage;
  }
  return _standard;
}

/// Builds and caches the world's materials: one toon material per kit
/// material name, plus the shared outline material.
///
/// Everything is created during [load] or through the async factories, so
/// the synchronous create calls of the game never wait on a shader.
class ToonMaterials {
  final Map<String, Material> _materialsByName = {};

  /// The inverted-hull outline material shared by every outlined mesh.
  late final FmatMaterial outline;

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    outline = await loadFmatMaterial('assets/materials/outline.fmat');
    outline.name = 'toon_outline';
    _loaded = true;
  }

  /// A fresh opaque toon material with [recipe] and a linear [color].
  Future<FmatMaterial> createToon(
    ToonRecipe recipe,
    vm.Vector4 color, {
    String name = '',
  }) async {
    final material = await loadFmatMaterial('assets/materials/toon.fmat');
    material.name = name;
    applyRecipe(material, recipe, color);
    return material;
  }

  /// A fresh translucent glass material with [recipe] and a linear [color].
  Future<FmatMaterial> createGlass(
    ToonRecipe recipe,
    vm.Vector4 color, {
    String name = '',
  }) async {
    final material = await loadFmatMaterial('assets/materials/toon_glass.fmat');
    material.name = name;
    applyRecipe(material, recipe, color);
    material.parameters.setFloat('opacity', recipe.opacity);
    return material;
  }

  /// Writes [recipe] and [color] into a toon or glass material.
  static void applyRecipe(
    FmatMaterial material,
    ToonRecipe recipe,
    vm.Vector4 color,
  ) {
    final colorScale = recipe.colorScale;
    material.parameters
      ..setVec4(
        'base_color',
        vm.Vector4(
          color.x * colorScale,
          color.y * colorScale,
          color.z * colorScale,
          color.w,
        ),
      )
      ..setFloat('glow', recipe.glow)
      ..setVec3('shadow_tint', _toVector3(recipe.shadowTint))
      ..setFloat('terminator', recipe.terminator)
      ..setFloat('softness', recipe.softness)
      ..setFloat('band2', recipe.band2)
      ..setVec3('rim_color', _toVector3(recipe.rimColor))
      ..setFloat('rim_strength', recipe.rimStrength)
      ..setFloat('spec_strength', recipe.specStrength)
      ..setFloat('spec_size', recipe.specSize)
      ..setFloat('metal', recipe.metal)
      ..setFloat('gloss', recipe.gloss);
    material.depthLayer = recipe.depthLayer;
  }

  static vm.Vector3 _toVector3(List<double> rgb) =>
      vm.Vector3(rgb[0], rgb[1], rgb[2]);

  /// Creates (once) the material for kit material [name] with the model's
  /// linear base [color].
  Future<Material> ensure(String name, vm.Vector4 color) async {
    final existing = _materialsByName[name];
    if (existing != null) return existing;
    final recipe = recipeFor(name);
    final Material material = recipe.isGlass
        ? await createGlass(recipe, color, name: name)
        : await createToon(recipe, color, name: name);
    return _materialsByName[name] ??= material;
  }

  /// The material made for kit material [name], or null before [ensure].
  Material? operator [](String name) => _materialsByName[name];
}
