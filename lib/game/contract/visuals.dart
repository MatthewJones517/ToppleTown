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
  /// in time, starting at the pouch.
  void show(List<vm.Vector3> points);

  void hide();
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
