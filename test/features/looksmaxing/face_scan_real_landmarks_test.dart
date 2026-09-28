// Regression: rigid alignment over the pose-stable landmark subset.
//
// The first real guided capture lost 16 of 17 frames to the alignment gate:
// every turned frame failed Horn alignment against the frontal seed. A
// diagnostic replay of real device landmark dumps (13 complete 478-landmark
// sets spanning -17.5 to +38.5 degrees of yaw, captured through the production
// plugin) isolated the cause: MediaPipe places the face outline (the zygions)
// and the jaw points on the *visible contour*, which travels along the cheek
// and mandible as the head turns, so the correspondence itself moves with pose
// and no rigid transform exists between frames of different yaw. After those
// points were removed from the alignment subset, the same real frames pass the
// unchanged gate.
//
// This file pins that property to the *real* landmark sets, so a future edit
// to the subset, the aligner or the gates is measured against captured data
// rather than against a synthetic sheet. The fixture is large (~190 KB) and
// the fusion runs several Horn solves per iteration, hence the generous
// timeouts.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_frame_aligner.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_controller.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_session.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';

const _fixturePath = 'test/features/looksmaxing/fixtures/real_face_landmarks.jsonl';

List<Map<String, dynamic>> _loadFixture() {
  final file = File(_fixturePath);
  if (!file.existsSync()) return const [];
  return [
    for (final line in file.readAsStringSync().trim().split('\n'))
      jsonDecode(line) as Map<String, dynamic>,
  ];
}

/// Builds the capture frame exactly the way the device does: the plugin's own
/// normalised coordinates and pose estimate, through the production frame
/// builder, so the scale reference is the production 3-D pupil distance.
FaceCaptureFrame _productionFrame(Map<String, dynamic> record, int id) {
  final xyz = (record['xyz'] as List).cast<List>();
  return FaceScanCaptureController.buildFrame(
    frameId: id,
    timestampMs: id * 200,
    coordinates: Float64List.fromList([
      for (final landmark in xyz) ...[
        (landmark[0] as num).toDouble(),
        (landmark[1] as num).toDouble(),
        (landmark[2] as num).toDouble(),
      ],
    ]),
    count: record['landmarks'] as int,
    yawDeg: (record['yaw'] as num).toDouble(),
    pitchDeg: (record['pitch'] as num).toDouble(),
    rollDeg: (record['roll'] as num).toDouble(),
    detectionScore: (record['score'] as num?)?.toDouble() ?? 1.0,
    quality: FaceFrameQuality(
      sharpness: 120,
      meanLuminance: 120,
      clippedFraction: 0.01,
      interocularPx: 200,
      faceAreaFraction: 0.2,
      relativeDepthSpread: 0.02,
    ),
  );
}

void main() {
  final records = _loadFixture();
  final fixtureMissing = records.isEmpty;
  final triangles = fixtureMissing
      ? const <int>[]
      : (records
          .firstWhere((record) => record['triangles'] != null)['triangles']
              as List)
          .cast<int>();

  group('real captured landmarks through the production pipeline', () {
    test(
      'the pose-stable subset passes turned frames the old subset failed',
      () {
        // The aligner itself is threshold-free; the gate lives in the
        // reconstructor. Alignment quality over the *current* subset is what
        // the old capture failed, so measure it frame by frame.
        final byYaw = [...records]..sort(
            (a, b) => (a['yaw'] as num).compareTo(b['yaw'] as num),
          );
        var seed = 0;
        for (var i = 0; i < byYaw.length; i++) {
          if ((byYaw[i]['yaw'] as num).abs() <
              (byYaw[seed]['yaw'] as num).abs()) {
            seed = i;
          }
        }
        Float64List scaleFreeOf(Map<String, dynamic> record) {
          final built = _productionFrame(record, 0);
          final out = Float64List(built.landmarks.coordinates.length);
          built.landmarks.writeScaleFree(out);
          return out;
        }

        final scaled = [for (final record in byYaw) scaleFreeOf(record)];

        // Frame-by-frame gate outcomes over the current topology subset.
        var passing = 0;
        final passingYaws = <double>[];
        for (var i = 0; i < byYaw.length; i++) {
          if (i == seed) {
            passing++;
            passingYaws.add(byYaw[i]['yaw'] as double);
            continue;
          }
          final alignment = FaceFrameAligner.solve(
            source: scaled[i],
            target: scaled[seed],
            subset: FaceLandmarkTopology.rigidAlignmentSubset,
          );
          final ok = alignment != null &&
              alignment.inlierCount >=
                  FaceMeshReconstructor.minAlignmentInliers &&
              alignment.residualRms <= FaceMeshReconstructor.maxAlignmentResidual;
          if (ok) {
            passing++;
            passingYaws.add(byYaw[i]['yaw'] as double);
          }
        }

        // Before the subset change, 5 of these 13 real frames passed the gate
        // (both ~0-degree frames plus three near-frontal ones) and every frame
        // beyond about 9 degrees failed. With the silhouette and jaw points out
        // of the subset, every genuine frame passes.
        expect(passing, greaterThanOrEqualTo(9),
            reason: 'real frames passing the unchanged 0.05 gate: $passingYaws');
        expect(
          passingYaws.where((yaw) => yaw.abs() > 8),
          isNotEmpty,
          reason: 'at least one clearly turned frame must pass',
        );
        expect(passingYaws.any((yaw) => yaw > 30), isTrue,
            reason: 'the far +38.5 degree frame must pass the unchanged gate');
        expect(
          passingYaws.any((yaw) => yaw < -15),
          isFalse,
          reason:
              'the two left-side frames whose own detection degraded mid-turn '
              '(face-height invariant off by ~0.4 interocular units) must '
              'still be rejected by the gate',
        );
      },
      skip: fixtureMissing ? 'real landmark fixture not present' : null,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'production fusion on the real capture contributes multiple bins and observed vertices',
      () {
        final session = FaceScanCaptureSession();
        var id = 0;
        for (final record in records) {
          session.consider(_productionFrame(record, id++));
        }
        expect(session.hasEnoughFrames, isTrue);

        final reconstruction = FaceMeshReconstructor.reconstruct(
          frames: session.frames,
          triangleIndices: triangles,
        );
        expect(reconstruction, isNotNull);
        final meta = reconstruction!.meta;

        // The hard gates, unchanged: multiple frames from multiple bins, with
        // vertices seen by two or more views. On the old subset the same
        // capture fused 2 of 13 frames from a single bin with every observed
        // vertex owed to a same-pose twin pair.
        expect(meta.framesUsed, greaterThanOrEqualTo(4));
        expect(meta.binsCovered, greaterThanOrEqualTo(2));
        expect(meta.observedVertices, greaterThan(0));
        expect(
          meta.residualRms,
          lessThan(FaceMeshReconstructor.maxAlignmentResidual),
        );

        // Sanity: the fused mesh stays face-shaped and in the model's own
        // scale-free units.
        expect(reconstruction.vertexCount, FaceLandmarkTopology.landmarkCount);
      },
      skip: fixtureMissing ? 'real landmark fixture not present' : null,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
