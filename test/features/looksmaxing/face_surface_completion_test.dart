// test/features/looksmaxing/face_surface_completion_test.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_measurement_engine.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_controller.dart';
import 'package:train_libre/features/looksmaxing/data/face_surface_completion.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';

import 'fixtures/synthetic_face_frames.dart';

/// The completion pass adds surface the capture never saw. These tests hold it to
/// the one rule that keeps that honest: **it may draw and colour what it adds,
/// and it may not move or measure anything that was measured.**
void main() {
  /// [mesh] with an eye-shaped hole punched around [centre], for the closure test:
  /// every triangle whose centroid falls within a third of an interocular unit of
  /// the landmark is dropped, which is the situation MediaPipe's own topology is
  /// in at every eye.
  FaceReconstruction _withHoleAround(FaceReconstruction mesh, int centre) {
    final kept = <int>[];
    for (int t = 0; t + 2 < mesh.triangleIndices.length; t += 3) {
      final a = mesh.triangleIndices[t];
      final b = mesh.triangleIndices[t + 1];
      final c = mesh.triangleIndices[t + 2];
      final cx = (mesh.x(a) + mesh.x(b) + mesh.x(c)) / 3;
      final cy = (mesh.y(a) + mesh.y(b) + mesh.y(c)) / 3;
      final cz = (mesh.z(a) + mesh.z(b) + mesh.z(c)) / 3;
      final distance = math.sqrt(
        math.pow(cx - mesh.x(centre), 2) +
            math.pow(cy - mesh.y(centre), 2) +
            math.pow(cz - mesh.z(centre), 2),
      );
      if (distance <= 0.22) continue;
      kept
        ..add(a)
        ..add(b)
        ..add(c);
    }
    return FaceReconstruction(
      positions: mesh.positions,
      triangleIndices: kept,
      vertexCount: mesh.vertexCount,
      observationCounts: mesh.observationCounts,
      residuals: mesh.residuals,
      support: mesh.support,
      meta: mesh.meta,
      scale: mesh.scale,
    );
  }

  const double imageWidth = 720;
  const double imageHeight = 1280;
  const double pixelsPerUnit = 190.0;

  Float64List rotY(double degrees) {
    final r = degrees * math.pi / 180.0;
    final c = math.cos(r), s = math.sin(r);
    return Float64List.fromList([c, 0, s, 0, 1, 0, -s, 0, c]);
  }

  /// A capture of the fixture's face at five poses, as the model would report it:
  /// person-specific projections, canonical depth.
  FaceReconstruction buildMesh() {
    final face = SyntheticFace.build();
    final canonical = face.points;
    final count = FaceLandmarkTopology.landmarkCount;

    FaceCaptureFrame frameAt(double yawDeg) {
      final rotation = rotY(yawDeg);
      final coordinates = Float64List(count * 3);
      for (int i = 0; i < count; i++) {
        final x = canonical[i * 3];
        final y = canonical[(i * 3) + 1];
        final z = canonical[(i * 3) + 2];
        final cx = (rotation[0] * x) + (rotation[1] * y) + (rotation[2] * z);
        final cy = (rotation[3] * x) + (rotation[4] * y) + (rotation[5] * z);
        coordinates[i * 3] = ((imageWidth / 2) + (cx * pixelsPerUnit)) / imageWidth;
        coordinates[(i * 3) + 1] =
            ((imageHeight / 2) + (cy * pixelsPerUnit)) / imageHeight;
        coordinates[(i * 3) + 2] = z * (pixelsPerUnit / imageWidth);
      }
      const left = FaceLandmarkTopology.leftIrisCentre;
      const right = FaceLandmarkTopology.rightIrisCentre;
      final dx = coordinates[right * 3] - coordinates[left * 3];
      final dy = coordinates[(right * 3) + 1] - coordinates[(left * 3) + 1];
      return FaceScanCaptureController.buildFrame(
        frameId: yawDeg.round() + 200,
        timestampMs: 1000,
        coordinates: coordinates,
        count: count,
        yawDeg: yawDeg,
        pitchDeg: 0,
        rollDeg: 0,
        detectionScore: 1,
        imageWidth: imageWidth.round(),
        imageHeight: imageHeight.round(),
        quality: FaceFrameQuality(
          sharpness: 100,
          meanLuminance: 128,
          clippedFraction: 0,
          interocularPx: math.sqrt(
            math.pow(dx * imageWidth, 2) + math.pow(dy * imageHeight, 2),
          ),
          faceAreaFraction: 0.3,
          relativeDepthSpread: 0.02,
        ),
      );
    }

    final mesh = FaceMeshReconstructor.reconstruct(
      frames: [
        for (final yaw in [0.0, 18.0, -18.0, 36.0, -36.0]) frameAt(yaw),
      ],
      triangleIndices: SyntheticFace.topology(),
    );
    expect(mesh, isNotNull, reason: 'the fixture capture must reconstruct');
    return mesh!;
  }

  /// Whether [index] is one of the ten iris points.
  bool _isIris(int index) =>
      index >= FaceLandmarkTopology.leftIrisCentre &&
      index <= FaceLandmarkTopology.rightIrisCentre + 4;

  /// Boundary edges — used by exactly one triangle — within [radius] of a point.
  int holeEdgesNear(
    FaceReconstruction mesh,
    int landmark, {
    double radius = 0.30,
  }) {
    final counts = <int, int>{};
    void addEdge(int a, int b) {
      final key = a < b ? (a << 16) | b : (b << 16) | a;
      counts[key] = (counts[key] ?? 0) + 1;
    }

    for (int t = 0; t + 2 < mesh.triangleIndices.length; t += 3) {
      final a = mesh.triangleIndices[t];
      final b = mesh.triangleIndices[t + 1];
      final c = mesh.triangleIndices[t + 2];
      addEdge(a, b);
      addEdge(b, c);
      addEdge(c, a);
    }

    var found = 0;
    counts.forEach((key, count) {
      if (count != 1) return;
      // The iris ring is a pupil disc the completion adds on purpose, standing in
      // the eye opening rather than sewn into the lids: its own circumference is
      // open by design and says nothing about whether the eyelid aperture was
      // closed. Edges touching it are therefore not counted.
      if (_isIris(key >> 16) || _isIris(key & 0xFFFF)) return;
      for (final index in [key >> 16, key & 0xFFFF]) {
        final dx = mesh.x(index) - mesh.x(landmark);
        final dy = mesh.y(index) - mesh.y(landmark);
        final dz = mesh.z(index) - mesh.z(landmark);
        if (math.sqrt((dx * dx) + (dy * dy) + (dz * dz)) <= radius) {
          found++;
          return;
        }
      }
    });
    return found;
  }

  test('completion leaves every measured vertex exactly where it was', () {
    final mesh = buildMesh();
    final completed = FaceSurfaceCompletion.complete(mesh);
    expect(completed, isNotNull);

    // The measured vertices are indices 0..477 and they must be untouched, both
    // in position and in position order: everything downstream — the topology's
    // named landmarks, the measurement engine, the stored sidecar — addresses the
    // mesh by index.
    expect(completed!.vertexCount, greaterThan(mesh.vertexCount));
    for (int v = 0; v < mesh.vertexCount; v++) {
      expect(completed.x(v), closeTo(mesh.x(v), 1e-12), reason: 'vertex $v x');
      expect(completed.y(v), closeTo(mesh.y(v), 1e-12), reason: 'vertex $v y');
      expect(completed.z(v), closeTo(mesh.z(v), 1e-12), reason: 'vertex $v z');
      expect(completed.supportOf(v), mesh.supportOf(v), reason: 'vertex $v support');
      expect(
        completed.observationCounts[v],
        mesh.observationCounts[v],
        reason: 'vertex $v view count',
      );
    }
  });

  test('densifying adds surface on the measured sheet, not modelled surface', () {
    final mesh = buildMesh();
    final densified = FaceSurfaceCompletion.complete(
      mesh,
      levels: 1,
      closeEyes: false,
      vaultCranium: false,
    )!;

    // A midpoint of a measured edge lies on measured surface: it is a finer
    // sampling of the same triangle, so it inherits a measured class rather than
    // being called modelled. What it must *not* do is improve on its parents'
    // evidence — it inherits the weaker of the two.
    expect(densified.vertexCount, greaterThan(mesh.vertexCount));
    expect(densified.meta.modelledVertices, 0);
    expect(
      densified.meta.observedFraction,
      closeTo(mesh.meta.observedFraction, 0.05),
    );
    for (int v = mesh.vertexCount; v < densified.vertexCount; v++) {
      expect(densified.supportOf(v), isNot(GeometrySupport.modelled));
    }
  });

  test('the surface the eyes and vault add is marked modelled', () {
    final mesh = buildMesh();

    for (final stage in [
      FaceSurfaceCompletion.complete(
        mesh,
        levels: 0,
        closeEyes: true,
        vaultCranium: false,
      )!,
      FaceSurfaceCompletion.complete(
        mesh,
        levels: 0,
        closeEyes: false,
        vaultCranium: true,
      )!,
    ]) {
      expect(stage.vertexCount, greaterThan(mesh.vertexCount));
      expect(stage.meta.modelledVertices, greaterThan(0));
      for (int v = mesh.vertexCount; v < stage.vertexCount; v++) {
        expect(
          stage.supportOf(v),
          GeometrySupport.modelled,
          reason: 'added vertex $v must never claim to be measured',
        );
      }
    }

    // The observed fraction excludes added surface, so invention cannot flatter
    // the capture's coverage.
    final completed = FaceSurfaceCompletion.complete(mesh)!;
    expect(
      completed.meta.observedFraction,
      closeTo(mesh.meta.observedFraction, 1e-12),
    );
  });

  test('an eye opening is filled, and the iris ring gets a surface', () {
    // The fixture's own sheet carries no eye opening — its topology is a grid
    // over the whole face — so one is punched here, where MediaPipe leaves a real
    // hole. Closing a hole that is known to exist is the only version of this
    // test worth having.
    final mesh = buildMesh();
    final punched = _withHoleAround(mesh, FaceLandmarkTopology.leftIrisCentre);
    expect(
      holeEdgesNear(punched, FaceLandmarkTopology.leftIrisCentre),
      greaterThan(0),
      reason: 'the punched hole must be there to be closed',
    );

    final completed = FaceSurfaceCompletion.complete(
      punched,
      levels: 0,
      closeEyes: true,
      vaultCranium: false,
    )!;
    expect(holeEdgesNear(completed, FaceLandmarkTopology.leftIrisCentre), 0);

    // And the iris ring, which the model reports and never triangulates, now has
    // a disc: triangles that use its own points as corners.
    var irisTriangles = 0;
    for (int t = 0; t + 2 < completed.triangleIndices.length; t += 3) {
      final corners = [
        completed.triangleIndices[t],
        completed.triangleIndices[t + 1],
        completed.triangleIndices[t + 2],
      ];
      if (corners.any((v) => v >= 468 && v <= 472)) irisTriangles++;
    }
    expect(irisTriangles, greaterThan(0));
  });

  test('the completion gives the head a vault behind the face', () {
    final mesh = buildMesh();
    final completed = FaceSurfaceCompletion.complete(mesh)!;

    // The vault closes behind the eye plane, so the mesh now has surface the face
    // sheet never had: more triangles than the sheet's own, and its centroid has
    // moved backwards.
    expect(
      completed.triangleCount,
      greaterThan(mesh.triangleCount * 2),
      reason: 'densified and vaulted, not merely densified',
    );

    double meanZ(FaceReconstruction m) {
      var sum = 0.0;
      for (int v = 0; v < m.vertexCount; v++) {
        sum += m.z(v);
      }
      return sum / m.vertexCount;
    }

    expect(
      meanZ(completed).abs(),
      greaterThan(0.05),
      reason: 'the vault must sit behind the face, not in its plane',
    );
  });

  test('no measurement changes when the completion runs', () {
    final mesh = buildMesh();
    final completed = FaceSurfaceCompletion.complete(mesh)!;

    final before = FaceMeshMeasurementEngine.measure(mesh);
    final after = FaceMeshMeasurementEngine.measure(completed);

    // Modelled surface is not evidence. If adding a cranium could move a single
    // number, the app would be reporting its own invention as a measurement of
    // the user.
    expect(after.metrics.keys.toSet(), before.metrics.keys.toSet());
    for (final key in before.metrics.keys) {
      expect(
        after.metrics[key],
        closeTo(before.metrics[key]!, 1e-12),
        reason: 'metric $key changed when modelled surface was added',
      );
    }
    expect(
      after.proportionMatchScore,
      closeTo(before.proportionMatchScore, 1e-12),
    );
    expect(after.symmetryScore, closeTo(before.symmetryScore, 1e-12));
    expect(
      after.measurements.length,
      before.measurements.length,
    );
  });

  test('a mesh with nothing to complete is refused, not patched', () {
    final mesh = buildMesh();
    final empty = FaceReconstruction(
      positions: Float64List(0),
      triangleIndices: const [],
      vertexCount: 0,
      observationCounts: Uint8List(0),
      residuals: Float64List(0),
      support: const [],
      meta: mesh.meta,
      scale: mesh.scale,
    );
    expect(FaceSurfaceCompletion.complete(empty), isNull);
  });
}
