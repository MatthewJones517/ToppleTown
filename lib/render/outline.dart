import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';

/// Name of the custom vertex attribute assets/materials/outline.fmat reads.
const String kOutlineNormalAttribute = 'outline_normal';

/// The weld grid has this many steps per unit of length. Vertices that round
/// to the same grid point are welded into one corner.
const int _weldStepsPerUnit = 20000;

/// Two unit normals whose dot product is above this point the same way.
const double _sameDirectionCosine = 0.999;

/// The outline may be pushed out at most this many times further at a
/// corner than on a flat face, or a sharp corner would grow a long spike.
const double _longestMiter = 2.2;

/// Stands in for a smaller projection when working out the miter, so a very
/// sharp corner never divides by nearly nothing.
const double _smallestMiterProjection = 0.4;

/// A vertex position snapped to the weld grid: vertices in the same place
/// get equal keys.
typedef _WeldedPosition = (int, int, int);

/// For each welded position, the distinct face normals that meet there,
/// stored one after another as x, y, z.
typedef _FaceNormalsByCorner = Map<_WeldedPosition, List<double>>;

/// Bakes the outline hull direction into every geometry of [mesh].
///
/// An inverted hull pushed along the shading normals tears open at hard
/// edges, where one corner has a different normal per face. This welds the
/// vertices of all of the mesh's primitives by position and gives each the
/// direction that moves every face meeting there outward by the same amount
/// (the vector's length is that miter factor, 1 on a smooth surface and
/// about 1.7 on a cube corner).
///
/// Returns false, leaving the mesh untouched, when a geometry cannot be read
/// back; the outline material then falls back to the shading normal.
bool bakeOutlineNormals(Mesh mesh) {
  final geometries = _readGeometries(mesh);
  if (geometries == null) return false;
  final faceNormalsByCorner = _collectFaceNormals(geometries);
  for (var index = 0; index < geometries.length; index++) {
    final directions = _outlineDirections(
      geometries[index],
      faceNormalsByCorner,
    );
    mesh.primitives[index].geometry.setCustomAttribute(
      kOutlineNormalAttribute,
      directions,
      components: 3,
    );
  }
  return true;
}

// The vertex data of each primitive of [mesh], in order, or null when one
// of them cannot be read back or has no normals.
List<MeshData>? _readGeometries(Mesh mesh) {
  final geometries = <MeshData>[];
  for (final primitive in mesh.primitives) {
    try {
      final data = primitive.geometry.extractMeshData();
      if (data.normals == null) return null;
      geometries.add(data);
    } catch (error) {
      debugPrint('[render] outline: geometry not readable ($error)');
      return null;
    }
  }
  return geometries;
}

// [offset] is where the vertex's x sits in [positions]; y and z follow it.
_WeldedPosition _weldedPositionAt(Float32List positions, int offset) => (
  (positions[offset] * _weldStepsPerUnit).round(),
  (positions[offset + 1] * _weldStepsPerUnit).round(),
  (positions[offset + 2] * _weldStepsPerUnit).round(),
);

_FaceNormalsByCorner _collectFaceNormals(List<MeshData> geometries) {
  final faceNormalsByCorner = <_WeldedPosition, List<double>>{};
  for (final data in geometries) {
    final positions = data.positions;
    final normals = data.normals!;
    for (var vertex = 0; vertex < data.vertexCount; vertex++) {
      final offset = vertex * 3;
      final faceNormals = faceNormalsByCorner.putIfAbsent(
        _weldedPositionAt(positions, offset),
        () => <double>[],
      );
      final x = normals[offset];
      final y = normals[offset + 1];
      final z = normals[offset + 2];
      if (!_containsDirection(faceNormals, x, y, z)) {
        faceNormals
          ..add(x)
          ..add(y)
          ..add(z);
      }
    }
  }
  return faceNormalsByCorner;
}

bool _containsDirection(List<double> normals, double x, double y, double z) {
  for (var n = 0; n < normals.length; n += 3) {
    final dot = normals[n] * x + normals[n + 1] * y + normals[n + 2] * z;
    if (dot > _sameDirectionCosine) return true;
  }
  return false;
}

// For each vertex of [data], the direction to push the outline hull in,
// as x, y, z; its length is the miter factor.
Float32List _outlineDirections(
  MeshData data,
  _FaceNormalsByCorner faceNormalsByCorner,
) {
  final positions = data.positions;
  final directions = Float32List(data.vertexCount * 3);
  for (var vertex = 0; vertex < data.vertexCount; vertex++) {
    final offset = vertex * 3;
    final faceNormals =
        faceNormalsByCorner[_weldedPositionAt(positions, offset)]!;
    var sumX = 0.0, sumY = 0.0, sumZ = 0.0;
    for (var n = 0; n < faceNormals.length; n += 3) {
      sumX += faceNormals[n];
      sumY += faceNormals[n + 1];
      sumZ += faceNormals[n + 2];
    }
    final length = math.sqrt(sumX * sumX + sumY * sumY + sumZ * sumZ);
    if (length < 1e-6) {
      // Opposed normals (a thin sheet): keep this vertex's own normal.
      directions[offset] = data.normals![offset];
      directions[offset + 1] = data.normals![offset + 1];
      directions[offset + 2] = data.normals![offset + 2];
      continue;
    }
    final directionX = sumX / length;
    final directionY = sumY / length;
    final directionZ = sumZ / length;
    // Average projection of the direction on the faces it serves; dividing
    // by it makes each face move out by about one unit.
    var projection = 0.0;
    for (var n = 0; n < faceNormals.length; n += 3) {
      projection +=
          directionX * faceNormals[n] +
          directionY * faceNormals[n + 1] +
          directionZ * faceNormals[n + 2];
    }
    projection /= faceNormals.length / 3;
    final miter = (1.0 / math.max(projection, _smallestMiterProjection)).clamp(
      1.0,
      _longestMiter,
    );
    directions[offset] = directionX * miter;
    directions[offset + 1] = directionY * miter;
    directions[offset + 2] = directionZ * miter;
  }
  return directions;
}
