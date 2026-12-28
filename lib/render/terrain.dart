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
const double kTerrainCellSize = 4.0;

/// The hills around the flat part are cut into patches about this wide.
const double _patchSize = 64.0;

/// How high the rolling hills get, and how much higher still the land
/// climbs at the horizon, in meters.
const double _rollingHillHeight = 9.0;
const double _rimHeight = 26.0;

// 0 up to [edge0], 1 from [edge1] on, and a smooth S-curve in between.
double _smoothstep(double edge0, double edge1, double x) {
  final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}

// A fixed, random-looking value from 0 to 1 for the grid point (x, z). The
// big numbers have no meaning beyond scrambling the bits well.
double _gridValue(int x, int z) {
  var bits = (x * 374761393 + z * 668265263) & 0x7fffffff;
  bits = ((bits ^ (bits >> 13)) * 1274126177) & 0x7fffffff;
  return ((bits ^ (bits >> 16)) & 0xffff) / 65535.0;
}

// Smooth noise from 0 to 1: the values of the four grid points around
// (x, z), blended by how close the point is to each.
double _valueNoise(double x, double z) {
  final cellX = x.floor();
  final cellZ = z.floor();
  // How far across its cell the point is, eased so that the noise has no
  // crease where cells meet.
  var acrossX = x - cellX;
  var acrossZ = z - cellZ;
  acrossX = acrossX * acrossX * (3.0 - 2.0 * acrossX);
  acrossZ = acrossZ * acrossZ * (3.0 - 2.0 * acrossZ);
  final corner = _gridValue(cellX, cellZ);
  final cornerAlongX = _gridValue(cellX + 1, cellZ);
  final cornerAlongZ = _gridValue(cellX, cellZ + 1);
  final cornerAlongBoth = _gridValue(cellX + 1, cellZ + 1);
  final lowZEdge = corner + (cornerAlongX - corner) * acrossX;
  final highZEdge = cornerAlongZ + (cornerAlongBoth - cornerAlongZ) * acrossX;
  return lowZEdge + (highZEdge - lowZEdge) * acrossZ;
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
  final distance = distanceOutsideFlat(x, z);
  if (distance <= 0.0) return 0.0;
  // The hills grow in over the first 42 m, so the flat part has no step at
  // its edge.
  final hillStrength = _smoothstep(0.0, 42.0, distance);
  // Broad swells with smaller bumps on top.
  final rolling =
      _valueNoise(x * 0.021 + 3.7, z * 0.021 + 1.3) * 0.65 +
      _valueNoise(x * 0.052 + 9.1, z * 0.052 + 4.4) * 0.35;
  // The bowl's rim climbs from 40 m out to 250 m out.
  final rimRise = _smoothstep(40.0, 250.0, distance);
  return hillStrength * (rolling * rolling * _rollingHillHeight) +
      rimRise * rimRise * _rimHeight;
}

/// Builds the land as a patchwork of grid meshes with normals from the
/// height function.
///
/// The flat middle is one patch and the hills around it are cut into
/// pieces, because the engine fits its depth range to what the camera can
/// see only while the camera is outside every mesh's bounding box: one big
/// mesh would always contain the camera.
List<MeshGeometry> buildTerrainPatches() {
  final xEdges = _patchEdges(kFlatMinX, kFlatMaxX);
  final zEdges = _patchEdges(kFlatMinZ, kFlatMaxZ);
  return [
    for (var row = 0; row < zEdges.length - 1; row++)
      for (var column = 0; column < xEdges.length - 1; column++)
        _buildPatch(
          xEdges[column],
          xEdges[column + 1],
          zEdges[row],
          zEdges[row + 1],
        ),
  ];
}

// Where the patches begin and end along one axis, from one edge of the land
// to the other: a patch every [_patchSize] up to the flat part, the flat
// part itself from [flatMin] to [flatMax], then a patch every [_patchSize]
// again.
List<double> _patchEdges(double flatMin, double flatMax) {
  // The tiny margin stops rounding from adding an edge right next to the
  // one that follows it.
  const margin = 1e-6;
  final edges = <double>[];
  for (
    var edge = -kTerrainHalfSize;
    edge < flatMin - margin;
    edge += _patchSize
  ) {
    edges.add(edge);
  }
  edges
    ..add(flatMin)
    ..add(flatMax);
  for (
    var edge = flatMax + _patchSize;
    edge < kTerrainHalfSize - margin;
    edge += _patchSize
  ) {
    edges.add(edge);
  }
  edges.add(kTerrainHalfSize);
  return edges;
}

MeshGeometry _buildPatch(double minX, double maxX, double minZ, double maxZ) {
  final cellsX = ((maxX - minX) / kTerrainCellSize).round();
  final cellsZ = ((maxZ - minZ) / kTerrainCellSize).round();
  final verticesX = cellsX + 1;
  final verticesZ = cellsZ + 1;
  final positions = Float32List(verticesX * verticesZ * 3);
  final normals = Float32List(verticesX * verticesZ * 3);
  for (var row = 0; row < verticesZ; row++) {
    final z = minZ + row * kTerrainCellSize;
    for (var column = 0; column < verticesX; column++) {
      final x = minX + column * kTerrainCellSize;
      final offset = (row * verticesX + column) * 3;
      positions[offset] = x;
      positions[offset + 1] = terrainHeight(x, z);
      positions[offset + 2] = z;
      // The normal comes from the slope: how much the land rises between a
      // point [reach] meters before this one and a point as far after it,
      // along X and along Z.
      const reach = 1.0;
      final riseX = terrainHeight(x + reach, z) - terrainHeight(x - reach, z);
      final riseZ = terrainHeight(x, z + reach) - terrainHeight(x, z - reach);
      final length = math.sqrt(
        riseX * riseX + 4 * reach * reach + riseZ * riseZ,
      );
      normals[offset] = -riseX / length;
      normals[offset + 1] = 2 * reach / length;
      normals[offset + 2] = -riseZ / length;
    }
  }
  final indices = <int>[];
  for (var row = 0; row < cellsZ; row++) {
    for (var column = 0; column < cellsX; column++) {
      // The four vertices of this cell.
      final corner = row * verticesX + column;
      final cornerAlongX = corner + 1;
      final cornerAlongZ = corner + verticesX;
      final cornerAlongBoth = cornerAlongZ + 1;
      // Two triangles, counter-clockwise seen from above.
      indices
        ..add(corner)
        ..add(cornerAlongZ)
        ..add(cornerAlongX)
        ..add(cornerAlongX)
        ..add(cornerAlongZ)
        ..add(cornerAlongBoth);
    }
  }
  return MeshGeometry.fromArrays(
    positions: positions,
    normals: normals,
    indices: indices,
  );
}
