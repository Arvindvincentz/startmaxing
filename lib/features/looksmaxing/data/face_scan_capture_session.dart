// lib/features/looksmaxing/data/face_scan_capture_session.dart

import 'dart:math' as math;

import '../domain/models/face_capture_frame.dart';
import 'face_mesh_reconstructor.dart';

/// Decides, frame by frame, which of a guided scan's observations are worth
/// keeping, and hands them to the reconstruction.
///
/// This is the pure half of the capture: it takes [FaceCaptureFrame]s and makes
/// decisions about them, and knows nothing about cameras, isolates or widgets.
/// The controller that owns the camera and the mesh pipeline wraps it, which is
/// what lets the admission rules — the part a user experiences as "the scan kept
/// asking me to hold still" — be tested directly, with no device involved.
///
/// Every rejection is one of the named [FaceFrameRejection] reasons, so a scan
/// can say what went wrong instead of only that something did.
class FaceScanCaptureSession {
  FaceScanCaptureSession({
    this.maxFramesPerBin = 5,
    this.maxFrames = 24,
    this.minimumIntervalMs = 120,
  }) : assert(maxFramesPerBin > 0),
       assert(maxFrames > 0);

  /// Frames kept per pose bin. The reconstruction averages views, so beyond a
  /// handful per pose another frame changes nothing and only costs inference
  /// time and memory.
  final int maxFramesPerBin;

  /// Total frames a single scan may keep.
  final int maxFrames;

  /// Least time between two kept frames, in milliseconds.
  ///
  /// Two frames of the same pose a few milliseconds apart carry the same
  /// information, and keeping both would let a moment the user held still
  /// outweigh a moment they did not.
  final int minimumIntervalMs;

  /// Fewest frames a reconstruction can be built from. Mirrors the
  /// reconstruction's own precondition rather than guessing at it.
  static const int minimumFramesRequired = FaceMeshReconstructor.minimumFrames;

  /// Bins a scan wants: the centre pose and at least one pose on each side.
  /// Anything past this — the two far poses — widens the baseline and is what
  /// lets the reconstruction measure along the view axis.
  static const int targetBins = 5;

  /// Bins without which a reconstruction has no usable baseline.
  ///
  /// Two bins give a second viewpoint, which is enough to *fuse* a surface but
  /// not enough to measure it: depth along the view axis is only observable from
  /// a span of poses, and a scan that kept a centre and one near pose has a
  /// 20-degree baseline whose depth is dominated by landmark noise. Three sets
  /// the floor at a centre pose and a pose on each side, which is what makes the
  /// triangulation's depth a measurement rather than a guess. This is a hard
  /// gate: a scan that never covers three poses reports no geometry rather than
  /// showing a flatter surface than the app claims.
  static const int requiredBins = 3;

  /// Least interocular distance in pixels for a frame to be usable, at roughly
  /// two pixels per millimetre of face. Below this the model's own landmark
  /// spacing is a pixel or two, and a mesh built from it would carry the
  /// quantisation as shape.
  static const double minimumInterocularPx = 60.0;

  /// Face box smaller than this share of the frame means the face is too far
  /// away to resolve; larger means it is running off the edge of the frame.
  static const double minimumFaceAreaFraction = 0.06;
  static const double maximumFaceAreaFraction = 0.80;

  /// Variance of the Laplacian below which a frame reads as blurred or moving.
  static const double minimumSharpness = 25.0;

  /// Luminance band and clipping limit for an evenly lit capture.
  static const double minimumMeanLuminance = 40.0;
  static const double maximumMeanLuminance = 226.0;
  static const double maximumClippedFraction = 0.12;

  /// Sharpness a new frame must beat, in the same bin, to displace the frame
  /// already there. Slightly above 1 so near-identical frames do not churn.
  static const double replacementMargin = 1.05;

  final List<FaceCaptureFrame> _frames = [];
  final Map<FaceFrameRejection, int> _rejections = {};
  int _lastKeptTimestampMs = -1;

  /// Frames this scan kept, in the order they were accepted.
  List<FaceCaptureFrame> get frames => List.unmodifiable(_frames);

  int get frameCount => _frames.length;

  /// How many times each reason was returned, for the scan summary.
  Map<FaceFrameRejection, int> get rejections => Map.unmodifiable(_rejections);

  /// Frames the reconstruction needs before a scan may finish.
  bool get hasEnoughFrames => _frames.length >= minimumFramesRequired;

  /// Distinct pose bins the kept frames cover.
  int get binsCovered {
    final bins = <int>{};
    for (final frame in _frames) {
      bins.add(frame.binIndex);
    }
    return bins.length;
  }

  /// Yaw range the kept frames span, in degrees.
  double get yawSpanDeg {
    if (_frames.isEmpty) return 0.0;
    var minimum = double.infinity;
    var maximum = -double.infinity;
    for (final frame in _frames) {
      minimum = math.min(minimum, frame.yawDeg);
      maximum = math.max(maximum, frame.yawDeg);
    }
    return maximum - minimum;
  }

  /// Share of the capture the guided flow is waiting for, 0..1.
  ///
  /// Reaching 1.0 means the geometry can be built; it does not mean the capture
  /// is complete, which is why the scan screen keeps collecting past it and the
  /// quality panel reports what was actually covered.
  double get progress {
    final framesPart = _frames.length / minimumFramesRequired;
    final binsPart = binsCovered / requiredBins;
    return math.min(1.0, math.min(framesPart, binsPart));
  }

  /// The frame the measurements treat as the frontal capture: the centre-pose
  /// frame that was closest to straight ahead, sharpest breaking ties.
  ///
  /// The geometry does not need it — it is already scale-free and roll-free —
  /// but the reported head pose and the photo statistic do.
  FaceCaptureFrame? get frontalFrame {
    FaceCaptureFrame? best;
    for (final frame in _frames) {
      if (frame.binIndex != FaceScanPoseBin.centre) continue;
      if (best == null) {
        best = frame;
        continue;
      }
      final betterYaw = frame.yawDeg.abs() < best.yawDeg.abs() - 1e-9;
      final sameYaw = (frame.yawDeg.abs() - best.yawDeg.abs()).abs() <= 1e-9;
      if (betterYaw ||
          (sameYaw && frame.quality.sharpness > best.quality.sharpness)) {
        best = frame;
      }
    }
    return best;
  }

  /// Considers one candidate frame and reports what was decided about it.
  ///
  /// The gates run cheapest-first and each returns a named reason: an unusable
  /// frame is never silently dropped, because the scan screen's guidance comes
  /// from exactly these answers.
  FaceFrameRejection consider(FaceCaptureFrame frame) {
    FaceFrameRejection reject(FaceFrameRejection reason) {
      _rejections[reason] = (_rejections[reason] ?? 0) + 1;
      return reason;
    }

    if (!frame.landmarks.hasScaleReference) {
      return reject(FaceFrameRejection.noScaleReference);
    }

    final yaw = frame.yawDeg.abs();
    final bin = FaceScanPoseBin.binFor(frame.yawDeg);
    if (bin == null || yaw > FaceScanPoseBin.maxAbsoluteYaw) {
      return reject(FaceFrameRejection.offAxis);
    }

    final interocular = frame.quality.interocularPx;
    if (interocular == null || interocular < minimumInterocularPx) {
      return reject(FaceFrameRejection.faceTooSmall);
    }
    if (frame.quality.faceAreaFraction > maximumFaceAreaFraction) {
      return reject(FaceFrameRejection.faceTooLarge);
    }
    if (frame.quality.faceAreaFraction < minimumFaceAreaFraction) {
      return reject(FaceFrameRejection.faceTooSmall);
    }
    if (frame.quality.sharpness < minimumSharpness) {
      return reject(FaceFrameRejection.tooBlurry);
    }
    if (frame.quality.meanLuminance < minimumMeanLuminance ||
        frame.quality.meanLuminance > maximumMeanLuminance ||
        frame.quality.clippedFraction > maximumClippedFraction) {
      return reject(FaceFrameRejection.poorExposure);
    }

    // A pose bin holds several views: the reconstruction averages them, and more
    // than a handful would change nothing. Once it is full, a new frame only
    // displaces the weakest one it can clearly beat — otherwise a moment the user
    // held still would be thrown away for a no better one.
    final inBin = <int>[
      for (int i = 0; i < _frames.length; i++)
        if (_frames[i].binIndex == bin) i,
    ];
    if (inBin.length >= maxFramesPerBin) {
      var weakest = inBin.first;
      for (final index in inBin) {
        if (_frames[index].quality.sharpness <
            _frames[weakest].quality.sharpness) {
          weakest = index;
        }
      }
      if (frame.quality.sharpness <=
          _frames[weakest].quality.sharpness * replacementMargin) {
        return reject(FaceFrameRejection.binFull);
      }
      _frames[weakest] = frame;
      // A replacement is a keep: it must push the minimum-interval clock
      // forward like the normal keep path does, or the rule is not enforced
      // once a bin is full.
      _lastKeptTimestampMs = frame.timestampMs;
      return FaceFrameRejection.kept;
    }

    if (_frames.length >= maxFrames) {
      return reject(FaceFrameRejection.frameBudgetSpent);
    }

    if (_lastKeptTimestampMs >= 0 &&
        frame.timestampMs - _lastKeptTimestampMs < minimumIntervalMs) {
      // Too soon after the last frame that was kept, unless this one is the
      // first view of a pose the scan has not seen at all.
      final binAlreadyCovered = _frames.any((kept) => kept.binIndex == bin);
      if (binAlreadyCovered) {
        return reject(FaceFrameRejection.duplicateOfKeptFrame);
      }
    }

    _frames.add(frame);
    _lastKeptTimestampMs = frame.timestampMs;
    return FaceFrameRejection.kept;
  }

  /// Drops every kept frame. Used when the camera changes or the user restarts
  /// the scan; the rejection counts are kept, since they describe the attempt.
  void reset() {
    _frames.clear();
    _lastKeptTimestampMs = -1;
  }

  /// A short line of guidance for the last rejection, or null when there is
  /// nothing the user can act on.
  static String? guidanceFor(FaceFrameRejection rejection) =>
      rejection.isActionable ? rejection.guidance : null;
}
