// test/features/looksmaxing/face_depth_relief_test.dart
//
// The relief builder turns the depth model's inverse-depth map into a display
// grid. Everything here runs on synthetic depth: a dome over a disc, the way a
// face reads to a monocular depth network — a smooth foreground region over a
// flat background — with landmarks supplying the iris anchor the scale hangs
// from.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/depth_anything_runner.dart';
import 'package:train_libre/features/looksmaxing/data/face_depth_relief_builder.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_depth_relief.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/services/vision/face_mesh_pipeline.dart';

/// A depth field with a smooth foreground dome inside a disc at the frame's
/// centre, over a flat background. [noseHeight] raises the centre, so the
/// lifted grid must show its peak there.
DepthMap _domeDepth({
  int size = 64,
  double discRadiusFraction = 0.15,
  double background = 0.10,
  double foreground = 0.55,
  double noseHeight = 0.45,
  double noseCentreFraction = 0.06,
}) {
  final depth = Float32List(size * size);
  final centre = (size - 1) / 2;
  final radius = size * discRadiusFraction;
  final nose = size * noseCentreFraction;
  for (int y = 0; y < size; y++) {
    for (int x = 0; x < size; x++) {
      final distance = math.sqrt(
        (x - centre) * (x - centre) + (y - centre) * (y - centre),
      );
      var value = background;
      if (distance < radius) {
        final inside = 1 - (distance / radius);
        value = foreground + noseHeight * math.exp(-(distance * distance) / (2 * nose * nose));
        if (value < foreground) value = foreground + inside * 0.05;
      }
      depth[y * size + x] = value;
    }
  }
  return DepthMap(depth: depth, size: size);
}

/// 478 landmarks in a disc around the frame centre, with the iris centres at a
/// known separation — the anchor every position is measured from.
List<MeshLandmark> _landmarks({
  double leftIrisX = 0.45,
  double rightIrisX = 0.55,
  double centreY = 0.5,
  double spread = 0.2,
}) {
  return [
    for (int i = 0; i < FaceLandmarkTopology.landmarkCount; i++)
      MeshLandmark(
        0.5 + spread * math.cos(i * 0.37),
        centreY + spread * math.sin(i * 0.53),
        -0.01 * (i % 7),
      ),
  ]..[FaceLandmarkTopology.leftIrisCentre] = MeshLandmark(leftIrisX, centreY, 0)
      ..[FaceLandmarkTopology.rightIrisCentre] = MeshLandmark(rightIrisX, centreY, 0);
}

void main() {
  group(FaceDepthReliefBuilder, () {
    test('builds a grid anchored at the iris midpoint in interocular units', () {
      final relief = FaceDepthReliefBuilder.build(
        depth: _domeDepth(),
        landmarks: _landmarks(),
      );
      expect(relief, isNotNull);
      final mesh = relief!;

      expect(mesh.vertexCount, 160 * 160);
      expect(mesh.hasTextureCoordinates, isTrue);
      expect(mesh.triangleCount, greaterThan(0));
      expect(mesh.triangleCount, lessThanOrEqualTo(2 * 159 * 159));

      // Grid centre = the box centre, which the synthetic landmarks centre on
      // the iris midpoint. Half a cell of tolerance for grid quantisation.
      final centreIndex = 80 * 160 + 80;
      expect(mesh.x(centreIndex).abs(), lessThan(0.05));
      expect(mesh.y(centreIndex).abs(), lessThan(0.05));
    });

    test('lifts the nose forward and keeps the capture depth convention', () {
      final relief = FaceDepthReliefBuilder.build(
        depth: _domeDepth(),
        landmarks: _landmarks(),
      )!;

      // z is negative towards the camera, and every z is at or below zero.
      final centreIndex = 80 * 160 + 80;
      final edgeIndex = 80 * 160 + 2;
      expect(relief.z(centreIndex), lessThan(0.0));
      expect(
        relief.z(centreIndex),
        lessThan(relief.z(edgeIndex)),
        reason: 'the dome peak must sit nearer the camera than the rim',
      );
      expect(
        relief.z(centreIndex).abs(),
        inInclusiveRange(0.05, FaceDepthReliefBuilder.reliefGain),
        reason: 'smoothing may lower the peak but not erase it',
      );
      for (int i = 0; i < relief.vertexCount; i += 97) {
        expect(relief.z(i), lessThanOrEqualTo(0.0));
      }
    });

    test('texture coordinates are the normalised photo frame', () {
      final relief = FaceDepthReliefBuilder.build(
        depth: _domeDepth(),
        landmarks: _landmarks(),
      )!;
      for (int i = 0; i < relief.vertexCount; i += 53) {
        expect(relief.u(i), inInclusiveRange(0.0, 1.0));
        expect(relief.v(i), inInclusiveRange(0.0, 1.0));
      }
      final centreIndex = 80 * 160 + 80;
      expect(relief.u(centreIndex), closeTo(0.5, 0.02));
      expect(relief.v(centreIndex), closeTo(0.5, 0.02));
    });

    test('triangles only reference in-range vertices and the meta is honest', () {
      final relief = FaceDepthReliefBuilder.build(
        depth: _domeDepth(),
        landmarks: _landmarks(),
      )!;
      for (final index in relief.triangleIndices) {
        expect(index, inInclusiveRange(0, relief.vertexCount - 1));
      }
      expect(relief.meta.engineId, 'depth-anything-v2-small');
      expect(relief.meta.discardedCells, greaterThan(0),
          reason: 'the background disc exists and must have been cut');
      expect(relief.meta.reliefGain, FaceDepthReliefBuilder.reliefGain);
    });

    test('returns null when there is no anchor, no depth or no face', () {
      expect(
        FaceDepthReliefBuilder.build(depth: _domeDepth(), landmarks: null),
        isNull,
      );
      expect(
        FaceDepthReliefBuilder.build(
          depth: _domeDepth(),
          landmarks: _landmarks(leftIrisX: 0.5, rightIrisX: 0.5),
        ),
        isNull,
        reason: 'a zero interocular distance cannot anchor a scale',
      );
      // Flat depth: no dynamic range, nothing to separate face from background.
      final flat = Float32List(64 * 64);
      expect(
        FaceDepthReliefBuilder.build(
          depth: DepthMap(depth: flat, size: 64),
          landmarks: _landmarks(),
        ),
        isNull,
      );
      // A face occupying almost none of the frame: the landmark box spans a
      // wide region, but the foreground disc inside it is a sliver.
      expect(
        FaceDepthReliefBuilder.build(
          depth: _domeDepth(discRadiusFraction: 0.02),
          landmarks: _landmarks(),
        ),
        isNull,
        reason: 'a sliver of foreground is not a face worth drawing',
      );
    });

    test('JSON round-trip preserves geometry and provenance', () {
      final relief = FaceDepthReliefBuilder.build(
        depth: _domeDepth(),
        landmarks: _landmarks(),
      )!;
      final decoded = FaceDepthRelief.fromJson(relief.toJson());

      expect(decoded.vertexCount, relief.vertexCount);
      expect(decoded.triangleIndices, relief.triangleIndices);
      expect(decoded.hasTextureCoordinates, isTrue);
      final centreIndex = 80 * 160 + 80;
      expect(decoded.x(centreIndex), closeTo(relief.x(centreIndex), 1e-4));
      expect(decoded.z(centreIndex), closeTo(relief.z(centreIndex), 1e-4));
      expect(decoded.u(centreIndex), closeTo(relief.u(centreIndex), 1e-4));
      expect(decoded.meta.engineId, relief.meta.engineId);
      expect(decoded.meta.gridColumns, relief.meta.gridColumns);
      expect(decoded.meta.discardedCells, relief.meta.discardedCells);
    });

    test('a minimal hand-built model round-trips', () {
      final relief = FaceDepthRelief(
        positions: Float32List.fromList([0, 0, 0, 1, 0, -0.2, 0, 1, -0.1]),
        triangleIndices: const [0, 1, 2],
        vertexCount: 3,
        textureCoordinates: Float32List.fromList([0, 0, 1, 0, 0, 1]),
        meta: FaceDepthReliefMeta(
          gridColumns: 2,
          gridRows: 2,
          reliefGain: 0.32,
          discardedCells: 1,
          engineId: 'test',
          source: 'test photo',
          createdAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      );
      final decoded = FaceDepthRelief.fromJson(relief.toJson());
      expect(decoded.vertexCount, 3);
      expect(decoded.triangleCount, 1);
      expect(decoded.x(1), 1.0);
      // Float32 storage: the round-trip keeps ~7 significant digits.
      expect(decoded.z(1), closeTo(-0.2, 1e-6));
      expect(decoded.u(2), 0.0);
      expect(decoded.v(2), 1.0);
      expect(decoded.meta.engineId, 'test');
      expect(decoded.meta.reliefGain, 0.32);
    });
  });
}
