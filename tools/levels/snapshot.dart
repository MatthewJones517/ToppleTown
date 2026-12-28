// Draws the state of a headless level as an SVG picture, so a level can be
// looked at without building and running the app: the player's view from
// behind the slingshot (zoomed on the structure) next to a three-quarter
// view. Used by level_search.dart (MODE=look).

import 'dart:math' as math;

import 'package:topple_town/game/contract/catalog.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/game_sim.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// A color as (red, green, blue), each 0 to 255.
typedef _Rgb = (int, int, int);

/// Something ready to be drawn: its SVG, and how far from the camera it is
/// (which decides what is drawn over what).
typedef _Drawing = ({double depth, String svg});

// The picture is two panels of this size, side by side, in pixels.
const double _panelWidth = 640.0;
const double _panelHeight = 560.0;

/// The gap left between the level's focus sphere and the edge of a panel.
const int _panelMarginPixels = 20;

/// Where the player's eye is: above and behind the slingshot.
final vm.Vector3 _playerEye = vm.Vector3(0, 4.4, 6.5);

/// The direction the light comes from, for shading faces.
const _lightDirection = (x: 0.45, y: 0.8, z: 0.4);

const String _outlineColor = 'rgba(40,30,20,0.55)';
const String _skyColor = 'rgb(170,205,240)';
const String _groundColor = 'rgb(150,215,120)';
const String _cliffTopColor = 'rgb(175,200,130)';
const _Rgb _cliffSideColor = (150, 135, 115);
const _Rgb _roofSlopeColor = (190, 110, 60);
const String _knockedOutColor = 'rgb(230,30,30)';
const String _villagerHeadColor = 'rgb(250,220,190)';
const String _rockColor = 'rgb(90,80,75)';

/// How see-through a glass block is drawn (1 is solid).
const double _glassOpacity = 0.45;

/// The cliff is a cylinder, drawn as a prism of this many sides.
const int _cliffSideCount = 20;

/// The depth given to the ground: farther than anything, so drawn first.
const double _behindEverything = 1e9;

/// Added to the depth of a cliff's top, so the top is drawn before the
/// things that stand on it.
const double _cliffTopDepthBias = 0.5;

/// A flat polygon in the world, with the paint it gets.
class _Face {
  _Face(this.points, this.depth, this.fill, this.opacity, {this.stroke});
  final List<vm.Vector3> points;

  /// How far from the camera it is.
  final double depth;
  final String fill;
  final double opacity;

  /// The color of its outline, or null for none.
  final String? stroke;
}

/// A pinhole camera at [eye] looking at a target. [scale] is the zoom:
/// pixels per meter for something one meter ahead. ([centerX], [centerY])
/// is the pixel the target lands on.
class _Camera {
  _Camera(this.eye, vm.Vector3 target, this.scale, this.centerX, this.centerY)
    : forward = (target - eye).normalized() {
    right = forward.cross(vm.Vector3(0, 1, 0)).normalized();
    up = right.cross(forward);
  }
  final vm.Vector3 eye;
  final vm.Vector3 forward;
  late final vm.Vector3 right;
  late final vm.Vector3 up;
  final double scale;
  final double centerX;
  final double centerY;

  /// Points at the camera or behind it are drawn as if this far ahead, so
  /// that the perspective divide never blows up.
  static const double _nearestDistanceAhead = 0.1;

  /// How far ahead of the camera [point] is.
  double depth(vm.Vector3 point) => (point - eye).dot(forward);

  /// The pixel that [point] lands on, as (x, y).
  (double, double) project(vm.Vector3 point) {
    final fromEye = point - eye;
    final distanceAhead = math.max(fromEye.dot(forward), _nearestDistanceAhead);
    return (
      centerX + scale * fromEye.dot(right) / distanceAhead,
      centerY - scale * fromEye.dot(up) / distanceAhead,
    );
  }
}

/// A camera at [eye] looking at the focus of [spec], zoomed so the level's
/// focus sphere fills a panel.
_Camera _cameraFramingFocus(vm.Vector3 eye, LevelSpec spec) {
  final distance = (spec.focus - eye).length;
  return _Camera(
    eye,
    spec.focus,
    (_panelWidth / 2 - _panelMarginPixels) * distance / spec.focusRadius,
    _panelWidth / 2,
    _panelHeight / 2,
  );
}

/// [color] as SVG, made darker or lighter by [brightness] (1 leaves it as
/// it is).
String _shadedRgb(_Rgb color, double brightness) {
  int shade(int channel) => (channel * brightness).round().clamp(0, 255);
  return 'rgb(${shade(color.$1)},${shade(color.$2)},${shade(color.$3)})';
}

/// How brightly a face with this [normal] is lit: never dark, and brightest
/// when it faces the light.
double _brightnessFacing(vm.Vector3 normal) {
  const ambient = 0.62;
  const fromTheLight = 0.38;
  final facingTheLight =
      normal.x * _lightDirection.x +
      normal.y * _lightDirection.y +
      normal.z * _lightDirection.z;
  return ambient + fromTheLight * facingTheLight.clamp(-1.0, 1.0);
}

_Rgb _blockColor(BlockMaterial material) => switch (material) {
  BlockMaterial.wood => (222, 164, 92),
  BlockMaterial.stone => (158, 170, 190),
  BlockMaterial.glass => (150, 215, 250),
  BlockMaterial.tnt => (215, 60, 45),
};

_Rgb _villagerColor(VillagerKind kind) => switch (kind) {
  VillagerKind.farmer => (50, 110, 220),
  VillagerKind.knight => (120, 125, 135),
  VillagerKind.king => (245, 200, 40),
  VillagerKind.jester => (200, 60, 200),
};

/// A pixel coordinate as it is written in the SVG.
String _pixels(double value) => value.toStringAsFixed(1);

/// One of the picture's two views: everything in the level as [camera]
/// sees it. The faces of the scenery and the blocks are collected first and
/// turned into SVG at the end.
class _Panel {
  _Panel(this.camera, this.left);

  final _Camera camera;

  /// Where the panel starts in the picture, in pixels from its left edge.
  final double left;

  final List<_Face> faces = [];

  /// Adds a shaded, outlined face, unless it faces away from the camera.
  /// [normal] points out of the solid the face belongs to.
  void addSolidFace(
    List<vm.Vector3> points,
    vm.Vector3 normal,
    _Rgb color,
    double opacity,
  ) {
    final center = points.reduce((a, b) => a + b) / points.length.toDouble();
    final facesAway = (center - camera.eye).dot(normal) > 0;
    if (facesAway) return;
    faces.add(
      _Face(
        points,
        camera.depth(center),
        _shadedRgb(color, _brightnessFacing(normal)),
        opacity,
        stroke: _outlineColor,
      ),
    );
  }

  /// The ground under the structure zone, as one flat patch.
  void addGround() {
    faces.add(
      _Face(
        [
          vm.Vector3(-9, 0, -17),
          vm.Vector3(9, 0, -17),
          vm.Vector3(9, 0, -35),
          vm.Vector3(-9, 0, -35),
        ],
        _behindEverything,
        _groundColor,
        1,
      ),
    );
  }

  /// A cliff: its wall as a ring of upright faces, then its flat top.
  void addCliff(StaticSpec cliff) {
    final topCenter = cliff.position;
    final rim = <vm.Vector3>[];
    for (var i = 0; i < _cliffSideCount; i++) {
      final angle = i * 2 * math.pi / _cliffSideCount;
      rim.add(
        vm.Vector3(
          topCenter.x + platformCliffRadius * math.cos(angle),
          topCenter.y,
          topCenter.z + platformCliffRadius * math.sin(angle),
        ),
      );
    }
    final footHeight = topCenter.y - platformCliffDepth;
    for (var i = 0; i < _cliffSideCount; i++) {
      final start = rim[i];
      final end = rim[(i + 1) % _cliffSideCount];
      // Out from the cliff's axis through the middle of this side.
      final outward = vm.Vector3(
        start.x + end.x - 2 * topCenter.x,
        0,
        start.z + end.z - 2 * topCenter.z,
      )..normalize();
      addSolidFace(
        [
          start,
          end,
          vm.Vector3(end.x, footHeight, end.z),
          vm.Vector3(start.x, footHeight, start.z),
        ],
        outward,
        _cliffSideColor,
        1,
      );
    }
    faces.add(
      _Face(
        rim,
        camera.depth(topCenter) + _cliffTopDepthBias,
        _cliffTopColor,
        1,
      ),
    );
  }

  /// A block where the simulation has it now: a gabled prism for a roof, a
  /// box for everything else.
  void addBlock(SimBlock block) {
    final (position, rotation) = block.body.readSimulationPose();
    final orientation = rotation.asRotationMatrix();
    final halfExtents = block.kind.halfExtents;

    // Both take coordinates in the block's own frame. A corner is given in
    // half-sizes, so (1, 1, 1) is the block's top right front corner.
    vm.Vector3 corner(double x, double y, double z) =>
        position +
        orientation.transformed(
          vm.Vector3(x * halfExtents.x, y * halfExtents.y, z * halfExtents.z),
        );
    vm.Vector3 direction(double x, double y, double z) =>
        orientation.transformed(vm.Vector3(x, y, z));

    final color = _blockColor(block.material);
    if (block.kind.shape == BlockShape.roofPrism) {
      _addRoofFaces(corner, direction, halfExtents, color);
    } else {
      final opacity = block.material == BlockMaterial.glass
          ? _glassOpacity
          : 1.0;
      _addBoxFaces(corner, direction, color, opacity);
    }
  }

  /// The six faces of a box: the three on its negative sides (left, bottom,
  /// back), then the three on its positive sides.
  void _addBoxFaces(
    vm.Vector3 Function(double x, double y, double z) corner,
    vm.Vector3 Function(double x, double y, double z) direction,
    _Rgb color,
    double opacity,
  ) {
    for (final side in [-1.0, 1.0]) {
      addSolidFace(
        [
          corner(side, -1, -1),
          corner(side, 1, -1),
          corner(side, 1, 1),
          corner(side, -1, 1),
        ],
        direction(side, 0, 0),
        color,
        opacity,
      );
      addSolidFace(
        [
          corner(-1, side, -1),
          corner(1, side, -1),
          corner(1, side, 1),
          corner(-1, side, 1),
        ],
        direction(0, side, 0),
        color,
        opacity,
      );
      addSolidFace(
        [
          corner(-1, -1, side),
          corner(1, -1, side),
          corner(1, 1, side),
          corner(-1, 1, side),
        ],
        direction(0, 0, side),
        color,
        opacity,
      );
    }
  }

  /// The five faces of a roof: a triangular gable at the front and at the
  /// back, the two slopes that meet at the ridge, and the underside.
  void _addRoofFaces(
    vm.Vector3 Function(double x, double y, double z) corner,
    vm.Vector3 Function(double x, double y, double z) direction,
    vm.Vector3 halfExtents,
    _Rgb color,
  ) {
    // A slope rises the roof's whole height over half its width; its normal
    // leans out from straight up by that same angle.
    final slopeAngle = math.atan2(halfExtents.y * 2, halfExtents.x);
    final normalOut = math.sin(slopeAngle);
    final normalUp = math.cos(slopeAngle);
    addSolidFace(
      [corner(-1, -1, 1), corner(1, -1, 1), corner(0, 1, 1)],
      direction(0, 0, 1),
      color,
      1,
    );
    addSolidFace(
      [corner(-1, -1, -1), corner(1, -1, -1), corner(0, 1, -1)],
      direction(0, 0, -1),
      color,
      1,
    );
    addSolidFace(
      [
        corner(-1, -1, -1),
        corner(-1, -1, 1),
        corner(0, 1, 1),
        corner(0, 1, -1),
      ],
      direction(-normalOut, normalUp, 0),
      _roofSlopeColor,
      1,
    );
    addSolidFace(
      [corner(1, -1, -1), corner(1, -1, 1), corner(0, 1, 1), corner(0, 1, -1)],
      direction(normalOut, normalUp, 0),
      _roofSlopeColor,
      1,
    );
    addSolidFace(
      [
        corner(-1, -1, -1),
        corner(1, -1, -1),
        corner(1, -1, 1),
        corner(-1, -1, 1),
      ],
      direction(0, -1, 0),
      color,
      1,
    );
  }

  _Drawing _drawFace(_Face face) {
    final points = face.points
        .map((point) {
          final (x, y) = camera.project(point);
          return '${_pixels(left + x)},${_pixels(y)}';
        })
        .join(' ');
    final outline = face.stroke == null
        ? ''
        : 'stroke="${face.stroke}" stroke-width="0.7"';
    return (
      depth: face.depth,
      svg:
          '<polygon points="$points" fill="${face.fill}" '
          'fill-opacity="${face.opacity}" $outline/>',
    );
  }

  /// A villager as a thick round-ended line from head to feet, in its
  /// kind's color while it stands and red once it is knocked out, with a
  /// head and its index beside it.
  _Drawing _drawVillager(SimVillager villager) {
    final (position, rotation) = villager.body.readSimulationPose();
    final bodyUp = rotation.asRotationMatrix().transformed(vm.Vector3(0, 1, 0));
    // The line runs between the centers of the capsule's two round ends.
    const centerToRoundEnd = villagerHeight / 2 - villagerRadius;
    final head = position + bodyUp * centerToRoundEnd;
    final feet = position - bodyUp * centerToRoundEnd;
    final (headX, headY) = camera.project(head);
    final (feetX, feetY) = camera.project(feet);
    final depth = camera.depth(position);
    final width = 2 * villagerRadius * camera.scale / depth;
    final kindColor = _villagerColor(villager.spec.kind);
    final color = villager.isStanding
        ? 'rgb(${kindColor.$1},${kindColor.$2},${kindColor.$3})'
        : _knockedOutColor;
    return (
      depth: depth,
      svg:
          '<line x1="${_pixels(left + headX)}" y1="${_pixels(headY)}" '
          'x2="${_pixels(left + feetX)}" y2="${_pixels(feetY)}" '
          'stroke="$color" stroke-width="${_pixels(width)}" '
          'stroke-linecap="round"/>'
          '<circle cx="${_pixels(left + headX)}" cy="${_pixels(headY)}" '
          'r="${_pixels(width * 0.22)}" fill="$_villagerHeadColor"/>'
          '<text x="${_pixels(left + headX + width * 0.6)}" '
          'y="${_pixels(headY - width * 0.5)}" font-size="13" '
          'fill="black">${villager.index}</text>',
    );
  }

  _Drawing _drawRock(SimRock rock) {
    final position = rock.position;
    final (x, y) = camera.project(position);
    final depth = camera.depth(position);
    return (
      depth: depth,
      svg:
          '<circle cx="${_pixels(left + x)}" cy="${_pixels(y)}" '
          'r="${_pixels(rockRadius * camera.scale / depth)}" '
          'fill="$_rockColor" stroke="black"/>',
    );
  }

  /// The SVG of the panel: the collected faces, the villagers of [sim] that
  /// are still there, and its rock once it has left the pouch.
  String toSvg(GameSim sim) {
    final rock = sim.rock;
    // Painter's order: far to near, villagers and rock mixed in by depth.
    final drawings = <_Drawing>[
      for (final face in faces) _drawFace(face),
      for (final villager in sim.villagers)
        if (villager.state != VillagerState.gone) _drawVillager(villager),
      if (rock != null && !rock.loaded) _drawRock(rock),
    ]..sort((a, b) => b.depth.compareTo(a.depth));
    final svg = StringBuffer();
    for (final drawing in drawings) {
      svg.writeln(drawing.svg);
    }
    return svg.toString();
  }
}

/// One panel: everything in [sim] seen by [camera], drawn [left] pixels in
/// from the left edge of the picture.
String _panelSvg(GameSim sim, LevelSpec spec, _Camera camera, double left) {
  final panel = _Panel(camera, left)..addGround();
  for (final cliff in spec.statics) {
    panel.addCliff(cliff);
  }
  for (final block in sim.blocks) {
    if (block.alive) panel.addBlock(block);
  }
  return panel.toSvg(sim);
}

/// An SVG of [sim]: left, the player's view from behind the slingshot,
/// zoomed so the level's focus sphere fills the panel; right, a raised
/// three-quarter view from the right-hand side.
String snapshotSvg(GameSim sim, LevelSpec spec, {String caption = ''}) {
  const w = _panelWidth;
  const h = _panelHeight;
  final radius = spec.focusRadius;
  final playerCamera = _cameraFramingFocus(_playerEye, spec);
  // Off to the right of the focus, above it and on the player's side of it.
  final sideEye =
      spec.focus + vm.Vector3(radius * 1.9, radius * 0.9, radius * 2.2);
  final sideCamera = _cameraFramingFocus(sideEye, spec);
  return '<svg xmlns="http://www.w3.org/2000/svg" width="${(w * 2).round()}" '
      'height="${h.round()}" viewBox="0 0 ${w * 2} $h">\n'
      '<rect width="${w * 2}" height="$h" fill="$_skyColor"/>\n'
      '<svg x="0" y="0" width="$w" height="$h" viewBox="0 0 $w $h">\n'
      '${_panelSvg(sim, spec, playerCamera, 0)}</svg>\n'
      '<svg x="$w" y="0" width="$w" height="$h" viewBox="$w 0 $w $h">\n'
      '${_panelSvg(sim, spec, sideCamera, w)}</svg>\n'
      '<line x1="$w" y1="0" x2="$w" y2="$h" stroke="white" stroke-width="3"/>\n'
      '<text x="10" y="20" font-size="16" fill="black">$caption</text>\n'
      '</svg>\n';
}
