import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// Which tone curve the image goes through.
enum LookToneMapping { aces, neutral, agx }

/// The switches of the look. The defaults are the shipped look; the look
/// harness flips them one at a time to compare frames and measure cost.
class LookSettings {
  LookSettings();

  /// Dark inverted-hull outlines on blocks, people, rocks and near props.
  bool outlines = true;

  /// Screen-space ambient occlusion (half resolution).
  bool ambientOcclusion = true;

  bool bloom = true;
  bool vignette = true;
  bool fog = true;

  /// Short screen-space shadows that pin small things to the ground. Off:
  /// next to the cascaded shadows they changed nothing visible, and they
  /// add shader variants to compile at start-up.
  bool contactShadows = false;

  /// A gentle background blur focused on what the camera looks at.
  bool depthOfField = false;

  bool shadows = true;
  int shadowResolution = 2048;
  int shadowCascades = 3;
  double shadowDistance = 90;

  /// Multisampled edges when true, a post-process filter when false.
  bool msaa = true;

  // The neutral curve keeps the kit's toy colors as painted; the filmic
  // one yellowed the greens and the third option flattened everything.
  LookToneMapping toneMapping = LookToneMapping.neutral;

  /// How many grass tufts and flowers the stage scatters (1 = full).
  double scatterDensity = 1.0;
}

/// The direction sunlight travels: from the left and a little behind the
/// gameplay camera. Faces toward the player stay lit, left faces are
/// brightest, right faces fall into shadow, and every block throws a shadow
/// to its right where the player can see it.
final vm.Vector3 kSunTravel = vm.Vector3(0.8, -1.0, -0.25).normalized();

/// The lighting the world draws with, declared so release and profile builds
/// compile lit shaders with exactly this and nothing else: one shadowed
/// sun, screen-space ambient occlusion, and the point light an explosion
/// flashes. Left to itself the build assumes every kind of shadow filter and
/// global illumination could be in use, and those shaders take several times
/// as long to compile at start-up.
final SceneFeatures kWorldFeatures = SceneFeatures.define(const {
  SceneFeature.shadows,
  SceneFeature.ambientOcclusion,
  SceneFeature.punctualLights,
});

/// Applies lights, tone mapping, color grading and the post stack to
/// [scene] for [settings].
void applyLook(Scene scene, LookSettings settings) {
  scene.features = kWorldFeatures;

  scene.directionalLight = DirectionalLight(
    direction: kSunTravel,
    // Warm key.
    color: vm.Vector3(1.0, 0.93, 0.80),
    intensity: 2.3,
    castsShadow: settings.shadows,
    shadowSoftness: 0.06,
    shadowCascadeCount: settings.shadowCascades,
    shadowMaxDistance: settings.shadowDistance,
    shadowMapResolution: settings.shadowResolution,
    contactShadows: settings.contactShadows,
    contactShadowDistance: 0.25,
  );

  scene.antiAliasingMode = settings.msaa
      ? AntiAliasingMode.msaa
      : AntiAliasingMode.fxaa;

  final env = scene.environmentSettings;
  env.toneMapping = switch (settings.toneMapping) {
    LookToneMapping.aces => ToneMappingMode.aces,
    LookToneMapping.neutral => ToneMappingMode.pbrNeutral,
    LookToneMapping.agx => ToneMappingMode.agx,
  };
  env.exposure = 1.0;
  // The sky is bright to look at; as a light it is turned down so shadows
  // keep their depth.
  env.environmentIntensity = 0.5;

  env.colorGradingEnabled = true;
  env.saturation = 1.05;
  env.contrast = 1.06;
  env.temperature = 0.04;

  env.bloomEnabled = settings.bloom;
  env.bloomThreshold = 1.05;
  env.bloomIntensity = 0.10;
  env.bloomScatter = 0.7;

  env.vignetteEnabled = settings.vignette;
  env.vignetteIntensity = 0.28;
  env.vignetteRadius = 0.82;
  env.vignetteSmoothness = 0.6;

  env.ambientOcclusionEnabled = settings.ambientOcclusion;
  env.ambientOcclusionRadius = 0.45;
  env.ambientOcclusionIntensity = 1.0;
  env.ambientOcclusionHalfResolution = true;

  env.fogEnabled = settings.fog;
  env.fogMode = FogMode.exponential;
  env.fogColor = vm.Vector3(0.55, 0.76, 1.0);
  env.fogSkyColorInfluence = 0.5;
  env.fogDensity = 0.0028;
  env.fogStart = 45.0;
  env.fogMaxOpacity = 0.9;
  env.fogSunInScatter = 0.25;

  env.depthOfFieldEnabled = settings.depthOfField;
  env.depthOfFieldFStop = 2.0;
  env.depthOfFieldBlurScale = 1.0;
  env.depthOfFieldMaxForegroundBlur = 6.0;
  env.depthOfFieldMaxBackgroundBlur = 10.0;

  scene.environmentSettings = env;
}
