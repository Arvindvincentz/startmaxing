// test/features/looksmaxing/face_scale_estimator_test.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/depth_scan/data/depth_scale_calculator.dart';
import 'package:train_libre/features/depth_scan/platform/depth_scan_channel.dart';
import 'package:train_libre/features/looksmaxing/data/face_scale_estimator.dart';

/// A synthetic depth capture: a plane at [distanceMeters], with an optional
/// gradient across the middle of the frame so the spread can be exercised.
DepthCaptureResult _capture({
  required double distanceMeters,
  double? gradientMeters = 0.0,
  int width = 256,
  int height = 192,
  String accuracy = 'absolute',
  CameraIntrinsics? intrinsics,
}) {
  final buffer = Float32List(width * height);
  final startX = (width * 0.33).floor();
  final endX = (width * 0.67).ceil();
  final startY = (height * 0.33).floor();
  final endY = (height * 0.67).ceil();
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      var value = distanceMeters;
      if (gradientMeters != null && gradientMeters != 0) {
        final inCentre = x >= startX && x <= endX && y >= startY && y <= endY;
        if (inCentre) {
          // Only the middle of the frame varies: this is the face region the
          // estimator reasons about.
          final span = endX > startX ? (endX - startX) : 1;
          final t = (x - startX) / span;
          value = distanceMeters + (gradientMeters * t);
        }
      }
      buffer[(y * width) + x] = value;
    }
  }

  return DepthCaptureResult(
    imageFile: File('synthetic.jpg'),
    depthBuffer: buffer,
    depthWidth: width,
    depthHeight: height,
    intrinsics:
        intrinsics ??
        const CameraIntrinsics(
          fx: 1500.0,
          fy: 1500.0,
          cx: 960.0,
          cy: 720.0,
          refWidth: 1920,
          refHeight: 1440,
        ),
    accuracy: accuracy,
  );
}

void main() {
  group('FaceScaleEstimator.fromCapture', () {
    test('turns a measured distance and focal length into millimetres', () {
      // A 200 px interocular distance in a 1920 px wide frame, at 500 mm, seen
      // through a 1500 px focal length: 500 / 1500 = 0.333 mm per pixel, so the
      // eyes are 66.7 mm apart. That is a real face, and the arithmetic is
      // checkable by hand — which is the point of the gate it has to pass.
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.unavailableReason, isNull);
      expect(estimate.scale.isAbsolute, isTrue);
      expect(estimate.scale.source, 'lidar-absolute');
      expect(estimate.scale.millimetresPerUnit, closeTo(66.67, 0.1));
      expect(estimate.subjectDistanceMm, closeTo(500, 1));
      expect(estimate.scale.note, contains('500 mm'));
      // The note has to carry the uncertainty, not just the value.
      expect(estimate.scale.note, contains('varied by'));
    });

    test('loading the sample count from the depth map', () {
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5, width: 128, height: 96),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );
      expect(estimate.scale.sampleCount, 128 * 96);
    });

    test('refuses an estimate that implies an impossible interocular distance', () {
      // Same setup, but the pixels claim a 600 px interocular distance: that
      // would be a 200 mm eye separation, which means the depth and the frame
      // describe different things. No number is better than a wrong number.
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5),
        interocularPx: 600.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.scale.isAbsolute, isFalse);
      expect(estimate.scale.millimetresPerUnit, isNull);
      expect(estimate.unavailableReason, contains('interocular'));
    });

    test('refuses relative depth, which has no distance in it', () {
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5, accuracy: 'relative'),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.scale.isAbsolute, isFalse);
      expect(estimate.unavailableReason, contains('relative'));
    });

    test('refuses a capture with no depth map', () {
      final estimate = FaceScaleEstimator.fromCapture(
        capture: DepthCaptureResult(imageFile: File('synthetic.jpg')),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.scale.isAbsolute, isFalse);
      expect(estimate.unavailableReason, contains('no depth map'));
    });

    test('refuses when the depth spreads too far to be one plane', () {
      // The middle of the frame runs from 500 mm to 900 mm: a nose and a wall,
      // not a face plane. A single distance cannot describe it.
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5, gradientMeters: 0.4),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.scale.isAbsolute, isFalse);
      expect(estimate.unavailableReason, contains('varied by'));
    });

    test('accepts a face-sized depth spread', () {
      // 40 mm of relief across a face at 500 mm is a face, not a failure.
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5, gradientMeters: 0.04),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.unavailableReason, isNull);
      expect(estimate.scale.isAbsolute, isTrue);
      // Tens of millimetres: the relief of a face, reported as the accuracy of
      // the scale rather than hidden.
      expect(estimate.scale.spreadMm, inInclusiveRange(20, 50));
    });

    test('refuses a frame whose shape does not match the calibration', () {
      // A 16:9 stream against a 4:3 reference: the horizontal focal length is
      // not portable between them, so the conversion is refused rather than
      // approximated.
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5),
        interocularPx: 200.0,
        imageWidth: 1280,
        imageHeight: 720,
      );

      expect(estimate.scale.isAbsolute, isFalse);
      expect(estimate.unavailableReason, contains('different shape'));
    });

    test('scales the focal length into the landmark frame grid', () {
      // The same face measured on a 960x720 stream: half the pixels, so the
      // focal length halves and the implied millimetres per unit stay the same.
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 0.5),
        interocularPx: 100.0,
        imageWidth: 960,
        imageHeight: 720,
      );

      expect(estimate.unavailableReason, isNull);
      expect(estimate.scale.millimetresPerUnit, closeTo(66.67, 0.1));
    });

    test('refuses a distance outside the range a face scan happens at', () {
      final estimate = FaceScaleEstimator.fromCapture(
        capture: _capture(distanceMeters: 3.0),
        interocularPx: 200.0,
        imageWidth: 1920,
        imageHeight: 1440,
      );

      expect(estimate.scale.isAbsolute, isFalse);
      expect(estimate.unavailableReason, contains('usable distance'));
      expect(estimate.unavailableReason, contains('15 cm and 120 cm'));
    });

    test('never returns millimetres without a measurement', () {
      // The whole contract in one assertion: every refusal path yields a
      // scale-free scale, and none of them invents a value.
      final refusals = <FaceScaleEstimate>[
        FaceScaleEstimator.fromCapture(
          capture: DepthCaptureResult(imageFile: File('synthetic.jpg')),
          interocularPx: 200.0,
          imageWidth: 1920,
          imageHeight: 1440,
        ),
        FaceScaleEstimator.fromCapture(
          capture: _capture(distanceMeters: 0.5, accuracy: 'relative'),
          interocularPx: 200.0,
          imageWidth: 1920,
          imageHeight: 1440,
        ),
        FaceScaleEstimator.fromCapture(
          capture: _capture(distanceMeters: 0.5),
          interocularPx: 600.0,
          imageWidth: 1920,
          imageHeight: 1440,
        ),
      ];

      for (final estimate in refusals) {
        expect(estimate.scale.isAbsolute, isFalse);
        expect(estimate.scale.millimetresPerUnit, isNull);
        expect(estimate.unavailableReason, isNotNull);
        expect(estimate.unavailableReason, isNotEmpty);
      }
    });
  });
}
