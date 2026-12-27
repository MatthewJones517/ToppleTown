// Tests for the parts of the renderer that are plain math or plain data:
// they need no GPU, no asset bundle and no running scene.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slingshot/game/contract/catalog.dart';
import 'package:slingshot/render/kit_assets.dart';
import 'package:slingshot/render/particles.dart';
import 'package:slingshot/render/slingshot_visual.dart';
import 'package:slingshot/render/terrain.dart';
import 'package:slingshot/render/toon_materials.dart';
import 'package:vector_math/vector_math.dart' as vm;

void main() {
  group('terrain', () {
    test('is exactly flat at y=0 across the play area and a margin around it', () {
      for (var x = kPlayMinX - 4; x <= kPlayMaxX + 4; x += 0.5) {
        for (var z = kPlayMinZ - 4; z <= kPlayMaxZ + 4; z += 0.5) {
          expect(terrainHeight(x, z), 0.0, reason: 'at ($x, $z)');
        }
      }
    });

    test('rolls into hills outside and never dips below the play field', () {
      var highest = 0.0;
      for (var x = -kTerrainHalfSize; x <= kTerrainHalfSize; x += 7) {
        for (var z = -kTerrainHalfSize; z <= kTerrainHalfSize; z += 7) {
          final h = terrainHeight(x, z);
          expect(h, greaterThanOrEqualTo(-0.001), reason: 'at ($x, $z)');
          if (h > highest) highest = h;
        }
      }
      expect(highest, greaterThan(5.0));
    });

    test('leaves the flat area without a step', () {
      // One terrain cell outside the flat rectangle is still nearly level.
      expect(terrainHeight(kFlatMaxX + kTerrainCell, 0).abs(), lessThan(0.6));
      expect(terrainHeight(0, kFlatMinZ - kTerrainCell).abs(), lessThan(0.6));
    });
  });

  group('pouch spring', () {
    test('overshoots through the fork, then settles at rest', () {
      final spring = PouchSpring()..rest.setValues(0, 2.9, 0.3);
      spring.releaseFrom(vm.Vector3(0.2, 2.2, 2.0));
      var furthestForward = double.infinity;
      var steps = 0;
      while (spring.step(1 / 144) && steps < 144 * 5) {
        if (spring.position.z < furthestForward) furthestForward = spring.position.z;
        steps++;
      }
      expect(spring.active, isFalse, reason: 'still moving after 5 s');
      expect(steps / 144, lessThan(2.5), reason: 'the wobble should be over quickly');
      expect(furthestForward, lessThan(0.3 - 0.3), reason: 'no overshoot past rest');
      expect(spring.position.distanceTo(spring.rest), lessThan(1e-6));
    });

    test('stays stable when a frame takes a long time', () {
      final spring = PouchSpring()..rest.setValues(0, 3, 0);
      spring.releaseFrom(vm.Vector3(0, 2, 2.5));
      for (var i = 0; i < 40; i++) {
        spring.step(0.5);
        expect(spring.position.length, lessThan(10));
      }
      expect(spring.position.distanceTo(spring.rest), lessThan(0.01));
    });

    test('does nothing until released', () {
      final spring = PouchSpring()..rest.setValues(1, 2, 3);
      spring.settle();
      expect(spring.step(0.016), isFalse);
      expect(spring.position, vm.Vector3(1, 2, 3));
    });
  });

  group('particle sim', () {
    test('recycles the oldest particle when full instead of growing', () {
      final sim = ParticleSim(8);
      for (var n = 0; n < 20; n++) {
        sim.spawn(x: n.toDouble(), y: 1, z: 0, lifetime: 1, size: 0.2);
      }
      expect(sim.aliveCount, 8);
      // The survivors are the last eight spawned.
      final xs = [for (var i = 0; i < 8; i++) sim.px[i]]..sort();
      expect(xs, [12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0]);
    });

    test('particles die at the end of their life', () {
      final sim = ParticleSim(4);
      sim.spawn(x: 0, y: 1, z: 0, lifetime: 0.5, size: 0.2);
      sim.spawn(x: 0, y: 1, z: 0, lifetime: 1.5, size: 0.2);
      for (var n = 0; n < 60; n++) {
        sim.step(1 / 60);
      }
      expect(sim.aliveCount, 1);
      for (var n = 0; n < 60; n++) {
        sim.step(1 / 60);
      }
      expect(sim.aliveCount, 0);
    });

    test('debris falls, bounces, and comes to lie on the ground', () {
      final sim = ParticleSim(1);
      final i = sim.spawn(x: 0, y: 2, z: 0, lifetime: 30, size: 0.2);
      sim
        ..vx[i] = 1.5
        ..gravity[i] = 18
        ..bounce[i] = 0.4
        ..curve[i] = SizeCurve.shrinkLate.index;
      var bounced = false;
      for (var n = 0; n < 144 * 6; n++) {
        sim.step(1 / 144);
        if (sim.vy[i] > 0) bounced = true;
        expect(sim.py[i], greaterThanOrEqualTo(0.0999));
      }
      expect(bounced, isTrue);
      expect(sim.vy[i], 0);
      expect(sim.vx[i], 0);
      expect(sim.py[i], closeTo(0.1, 1e-4));
    });

    test('a puff pops past its size, then shrinks to nothing', () {
      final sim = ParticleSim(1);
      final i = sim.spawn(x: 0, y: 0, z: 0, lifetime: 1, size: 1);
      var largest = 0.0;
      for (var n = 0; n < 99; n++) {
        sim.step(0.01);
        final s = sim.sizeAt(i);
        expect(s, greaterThanOrEqualTo(0));
        if (s > largest) largest = s;
      }
      expect(largest, greaterThan(1.0));
      expect(largest, lessThan(1.3));
      // One step before the end of its life it is almost gone.
      expect(sim.sizeAt(i), lessThan(0.05));
    });

    test('fading particles reach zero alpha, others keep theirs', () {
      final sim = ParticleSim(2);
      final a = sim.spawn(x: 0, y: 0, z: 0, lifetime: 1, size: 1);
      final b = sim.spawn(x: 0, y: 0, z: 0, lifetime: 1, size: 1);
      sim.fade[a] = 1;
      sim.alpha[b] = 0.7;
      for (var n = 0; n < 99; n++) {
        sim.step(0.01);
      }
      expect(sim.alphaAt(a), lessThan(0.001));
      expect(sim.alphaAt(b), closeTo(0.7, 1e-6));
    });
  });

  group('material recipes', () {
    test('only the glass pane is see-through', () {
      expect(recipeFor('mat_glass').glass, isTrue);
      expect(recipeFor('mat_glass').opacity, lessThan(0.6));
      for (final name in ['mat_glass_edge', 'mat_glass_shine', 'mat_wood_light', 'mat_stone', 'mat_skin']) {
        expect(recipeFor(name).glass, isFalse, reason: name);
      }
    });

    test('metal and gold shade as metal, wood, stone and skin do not', () {
      expect(recipeFor('mat_metal').metal, greaterThan(0.5));
      expect(recipeFor('mat_metal_dark').metal, greaterThan(0.5));
      expect(recipeFor('mat_gold').metal, greaterThan(0.5));
      for (final name in ['mat_wood_light', 'mat_stone', 'mat_skin', 'mat_cloth_red']) {
        expect(recipeFor(name).metal, 0.0, reason: name);
      }
    });

    test('face features sit on a nearer depth layer than the skin and carry no outline', () {
      for (final name in ['mat_eye_white', 'mat_eye_black', 'mat_brow', 'mat_mouth', 'mat_tongue']) {
        final recipe = recipeFor(name);
        expect(recipe.depthLayer, greaterThan(recipeFor('mat_skin').depthLayer), reason: name);
        expect(recipe.outlined, isFalse, reason: name);
      }
    });

    test('a name nobody planned for still gets a usable recipe', () {
      final recipe = recipeFor('mat_something_new');
      expect(recipe.glass, isFalse);
      expect(recipe.outlined, isTrue);
      expect(recipeFor('mat_cloth_anything').softness, recipeFor('mat_cloth_red').softness);
    });
  });

  group('kit', () {
    final manifest =
        jsonDecode(File('assets/models/manifest.json').readAsStringSync()) as Map<String, dynamic>;
    final assets = manifest['assets'] as Map<String, dynamic>;

    test('has a loader for every model in the manifest, and no others', () {
      expect(kitLoaders.keys.toSet(), assets.keys.toSet());
    });

    test('every model file the loaders name exists', () {
      for (final id in kitLoaders.keys) {
        expect(File('assets/models/$id.glb').existsSync(), isTrue, reason: id);
      }
    });

    test('every block kind of the catalog has a model in the kit', () {
      for (final kind in BlockKind.values) {
        expect(kitLoaders.containsKey(kind.assetId), isTrue, reason: kind.name);
      }
    });

    test('every material name in the kit resolves to a recipe', () {
      final names = <String>{
        for (final asset in assets.values)
          ...((asset as Map<String, dynamic>)['materials'] as List).cast<String>(),
      };
      expect(names, isNotEmpty);
      for (final name in names) {
        expect(() => recipeFor(name), returnsNormally, reason: name);
      }
    });
  });
}
