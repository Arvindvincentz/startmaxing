// lib/features/looksmaxing/domain/models/face_depth_relief.dart

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Display-only surface: the face relief inferred from one photograph by
/// Depth Anything V2 **Small** (Apache-2.0), with that photograph itself as the
/// surface's colours.
///
/// This is deliberately **not** a [FaceReconstruction]. A reconstruction's
/// vertices are measurements, each carrying a support class that says how many
/// frames saw it, and every measurement downstream refuses to read anything the
/// capture did not support. A relief is none of that: it is a monocular depth
/// network's guess about shape, inferred from a single image, built so the
/// scan's own face can be shown photorealistically — real skin, real hair —
/// even when the multi-view capture produced nothing usable. Keeping it a
/// separate class is what stops the measurement engine from ever reading it:
/// no measurement code links to this file, and the type system keeps it that
/// way.
///
/// Conventions match the rest of the app so the existing viewer maths can be
/// reused verbatim:
///
/// * x and y are in interocular units, anchored at the midpoint of the two
///   iris centres, with y growing downwards the way the landmark frame does;
/// * z is negative towards the camera — the capture's own depth convention,
///   which `MeshViewGeometry.vertexToView` folds into the viewer's
///   +z-towards-camera sense exactly once;
/// * texture coordinates are 0..1 into the frontal photograph, so a vertex
///   shows the pixel of the user's own face it sits on.
@immutable
class FaceDepthRelief {
  /// Flat vertex positions: x0, y0, z0, x1, y1, z1, ... in interocular units.
  final Float32List positions;

  /// Flat triangle index list: a, b, c, a, b, c, ...
  final List<int> triangleIndices;

  /// Vertex count.
  final int vertexCount;

  /// Flat texture coordinates: u0, v0, u1, v1, ... in the 0..1 frame of the
  /// frontal photograph. Same vertex order as [positions].
  final Float32List textureCoordinates;

  final FaceDepthReliefMeta meta;

  const FaceDepthRelief({
    required this.positions,
    required this.triangleIndices,
    required this.vertexCount,
    required this.textureCoordinates,
    required this.meta,
  });

  /// Whether the surface carries a photograph mapping. A relief is built with
  /// one by construction; the getter exists so a decoded-from-storage instance
  /// can be checked the same way a reconstruction's texture is.
  bool get hasTextureCoordinates =>
      textureCoordinates.length >= vertexCount * 2;

  double x(int index) => positions[index * 3];
  double y(int index) => positions[(index * 3) + 1];
  double z(int index) => positions[(index * 3) + 2];

  double u(int index) => textureCoordinates[index * 2];
  double v(int index) => textureCoordinates[(index * 2) + 1];

  int get triangleCount => triangleIndices.length ~/ 3;

  /// What this view of the face is, wherever it is shown or stored. Depth
  /// inferred from one photograph is a picture of the face, not a measurement
  /// of it — and it is only trustworthy head-on, flattening past roughly 45°
  /// of turn, which is also why the drag stays clamped to 180°.
  static const String limitNote =
      'The photoreal view adds depth inferred on-device from one photograph '
      '(Depth Anything V2 Small). It shows what the face looks like; it is '
      'not a measurement, and it flattens past about 45° of turn.';

  Map<String, dynamic> toJson() => {
    'positions': [
      for (int i = 0; i < positions.length; i++)
        double.parse(positions[i].toStringAsFixed(4)),
    ],
    'triangles': triangleIndices,
    'vertex_count': vertexCount,
    'texture_coordinates': [
      for (int i = 0; i < textureCoordinates.length; i++)
        double.parse(textureCoordinates[i].toStringAsFixed(5)),
    ],
    'meta': meta.toJson(),
  };

  factory FaceDepthRelief.fromJson(Map<String, dynamic> json) {
    final vertexCount = (json['vertex_count'] as num?)?.toInt() ?? 0;
    final rawPositions = (json['positions'] as List<dynamic>?) ?? const [];
    final positions = Float32List(vertexCount * 3);
    for (int i = 0; i < math.min(rawPositions.length, positions.length); i++) {
      positions[i] = (rawPositions[i] as num).toDouble();
    }

    final rawTexture =
        (json['texture_coordinates'] as List<dynamic>?) ?? const [];
    final textureCoordinates = Float32List(vertexCount * 2);
    for (int i = 0;
        i < math.min(rawTexture.length, textureCoordinates.length);
        i++) {
      textureCoordinates[i] = (rawTexture[i] as num).toDouble();
    }

    return FaceDepthRelief(
      positions: positions,
      triangleIndices: [
        for (final index in (json['triangles'] as List<dynamic>?) ?? const [])
          (index as num).toInt(),
      ],
      vertexCount: vertexCount,
      textureCoordinates: textureCoordinates,
      meta: FaceDepthReliefMeta.fromJson(
        (json['meta'] as Map<String, dynamic>?) ?? const {},
      ),
    );
  }
}

/// Provenance of a relief, so a stored scan can say what produced it.
@immutable
class FaceDepthReliefMeta {
  /// Grid resolution the surface was built on.
  final int gridColumns;
  final int gridRows;

  /// Peak forward displacement applied to the depth map, in interocular units.
  final double reliefGain;

  /// Background grid cells the face hull cut away rather than drew.
  final int discardedCells;

  /// Engine identity, matching the convention the reconstruction's meta uses.
  final String engineId;
  final String source;

  final DateTime createdAt;

  const FaceDepthReliefMeta({
    required this.gridColumns,
    required this.gridRows,
    required this.reliefGain,
    required this.discardedCells,
    required this.engineId,
    required this.source,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
    'grid_columns': gridColumns,
    'grid_rows': gridRows,
    'relief_gain': double.parse(reliefGain.toStringAsFixed(3)),
    'discarded_cells': discardedCells,
    'engine': engineId,
    'source': source,
    'created_at': createdAt.toIso8601String(),
  };

  factory FaceDepthReliefMeta.fromJson(Map<String, dynamic> json) =>
      FaceDepthReliefMeta(
        gridColumns: (json['grid_columns'] as num?)?.toInt() ?? 0,
        gridRows: (json['grid_rows'] as num?)?.toInt() ?? 0,
        reliefGain: (json['relief_gain'] as num?)?.toDouble() ?? 0.0,
        discardedCells: (json['discarded_cells'] as num?)?.toInt() ?? 0,
        engineId: json['engine'] as String? ?? '',
        source: json['source'] as String? ?? '',
        createdAt:
            DateTime.tryParse(json['created_at'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
}
