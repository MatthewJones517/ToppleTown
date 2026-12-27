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

class LevelBuilder {
  LevelBuilder()
    : _origin = vm.Vector3.zero(),
      _yaw = 0,
      blocks = [],
      villagers = [],
      statics = [];

  LevelBuilder._(
    this._origin,
    this._yaw,
    this.blocks,
    this.villagers,
    this.statics,
  );

  final vm.Vector3 _origin;
  final double _yaw;

  final List<BlockSpec> blocks;
  final List<VillagerSpec> villagers;
  final List<StaticSpec> statics;

  /// A builder that adds to the same level from a local frame: its origin
  /// at world ([x], [y], [z]) and turned [yaw] degrees about +Y. In the
  /// frame, u runs along the facade (world +X at yaw 0), w runs toward the
  /// camera (world +Z at yaw 0) and heights are measured up from [y]. A
  /// positive [yaw] swings the +u end of the facade away from the camera.
  LevelBuilder at(double x, double y, double z, {double yaw = 0}) =>
      LevelBuilder._(vm.Vector3(x, y, z), yaw, blocks, villagers, statics);

  vm.Vector3 _world(double u, double height, double w) {
    final a = _yaw * math.pi / 180;
    final c = math.cos(a);
    final s = math.sin(a);
    return vm.Vector3(
      _origin.x + u * c + w * s,
      _origin.y + height,
      _origin.z - u * s + w * c,
    );
  }

  /// Adds a block whose footprint is centered on ([u], [w]) and whose
  /// lowest face is [bottom] above the frame's floor. [turn] is extra yaw
  /// in degrees on top of the frame's; [pitch] and [roll] are as in
  /// [BlockSpec.at] and should be multiples of 90 (roll: 90 stands a plank
  /// on end, pitch: 90 lays a pane flat).
  void put(
    BlockKind kind,
    double u,
    double bottom,
    double w, {
    double turn = 0,
    double pitch = 0,
    double roll = 0,
  }) {
    final rotation = BlockSpec.at(
      kind,
      0,
      0,
      0,
      yaw: _yaw + turn,
      pitch: pitch,
      roll: roll,
    ).rotation;
    final m = rotation.asRotationMatrix();
    final h = kind.halfExtents;
    final halfHeight =
        m.entry(1, 0).abs() * h.x +
        m.entry(1, 1).abs() * h.y +
        m.entry(1, 2).abs() * h.z;
    blocks.add(
      BlockSpec(kind, _world(u, bottom + halfHeight, w), rotation: rotation),
    );
  }

  /// Adds a villager standing with its soles [soles] above the frame's
  /// floor. [facing] 0 looks out of the facade, toward the camera.
  void stand(
    VillagerKind kind,
    double u,
    double soles,
    double w, {
    double facing = 0,
  }) {
    villagers.add(
      VillagerSpec(
        kind,
        _world(u, soles + villagerHeight / 2, w),
        yawDegrees: _yaw + facing,
      ),
    );
  }

  /// Adds a platform cliff whose flat top is centered on ([u], [w]) at
  /// height [top] in this frame.
  void cliff(double u, double top, double w) {
    statics.add(StaticSpec(StaticKind.platformCliff, _world(u, top, w)));
  }
}
