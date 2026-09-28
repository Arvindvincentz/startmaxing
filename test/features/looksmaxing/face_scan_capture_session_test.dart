// test/features/looksmaxing/face_scan_capture_session_test.dart

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_session.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_scan_result.dart';

import 'fixtures/synthetic_face_frames.dart';

void main() {
  final face = SyntheticFace.build();
  final topology = SyntheticFace.topology();

  /// One candidate frame. The fixture stamps `frameId × 100 ms`, so consecutive
  /// ids land inside the session's throttle window unless a test wants them
  /// spaced out.
  FaceCaptureFrame frame({
    required double yawDeg,
    int frameId = 0,
    double sharpness = 100.0,
    double meanLuminance = 128.0,
    double clippedFraction = 0.01,
    double? interocularPx = 120.0,
    double faceAreaFraction = 0.25,
  }) => makeFrame(
    face: face,
    yawDeg: yawDeg,
    pitchDeg: 0,
    rollDeg: 0,
    frameId: frameId,
    sharpness: sharpness,
    meanLuminance: meanLuminance,
    clippedFraction: clippedFraction,
    interocularPx: interocularPx,
    faceAreaFraction: faceAreaFraction,
  );

  group('admission', () {
    test('keeps a clean centred frame', () {
      final session = FaceScanCaptureSession();
      expect(session.consider(frame(yawDeg: 1.0)), FaceFrameRejection.kept);
      expect(session.frameCount, 1);
      expect(session.binsCovered, 1);
      expect(session.hasEnoughFrames, isFalse);
    });

    test('names every reason a frame can be refused', () {
      final session = FaceScanCaptureSession();

      // A frame with no interocular distance cannot be compared with any other
      // frame, so it carries no scale reference and no reconstruction may use it.
      final noScaleReference = frame(yawDeg: 0);
      expect(
        session.consider(
          FaceCaptureFrame(
            frameId: noScaleReference.frameId,
            timestampMs: noScaleReference.timestampMs,
            binIndex: noScaleReference.binIndex,
            yawDeg: noScaleReference.yawDeg,
            pitchDeg: noScaleReference.pitchDeg,
            rollDeg: noScaleReference.rollDeg,
            detectionScore: noScaleReference.detectionScore,
            landmarks: FaceLandmarkSet(
              coordinates:
                  Float64List(FaceLandmarkTopology.landmarkCount * 3),
              count: FaceLandmarkTopology.landmarkCount,
              scaleReference: 0.0,
            ),
            quality: noScaleReference.quality,
          ),
        ),
        FaceFrameRejection.noScaleReference,
      );

      expect(session.consider(frame(yawDeg: 60.0)), FaceFrameRejection.offAxis);
      expect(
        session.consider(frame(yawDeg: 0, interocularPx: 30.0)),
        FaceFrameRejection.faceTooSmall,
      );
      // A frame whose iris points were missing has no interocular distance at
      // all, and is refused as having no scale reference — the gate above, which
      // is checked first because such a frame cannot be compared with any other
      // one whatever else is true of it.
      expect(
        session.consider(frame(yawDeg: 0, faceAreaFraction: 0.03)),
        FaceFrameRejection.faceTooSmall,
      );
      expect(
        session.consider(frame(yawDeg: 0, faceAreaFraction: 0.95)),
        FaceFrameRejection.faceTooLarge,
      );
      expect(
        session.consider(frame(yawDeg: 0, sharpness: 5.0)),
        FaceFrameRejection.tooBlurry,
      );
      expect(
        session.consider(frame(yawDeg: 0, meanLuminance: 20.0)),
        FaceFrameRejection.poorExposure,
      );
      expect(
        session.consider(frame(yawDeg: 0, meanLuminance: 250.0)),
        FaceFrameRejection.poorExposure,
      );
      expect(
        session.consider(frame(yawDeg: 0, clippedFraction: 0.4)),
        FaceFrameRejection.poorExposure,
      );

      expect(session.frameCount, 0);
      expect(session.rejections.keys, isNot(contains(FaceFrameRejection.kept)));

      // The rejections a user can act on carry a line of guidance; the ones that
      // are simply bookkeeping do not.
      expect(FaceFrameRejection.tooBlurry.guidance, isNotEmpty);
      expect(FaceFrameRejection.faceTooSmall.isActionable, isTrue);
      expect(FaceFrameRejection.binFull.guidance, isEmpty);
      expect(FaceFrameRejection.binFull.isActionable, isFalse);
    });

    test('keeps the best frame of a pose rather than the first', () {
      final session = FaceScanCaptureSession(maxFramesPerBin: 1);
      expect(
        session.consider(frame(yawDeg: 2.0, frameId: 0, sharpness: 40.0)),
        FaceFrameRejection.kept,
      );
      // A sharper frame of the same pose displaces the one held.
      expect(
        session.consider(frame(yawDeg: 2.0, frameId: 1, sharpness: 90.0)),
        FaceFrameRejection.kept,
      );
      expect(session.frameCount, 1);
      expect(session.frames.single.quality.sharpness, 90.0);

      // A no-better one is refused by name.
      expect(
        session.consider(frame(yawDeg: 2.5, frameId: 2, sharpness: 45.0)),
        FaceFrameRejection.binFull,
      );
      expect(session.frameCount, 1);
    });

    test('does not keep two frames of one pose in the same instant', () {
      final session = FaceScanCaptureSession();
      expect(session.consider(frame(yawDeg: 1.0, frameId: 0)), FaceFrameRejection.kept);
      // 100 ms later, same pose, slightly sharper: still the same observation.
      expect(
        session.consider(frame(yawDeg: 2.0, frameId: 1, sharpness: 99.0)),
        FaceFrameRejection.duplicateOfKeptFrame,
      );
      // A new pose is not throttled: its first view is the one that matters.
      expect(session.consider(frame(yawDeg: 20.0, frameId: 2)), FaceFrameRejection.kept);
      expect(session.frameCount, 2);
      expect(session.binsCovered, 2);
    });

    test('reports pose coverage and stops at the frame budget', () {
      final session = FaceScanCaptureSession(maxFrames: 4);
      for (final yaw in [0.0, 18.0, -18.0, 40.0, -40.0]) {
        session.consider(frame(yawDeg: yaw, frameId: yaw.abs().toInt()));
      }
      expect(session.frameCount, 4);
      expect(session.rejections[FaceFrameRejection.frameBudgetSpent], 1);
      expect(session.binsCovered, 4);
      expect(session.yawSpanDeg, closeTo(58.0, 1e-6));
      expect(session.progress, 1.0);
      expect(session.hasEnoughFrames, isTrue);
    });

    test('picks the straightest centre frame as the frontal one', () {
      final session = FaceScanCaptureSession();
      session.consider(frame(yawDeg: -5.0, frameId: 0));
      session.consider(frame(yawDeg: 2.0, frameId: 20));
      session.consider(frame(yawDeg: 1.0, frameId: 40));
      session.consider(frame(yawDeg: 20.0, frameId: 60));

      expect(session.frontalFrame, isNotNull);
      expect(session.frontalFrame!.yawDeg, 1.0);

      // Resetting the capture drops the frames; the rejection counts stay,
      // because they describe the attempt rather than the result.
      final learned = session.rejections.length;
      session.reset();
      expect(session.frameCount, 0);
      expect(session.frontalFrame, isNull);
      expect(session.rejections.length, learned);
    });
  });

  group('scan result', () {
    List<FaceCaptureFrame> sweep() {
      final poses = <(double, double)>[
        (0.0, 0.0),
        (15.0, 2.0),
        (-15.0, -2.0),
        (36.0, 3.0),
        (-36.0, -3.0),
        (46.0, 4.0),
        (-46.0, -4.0),
        (0.0, 5.0),
      ];
      return [
        for (int i = 0; i < poses.length; i++)
          makeFrame(
            face: face,
            yawDeg: poses[i].$1,
            pitchDeg: poses[i].$2,
            rollDeg: 0,
            frameId: i,
            seed: 11 + i,
          ),
      ];
    }

    FaceReconstruction reconstruct(List<FaceCaptureFrame> frames) =>
        FaceMeshReconstructor.reconstruct(
          frames: frames,
          triangleIndices: topology,
        )!;

    test('a scan with no geometry carries a reason and no score', () {
      final result = FaceScanResult.unavailable(
        reason: 'Only 2 usable frames were kept.',
        framesKept: 2,
      );
      expect(result.hasGeometry, isFalse);
      expect(result.unavailableReason, contains('2 usable frames'));
      expect(result.observedFraction, 0.0);
      expect(result.scale.isAbsolute, isFalse);
      expect(result.geometrySummary, contains('no reconstruction'));
    });

    test('states what the capture could not measure', () {
      final mesh = reconstruct(sweep());
      final result = FaceScanResult.fromReconstruction(
        mesh,
        framesKept: mesh.meta.framesUsed,
        binsCovered: mesh.meta.binsCovered,
        yawSpanDeg: mesh.meta.yawSpanDeg,
      );

      expect(result.hasGeometry, isTrue);
      expect(result.hasAngularSpread, isTrue);
      // No depth sensor was used, and saying so is part of the result.
      expect(result.limits.any((limit) => limit.contains('millimetre')), isTrue);
      // The capture did turn, so the view-axis limitation must not be claimed.
      expect(result.limits.any((limit) => limit.contains('view axis')), isFalse);
      expect(result.observedFraction, greaterThan(0.5));
      expect(result.geometrySummary, contains('frames over'));
    });

    test('names the forward axis as unmeasured when the capture never turned',
        () {
      final frontalOnly = [
        for (int i = 0; i < 8; i++)
          makeFrame(
            face: face,
            yawDeg: i.isEven ? 1.5 : -1.5,
            pitchDeg: 0,
            rollDeg: 0,
            frameId: i,
            seed: 200 + i,
          ),
      ];
      final mesh = reconstruct(frontalOnly);
      final result = FaceScanResult.fromReconstruction(
        mesh,
        framesKept: mesh.meta.framesUsed,
        binsCovered: mesh.meta.binsCovered,
        yawSpanDeg: mesh.meta.yawSpanDeg,
      );

      expect(result.hasAngularSpread, isFalse);
      expect(result.limits.any((limit) => limit.contains('view axis')), isTrue);
      expect(result.limits.any((limit) => limit.contains('never seen')), isTrue);
    });

    test('survives a round trip through JSON', () {
      final mesh = reconstruct(sweep());
      final result = FaceScanResult.fromReconstruction(
        mesh,
        framesKept: mesh.meta.framesUsed,
        binsCovered: mesh.meta.binsCovered,
        yawSpanDeg: mesh.meta.yawSpanDeg,
      );

      final restored = FaceScanResult.fromJson(result.toJson());
      expect(restored.hasGeometry, isTrue);
      expect(restored.reconstruction!.meta.framesUsed, mesh.meta.framesUsed);
      expect(
        restored.reconstruction!.meta.observedVertices,
        mesh.meta.observedVertices,
      );
      expect(restored.limits, result.limits);
      expect(restored.binsCovered, result.binsCovered);
      expect(
        restored.reconstruction!.supportOf(FaceLandmarkTopology.zygionA),
        mesh.supportOf(FaceLandmarkTopology.zygionA),
      );
    });
  });
}
