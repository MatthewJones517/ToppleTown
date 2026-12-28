/// A small kit for writing levels as stacked parts instead of raw centers.
///
/// Every block in a level has to start exactly in contact with what it
/// rests on, so the builder takes the height of a block's *bottom* face and
/// works out the center from the catalog size (also for blocks stood on end
/// or laid flat). A builder can be given an origin and a heading, so a whole
/// wing can be written as a flat facade and then swung around.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import '../contract/catalog.dart';
import '../contract/level_spec.dart';

/// Collects the blocks, villagers and statics of one level.
///
/// Positions are given in the builder's frame (see [at]): `along` runs along
/// the facade, heights are measured up from the frame's floor, and
/// `towardCamera` runs out of the facade toward the camera (0, the default,
/// is on the facade line).
class LevelBuilder {
  LevelBuilder()
    : _origin = vm.Vector3.zero(),
      _yawDegrees = 0,
      blocks = [],
      villagers = [],
      statics = [];

  LevelBuilder._(
    this._origin,
    this._yawDegrees,
    this.blocks,
    this.villagers,
    this.statics,
  );

  final vm.Vector3 _origin;
  final double _yawDegrees;

  final List<BlockSpec> blocks;
  final List<VillagerSpec> villagers;
  final List<StaticSpec> statics;

  /// A builder that adds to the same level from a local frame: its origin
  /// at world ([x], [y], [z]) and turned [yaw] degrees about +Y. In the
  /// frame, `along` runs along the facade (world +X at yaw 0), `towardCamera`
  /// runs toward the camera (world +Z at yaw 0) and heights are measured up
  /// from [y]. A positive [yaw] swings the far end of the facade (positive
  /// `along`) away from the camera.
  LevelBuilder at(double x, double y, double z, {double yaw = 0}) =>
      LevelBuilder._(vm.Vector3(x, y, z), yaw, blocks, villagers, statics);

  /// The world position of the frame's point ([along], [height], [towardCamera]).
  vm.Vector3 _toWorld(double along, double height, double towardCamera) {
    final yawRadians = _yawDegrees * math.pi / 180;
    final cosYaw = math.cos(yawRadians);
    final sinYaw = math.sin(yawRadians);
    return vm.Vector3(
      _origin.x + along * cosYaw + towardCamera * sinYaw,
      _origin.y + height,
      _origin.z - along * sinYaw + towardCamera * cosYaw,
    );
  }

  /// Adds a block whose footprint is centered on ([along], [towardCamera]) and whose
  /// lowest face is [bottom] above the frame's floor. [turn] is extra yaw
  /// in degrees on top of the frame's; [pitch] and [roll] are as in
  /// [BlockSpec.at] and should be multiples of 90 (roll: 90 stands a plank
  /// on end, pitch: 90 lays a pane flat).
  void put(
    BlockKind kind, {
    required double along,
    required double bottom,
    double towardCamera = 0,
    double turn = 0,
    double pitch = 0,
    double roll = 0,
  }) {
    // BlockSpec.at decides the order the three turns are applied in, so the
    // rotation is read off a throwaway spec rather than composed again here.
    final rotation = BlockSpec.at(
      kind,
      0,
      0,
      0,
      yaw: _yawDegrees + turn,
      pitch: pitch,
      roll: roll,
    ).rotation;
    final centerHeight = bottom + _halfHeightWhenTurned(kind, rotation);
    blocks.add(
      BlockSpec(
        kind,
        _toWorld(along, centerHeight, towardCamera),
        rotation: rotation,
      ),
    );
  }

  /// How far a [kind] block turned by [rotation] reaches above its center:
  /// each of the block's own axes counts for as much as it points up.
  static double _halfHeightWhenTurned(BlockKind kind, vm.Quaternion rotation) {
    final axes = rotation.asRotationMatrix();
    final halfExtents = kind.halfExtents;
    const upRow = 1;
    return axes.entry(upRow, 0).abs() * halfExtents.x +
        axes.entry(upRow, 1).abs() * halfExtents.y +
        axes.entry(upRow, 2).abs() * halfExtents.z;
  }

  /// Adds a villager standing at ([along], [towardCamera]) with its soles [soles] above
  /// the frame's floor. [facing] 0 looks out of the facade, toward the
  /// camera.
  void stand(
    VillagerKind kind, {
    required double along,
    required double soles,
    double towardCamera = 0,
    double facing = 0,
  }) {
    final centerHeight = soles + villagerHeight / 2;
    villagers.add(
      VillagerSpec(
        kind,
        _toWorld(along, centerHeight, towardCamera),
        yawDegrees: _yawDegrees + facing,
      ),
    );
  }

  /// Adds a platform cliff whose flat top is centered on ([along], [towardCamera]) at
  /// height [top] in this frame.
  void cliff({
    required double along,
    required double top,
    required double towardCamera,
  }) {
    statics.add(
      StaticSpec(StaticKind.platformCliff, _toWorld(along, top, towardCamera)),
    );
  }
}
