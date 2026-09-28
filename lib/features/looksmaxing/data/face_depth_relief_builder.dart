// lib/features/looksmaxing/data/face_depth_relief_builder.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../../services/vision/face_mesh_pipeline.dart';
import '../domain/models/face_depth_relief.dart';
import '../domain/models/face_landmark_topology.dart';
import 'depth_anything_runner.dart';

/// Turns one inferred depth map into the display-only face relief.
///
/// The input is the depth model's inverse depth over the whole photograph and
/// the frontal still's own 478 landmarks. The output is a dense grid over the
/// face, lifted by the inferred depth, with the photograph itself as texture.
/// Everything here is pure Dart, so the geometry can be tested without a
/// runtime: the depth map is just an array of numbers.
///
/// Scale is anchored the same way the reconstruction's is: x and y are
/// interocular units measured from the midpoint of the two iris centres, read
/// from the landmarks the capture already produced. The relief therefore lines
/// up with the measured geometry when both are shown, without either claiming
/// to be the other.
///
/// The face is separated from the background by the depth map itself — cells
/// whose inferred depth sits within a small margin above the frame's far
/// depth are outside the face. A cell is kept when its depth clears that
/// margin; the kept region grows by one cell so the drawn patch ends on
/// photograph-backed terrain rather than mid-air, and everything farther out
/// is simply not built.
class FaceDepthReliefBuilder {
  FaceDepthReliefBuilder._();

  /// Output grid resolution. 160 × 160 balances two costs: finer than this
  /// stops adding visible detail the 518-cell depth map does not carry, and
  /// coarser than this starts to facet the nose and the lips. The triangle
  /// count stays near 50k, which the depth-bucketed painter draws comfortably.
  static const int gridColumns = 160;
  static const int gridRows = 160;

  /// Peak forward displacement of the relief, in interocular units. A real
  /// face projects roughly a third of an interocular distance from the eye
  /// plane to the nose tip; the inferred depth is scaled to fill that, so the
  /// relief reads as a head rather than as a shallow embossing.
  static const double reliefGain = 0.32;

  /// Fraction of the frame's depth range above its minimum that still counts
  /// as background. Inverse depth grows towards the camera, so anything within
  /// this margin of the far end is behind the face.
  static const double backgroundMarginFraction = 0.06;

  /// How much the face box is widened before sampling, so hair and jaw are
  /// inside the grid rather than cut by it.
  static const double boxPaddingFraction = 0.08;

  /// Neighbour-averaging passes over the grid depths before lifting, calming
  /// cell-to-cell inference noise without shifting the large forms.
  static const int smoothingPasses = 2;

  /// Builds the relief, or returns null when there is nothing honest to build:
  /// no landmarks (so no anchor and no face box), no usable face in the depth
  /// map, or a face so small in the frame that the grid would be mostly holes.
  static FaceDepthRelief? build({
    required DepthMap depth,
    required List<MeshLandmark>? landmarks,
  }) {
    if (landmarks == null || landmarks.length <= FaceLandmarkTopology.rightIrisCentre) {
      return null;
    }
    if (depth.size <= 1 || depth.depth.length < depth.size * depth.size) {
      return null;
    }

    final left = landmarks[FaceLandmarkTopology.leftIrisCentre];
    final right = landmarks[FaceLandmarkTopology.rightIrisCentre];
    final interocular = (right.x - left.x).abs();
    if (interocular < 1e-6) return null;
    final anchorX = (left.x + right.x) / 2.0;
    final anchorY = (left.y + right.y) / 2.0;

    // Face box over every landmark, padded, in the landmarks' normalised
    // 0..1 frame — the same frame the texture coordinates live in.
    var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0;
    for (final landmark in landmarks) {
      minX = math.min(minX, landmark.x);
      minY = math.min(minY, landmark.y);
      maxX = math.max(maxX, landmark.x);
      maxY = math.max(maxY, landmark.y);
    }
    if (maxX <= minX || maxY <= minY) return null;
    final padX = (maxX - minX) * boxPaddingFraction;
    final padY = (maxY - minY) * boxPaddingFraction;
    final boxLeft = (minX - padX).clamp(0.0, 1.0);
    final boxTop = (minY - padY).clamp(0.0, 1.0);
    final boxRight = (maxX + padX).clamp(0.0, 1.0);
    final boxBottom = (maxY + padY).clamp(0.0, 1.0);
    final boxWidth = boxRight - boxLeft;
    final boxHeight = boxBottom - boxTop;
    if (boxWidth <= 1e-9 || boxHeight <= 1e-9) return null;

    // Sample the depth map on the output grid, then smooth it in place.
    final size = depth.size;
    final grid = Float32List(gridRows * gridColumns);
    for (int row = 0; row < gridRows; row++) {
      final v = row / (gridRows - 1);
      final ny = boxTop + v * boxHeight;
      final gy = ((ny - boxTop) / boxHeight) * (size - 1);
      for (int col = 0; col < gridColumns; col++) {
        final u = col / (gridColumns - 1);
        final nx = boxLeft + u * boxWidth;
        final gx = ((nx - boxLeft) / boxWidth) * (size - 1);
        grid[row * gridColumns + col] = _sampleBilinear(
          depth.depth,
          size,
          gx,
          gy,
        );
      }
    }
    for (int pass = 0; pass < smoothingPasses; pass++) {
      _smoothOnce(grid, gridRows, gridColumns);
    }

    // Face versus background, from the smoothed depths themselves.
    var minDepth = double.infinity;
    var maxDepth = -double.infinity;
    for (final value in grid) {
      minDepth = math.min(minDepth, value);
      maxDepth = math.max(maxDepth, value);
    }
    if (!(maxDepth - minDepth > 1e-9)) return null;
    final backgroundThreshold =
        minDepth + (maxDepth - minDepth) * backgroundMarginFraction;

    final drawn = Uint8List(gridRows * gridColumns);
    var drawnCount = 0;
    for (int i = 0; i < grid.length; i++) {
      if (grid[i] > backgroundThreshold) {
        drawn[i] = 1;
        drawnCount++;
      }
    }
    // A frame in which the face fills almost nothing — the model saw a
    // landscape — has no face to show.
    if (drawnCount < grid.length * 0.05) return null;

    // Grow the kept region by one cell so the drawn patch ends on
    // photograph-backed terrain instead of a hard hull edge.
    final dilated = Uint8List.fromList(drawn);
    for (int row = 0; row < gridRows; row++) {
      for (int col = 0; col < gridColumns; col++) {
        final i = row * gridColumns + col;
        if (drawn[i] == 1) continue;
        final up = row > 0 && drawn[i - gridColumns] == 1;
        final down = row < gridRows - 1 && drawn[i + gridColumns] == 1;
        final leftCell = col > 0 && drawn[i - 1] == 1;
        final rightCell = col < gridColumns - 1 && drawn[i + 1] == 1;
        if (up || down || leftCell || rightCell) dilated[i] = 1;
      }
    }

    // Lift. Depth is normalised over the kept cells only, so the face's own
    // range fills the gain whatever the background read; the outer ring sits
    // at the far end of that range, flat, closing the silhouette.
    var keptMin = double.infinity;
    var keptMax = -double.infinity;
    for (int i = 0; i < grid.length; i++) {
      if (dilated[i] == 1) {
        keptMin = math.min(keptMin, grid[i]);
        keptMax = math.max(keptMax, grid[i]);
      }
    }
    final keptSpan = math.max(keptMax - keptMin, 1e-9);

    // Vertex per grid cell, kept or not, so a cell's index never depends on
    // the mask: (row, col) → row * gridColumns + col, always. Triangles only
    // reference drawn cells, so the undrawn vertices are never painted.
    final vertexCount = gridRows * gridColumns;
    final positions = Float32List(vertexCount * 3);
    final textureCoordinates = Float32List(vertexCount * 2);
    for (int row = 0; row < gridRows; row++) {
      for (int col = 0; col < gridColumns; col++) {
        final i = row * gridColumns + col;
        final u = col / (gridColumns - 1);
        final v = row / (gridRows - 1);
        final nx = boxLeft + u * boxWidth;
        final ny = boxTop + v * boxHeight;
        final z01 = ((grid[i] - keptMin) / keptSpan).clamp(0.0, 1.0);
        positions[i * 3] = ((nx - anchorX) / interocular).toDouble();
        positions[(i * 3) + 1] = ((ny - anchorY) / interocular).toDouble();
        // The capture's depth convention: negative towards the camera, which
        // `MeshViewGeometry.vertexToView` negates exactly once on its way
        // into the viewer.
        positions[(i * 3) + 2] = (-z01 * reliefGain).toDouble();
        textureCoordinates[i * 2] = nx.toDouble();
        textureCoordinates[(i * 2) + 1] = ny.toDouble();
      }
    }

    final triangleIndices = <int>[];
    for (int row = 0; row < gridRows - 1; row++) {
      for (int col = 0; col < gridColumns - 1; col++) {
        final v00 = row * gridColumns + col;
        final v10 = v00 + 1;
        final v01 = v00 + gridColumns;
        final v11 = v01 + 1;
        if (dilated[v00] != 1 ||
            dilated[v10] != 1 ||
            dilated[v01] != 1 ||
            dilated[v11] != 1) {
          continue;
        }
        triangleIndices
          ..add(v00)
          ..add(v01)
          ..add(v10)
          ..add(v10)
          ..add(v01)
          ..add(v11);
      }
    }
    if (triangleIndices.isEmpty) return null;

    var drawnCells = 0;
    for (int i = 0; i < dilated.length; i++) {
      if (dilated[i] == 1) drawnCells++;
    }

    return FaceDepthRelief(
      positions: positions,
      triangleIndices: triangleIndices,
      vertexCount: vertexCount,
      textureCoordinates: textureCoordinates,
      meta: FaceDepthReliefMeta(
        gridColumns: gridColumns,
        gridRows: gridRows,
        reliefGain: reliefGain,
        discardedCells: vertexCount - drawnCells,
        engineId: DepthAnythingRunner.engineId,
        source: DepthAnythingRunner.textureSource,
        createdAt: DateTime.now(),
      ),
    );
  }

  /// Bilinear sample of a square [size] × [size] field at continuous
  /// coordinates, clamped at the edges.
  static double _sampleBilinear(
    Float32List data,
    int size,
    double gx,
    double gy,
  ) {
    final x0 = gx.floor().clamp(0, size - 1);
    final y0 = gy.floor().clamp(0, size - 1);
    final x1 = math.min(x0 + 1, size - 1);
    final y1 = math.min(y0 + 1, size - 1);
    final fx = (gx - x0).clamp(0.0, 1.0);
    final fy = (gy - y0).clamp(0.0, 1.0);
    final d00 = data[y0 * size + x0];
    final d10 = data[y0 * size + x1];
    final d01 = data[y1 * size + x0];
    final d11 = data[y1 * size + x1];
    return ((d00 * (1 - fx)) + (d10 * fx)) * (1 - fy) +
        ((d01 * (1 - fx)) + (d11 * fx)) * fy;
  }

  /// One 4-neighbour averaging pass, in place on a copy so the pass is a true
  /// mean of the previous state rather than a sweep that remembers itself.
  static void _smoothOnce(Float32List grid, int rows, int columns) {
    final previous = Float32List.fromList(grid);
    for (int row = 0; row < rows; row++) {
      for (int col = 0; col < columns; col++) {
        final i = row * columns + col;
        var sum = previous[i];
        var count = 1;
        if (row > 0) {
          sum += previous[i - columns];
          count++;
        }
        if (row < rows - 1) {
          sum += previous[i + columns];
          count++;
        }
        if (col > 0) {
          sum += previous[i - 1];
          count++;
        }
        if (col < columns - 1) {
          sum += previous[i + 1];
          count++;
        }
        grid[i] = sum / count;
      }
    }
  }
}
