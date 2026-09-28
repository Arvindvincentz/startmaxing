// test/features/looksmaxing/face_frame_aligner_test.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_frame_aligner.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';

import 'fixtures/synthetic_face_frames.dart';

void main() {
  final face = SyntheticFace.build();
  const subset = FaceLandmarkTopology.rigidAlignmentSubset;

  group('eigen solver', () {
    test('recovers the eigenvalues of a known symmetric matrix', () {
      // [[2, 1], [1, 2]] has eigenvalues 3 and 1.
      final matrix = Float64List.fromList([2, 1, 1, 2]);
      final result = FaceFrameAligner.eigenSymmetric(matrix, size: 2);
      expect(result, isNotNull);
      final values = result!.values.toList()..sort();
      expect(values[0], closeTo(1.0, 1e-9));
      expect(values[1], closeTo(3.0, 1e-9));
    });

    test('refuses a non-symmetric matrix instead of guessing', () {
      final matrix = Float64List.fromList([1, 5, 0, 1]);
      expect(FaceFrameAligner.eigenSymmetric(matrix, size: 2), isNull);
    });
  });

  group('rigid alignment', () {
    test('recovers a known rotation and translation', () {
      // Rotate the face by a known angle, then ask the solver to undo it.
      const yawDegrees = 27.0;
      final radians = yawDegrees * math.pi / 180.0;
      final source = Float64List.fromList(face.points);
      final target = Float64List(source.length);
      const tx = 0.4, ty = -0.2, tz = 0.13;
      final cy = math.cos(radians), sy = math.sin(radians);
      for (int i = 0; i < source.length ~/ 3; i++) {
        final x = source[i * 3];
        final y = source[(i * 3) + 1];
        final z = source[(i * 3) + 2];
        target[i * 3] = ((cy * x) + (sy * z)) + tx;
        target[(i * 3) + 1] = y + ty;
        target[(i * 3) + 2] = ((-sy * x) + (cy * z)) + tz;
      }

      final alignment = FaceFrameAligner.solve(
        source: source,
        target: target,
        subset: subset,
      );

      expect(alignment, isNotNull);
      expect(alignment!.residualRms, lessThan(1e-9));
      // Applying the solve to the source must land on the target.
      final rebuilt = Float64List(source.length);
      alignment.applyTo(source, rebuilt);
      for (int i = 0; i < rebuilt.length; i++) {
        expect(rebuilt[i], closeTo(target[i], 1e-9));
      }
    });

    test('returns a proper rotation, never a reflection', () {
      final source = Float64List.fromList(face.points);
      final target = Float64List(source.length);
      for (int i = 0; i < source.length ~/ 3; i++) {
        target[i * 3] = -source[i * 3];
        target[(i * 3) + 1] = source[(i * 3) + 1];
        target[(i * 3) + 2] = source[(i * 3) + 2];
      }

      final alignment = FaceFrameAligner.solve(
        source: source,
        target: target,
        subset: subset,
      );

      expect(alignment, isNotNull);
      final r = alignment!.rotation;
      final determinant =
          (r[0] * ((r[4] * r[8]) - (r[5] * r[7]))) -
          (r[1] * ((r[3] * r[8]) - (r[5] * r[6]))) +
          (r[2] * ((r[3] * r[7]) - (r[4] * r[6])));
      // A mirrored point set cannot be matched by a rotation, so the solve must
      // stay a rotation (determinant +1) and not reach for a reflection.
      expect(determinant, closeTo(1.0, 1e-6));
    });

    test('down-weights a handful of corrupt landmarks', () {
      final source = Float64List.fromList(face.points);
      final target = Float64List.fromList(face.points);

      // Displace five points hard — a mis-tracked eyelid and lip corners.
      for (final index in [13, 14, 61, 291, 0]) {
        target[index * 3] += 0.35;
        target[(index * 3) + 1] -= 0.30;
      }

      final alignment = FaceFrameAligner.solve(
        source: source,
        target: target,
        subset: subset,
      );

      expect(alignment, isNotNull);
      // The rigid body did not move, so the solve must recover an identity-ish
      // transform despite the corruption rather than chasing it.
      final eyeSourceX = source[FaceLandmarkTopology.leftIrisCentre * 3];
      final eyeSourceY = source[(FaceLandmarkTopology.leftIrisCentre * 3) + 1];
      final transformed = alignment!.transformPoint(
        source,
        FaceLandmarkTopology.leftIrisCentre,
      );
      expect(transformed.$1, closeTo(eyeSourceX, 0.02));
      expect(transformed.$2, closeTo(eyeSourceY, 0.02));
    });

    test('reports the camera direction a frame implies', () {
      final identity = Float64List.fromList([
        1, 0, 0,
        0, 1, 0,
        0, 0, 1,
      ]);
      final alignment = FrameAlignment(
        rotation: identity,
        tx: 0,
        ty: 0,
        tz: 0,
        residualRms: 0,
        inlierCount: 10,
        pointCount: 10,
        meanWeight: 1,
      );
      final direction = alignment.cameraDirection;
      // MediaPipe puts z on the far side of the face, so the camera sits on the
      // -z side of an identity frame.
      expect(direction.$1, closeTo(0.0, 1e-9));
      expect(direction.$2, closeTo(0.0, 1e-9));
      expect(direction.$3, closeTo(-1.0, 1e-9));
    });

    test('refuses a collinear configuration instead of inventing a rotation', () {
      final source = Float64List(9);
      final target = Float64List(9);
      // Three points on one line: every rotation about that line fits equally
      // well, so any answer would be arbitrary.
      source[0] = 0;
      source[3] = 1;
      source[6] = 2;
      target[0] = 0;
      target[3] = 1;
      target[6] = 2;
      final alignment = FaceFrameAligner.solve(
        source: source,
        target: target,
        subset: const [0, 1, 2],
      );
      expect(alignment, isNull);
    });

    test('solves a non-collinear planar configuration', () {
      // Flat points are not a degenerate case: three non-collinear points span a
      // plane, and the correspondence fixes how that plane is placed. Only a
      // single line of points leaves a free rotation, which is why the rigid
      // subset needs depth spread, not bulk.
      final source = Float64List.fromList([
        0, 0, 0,
        1, 0, 0,
        0, 1, 0,
        1, 1, 0,
      ]);
      final target = Float64List.fromList([
        0, 0, 0,
        0, 1, 0,
        -1, 0, 0,
        -1, 1, 0,
      ]);
      final alignment = FaceFrameAligner.solve(
        source: source,
        target: target,
        subset: const [0, 1, 2, 3],
      );
      expect(alignment, isNotNull);
      final rebuilt = Float64List(source.length);
      alignment!.applyTo(source, rebuilt, count: 4);
      for (int i = 0; i < rebuilt.length; i++) {
        expect(rebuilt[i], closeTo(target[i], 1e-9));
      }
    });
  });
}
