// lib/features/looksmaxing/data/face_scale_estimator.dart

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../depth_scan/data/depth_scale_calculator.dart';
import '../../depth_scan/platform/depth_scan_channel.dart';
import '../domain/models/face_reconstruction.dart';

/// What came back from an attempt to attach millimetres to a reconstruction.
///
/// [scale] is always usable: when no absolute reference could be measured it is
/// [FaceScale.scaleFree], and [unavailableReason] says why in plain words. The
/// estimator never guesses a scale from the appearance of the face — a wrong
/// millimetre is worse than no millimetre, because every absolute measurement
/// downstream would inherit it.
@immutable
class FaceScaleEstimate {
  final FaceScale scale;

  /// Distance from the camera to the face plane, in millimetres, when measured.
  final double? subjectDistanceMm;

  /// Why the scale is not absolute, or null when it is.
  final String? unavailableReason;

  const FaceScaleEstimate({
    required this.scale,
    this.subjectDistanceMm,
    this.unavailableReason,
  });

  static const FaceScaleEstimate none = FaceScaleEstimate(
    scale: FaceScale.scaleFree,
    unavailableReason:
        'No depth camera was available, so the mesh carries proportions and '
        'angles rather than millimetres.',
  );
}

/// Derives an absolute scale for a face reconstruction from a LiDAR depth map.
///
/// The chain is deliberately short and every link is measured:
///
/// 1. the depth camera reports the distance to the face plane in metres;
/// 2. the camera's own intrinsics convert that distance and a pixel count into
///    a physical length across the image plane;
/// 3. the frontal frame's interocular distance in pixels turns that into the
///    millimetres per interocular unit that [FaceScale] stores.
///
/// Physical interocular distances cluster tightly — roughly 58 to 72 mm from
/// pupil to pupil in adults — so a result far outside that band does not mean
/// the user has unusual eyes; it means the depth and the pixel measurement
/// disagree, most likely because of the calibration-orientation problem the
/// depth channel documents. The estimator refuses a scale in that case instead
/// of printing the millimetres anyway.
class FaceScaleEstimator {
  /// Plausible pupil-to-pupil distances, in millimetres. Used as a consistency
  /// check on the estimate, not as a value the app ever substitutes in.
  static const double minimumInterocularMm = 35.0;
  static const double maximumInterocularMm = 90.0;

  /// Largest spread of the central depth samples, as a share of the distance,
  /// for the distance to stand in for the face plane. Beyond this the plane is
  /// tilted or something else occupies the centre of the frame.
  static const double maximumRelativeSpread = 0.30;

  /// Runs the whole measurement against this device's depth camera.
  ///
  /// [interocularPx] is the frontal frame's measured interocular distance, and
  /// [imageWidth] / [imageHeight] are the pixel dimensions of the frame it was
  /// measured in: a pixel count means nothing without the pixel grid it is
  /// counted on, and the camera's focal length has to be scaled into that same
  /// grid before dividing.
  ///
  /// The depth session is started and stopped around the capture. Nothing else
  /// is using it while a face scan runs — the meal depth screen is a pushed
  /// route, so it is not mounted behind the scan — and the channel documents
  /// [DepthScanChannel.startSession] as safe to call repeatedly.
  static Future<FaceScaleEstimate> measure({
    required double? interocularPx,
    required int imageWidth,
    required int imageHeight,
  }) async {
    if (interocularPx == null || interocularPx <= 0) {
      return const FaceScaleEstimate(
        scale: FaceScale.scaleFree,
        unavailableReason:
            'The frontal frame did not yield an interocular distance, so there '
            'was nothing to attach millimetres to.',
      );
    }
    if (!Platform.isIOS) {
      return const FaceScaleEstimate(
        scale: FaceScale.scaleFree,
        unavailableReason:
            'Absolute scale needs the calibrated depth camera, which this '
            'platform does not provide.',
      );
    }

    final channel = DepthScanChannel.instance;
    final capability = await channel.capability();
    if (!capability.depthSupported) {
      return const FaceScaleEstimate(
        scale: FaceScale.scaleFree,
        unavailableReason:
            'This device has no calibrated depth camera, so no millimetre '
            'measurement is claimed.',
      );
    }

    final started = await channel.startSession();
    try {
      final capture = await channel.capture();
      if (capture == null) {
        return const FaceScaleEstimate(
          scale: FaceScale.scaleFree,
          unavailableReason:
              'The depth camera did not return a frame, so the scan stayed '
              'scale-free.',
        );
      }
      return fromCapture(
        capture: capture,
        interocularPx: interocularPx,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
      );
    } finally {
      if (started) {
        await channel.stopSession();
      }
    }
  }

  /// The pure half: turns a depth capture into a scale, or a named refusal.
  ///
  /// Separated from [measure] so the arithmetic can be tested against known
  /// intrinsics and a synthetic depth map, on any platform.
  static FaceScaleEstimate fromCapture({
    required DepthCaptureResult capture,
    required double interocularPx,
    required int imageWidth,
    required int imageHeight,
  }) {
    FaceScaleEstimate refuse(String reason) =>
        FaceScaleEstimate(scale: FaceScale.scaleFree, unavailableReason: reason);

    final buffer = capture.depthBuffer;
    final intrinsics = capture.intrinsics;
    if (buffer == null || intrinsics == null) {
      return refuse(
        'The depth capture carried no depth map, so no millimetre measurement '
        'is claimed.',
      );
    }
    if (capture.accuracy.toLowerCase() != 'absolute') {
      return refuse(
        'The depth camera reported relative accuracy, which cannot be turned '
        'into a real distance.',
      );
    }

    // The channel's own calculator already finds the median depth of the centre
    // of the frame — where the face is during a scan — and gates on validity,
    // accuracy and a sane working distance. Reusing it keeps this scale and the
    // meal-portion scale the same measurement of the same sensor.
    final facts = capture.scaleFacts ??
        DepthScaleCalculator.calculate(
          depthBuffer: buffer,
          width: capture.depthWidth,
          height: capture.depthHeight,
          intrinsics: intrinsics,
          accuracy: capture.accuracy,
        );

    // The shared calculator's validity gate is the only distance gate this
    // estimator needs: it already requires absolute accuracy, at least half the
    // frame's samples to be real depth, and a working distance between 15 cm
    // and 120 cm — which brackets how a face scan is held.
    if (!facts.isValid) {
      return refuse(
        'The depth map did not measure a usable distance to the face '
        '(${facts.subjectDistanceCm.toStringAsFixed(0)} cm, '
        '${(facts.validSampleRatio * 100).toStringAsFixed(0)}% of samples '
        'valid; this scale needs the face between 15 cm and 120 cm), so the '
        'scan stayed scale-free.',
      );
    }

    final distanceMm = facts.subjectDistanceCm * 10.0;

    final spreadMm = _centralSpreadMm(
      buffer,
      capture.depthWidth,
      capture.depthHeight,
    );
    if (distanceMm > 0 && spreadMm / distanceMm > maximumRelativeSpread) {
      return refuse(
        'The depth in front of the camera varied by '
        '${spreadMm.toStringAsFixed(0)} mm at ${distanceMm.toStringAsFixed(0)} '
        'mm, so one distance cannot stand in for the face plane.',
      );
    }

    // The intrinsics describe the sensor's reference grid; the landmarks are
    // measured on the stream's grid. A focal length in pixels is only portable
    // between two grids that are the same shape: if the stream is a differently
    // proportioned crop of the sensor, the horizontal focal length it needs is
    // not a simple rescaling of the reference one. Testing the aspect ratio is
    // what catches that — including a rotation, which shows up as a reciprocal
    // aspect — before the error reaches a measurement.
    if (intrinsics.refWidth <= 0 || intrinsics.refHeight <= 0) {
      return refuse(
        'The depth capture carried no usable camera calibration, so pixels '
        'could not be converted to millimetres.',
      );
    }
    final streamAspect = imageWidth / imageHeight;
    final referenceAspect = intrinsics.refWidth / intrinsics.refHeight;
    final aspectRatio = streamAspect / referenceAspect;
    if (aspectRatio < 0.85 || aspectRatio > 1.18) {
      return refuse(
        'The camera calibration describes a different shape of frame '
        '(${referenceAspect.toStringAsFixed(2)} against '
        '${streamAspect.toStringAsFixed(2)}), so a pixel count cannot be '
        'converted reliably.',
      );
    }

    final focalPx = intrinsics.fx * (imageWidth / intrinsics.refWidth);
    if (focalPx <= 0) {
      return refuse('The camera calibration reported no focal length.');
    }

    final millimetresPerPixel = distanceMm / focalPx;
    final interocularMm = interocularPx * millimetresPerPixel;
    if (interocularMm < minimumInterocularMm ||
        interocularMm > maximumInterocularMm) {
      return refuse(
        'The depth and the frontal frame disagreed on the face: together they '
        'imply a ${interocularMm.toStringAsFixed(0)} mm interocular distance, '
        'which is not a human face. No millimetre measurement is claimed.',
      );
    }

    return FaceScaleEstimate(
      scale: FaceScale(
        isAbsolute: true,
        millimetresPerUnit: interocularMm,
        sampleCount: capture.depthWidth * capture.depthHeight,
        spreadMm: spreadMm,
        source: 'lidar-absolute',
        note:
            'Measured with the device\'s depth camera at '
            '${distanceMm.toStringAsFixed(0)} mm: one interocular unit is '
            '${interocularMm.toStringAsFixed(1)} mm. Depth varied by '
            '${spreadMm.toStringAsFixed(0)} mm across the face, which is the '
            'accuracy this scale carries.',
      ),
      subjectDistanceMm: distanceMm,
    );
  }

  /// Tenth-to-ninetieth-percentile spread of the valid depth samples in the
  /// middle third of the frame, in millimetres.
  ///
  /// This is the region the face occupies, and it is what the distance to "the
  /// face plane" actually varies by: a nose closer than a cheek, a jaw further
  /// than a brow. Taking the spread over the whole frame instead would measure
  /// the room behind the subject, which is not an uncertainty in the face's own
  /// scale.
  static double _centralSpreadMm(Float32List buffer, int width, int height) {
    if (buffer.isEmpty || width <= 0 || height <= 0) return 0.0;

    final startX = (width * 0.33).floor();
    final endX = (width * 0.67).ceil();
    final startY = (height * 0.33).floor();
    final endY = (height * 0.67).ceil();

    final samples = <double>[];
    for (int y = startY; y <= endY && y < height; y++) {
      for (int x = startX; x <= endX && x < width; x++) {
        final index = (y * width) + x;
        if (index >= buffer.length) continue;
        final value = buffer[index];
        if (value.isFinite && value > 0.05 && value < 5.0) {
          samples.add(value);
        }
      }
    }
    if (samples.length < 8) return 0.0;

    samples.sort();
    final lowIndex = (samples.length * 0.1).floor();
    final highIndex = ((samples.length * 0.9) - 1).floor().clamp(
      0,
      samples.length - 1,
    );
    return (samples[highIndex] - samples[lowIndex]) * 1000.0;
  }
}
