// test/features/looksmaxing/face_mesh_reconstructor_test.dart

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';

import 'fixtures/synthetic_face_frames.dart';

void main() {
  final face = SyntheticFace.build();
  final topology = SyntheticFace.topology();

  /// A guided sweep's worth of frames: the centre pose plus both turns, at two
  /// depths each so the capture is not a single distance.
  List<FaceCaptureFrame> sweep({double scale = 1.0, double noise = 0.0}) {
    final poses = <(double, double, double)>[
      (0.0, 0.0, 0.0),
      (14.0, 2.0, 1.0),
      (-14.0, -2.0, -1.0),
      (34.0, 3.0, 2.0),
      (-34.0, -3.0, -2.0),
      (44.0, 4.0, 3.0),
      (-44.0, -4.0, -3.0),
      (0.0, 6.0, 0.0),
    ];
    return [
      for (int i = 0; i < poses.length; i++)
        makeFrame(
          face: face,
          yawDeg: poses[i].$1,
          pitchDeg: poses[i].$2,
          rollDeg: poses[i].$3,
          frameId: i,
          scale: i.isEven ? scale : scale * 1.25,
          pointNoise: noise,
          seed: 11 + i,
        ),
    ];
  }

  group('reconstruction preconditions', () {
    test('refuses fewer frames than a reconstruction needs', () {
      final frames = sweep().take(2).toList();
      expect(
        FaceMeshReconstructor.reconstruct(
          frames: frames,
          triangleIndices: topology,
        ),
        isNull,
      );
    });

    test('refuses frames with no scale reference', () {
      final frames = [
        for (final frame in sweep())
          FaceCaptureFrame(
            frameId: frame.frameId,
            timestampMs: frame.timestampMs,
            binIndex: frame.binIndex,
            yawDeg: frame.yawDeg,
            pitchDeg: frame.pitchDeg,
            rollDeg: frame.rollDeg,
            detectionScore: frame.detectionScore,
            // A frame whose interocular distance is unknown cannot be compared
            // with any other frame, and guessing a scale would put a wrong shape
            // into the mesh.
            landmarks: FaceLandmarkSet(
              coordinates: frame.landmarks.coordinates,
              count: frame.landmarks.count,
              scaleReference: 0.0,
            ),
            quality: frame.quality,
          ),
      ];
      expect(
        FaceMeshReconstructor.reconstruct(
          frames: frames,
          triangleIndices: topology,
        ),
        isNull,
      );
    });
  });

  group('fusion', () {
    test('produces a mesh whose vertices carry view counts and support', () {
      final reconstruction = FaceMeshReconstructor.reconstruct(
        frames: sweep(),
        triangleIndices: topology,
      );

      expect(reconstruction, isNotNull);
      final mesh = reconstruction!;
      expect(mesh.vertexCount, 478);
      expect(mesh.positions.length, 478 * 3);
      expect(mesh.triangleCount, greaterThan(100));
      expect(mesh.meta.framesUsed, greaterThanOrEqualTo(6));
      expect(mesh.meta.binsCovered, greaterThanOrEqualTo(3));
      expect(mesh.meta.yawSpanDeg, greaterThan(60.0));
      expect(mesh.scale.isAbsolute, isFalse);
      expect(mesh.scale.millimetresPerUnit, isNull);

      var observed = 0;
      for (int vertex = 0; vertex < mesh.vertexCount; vertex++) {
        if (mesh.supportOf(vertex) == GeometrySupport.observed) {
          observed++;
          expect(mesh.observationCounts[vertex], greaterThanOrEqualTo(2));
        }
      }
      expect(observed, greaterThan(50));
    });

    test('is deterministic for the same input', () {
      final first = FaceMeshReconstructor.reconstruct(
        frames: sweep(),
        triangleIndices: topology,
      )!;
      final second = FaceMeshReconstructor.reconstruct(
        frames: sweep(),
        triangleIndices: topology,
      )!;

      for (int i = 0; i < first.positions.length; i++) {
        expect(second.positions[i], closeTo(first.positions[i], 1e-12));
      }
      expect(second.support, first.support);
    });

    test('gives the same scale-free mesh whatever the camera distance', () {
      // The same face, captured from close up and from far away. Because every
      // frame is normalised by its own interocular distance, the reconstruction
      // must not know the difference — this is the property that stops a rating
      // from depending on how near the phone was held.
      final close = FaceMeshReconstructor.reconstruct(
        frames: sweep(scale: 0.6),
        triangleIndices: topology,
      )!;
      final far = FaceMeshReconstructor.reconstruct(
        frames: sweep(scale: 1.6),
        triangleIndices: topology,
      )!;

      var compared = 0;
      var sumDifference = 0.0;
      for (int vertex = 0; vertex < close.vertexCount; vertex++) {
        if (close.observationCounts[vertex] == 0) continue;
        if (far.observationCounts[vertex] == 0) continue;
        sumDifference += close.distanceTo(far, vertex);
        compared++;
      }
      expect(compared, greaterThan(50));
      // Two captures of the same face at different distances must land on the
      // same scale-free geometry.
      expect(sumDifference / compared, lessThan(1e-6));
    });

    test('reports a small split-half disagreement for a clean sweep', () {
      final mesh = FaceMeshReconstructor.reconstruct(
        frames: sweep(),
        triangleIndices: topology,
      )!;
      expect(mesh.meta.splitHalfRms, isNotNull);
      expect(mesh.meta.splitHalfRms!, lessThan(0.02));
      expect(mesh.meta.residualRms, lessThan(0.02));
      expect(mesh.meta.algorithmVersion, FaceMeshReconstructor.algorithmVersion);
    });

    test('drops a frame that is not the same face rather than averaging it in',
        () {
      final frames = sweep();
      // A frame of a different shape entirely — a bystander, or a frame the
      // detector tracked onto something else.
      frames.add(
        makeFrame(
          face: face,
          yawDeg: 0,
          pitchDeg: 0,
          rollDeg: 0,
          frameId: 99,
          pointNoise: 0.9,
          seed: 4242,
        ),
      );

      final mesh = FaceMeshReconstructor.reconstruct(
        frames: frames,
        triangleIndices: topology,
      )!;
      expect(mesh.meta.framesDiscarded, greaterThanOrEqualTo(1));
      expect(mesh.meta.framesUsed, lessThan(frames.length));
      expect(
        mesh.meta.frames.where((frame) => !frame.used).length,
        greaterThanOrEqualTo(1),
      );
    });
  });

  group('support honesty', () {
    /// Frames from the centre pose only — a scan where the user never turned.
    List<FaceCaptureFrame> frontalOnly() => [
      for (int i = 0; i < 8; i++)
        makeFrame(
          face: face,
          yawDeg: (i.isEven ? 1.5 : -1.5),
          pitchDeg: 0,
          rollDeg: 0,
          frameId: i,
          seed: 200 + i,
        ),
    ];

    test('a frontal-only capture does not claim the sides of the face', () {
      final mesh = FaceMeshReconstructor.reconstruct(
        frames: frontalOnly(),
        triangleIndices: topology,
      )!;

      // The model returns all 478 points in every frame, including the ones it
      // cannot see. A capture that never turned must therefore leave a large part
      // of the mesh without multi-view support, and say so.
      expect(mesh.meta.observedFraction, lessThan(0.85));
      expect(mesh.meta.binsCovered, 1);
      expect(mesh.meta.yawSpanDeg, lessThan(5.0));

      // And no triangle may be drawn over a vertex nobody saw.
      for (int triangle = 0; triangle < mesh.triangleCount; triangle++) {
        if (!mesh.triangleIsSupported(triangle)) continue;
        for (int corner = 0; corner < 3; corner++) {
          final index = mesh.triangleIndices[(triangle * 3) + corner];
          expect(mesh.supportOf(index), isNot(GeometrySupport.unobserved));
        }
      }
    });

    test('a turning capture supports more of the face than a frontal one', () {
      final frontal = FaceMeshReconstructor.reconstruct(
        frames: frontalOnly(),
        triangleIndices: topology,
      )!;
      final turned = FaceMeshReconstructor.reconstruct(
        frames: sweep(),
        triangleIndices: topology,
      )!;

      expect(
        turned.meta.observedFraction,
        greaterThan(frontal.meta.observedFraction),
      );
      expect(
        turned.meta.binsCovered,
        greaterThan(frontal.meta.binsCovered),
      );
    });

    test('unobserved vertices are never presented as surface', () {
      final mesh = FaceMeshReconstructor.reconstruct(
        frames: frontalOnly(),
        triangleIndices: topology,
      )!;

      expect(mesh.meta.unobservedVertices, greaterThan(0));
      expect(
        mesh.meta.observedVertices +
            mesh.meta.weakVertices +
            mesh.meta.unobservedVertices,
        mesh.vertexCount,
      );
      for (int vertex = 0; vertex < mesh.vertexCount; vertex++) {
        if (mesh.observationCounts[vertex] == 0) {
          expect(mesh.supportOf(vertex), GeometrySupport.unobserved);
        }
      }
    });
  });

  group('persistence', () {
    test('a reconstruction survives a round trip through JSON', () {
      final mesh = FaceMeshReconstructor.reconstruct(
        frames: sweep(),
        triangleIndices: topology,
      )!;
      final restored = FaceReconstruction.fromJson(mesh.toJson());

      expect(restored.vertexCount, mesh.vertexCount);
      expect(restored.triangleCount, mesh.triangleCount);
      expect(restored.meta.framesUsed, mesh.meta.framesUsed);
      expect(restored.meta.binsCovered, mesh.meta.binsCovered);
      // Stored to five decimals, which is the precision the file documents.
      expect(
        restored.meta.splitHalfRms,
        closeTo(mesh.meta.splitHalfRms ?? 0.0, 1e-5),
      );
      expect(restored.support, mesh.support);
      for (int vertex = 0; vertex < mesh.vertexCount; vertex++) {
        expect(restored.x(vertex), closeTo(mesh.x(vertex), 1e-4));
        expect(restored.y(vertex), closeTo(mesh.y(vertex), 1e-4));
        expect(restored.z(vertex), closeTo(mesh.z(vertex), 1e-4));
      }
    });
  });
}

/// Euclidean distance, in scale-free units, between one vertex of two
/// reconstructions — what "the same scan twice" actually has to keep stable.
extension on FaceReconstruction {
  double distanceTo(FaceReconstruction other, int vertex) {
    final dx = x(vertex) - other.x(vertex);
    final dy = y(vertex) - other.y(vertex);
    final dz = z(vertex) - other.z(vertex);
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
  }
}
