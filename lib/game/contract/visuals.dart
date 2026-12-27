/// The seam between the simulation (lib/game) and everything that makes it
/// look good (lib/render). The game decides what exists and where; the
/// visuals decide what it looks like.
///
/// Ownership rules:
/// - The game owns the root transform of every node it gets from here and
///   attaches physics components to that root. Visuals must return roots at
///   identity and may only animate descendants, never the root.
/// - Visuals own lights, sky, environment, post-processing, set dressing and
///   particles, and must never add physics.
/// - The ground is the plane y = 0. Set dressing must leave the play area
///   (x in [-14, 14], z in [-40, 6]) flat and free of props; structures
///   stand at z in [-34, -18].
library;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'catalog.dart';

/// A little person's visual. Physics goes on [node].
abstract interface class VillagerVisual {
  Node get node;

  /// Shows one of the three faces.
  void setFace(VillagerFace face);
}

/// The big slingshot. [node] stays where the game puts it (the origin).
abstract interface class SlingshotVisual {
  Node get node;

  /// World position where the pouch sits when nothing is pulling it.
  vm.Vector3 get restPosition;

  /// World positions of the two prong tips the bands tie to.
  vm.Vector3 get tipLeft;
  vm.Vector3 get tipRight;

  /// Draws the bands and pouch stretched to [pouchPosition] (world).
  /// Called every frame while the player is pulling.
  void setPull(vm.Vector3 pouchPosition);

  /// The player let go: snap the bands back to rest with some spring.
  void release();

  /// A new rock was loaded: bands and pouch back at rest, no motion.
  void reset();
}

/// The dotted arc that previews where the rock will go.
abstract interface class TrajectoryVisual {
  /// [points] are world positions along the predicted path, evenly spaced
  /// in time, starting at the pouch and ending where the rock is expected
  /// to arrive (the aim point, or the ground when it falls short).
  void show(List<vm.Vector3> points);

  void hide();
}

/// How the aim marker should read.
enum ReticleState {
  /// Where the next shot is aimed, with no pull in progress.
  idle,

  /// The sling is drawn and the arc passes through the marker.
  locked,

  /// The rock will not arrive: the pull is too weak (or the place cannot
  /// be reached at all). Must look clearly different from the other two.
  outOfReach,
}

/// The marker on the point the player is aiming at, and the fainter one
/// that shows, under a hovering pointer, where a press would put it.
abstract interface class ReticleVisual {
  /// Shows the marker at [position] (world). [size] is its width in meters
  /// at that spot; [pull] is how far the sling is drawn, 0 to 1 (1 must be
  /// unmistakable). Called every frame while the player may aim; must not
  /// allocate.
  void show(
    vm.Vector3 position,
    ReticleState state, {
    required double size,
    double pull = 0,
  });

  void hide();

  /// Shows the hover marker at [position], or hides it when null.
  void showGhost(vm.Vector3? position, {double size = 1});
}

abstract interface class GameVisuals {
  /// Loads models, materials and textures. Called once, after
  /// Scene.initializeStaticResources(). [onProgress] gets 0 to 1.
  Future<void> load({void Function(double progress)? onProgress});

  /// Adds everything that is not gameplay to [scene]: sky, lights,
  /// environment, post-processing, ground surface, scenery. Called once.
  void buildStage(Scene scene);

  /// A block's visual, centered on its origin, matching [BlockKind.size].
  Node createBlock(BlockKind kind);

  VillagerVisual createVillager(VillagerKind kind);

  /// A rock centered on its origin, fitting the rockRadius ball.
  /// [variant] is taken modulo rockVariantCount.
  Node createRock(int variant);

  Node createStatic(StaticKind kind);

  /// Created once and added to the scene by the game.
  SlingshotVisual createSlingshot();

  /// Created once; adds itself to [scene].
  TrajectoryVisual createTrajectory(Scene scene);

  /// Created once; adds itself to [scene].
  ReticleVisual createReticle(Scene scene);

  // One-shot effects, all in world space. Fire and forget.

  /// Something hit something. [speed] is the closing speed in m/s (about
  /// 1 is a nudge, 20 is a full-power rock). [material] is what got hit,
  /// or null for the ground.
  void impact(vm.Vector3 position, double speed, BlockMaterial? material);

  /// A breakable block broke apart; the game has already removed it.
  void blockShattered(BlockKind kind, vm.Matrix4 worldTransform);

  /// A little person was knocked out and vanished from [position].
  void villagerPoof(vm.Vector3 position);

  /// A TNT crate went off.
  void explosion(vm.Vector3 position, double radius);

  /// [rock] just left the sling; attach a trail or similar. It will be
  /// removed from the scene by the game some seconds later.
  void rockLaunched(Node rock);

  /// The level was won; celebrate around [position] (the structure focus).
  void celebrate(vm.Vector3 position);

  /// Once per rendered frame, before rendering. [dt] is real seconds (not
  /// scaled by slow motion); [eye] and [target] are the camera's position
  /// and look-at point this frame, for effects that depend on the view
  /// (depth of field focus, shadow fitting, camera-facing sprites).
  void update(double dt, {required vm.Vector3 eye, required vm.Vector3 target});

  void dispose();
}
