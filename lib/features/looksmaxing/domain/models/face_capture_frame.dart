// lib/features/looksmaxing/domain/models/face_capture_frame.dart

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// The 478 landmark coordinates of one frame, exactly as the model returned
/// them, plus the frame's own scale reference.
///
/// The coordinates are kept in the model's own units — x and y normalised to
/// 0..1 across the frame, z in MediaPipe's relative depth units — and are never
/// silently rescaled. A consumer that needs scale-free numbers calls
/// [writeScaleFree], which divides all three axes by [scaleReference]
/// (the frame's interocular distance, in the same units as x).
///
/// Dividing z by an x-derived length is deliberate and is the one assumption
/// this design rests on: MediaPipe documents z as sharing x's scale, so the
/// three axes are one coordinate system and dividing all three by a length
/// measured inside that system is consistent. It is *not* a conversion to
/// millimetres, and nothing in the app treats it as one.
@immutable
class FaceLandmarkSet {
  /// Flat triplets: x0, y0, z0, x1, y1, z1, ...
  final Float64List coordinates;

  /// Number of points (478 for the FaceMesh-V2 model).
  final int count;

  /// The frame's interocular distance in the same units as x, or 0 when the
  /// iris points were absent. A frame without a scale reference cannot be
  /// compared with any other frame and is rejected by the capture controller.
  final double scaleReference;

  const FaceLandmarkSet({
    required this.coordinates,
    required this.count,
    required this.scaleReference,
  });

  bool get hasScaleReference => scaleReference > 1e-9;

  double x(int index) => coordinates[(index * 3)];

  double y(int index) => coordinates[(index * 3) + 1];

  double z(int index) => coordinates[(index * 3) + 2];

  /// Distance between two landmarks in the model's own units.
  double distance(int a, int b) {
    final dx = x(a) - x(b);
    final dy = y(a) - y(b);
    final dz = z(a) - z(b);
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
  }

  /// Writes every landmark divided by [scaleReference] into [out].
  ///
  /// [out] must hold at least `count * 3` values. The result is in
  /// *scale-free face units*, where the interocular distance is exactly 1.0 —
  /// the space in which frames from different camera distances can be compared.
  void writeScaleFree(Float64List out) {
    if (!hasScaleReference) {
      throw StateError(
        'FaceLandmarkSet has no scale reference; a frame without one must not '
        'reach the reconstruction.',
      );
    }
    final ref = scaleReference;
    for (int i = 0; i < count * 3; i++) {
      out[i] = coordinates[i] / ref;
    }
  }

  List<double> toJson() {
    final rounded = <double>[];
    for (int i = 0; i < count * 3; i++) {
      rounded.add(double.parse(coordinates[i].toStringAsFixed(4)));
    }
    return rounded;
  }

  factory FaceLandmarkSet.fromJson(
    Map<String, dynamic> json, {
    required int expectedCount,
  }) {
    final raw = (json['coordinates'] as List<dynamic>?) ?? const [];
    final coordinates = Float64List(expectedCount * 3);
    final limit = math.min(raw.length, coordinates.length);
    for (int i = 0; i < limit; i++) {
      coordinates[i] = (raw[i] as num).toDouble();
    }
    return FaceLandmarkSet(
      coordinates: coordinates,
      count: expectedCount,
      scaleReference: (json['scale_reference'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Frame-quality statistics, all of them measured on the frame itself.
@immutable
class FaceFrameQuality {
  /// Variance of the Laplacian over the central capture region. Higher is
  /// sharper; blur and motion both lower it.
  final double sharpness;

  /// Mean luma of that region, 0..255.
  final double meanLuminance;

  /// Fraction of region pixels clipped at either end, 0..1.
  final double clippedFraction;

  /// Interocular distance in pixels of the captured frame, or null when the
  /// iris points were missing. This is what rejects a face that is too far away
  /// to measure, and it is the only pixel-scale quantity the app uses.
  final double? interocularPx;

  /// Face box area as a fraction of the frame, 0..1.
  final double faceAreaFraction;

  /// How much relative relief the model reported for this frame (median
  /// absolute deviation of z). Recorded for provenance; never a distance.
  final double relativeDepthSpread;

  const FaceFrameQuality({
    required this.sharpness,
    required this.meanLuminance,
    required this.clippedFraction,
    required this.interocularPx,
    required this.faceAreaFraction,
    required this.relativeDepthSpread,
  });

  Map<String, dynamic> toJson() => {
    'sharpness': double.parse(sharpness.toStringAsFixed(1)),
    'mean_luminance': double.parse(meanLuminance.toStringAsFixed(1)),
    'clipped_fraction': double.parse(clippedFraction.toStringAsFixed(4)),
    if (interocularPx != null)
      'interocular_px': double.parse(interocularPx!.toStringAsFixed(1)),
    'face_area_fraction': double.parse(faceAreaFraction.toStringAsFixed(4)),
    'relative_depth_spread':
        double.parse(relativeDepthSpread.toStringAsFixed(5)),
  };

  factory FaceFrameQuality.fromJson(Map<String, dynamic> json) =>
      FaceFrameQuality(
        sharpness: (json['sharpness'] as num?)?.toDouble() ?? 0.0,
        meanLuminance: (json['mean_luminance'] as num?)?.toDouble() ?? 0.0,
        clippedFraction: (json['clipped_fraction'] as num?)?.toDouble() ?? 0.0,
        interocularPx: (json['interocular_px'] as num?)?.toDouble(),
        faceAreaFraction:
            (json['face_area_fraction'] as num?)?.toDouble() ?? 0.0,
        relativeDepthSpread:
            (json['relative_depth_spread'] as num?)?.toDouble() ?? 0.0,
      );
}

/// One accepted camera frame: an observation, not a measurement.
///
/// This is the app's "raw capture data". It holds the model's own landmark
/// coordinates for the frame plus the pose and quality statistics that go with
/// them, so the reconstruction can be re-run and audited later without keeping
/// a single photograph. No pixels are stored here, on purpose: the geometry
/// needs landmarks, and storing photographs would put images of the user's face
/// on disk for no geometric gain.
@immutable
class FaceCaptureFrame {
  /// Monotonic id within a scan, used by the reconstruction's provenance.
  final int frameId;

  final int timestampMs;

  /// Pose bin this frame was accepted into (see [FaceScanPoseBin]).
  final int binIndex;

  final double yawDeg;
  final double pitchDeg;
  final double rollDeg;

  /// Detector score, 0..1.
  final double detectionScore;

  /// The observed landmarks in the model's own units.
  final FaceLandmarkSet landmarks;

  final FaceFrameQuality quality;

  /// Pixel dimensions of the frame the landmarks were measured in.
  ///
  /// Needed by anything that has to turn a normalised landmark back into the
  /// camera's own axes: x and y are normalised over *different* lengths, so a
  /// projection that treats them as one physical grid has to know both. Zero on
  /// frames reconstructed before this was recorded, which the triangulator reads
  /// as "this frame cannot contribute a projection".
  final int imageWidth;
  final int imageHeight;

  /// Row-major 4x4 similarity transform from the model's canonical face space
  /// into camera space, when the plugin's geometry module reported one.
  ///
  /// This is pose evidence, not geometry: it says how the camera sat relative to
  /// the face in this frame. The reconstruction uses it to check — and, on a
  /// turned frame, to prefer — the pose its own alignment solved, because a
  /// model-aware geometry fit is better conditioned at large yaw than a rigid
  /// fit over landmarks the model places on the visible contour.
  final List<double>? poseMatrix;

  /// Vertical field of view the pose estimate assumed, in degrees.
  final double poseFovDegrees;

  const FaceCaptureFrame({
    required this.frameId,
    required this.timestampMs,
    required this.binIndex,
    required this.yawDeg,
    required this.pitchDeg,
    required this.rollDeg,
    required this.detectionScore,
    required this.landmarks,
    required this.quality,
    this.imageWidth = 0,
    this.imageHeight = 0,
    this.poseMatrix,
    this.poseFovDegrees = 63.0,
  });

  /// Whether this frame carries everything the multi-view triangulation needs to
  /// turn its landmarks into a projection: a known image grid to undo the
  /// normalisation with.
  bool get hasProjection => imageWidth > 0 && imageHeight > 0;

  Map<String, dynamic> toJson() => {
    'frame_id': frameId,
    'timestamp_ms': timestampMs,
    'bin': binIndex,
    'yaw_deg': double.parse(yawDeg.toStringAsFixed(2)),
    'pitch_deg': double.parse(pitchDeg.toStringAsFixed(2)),
    'roll_deg': double.parse(rollDeg.toStringAsFixed(2)),
    'detection_score': double.parse(detectionScore.toStringAsFixed(3)),
    'quality': quality.toJson(),
    'image_width': imageWidth,
    'image_height': imageHeight,
    if (poseMatrix != null)
      'pose_matrix': [
        for (final value in poseMatrix!) double.parse(value.toStringAsFixed(6)),
      ],
    'pose_fov_deg': double.parse(poseFovDegrees.toStringAsFixed(2)),
    'landmarks': {
      'coordinates': landmarks.toJson(),
      'scale_reference':
          double.parse(landmarks.scaleReference.toStringAsFixed(5)),
    },
  };

  factory FaceCaptureFrame.fromJson(
    Map<String, dynamic> json, {
    required int expectedLandmarks,
  }) {
    final rawLandmarks =
        (json['landmarks'] as Map<String, dynamic>?) ?? const {};
    return FaceCaptureFrame(
      frameId: (json['frame_id'] as num?)?.toInt() ?? 0,
      timestampMs: (json['timestamp_ms'] as num?)?.toInt() ?? 0,
      binIndex: (json['bin'] as num?)?.toInt() ?? 0,
      yawDeg: (json['yaw_deg'] as num?)?.toDouble() ?? 0.0,
      pitchDeg: (json['pitch_deg'] as num?)?.toDouble() ?? 0.0,
      rollDeg: (json['roll_deg'] as num?)?.toDouble() ?? 0.0,
      detectionScore: (json['detection_score'] as num?)?.toDouble() ?? 0.0,
      landmarks: FaceLandmarkSet.fromJson(
        rawLandmarks,
        expectedCount: expectedLandmarks,
      ),
      quality: FaceFrameQuality.fromJson(
        (json['quality'] as Map<String, dynamic>?) ?? const {},
      ),
      imageWidth: (json['image_width'] as num?)?.toInt() ?? 0,
      imageHeight: (json['image_height'] as num?)?.toInt() ?? 0,
      poseMatrix: _poseMatrixFromJson(json['pose_matrix']),
      poseFovDegrees: (json['pose_fov_deg'] as num?)?.toDouble() ?? 63.0,
    );
  }

  /// Reads a stored pose matrix, or null when it is absent or malformed. A
  /// matrix with the wrong length is refused rather than padded: a wrong pose is
  /// worse than none.
  static List<double>? _poseMatrixFromJson(Object? raw) {
    if (raw is! List || raw.length != 16) return null;
    final values = <double>[];
    for (final value in raw) {
      if (value is! num) return null;
      values.add(value.toDouble());
    }
    return values;
  }
}

/// Why a candidate frame was not kept.
///
/// Named reasons rather than a boolean: the scan screen tells the user what to
/// change, and a rejection count that can be traced to a specific cause is the
/// difference between "the scan failed" and "the scan failed because the room
/// was too dark".
enum FaceFrameRejection {
  kept,
  noScaleReference,
  faceTooSmall,
  faceTooLarge,
  offAxis,
  tooBlurry,
  poorExposure,
  duplicateOfKeptFrame,
  binFull,
  frameBudgetSpent,
}

extension FaceFrameRejectionLabel on FaceFrameRejection {
  /// Plain-language reason, shown to the user for the rejections they can act
  /// on and logged for the rest.
  String get guidance {
    switch (this) {
      case FaceFrameRejection.kept:
        return '';
      case FaceFrameRejection.noScaleReference:
        return 'Keep both eyes visible in the frame.';
      case FaceFrameRejection.faceTooSmall:
        return 'Move the phone a little closer.';
      case FaceFrameRejection.faceTooLarge:
        return 'Hold the phone a little further away.';
      case FaceFrameRejection.offAxis:
        // Past 50° the model is guessing about the far side of the face, so the
        // frame is refused rather than down-weighted — and the guidance says which
        // way to correct, because "outside the circle" does not tell a user who is
        // already inside it that they have turned too far.
        return 'That was past the angle the scan can use — come back a little.';
      case FaceFrameRejection.tooBlurry:
        return 'Hold still — the frame was blurred.';
      case FaceFrameRejection.poorExposure:
        return 'Find more even light on your face.';
      case FaceFrameRejection.duplicateOfKeptFrame:
        return '';
      case FaceFrameRejection.binFull:
        return '';
      case FaceFrameRejection.frameBudgetSpent:
        return '';
    }
  }

  bool get isActionable => guidance.isNotEmpty;
}

/// Angular bins a frame can be accepted into.
///
/// Bins are defined on **absolute** yaw, so the reconstruction does not depend
/// on which way round the model reports a turn. A front-left and a front-right
/// frame are geometrically equivalent inputs; only the on-screen prompt needs to
/// know which is which.
class FaceScanPoseBin {
  FaceScanPoseBin._();

  /// Centre pose: the frontal reference frame comes from here.
  static const int centre = 0;
  static const int nearA = 1;
  static const int farA = 2;
  static const int nearB = 3;
  static const int farB = 4;

  /// Total number of bins.
  static const int count = 5;

  /// Maximum |yaw| a frame may have and still be kept. Past this the model is
  /// guessing about the far side of the face, and those guesses must not enter
  /// a reconstruction that reports itself as measured.
  static const double maxAbsoluteYaw = 50.0;

  /// |yaw| at or below which a frame counts as the centre pose.
  static const double centreLimit = 8.0;

  /// |yaw| separating the near and far side bins.
  static const double farLimit = 25.0;

  static const List<String> labels = [
    'centre',
    'front three-quarter',
    'side',
    'front three-quarter',
    'side',
  ];

  /// The bin for [yawDeg], or null when the pose is outside the capturable
  /// range.
  static int? binFor(double yawDeg) {
    final magnitude = yawDeg.abs();
    if (magnitude > maxAbsoluteYaw) return null;
    if (magnitude <= centreLimit) return centre;
    final negative = yawDeg < 0;
    if (magnitude <= farLimit) return negative ? nearB : nearA;
    return negative ? farB : farA;
  }

  /// Human-readable bin name, used in the reconstruction quality panel.
  static String label(int binIndex) =>
      binIndex >= 0 && binIndex < labels.length ? labels[binIndex] : 'unknown';
}
