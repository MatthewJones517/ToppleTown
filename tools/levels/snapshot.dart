// Draws the state of a headless level as an SVG picture, so a level can be
// looked at without building and running the app: the player's view from
// behind the slingshot (zoomed on the structure) next to a three-quarter
// view. Used by level_search.dart (MODE=look).

import 'dart:math' as math;

import 'package:slingshot/game/contract/catalog.dart';
import 'package:slingshot/game/contract/level_spec.dart';
import 'package:slingshot/game/game_sim.dart';
import 'package:vector_math/vector_math.dart' as vm;

class _Face {
  _Face(this.points, this.depth, this.fill, this.opacity, {this.stroke});
  final List<vm.Vector3> points;
  final double depth;
  final String fill;
  final double opacity;
  final String? stroke;
}

class _Camera {
  _Camera(this.eye, vm.Vector3 target, this.scale, this.cx, this.cy)
    : f = (target - eye).normalized() {
    r = f.cross(vm.Vector3(0, 1, 0)).normalized();
    u = r.cross(f);
  }
  final vm.Vector3 eye;
  final vm.Vector3 f;
  late final vm.Vector3 r;
  late final vm.Vector3 u;
  final double scale;
  final double cx;
  final double cy;

  double depth(vm.Vector3 p) => (p - eye).dot(f);

  (double, double) project(vm.Vector3 p) {
    final d = p - eye;
    final z = math.max(d.dot(f), 0.1);
    return (cx + scale * d.dot(r) / z, cy - scale * d.dot(u) / z);
  }
}

String _shade(int r, int g, int b, double light) {
  int c(int v) => (v * light).round().clamp(0, 255);
  return 'rgb(${c(r)},${c(g)},${c(b)})';
}

const _light = (0.45, 0.8, 0.4);

double _lit(vm.Vector3 n) {
  final d = n.x * _light.$1 + n.y * _light.$2 + n.z * _light.$3;
  return 0.62 + 0.38 * d.clamp(-1.0, 1.0);
}

(int, int, int) _color(BlockMaterial m) => switch (m) {
  BlockMaterial.wood => (222, 164, 92),
  BlockMaterial.stone => (158, 170, 190),
  BlockMaterial.glass => (150, 215, 250),
  BlockMaterial.tnt => (215, 60, 45),
};

(int, int, int) _villagerColor(VillagerKind k) => switch (k) {
  VillagerKind.farmer => (50, 110, 220),
  VillagerKind.knight => (120, 125, 135),
  VillagerKind.king => (245, 200, 40),
  VillagerKind.jester => (200, 60, 200),
};

/// One panel: everything in [sim] seen by [camera].
String _panel(GameSim sim, LevelSpec spec, _Camera camera, double x0) {
  final faces = <_Face>[];

  void quad(
    List<vm.Vector3> pts,
    vm.Vector3 normal,
    (int, int, int) rgb,
    double opacity, {
    bool cull = true,
  }) {
    final center = pts.reduce((a, b) => a + b) / pts.length.toDouble();
    if (cull && (center - camera.eye).dot(normal) > 0) return;
    faces.add(
      _Face(
        pts,
        camera.depth(center),
        _shade(rgb.$1, rgb.$2, rgb.$3, _lit(normal)),
        opacity,
        stroke: 'rgba(40,30,20,0.55)',
      ),
    );
  }

  // Ground patch: the structure zone.
  faces.add(
    _Face(
      [
        vm.Vector3(-9, 0, -17),
        vm.Vector3(9, 0, -17),
        vm.Vector3(9, 0, -35),
        vm.Vector3(-9, 0, -35),
      ],
      1e9,
      'rgb(150,215,120)',
      1,
    ),
  );

  for (final static in spec.statics) {
    final c = static.position;
    const n = 20;
    final top = <vm.Vector3>[];
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      top.add(
        vm.Vector3(
          c.x + platformCliffRadius * math.cos(a),
          c.y,
          c.z + platformCliffRadius * math.sin(a),
        ),
      );
    }
    for (var i = 0; i < n; i++) {
      final a = top[i];
      final b = top[(i + 1) % n];
      final normal = vm.Vector3(a.x + b.x - 2 * c.x, 0, a.z + b.z - 2 * c.z)
        ..normalize();
      quad(
        [
          a,
          b,
          vm.Vector3(b.x, c.y - platformCliffDepth, b.z),
          vm.Vector3(a.x, c.y - platformCliffDepth, a.z),
        ],
        normal,
        (150, 135, 115),
        1,
      );
    }
    faces.add(_Face(top, camera.depth(c) + 0.5, 'rgb(175,200,130)', 1));
  }

  for (final block in sim.blocks) {
    if (!block.alive) continue;
    final (position, rotation) = block.body.readSimulationPose();
    final m = rotation.asRotationMatrix();
    final h = block.kind.halfExtents;
    vm.Vector3 at(double x, double y, double z) =>
        position + m.transformed(vm.Vector3(x * h.x, y * h.y, z * h.z));
    vm.Vector3 dir(double x, double y, double z) =>
        m.transformed(vm.Vector3(x, y, z));
    final rgb = _color(block.material);
    final opacity = block.material == BlockMaterial.glass ? 0.45 : 1.0;
    if (block.kind.shape == BlockShape.roofPrism) {
      final slope = math.atan2(h.y * 2, h.x);
      final nx = math.sin(slope);
      final ny = math.cos(slope);
      quad([at(-1, -1, 1), at(1, -1, 1), at(0, 1, 1)], dir(0, 0, 1), rgb, 1);
      quad(
        [at(-1, -1, -1), at(1, -1, -1), at(0, 1, -1)],
        dir(0, 0, -1),
        rgb,
        1,
      );
      quad(
        [at(-1, -1, -1), at(-1, -1, 1), at(0, 1, 1), at(0, 1, -1)],
        dir(-nx, ny, 0),
        (190, 110, 60),
        1,
      );
      quad(
        [at(1, -1, -1), at(1, -1, 1), at(0, 1, 1), at(0, 1, -1)],
        dir(nx, ny, 0),
        (190, 110, 60),
        1,
      );
      quad(
        [at(-1, -1, -1), at(1, -1, -1), at(1, -1, 1), at(-1, -1, 1)],
        dir(0, -1, 0),
        rgb,
        1,
      );
      continue;
    }
    for (final s in [-1.0, 1.0]) {
      quad(
        [at(s, -1, -1), at(s, 1, -1), at(s, 1, 1), at(s, -1, 1)],
        dir(s, 0, 0),
        rgb,
        opacity,
      );
      quad(
        [at(-1, s, -1), at(1, s, -1), at(1, s, 1), at(-1, s, 1)],
        dir(0, s, 0),
        rgb,
        opacity,
      );
      quad(
        [at(-1, -1, s), at(1, -1, s), at(1, 1, s), at(-1, 1, s)],
        dir(0, 0, s),
        rgb,
        opacity,
      );
    }
  }

  final buffer = StringBuffer();
  final villagerDraws = <(double, String)>[];
  for (final villager in sim.villagers) {
    if (villager.state == VillagerState.gone) continue;
    final (position, rotation) = villager.body.readSimulationPose();
    final up = rotation.asRotationMatrix().transformed(vm.Vector3(0, 1, 0));
    final a = position + up * (villagerHeight / 2 - villagerRadius);
    final b = position - up * (villagerHeight / 2 - villagerRadius);
    final (ax, ay) = camera.project(a);
    final (bx, by) = camera.project(b);
    final z = camera.depth(position);
    final width = 2 * villagerRadius * camera.scale / z;
    final rgb = _villagerColor(villager.spec.kind);
    final color = villager.isStanding
        ? 'rgb(${rgb.$1},${rgb.$2},${rgb.$3})'
        : 'rgb(230,30,30)';
    villagerDraws.add((
      z,
      '<line x1="${(x0 + ax).toStringAsFixed(1)}" y1="${ay.toStringAsFixed(1)}" '
          'x2="${(x0 + bx).toStringAsFixed(1)}" y2="${by.toStringAsFixed(1)}" '
          'stroke="$color" stroke-width="${width.toStringAsFixed(1)}" '
          'stroke-linecap="round"/>'
          '<circle cx="${(x0 + ax).toStringAsFixed(1)}" cy="${ay.toStringAsFixed(1)}" '
          'r="${(width * 0.22).toStringAsFixed(1)}" fill="rgb(250,220,190)"/>'
          '<text x="${(x0 + ax + width * 0.6).toStringAsFixed(1)}" '
          'y="${(ay - width * 0.5).toStringAsFixed(1)}" font-size="13" '
          'fill="black">${villager.index}</text>',
    ));
  }
  final rock = sim.rock;
  if (rock != null && !rock.loaded) {
    final p = rock.position;
    final (px, py) = camera.project(p);
    final z = camera.depth(p);
    villagerDraws.add((
      z,
      '<circle cx="${(x0 + px).toStringAsFixed(1)}" cy="${py.toStringAsFixed(1)}" '
          'r="${(rockRadius * camera.scale / z).toStringAsFixed(1)}" '
          'fill="rgb(90,80,75)" stroke="black"/>',
    ));
  }

  // Painter's order: far to near, villagers and rock mixed in by depth.
  final draws = <(double, String)>[
    for (final face in faces)
      (
        face.depth,
        '<polygon points="${face.points.map((p) {
              final (x, y) = camera.project(p);
              return '${(x0 + x).toStringAsFixed(1)},${y.toStringAsFixed(1)}';
            }).join(' ')}" fill="${face.fill}" fill-opacity="${face.opacity}" '
            '${face.stroke == null ? '' : 'stroke="${face.stroke}" stroke-width="0.7"'}/>',
      ),
    ...villagerDraws,
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  for (final draw in draws) {
    buffer.writeln(draw.$2);
  }
  return buffer.toString();
}

/// An SVG of [sim]: left, the player's view from behind the slingshot,
/// zoomed so the level's focus sphere fills the panel; right, a raised
/// three-quarter view from the right-hand side.
String snapshotSvg(GameSim sim, LevelSpec spec, {String caption = ''}) {
  const w = 640.0;
  const h = 560.0;
  final focus = spec.focus;
  final radius = spec.focusRadius;

  final aimEye = vm.Vector3(0, 4.4, 6.5);
  final aimDistance = (focus - aimEye).length;
  final aim = _Camera(
    aimEye,
    focus,
    (w / 2 - 20) * aimDistance / radius,
    w / 2,
    h / 2,
  );
  final sideEye = focus + vm.Vector3(radius * 1.9, radius * 0.9, radius * 2.2);
  final sideDistance = (focus - sideEye).length;
  final side = _Camera(
    sideEye,
    focus,
    (w / 2 - 20) * sideDistance / radius,
    w / 2,
    h / 2,
  );
  return '<svg xmlns="http://www.w3.org/2000/svg" width="${(w * 2).round()}" '
      'height="${h.round()}" viewBox="0 0 ${w * 2} $h">\n'
      '<rect width="${w * 2}" height="$h" fill="rgb(170,205,240)"/>\n'
      '<svg x="0" y="0" width="$w" height="$h" viewBox="0 0 $w $h">\n'
      '${_panel(sim, spec, aim, 0)}</svg>\n'
      '<svg x="$w" y="0" width="$w" height="$h" viewBox="$w 0 $w $h">\n'
      '${_panel(sim, spec, side, w)}</svg>\n'
      '<line x1="$w" y1="0" x2="$w" y2="$h" stroke="white" stroke-width="3"/>\n'
      '<text x="10" y="20" font-size="16" fill="black">$caption</text>\n'
      '</svg>\n';
}
