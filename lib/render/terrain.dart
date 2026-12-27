import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';

/// The play area promised flat and free of props by the game contract.
const double kPlayMinX = -14.0;
const double kPlayMaxX = 14.0;
const double kPlayMinZ = -40.0;
const double kPlayMaxZ = 6.0;

/// The land is exactly flat inside this rectangle, which contains the play
/// area with room to spare. Its edges lie on terrain grid lines, so the flat
/// part can be a mesh of its own.
const double kFlatMinX = -24.0;
const double kFlatMaxX = 24.0;
const double kFlatMinZ = -48.0;
const double kFlatMaxZ = 16.0;

/// Half the side of the square of land, in meters.
const double kTerrainHalfSize = 280.0;

/// Side of one terrain grid cell. The flat rectangle's edges and
/// [kTerrainHalfSize] are multiples of it.
const double kTerrainCell = 4.0;

double _smoothstep(double a, double b, double x) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}

double _hash(int x, int z) {
  var h = (x * 374761393 + z * 668265263) & 0x7fffffff;
  h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
  return ((h ^ (h >> 16)) & 0xffff) / 65535.0;
}

double _valueNoise(double x, double z) {
  final xi = x.floor();
  final zi = z.floor();
  var fx = x - xi;
  var fz = z - zi;
  fx = fx * fx * (3.0 - 2.0 * fx);
  fz = fz * fz * (3.0 - 2.0 * fz);
  final a = _hash(xi, zi);
  final b = _hash(xi + 1, zi);
  final c = _hash(xi, zi + 1);
  final d = _hash(xi + 1, zi + 1);
  return (a + (b - a) * fx) + ((c + (d - c) * fx) - (a + (b - a) * fx)) * fz;
}

/// How far ([x], [z]) lies outside the flat middle of the land; 0 inside.
double distanceOutsideFlat(double x, double z) {
  final dx = math.max(0.0, math.max(x - kFlatMaxX, kFlatMinX - x));
  final dz = math.max(0.0, math.max(z - kFlatMaxZ, kFlatMinZ - z));
  return math.sqrt(dx * dx + dz * dz);
}

/// Height of the land at ([x], [z]): exactly 0 in and around the play area,
/// rolling into soft hills beyond it and rising toward the horizon so the
/// world reads as a wide bowl.
double terrainHeight(double x, double z) {
  final d = distanceOutsideFlat(x, z);
  if (d <= 0.0) return 0.0;
  final ramp = _smoothstep(0.0, 42.0, d);
  final rolling =
      _valueNoise(x * 0.021 + 3.7, z * 0.021 + 1.3) * 0.65 +
      _valueNoise(x * 0.052 + 9.1, z * 0.052 + 4.4) * 0.35;
  final rim = _smoothstep(40.0, 250.0, d);
  return ramp * (rolling * rolling * 9.0) + rim * rim * 26.0;
}

/// Builds the land as a patchwork of grid meshes with normals from the
/// height function.
///
/// The flat middle is one patch and the hills around it are cut into
/// pieces, because the engine fits its depth range to what the camera can
/// see only while the camera is outside every mesh's bounding box: one big
/// mesh would always contain the camera.
List<MeshGeometry> buildTerrainPatches() {
  List<double> cuts(double flatMin, double flatMax) {
    final out = <double>[];
    const patch = 64.0;
    for (var v = -kTerrainHalfSize; v < flatMin - 1e-6; v += patch) {
      out.add(v);
    }
    out
      ..add(flatMin)
      ..add(flatMax);
    for (var v = flatMax + patch; v < kTerrainHalfSize - 1e-6; v += patch) {
      out.add(v);
    }
    out.add(kTerrainHalfSize);
    return out;
  }

  final xs = cuts(kFlatMinX, kFlatMaxX);
  final zs = cuts(kFlatMinZ, kFlatMaxZ);
  return [
    for (var j = 0; j < zs.length - 1; j++)
      for (var i = 0; i < xs.length - 1; i++)
        _buildPatch(xs[i], xs[i + 1], zs[j], zs[j + 1]),
  ];
}

MeshGeometry _buildPatch(double minX, double maxX, double minZ, double maxZ) {
  final cellsX = ((maxX - minX) / kTerrainCell).round();
  final cellsZ = ((maxZ - minZ) / kTerrainCell).round();
  final sideX = cellsX + 1;
  final sideZ = cellsZ + 1;
  final positions = Float32List(sideX * sideZ * 3);
  final normals = Float32List(sideX * sideZ * 3);
  for (var j = 0; j < sideZ; j++) {
    final z = minZ + j * kTerrainCell;
    for (var i = 0; i < sideX; i++) {
      final x = minX + i * kTerrainCell;
      final o = (j * sideX + i) * 3;
      positions[o] = x;
      positions[o + 1] = terrainHeight(x, z);
      positions[o + 2] = z;
      const e = 1.0;
      final sx = terrainHeight(x + e, z) - terrainHeight(x - e, z);
      final sz = terrainHeight(x, z + e) - terrainHeight(x, z - e);
      final length = math.sqrt(sx * sx + 4 * e * e + sz * sz);
      normals[o] = -sx / length;
      normals[o + 1] = 2 * e / length;
      normals[o + 2] = -sz / length;
    }
  }
  final indices = <int>[];
  for (var j = 0; j < cellsZ; j++) {
    for (var i = 0; i < cellsX; i++) {
      final a = j * sideX + i;
      final b = a + 1;
      final c = a + sideX;
      final d = c + 1;
      // Counter-clockwise seen from above.
      indices
        ..add(a)
        ..add(c)
        ..add(b)
        ..add(b)
        ..add(c)
        ..add(d);
    }
  }
  return MeshGeometry.fromArrays(
    positions: positions,
    normals: normals,
    indices: indices,
  );
}
