import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';

/// Name of the custom vertex attribute assets/materials/outline.fmat reads.
const String kOutlineNormalAttribute = 'outline_normal';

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
  final parts = <MeshData>[];
  for (final primitive in mesh.primitives) {
    try {
      final data = primitive.geometry.extractMeshData();
      if (data.normals == null) return false;
      parts.add(data);
    } catch (error) {
      debugPrint('[render] outline: geometry not readable ($error)');
      return false;
    }
  }

  // Distinct face normals per welded position.
  final corners = <(int, int, int), List<double>>{};
  (int, int, int) keyOf(Float32List p, int i) => (
    (p[i] * 20000).round(),
    (p[i + 1] * 20000).round(),
    (p[i + 2] * 20000).round(),
  );

  for (final data in parts) {
    final positions = data.positions;
    final normals = data.normals!;
    for (var v = 0; v < data.vertexCount; v++) {
      final i = v * 3;
      final list = corners.putIfAbsent(keyOf(positions, i), () => <double>[]);
      final nx = normals[i], ny = normals[i + 1], nz = normals[i + 2];
      var known = false;
      for (var k = 0; k < list.length; k += 3) {
        if (list[k] * nx + list[k + 1] * ny + list[k + 2] * nz > 0.999) {
          known = true;
          break;
        }
      }
      if (!known) list..add(nx)..add(ny)..add(nz);
    }
  }

  for (var part = 0; part < parts.length; part++) {
    final data = parts[part];
    final positions = data.positions;
    final out = Float32List(data.vertexCount * 3);
    for (var v = 0; v < data.vertexCount; v++) {
      final i = v * 3;
      final list = corners[keyOf(positions, i)]!;
      var sx = 0.0, sy = 0.0, sz = 0.0;
      for (var k = 0; k < list.length; k += 3) {
        sx += list[k];
        sy += list[k + 1];
        sz += list[k + 2];
      }
      final length = math.sqrt(sx * sx + sy * sy + sz * sz);
      if (length < 1e-6) {
        // Opposed normals (a thin sheet): keep this vertex's own normal.
        out[i] = data.normals![i];
        out[i + 1] = data.normals![i + 1];
        out[i + 2] = data.normals![i + 2];
        continue;
      }
      sx /= length;
      sy /= length;
      sz /= length;
      // Average projection of the direction on the faces it serves; dividing
      // by it makes each face move out by about one unit.
      var projection = 0.0;
      for (var k = 0; k < list.length; k += 3) {
        projection += sx * list[k] + sy * list[k + 1] + sz * list[k + 2];
      }
      projection /= list.length / 3;
      final miter = (1.0 / math.max(projection, 0.4)).clamp(1.0, 2.2);
      out[i] = sx * miter;
      out[i + 1] = sy * miter;
      out[i + 2] = sz * miter;
    }
    mesh.primitives[part].geometry.setCustomAttribute(
      kOutlineNormalAttribute,
      out,
      components: 3,
    );
  }
  return true;
}
