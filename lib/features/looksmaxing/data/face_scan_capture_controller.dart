// lib/features/looksmaxing/data/face_scan_capture_controller.dart

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../../../services/vision/face_mesh_pipeline.dart';
import '../domain/models/face_capture_frame.dart';
import '../domain/models/face_landmark_topology.dart';
import '../domain/models/face_reconstruction.dart';
import '../domain/models/face_scan_result.dart';
import 'face_mesh_reconstructor.dart';
import 'face_scan_capture_session.dart';

/// Drives the multi-view capture: turns camera frames into observations, keeps
/// the ones worth keeping, and fuses what it kept into one face.
///
/// The division of labour matters. [FaceScanCaptureSession] owns the admission
/// rules and knows nothing about cameras; [FaceMeshPipeline] owns the model and
/// knows nothing about scans; this class is the plumbing between them, and is the
/// only one of the three that can fail because a device is busy, rotated or out
/// of memory.
///
/// It never fabricates a frame. If the mesh model is unavailable, [create]
/// returns null and the caller keeps using the single-frame analyser. If too few
/// usable frames were captured, [finish] returns a [FaceScanResult] with a named
/// reason and no geometry — never a mesh built from fewer views than a
/// reconstruction needs.
class FaceScanCaptureController {
  FaceScanCaptureController._(this._pipeline);

  final FaceMeshPipeline _pipeline;
  FaceScanCaptureSession _session = FaceScanCaptureSession();

  bool _isCollecting = false;
  bool _isBusy = false;
  int _nextFrameId = 0;
  int _lastSubmitTimestampMs = -1;
  int _imageWidth = 0;
  int _imageHeight = 0;
  List<int> _topology = const [];
  FaceFrameRejection? _lastRejection;

  /// Frames are heavy to process, so the controller takes them at a bounded rate
  /// and drops the ones in between. The guided flow holds each pose for over
  /// half a second, so this is still several chances per pose.
  static const int minimumSubmitIntervalMs = 110;

  /// Builds a controller, or returns null when this device cannot run the mesh.
  ///
  /// Null is a supported outcome: the app then scans with the single-frame
  /// landmark analyser, exactly as it did before the mesh existed.
  static Future<FaceScanCaptureController?> create() async {
    final pipeline = await FaceMeshPipeline.create();
    if (pipeline == null) return null;
    return FaceScanCaptureController._(pipeline);
  }

  /// Whether frames are currently being accepted.
  bool get isCollecting => _isCollecting;

  /// Whether a frame is being processed right now.
  bool get isBusy => _isBusy;

  int get framesKept => _session.frameCount;

  int get binsCovered => _session.binsCovered;

  /// Distinct poses a capture aims to cover, for progress reporting.
  int get targetBins => FaceScanCaptureSession.targetBins;

  double get progress => _session.progress;

  bool get hasEnoughFrames => _session.hasEnoughFrames;

  /// The frame the measurements treat as the frontal capture, when one was
  /// kept. Its interocular distance in pixels is what an absolute scale is
  /// measured against, so a scan that never held the centre pose has no scale
  /// reference even if it has plenty of side views.
  FaceCaptureFrame? get frontalFrame => _session.frontalFrame;

  /// Pixel dimensions of the frames that were offered, as the landmarks were
  /// measured in them. A pixel count cannot be converted to millimetres without
  /// knowing the grid it was counted on.
  int get imageWidth => _imageWidth;
  int get imageHeight => _imageHeight;

  /// Guidance for the most recent rejection the user can act on, or null.
  String? get guidance {
    final rejection = _lastRejection;
    if (rejection == null) return null;
    return FaceScanCaptureSession.guidanceFor(rejection);
  }

  /// The most recent decision, for the scan screen's diagnostics.
  FaceFrameRejection? get lastRejection => _lastRejection;

  /// Begins a capture. Frames offered before this are ignored.
  void begin() {
    _session = FaceScanCaptureSession();
    _nextFrameId = 0;
    _lastSubmitTimestampMs = -1;
    _lastRejection = null;
    _isCollecting = true;
    // A fresh capture must re-acquire the face: the previous scan's tracked ROI
    // belongs to a pose the user has already left.
    unawaited(_pipeline.resetTracking());
  }

  /// Stops accepting frames without throwing away what was captured.
  void stop() => _isCollecting = false;

  /// Offers one camera frame. Returns the decision about it, or null when the
  /// frame was not considered at all (not collecting, still busy, throttled, or
  /// no face in it).
  ///
  /// The camera plugin's image planes are only valid for the duration of the
  /// frame callback, and the pipeline copies what it needs before its first
  /// await, so callers may await this directly.
  Future<FaceFrameRejection?> submit(
    CameraImage image,
    CameraDescription camera, {
    int? timestampMs,
  }) async {
    if (!_isCollecting || _isBusy) return null;

    final now = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    if (_lastSubmitTimestampMs >= 0 &&
        now - _lastSubmitTimestampMs < minimumSubmitIntervalMs) {
      return null;
    }

    _isBusy = true;
    _lastSubmitTimestampMs = now;
    try {
      final observation = await _pipeline.processCameraImage(image, camera);
      if (observation == null || !_isCollecting) return null;

      final frame = _frameFrom(observation, now);
      if (frame == null) return null;

      final decision = _session.consider(frame);
      _lastRejection = decision;
      return decision;
    } catch (error) {
      debugPrint('[FaceScanCaptureController] Frame failed: $error');
      return null;
    } finally {
      _isBusy = false;
    }
  }

  /// Fuses the captured frames and reports what the capture supported.
  ///
  /// Returns a result with a named reason and no geometry when the capture
  /// cannot support a reconstruction — too few frames, an alignment that never
  /// converged, or frames that turned out not to be the same face.
  FaceScanResult finish({
    FaceScale scale = FaceScale.scaleFree,
    DateTime? createdAt,
  }) {
    _isCollecting = false;
    final frames = _session.frames;
    final binsCovered = _session.binsCovered;
    final yawSpanDeg = _session.yawSpanDeg;

    if (frames.length < FaceScanCaptureSession.minimumFramesRequired) {
      return FaceScanResult.unavailable(
        reason:
            'The scan kept only ${frames.length} usable '
            '${frames.length == 1 ? 'frame' : 'frames'}; a reconstruction needs '
            'at least ${FaceScanCaptureSession.minimumFramesRequired}. Hold the '
            'phone steady in even light and let each pose settle.',
        framesKept: frames.length,
        binsCovered: binsCovered,
        yawSpanDeg: yawSpanDeg,
      );
    }

    if (_topology.isEmpty) {
      return FaceScanResult.unavailable(
        reason:
            'The mesh model did not report a topology for these frames, so '
            'there is no surface to build.',
        framesKept: frames.length,
        binsCovered: binsCovered,
        yawSpanDeg: yawSpanDeg,
      );
    }

    final reconstruction = FaceMeshReconstructor.reconstruct(
      frames: frames,
      triangleIndices: _topology,
      scale: scale,
      createdAt: createdAt,
    );

    if (reconstruction == null) {
      return FaceScanResult.unavailable(
        reason:
            'The frames could not be aligned to one face. That usually means '
            'something moved during the scan — the phone, the user, or the '
            'lighting. Try again with the phone held still.',
        framesKept: frames.length,
        binsCovered: binsCovered,
        yawSpanDeg: yawSpanDeg,
      );
    }

    // The pose gate. It is checked on the frames the fusion actually *used*,
    // not the ones admission kept: a capture can hold five poses and still
    // reconstruct from one, which is exactly what a scan whose turned frames all
    // failed alignment looks like. Reading the offered bins instead would have
    // shown a healthy capture beside a flat surface.
    final usedBins = reconstruction.meta.binsCovered;
    if (usedBins < FaceScanCaptureSession.requiredBins) {
      return FaceScanResult.unavailable(
        reason:
            'Only ${usedBins == 1 ? 'one pose' : '$usedBins poses'} of the '
            'capture could be fused (the scan offered $binsCovered, spanning '
            '${yawSpanDeg.toStringAsFixed(0)}°, but the rest did not line up '
            'with the rest). Depth comes from turning: hold each pose until it '
            'is confirmed, then turn a little further before holding again.',
        framesKept: frames.length,
        binsCovered: binsCovered,
        yawSpanDeg: yawSpanDeg,
      );
    }

    return FaceScanResult.fromReconstruction(
      reconstruction,
      framesKept: frames.length,
      binsCovered: binsCovered,
      yawSpanDeg: yawSpanDeg,
    );
  }

  /// The model's own landmark positions in [photo]'s coordinate frame, for
  /// texturing the reconstruction with that photograph.
  ///
  /// Null when the photo cannot be decoded or holds no face, which the caller
  /// treats as "no texture" rather than as a failure: the surface is then drawn
  /// as geometry in one colour, never painted with a guessed picture.
  Future<List<MeshLandmark>?> textureCoordinates(File photo) =>
      _pipeline.landmarksInImage(photo);

  Future<void> dispose() async {
    _isCollecting = false;
    await _pipeline.close();
  }

  /// Converts one observation into a capture frame, or null when the model did
  /// not return the landmark set this pipeline is written for.
  FaceCaptureFrame? _frameFrom(FaceMeshObservation observation, int now) {
    if (observation.triangleIndices.isNotEmpty) {
      _topology = observation.triangleIndices;
    }

    final count = observation.landmarks.length;
    if (count < FaceLandmarkTopology.landmarkCount) return null;

    _imageWidth = observation.imageWidth;
    _imageHeight = observation.imageHeight;

    final coordinates = Float64List(count * 3);
    for (int i = 0; i < count; i++) {
      final landmark = observation.landmarks[i];
      coordinates[i * 3] = landmark.x;
      coordinates[(i * 3) + 1] = landmark.y;
      coordinates[(i * 3) + 2] = landmark.z;
    }

    final interocularPx = observation.interocularPx;
    final frameArea =
        observation.imageWidth.toDouble() * observation.imageHeight.toDouble();
    final boxArea = observation.faceWidthPx * observation.faceHeightPx;

    return buildFrame(
      frameId: _nextFrameId++,
      timestampMs: now,
      coordinates: coordinates,
      count: count,
      yawDeg: observation.yawDegrees,
      pitchDeg: observation.pitchDegrees,
      rollDeg: observation.rollDegrees,
      detectionScore: observation.detectionScore,
      imageWidth: observation.imageWidth,
      imageHeight: observation.imageHeight,
      poseMatrix: observation.poseTransformMatrix,
      poseFovDegrees: observation.poseFovDegrees,
      quality: FaceFrameQuality(
        sharpness: observation.sharpness,
        meanLuminance: observation.meanLuminance,
        clippedFraction: observation.clippedFraction,
        interocularPx: interocularPx,
        faceAreaFraction: frameArea > 0 ? (boxArea / frameArea) : 0.0,
        relativeDepthSpread: observation.relativeDepthSpread,
      ),
    );
  }

  /// Assembles one capture frame from an observation's raw values.
  ///
  /// Pure, and separate from the state the controller keeps, so the units can be
  /// tested against what the model actually returns: [coordinates] are the
  /// plugin's own — x and y normalised to the image, z sharing x's scale — while
  /// [FaceFrameQuality.interocularPx] is measured on the image's pixel grid. The
  /// two are different lengths of the same face, and the reconstruction needs the
  /// first one (see [_interocularInCoordinates]).
  static FaceCaptureFrame buildFrame({
    required int frameId,
    required int timestampMs,
    required Float64List coordinates,
    required int count,
    required double yawDeg,
    required double pitchDeg,
    required double rollDeg,
    required double detectionScore,
    required FaceFrameQuality quality,
    int imageWidth = 0,
    int imageHeight = 0,
    List<double>? poseMatrix,
    double poseFovDegrees = 63.0,
  }) {
    // A pose past the capturable range has no bin. It is filed under the far
    // bin of the side it leans towards so the session can name the rejection —
    // `FaceScanPoseBin.binFor` is what the session consults, and it returns null
    // for exactly this frame.
    final binIndex = FaceScanPoseBin.binFor(yawDeg) ??
        (yawDeg < 0 ? FaceScanPoseBin.farB : FaceScanPoseBin.farA);

    return FaceCaptureFrame(
      frameId: frameId,
      timestampMs: timestampMs,
      binIndex: binIndex,
      yawDeg: yawDeg,
      pitchDeg: pitchDeg,
      rollDeg: rollDeg,
      detectionScore: detectionScore,
      landmarks: FaceLandmarkSet(
        coordinates: coordinates,
        count: count,
        scaleReference: _interocularInCoordinates(coordinates, count),
      ),
      quality: quality,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      poseMatrix: poseMatrix,
      poseFovDegrees: poseFovDegrees,
    );
  }

  /// The frame's interocular distance measured in [coordinates]' own units.
  ///
  /// This is the length the scale-free normalisation divides by, and the
  /// reconstruction's unit is defined as it being 1.0. It is deliberately not
  /// [FaceFrameQuality.interocularPx]: that figure belongs to the image's pixel
  /// grid, and dividing normalised coordinates by a pixel count shrinks every
  /// real scan's geometry by the ratio between the two — hundreds — which leaves
  /// the millimetre path claiming distances a thousand times too small. A frame
  /// whose iris points are missing returns 0 and is refused for having no scale
  /// reference, which is the honest outcome for a frame that cannot be compared
  /// with another.
  ///
  /// All three axes are used. The pupils' distance in the image plane shrinks as
  /// the head turns — by a factor of a fifth at 35° — and a frame normalised by
  /// its own *projected* pupil distance is then inflated relative to every other
  /// frame, so the very side views a reconstruction needs get discarded for
  /// disagreeing with the frontal one. The model reports z in the same units as
  /// x, so the three-dimensional distance is the face's own length: it is the
  /// same in every frame of one capture, whatever the pose. The absolute-scale
  /// estimate still measures its pixels in the frontal frame, where the projected
  /// distance and this one differ by only the few percent of the pupils' depth
  /// difference — well inside the spread that estimate reports.
  static double _interocularInCoordinates(Float64List coordinates, int count) {
    const a = FaceLandmarkTopology.leftIrisCentre;
    const b = FaceLandmarkTopology.rightIrisCentre;
    if (count <= b) return 0.0;

    final dx = coordinates[(b * 3)] - coordinates[(a * 3)];
    final dy = coordinates[(b * 3) + 1] - coordinates[(a * 3) + 1];
    final dz = coordinates[(b * 3) + 2] - coordinates[(a * 3) + 2];
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
  }
}
