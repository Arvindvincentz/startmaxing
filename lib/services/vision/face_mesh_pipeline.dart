// lib/services/vision/face_mesh_pipeline.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:mediapipe_face_mesh/mediapipe_face_mesh.dart';

/// One landmark from the MediaPipe Face Landmarker mesh.
///
/// The units are the ones MediaPipe documents and no others:
///
/// * [x] and [y] are normalised to 0..1 across the frame the model was given.
/// * [z] is **relative depth in canonical MediaPipe units** — the same scale as
///   x, not millimetres and not a distance to the camera. It orders points
///   front-to-back and nothing more. Every length the app reports is therefore
///   normalised against a landmark distance inside the same frame (see
///   `FaceLandmarkTopology`), which is what makes the results scale-free.
///
/// Reading [z] as a physical depth is the specific mistake this class exists to
/// prevent: nothing outside this file is allowed to treat it as one.
class MeshLandmark {
  final double x;
  final double y;
  final double z;

  const MeshLandmark(this.x, this.y, this.z);

  @override
  String toString() => '(${x.toStringAsFixed(4)}, ${y.toStringAsFixed(4)}, '
      '${z.toStringAsFixed(4)})';
}

/// Everything one frame of the mesh pipeline produced, in plain Dart.
///
/// Deliberately free of plugin types so the capture controller, the
/// reconstruction and their tests never touch FFI or a platform channel.
class FaceMeshObservation {
  /// All landmarks the model returned, in index order (478 with the V2 model).
  final List<MeshLandmark> landmarks;

  /// Flat triangle index list (a, b, c, a, b, c, ...) describing the mesh
  /// topology. Empty when the model did not report one.
  final List<int> triangleIndices;

  /// Estimated head pose for this frame, in degrees.
  ///
  /// [yawDegrees] is already oriented to the user's own left and right (see
  /// [_orientYaw]); positive means the user turned to their right.
  final double yawDegrees;
  final double pitchDegrees;
  final double rollDegrees;

  /// Whether the ten iris points (indices 468..477) are present. The pupil
  /// centres are the app's interocular reference, so measurements that need it
  /// are withheld rather than approximated when this is false.
  final bool hasIris;

  /// Frame size the landmarks are normalised against.
  final int imageWidth;
  final int imageHeight;

  /// Face box in pixels of the frame that was processed.
  final double faceLeft;
  final double faceTop;
  final double faceRight;
  final double faceBottom;

  /// Detector score for this frame, 0..1.
  final double detectionScore;

  /// Median absolute deviation of the model's z channel across the mesh, in
  /// normalised units. Reported so a scan can state how much relative relief the
  /// model saw; it is a shape statistic, never a distance.
  final double relativeDepthSpread;

  /// Sharpness of the central capture region, as the variance of the Laplacian
  /// on the camera's own luma plane. Higher is sharper; blur and fast motion
  /// both push it down.
  final double sharpness;

  /// Mean luminance of that region, 0..255.
  final double meanLuminance;  /// Fraction of its pixels clipped at either end of the range, 0..1.
  final double clippedFraction;

  /// Row-major 4x4 similarity transform from the model's canonical face space
  /// into camera space, as the plugin's geometry module estimated it for this
  /// frame, or null when that estimate was unavailable.
  ///
  /// This is the ingredient a genuinely multi-view reconstruction needs and the
  /// app used to throw away: `estimateGeometry()` was called only for its
  /// [yawDegrees] and the matrix beside it was discarded. The rotation part of
  /// this matrix tells the reconstruction how the camera was oriented relative
  /// to the face in *this* frame — up to the per-frame pose the fusion would
  /// otherwise have to infer from the landmarks alone. Used as a cross-check and
  /// an override in `FaceMultiViewTriangulator`; never as a scale for
  /// millimetres, which still requires a depth camera.
  final List<double>? poseTransformMatrix;

  /// Virtual vertical field of view, in degrees, the geometry module was given
  /// for this frame. Recorded so a reader can tell what the pose estimate
  /// assumed; the relative rotations the triangulation uses are unaffected by
  /// it, only the relief amplitude is.
  final double poseFovDegrees;

  const FaceMeshObservation({
    required this.landmarks,
    required this.triangleIndices,
    required this.yawDegrees,
    required this.pitchDegrees,
    required this.rollDegrees,
    required this.hasIris,
    required this.imageWidth,
    required this.imageHeight,
    required this.faceLeft,
    required this.faceTop,
    required this.faceRight,
    required this.faceBottom,
    required this.detectionScore,
    required this.relativeDepthSpread,
    required this.sharpness,
    required this.meanLuminance,
    required this.clippedFraction,
    this.poseTransformMatrix,
    this.poseFovDegrees = defaultPoseFovDegrees,
  });

  /// Vertical field of view the plugin's geometry model assumes when the app
  /// does not know the camera's own. MediaPipe's documented reference value.
  static const double defaultPoseFovDegrees = 63.0;

  double get faceWidthPx => faceRight - faceLeft;

  double get faceHeightPx => faceBottom - faceTop;

  /// Interocular distance in pixels of this frame, or null when the iris points
  /// are missing. Rejects frames where the face is too far away to measure, and
  /// doubles as the reconstruction's per-frame scale reference.
  double? get interocularPx {
    if (!hasIris || landmarks.length < 474) return null;
    final left = landmarks[468];
    final right = landmarks[473];
    final dx = (right.x - left.x) * imageWidth;
    final dy = (right.y - left.y) * imageHeight;
    return math.sqrt((dx * dx) + (dy * dy));
  }
}

/// Thin owner of the MediaPipe Face Landmarker pipeline.
///
/// This is the only file in the app that imports `mediapipe_face_mesh`. Keeping
/// the dependency behind one adapter means it can be replaced — or compiled out
/// for a build that cannot ship prebuilt native binaries — without touching the
/// capture flow, the reconstruction or the measurements.
///
/// The models and the TensorFlow Lite runtime ship inside the plugin, so a scan
/// downloads nothing at runtime and neither a frame nor a landmark leaves the
/// device.
class FaceMeshPipeline {
  FaceMeshPipeline._(this._isolate);

  final FaceMeshIsolatePipeline _isolate;

  /// Whether this platform can run the pipeline at all.
  ///
  /// The plugin ships native binaries for Android, iOS and Windows only. On any
  /// other platform — and on an Android device whose ABI has no bundled binary —
  /// creation fails below and the caller keeps using the ML Kit landmark path.
  static bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isWindows);

  /// Builds the pipeline, or returns null when the device cannot run it.
  ///
  /// Null instead of an exception because an unavailable mesh model is a
  /// supported outcome, not an error: the app then scans with the landmark
  /// analyser it used before, and nothing is faked in its place.
  static Future<FaceMeshPipeline?> create() async {
    if (!isSupportedPlatform) {
      debugPrint('[FaceMeshPipeline] Unsupported platform; mesh disabled.');
      return null;
    }
    try {
      final isolate = await FaceMeshIsolatePipeline.spawn(
        _createPipeline,
        FaceMeshModel.v2,
        debugName: 'FaceMeshPipeline',
      );
      return FaceMeshPipeline._(isolate);
    } catch (e) {
      // A missing native binary for this ABI, a failed model load, or a device
      // that cannot allocate the runtime all land here. None of them should stop
      // a scan from running.
      debugPrint('[FaceMeshPipeline] Initialisation failed: $e');
      return null;
    }
  }

  /// Top-level so it can run inside the spawned isolate.
  static Future<FaceMeshInferencePipeline> _createPipeline(
    FaceMeshModel model,
  ) async {
    final detector = await FaceDetectorProcessor.create();
    final mesh = await FaceMeshProcessor.create(model: model);
    return FaceMeshInferencePipeline(
      detector: detector,
      mesh: mesh,
      // Raw per-frame landmarks: smoothing is a UI nicety, and the
      // reconstruction needs the unmodified measurement for each frame so its
      // own alignment residuals mean something.
      landmarkSmoothing: null,
    );
  }

  bool get isBusy => _isolate.isBusy;

  /// Runs the model on a still image and returns its landmarks **in that
  /// image's own coordinate frame**.
  ///
  /// One purpose only: texturing a reconstruction with the frontal photograph.
  /// The geometry comes from the captured frames — the photo contributes only
  /// its colours — and this is the mapping that puts them on the surface. It is
  /// measured on that photo rather than inferred from the camera stream, whose
  /// framing can be a different crop of the same scene at a different
  /// resolution, which would smear the texture across the face.
  ///
  /// x and y come back normalised to the photo, which is exactly what the viewer
  /// needs as texture coordinates. Null when the file cannot be decoded or holds
  /// no face — a scan without a texture is a supported outcome, shown as the
  /// plain mesh rather than as a wrong picture of a face.
  Future<List<MeshLandmark>?> landmarksInImage(
    File file, {
    int maxDimension = 1280,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      final bytes = await file.readAsBytes();
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);

      // A phone photo is many megapixels — tens of megabytes decoded — and a
      // texture wants far fewer to look right, so it is decoded at a bounded
      // size. Both axes are scaled together, so the normalised coordinates keep
      // describing the same picture.
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = longest > maxDimension ? maxDimension / longest : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );

      final frame = await codec.getNextFrame();
      final image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = image.width;
      final height = image.height;
      image.dispose();

      if (data == null) return null;
      final pixels = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );

      final result = await _isolate.process(
        FaceMeshImage(
          pixels: pixels,
          width: width,
          height: height,
          pixelFormat: FaceMeshPixelFormat.rgba,
        ),
      );
      final mesh = result.meshResult;
      if (mesh == null || mesh.landmarks.isEmpty) return null;

      return [
        for (final landmark in mesh.landmarks)
          MeshLandmark(landmark.x, landmark.y, landmark.z),
      ];
    } catch (e) {
      debugPrint('[FaceMeshPipeline] Still image processing failed: $e');
      return null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// Runs the detector and the mesh on one camera frame.
  ///
  /// Returns null when the frame produced no face, when the pipeline is busy
  /// with an earlier frame, or when the native call failed. Callers treat null
  /// as "this frame told us nothing", never as "no face detected".
  Future<FaceMeshObservation?> processCameraImage(
    CameraImage image,
    CameraDescription camera,
  ) async {
    if (_isolate.isBusy || _isolate.isClosed) return null;

    final frame = _frameFromCameraImage(image);
    if (frame == null) return null;

    // Sampled before any await. The camera plugin only guarantees the plane
    // buffers for the duration of this callback, so reading them after the
    // inference returns would be reading memory it may already have reused.
    final luma = _LumaSamples.capture(image);

    final rotation = _rotationDegrees(camera);
    final front = camera.lensDirection == CameraLensDirection.front;

    try {
      final result = await _isolate.process(
        frame,
        rotationDegrees: rotation,
        // Left unmirrored on purpose: landmark x then maps onto the same pixel
        // grid as the frame we were handed, which is what the face box and any
        // later depth lookup need. The one place the mirror matters — which way
        // the user turned — is handled once, in [_orientYaw].
        mirrorHorizontal: false,
      );
      final mesh = result.meshResult;
      if (mesh == null || mesh.landmarks.isEmpty) return null;

      final geometry = mesh.estimateGeometry();
      final yaw = _orientYaw(geometry.headPose.yawDegrees, front: front);
      final box = mesh.boundingRect();

      final landmarks = <MeshLandmark>[
        for (final landmark in mesh.landmarks)
          MeshLandmark(landmark.x, landmark.y, landmark.z),
      ];

      final triangleIndices = <int>[];
      for (final triangle in mesh.triangles) {
        final indices = triangle.indices;
        if (indices.length >= 3) {
          triangleIndices
            ..add(indices[0])
            ..add(indices[1])
            ..add(indices[2]);
        }
      }

      final stats = luma?.statsForCenterRegion();

      return FaceMeshObservation(
        landmarks: landmarks,
        triangleIndices: triangleIndices,
        yawDegrees: yaw,
        pitchDegrees: geometry.headPose.pitchDegrees,
        rollDegrees: geometry.headPose.rollDegrees,
        hasIris: mesh.hasIris && landmarks.length > 473,
        imageWidth: mesh.imageWidth,
        imageHeight: mesh.imageHeight,
        faceLeft: box.left,
        faceTop: box.top,
        faceRight: box.right,
        faceBottom: box.bottom,
        detectionScore: mesh.score,
        poseTransformMatrix: geometry.poseTransformMatrix.length >= 16
            ? geometry.poseTransformMatrix
            : null,
        poseFovDegrees: FaceMeshObservation.defaultPoseFovDegrees,
        relativeDepthSpread: _relativeDepthSpread(landmarks),
        sharpness: stats?.sharpness ?? 0.0,
        meanLuminance: stats?.meanLuminance ?? 0.0,
        clippedFraction: stats?.clippedFraction ?? 0.0,
      );
    } catch (e) {
      debugPrint('[FaceMeshPipeline] Frame processing failed: $e');
      return null;
    }
  }

  /// Drops the tracked face so the next frame re-acquires from the detector.
  ///
  /// Called when the camera changes: the tracked ROI belongs to the previous
  /// sensor and frame geometry.
  Future<void> resetTracking() async {
    if (_isolate.isClosed) return;
    try {
      await _isolate.resetTracking();
    } catch (e) {
      debugPrint('[FaceMeshPipeline] resetTracking failed: $e');
    }
  }

  Future<void> close() async {
    try {
      await _isolate.close();
    } catch (e) {
      debugPrint('[FaceMeshPipeline] close failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Frame and orientation plumbing
  // ---------------------------------------------------------------------------

  /// Converts a camera frame into the layout the plugin expects.
  ///
  /// The camera is configured with `ImageFormatGroup.nv21` on Android and
  /// `bgra8888` on iOS, which are exactly the two layouts the plugin accepts.
  /// Mirrors the plane handling in `LiveFaceDetectorService`, including the
  /// Android detail that a three-plane YUV420 buffer is not NV21 and must be
  /// declared as such rather than reinterpreted.
  FaceMeshFrame? _frameFromCameraImage(CameraImage image) {
    if (image.planes.isEmpty) return null;
    final width = image.width;
    final height = image.height;

    if (image.planes.length == 1) {
      final plane = image.planes.first;
      final isAndroid =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      if (isAndroid) {
        // NV21 from the plugin: one contiguous buffer.
        return FaceMeshNv21Image.tryFromSinglePlane(
          bytes: plane.bytes,
          width: width,
          height: height,
          bytesPerRow: plane.bytesPerRow,
        );
      }
      return FaceMeshImage(
        pixels: plane.bytes,
        width: width,
        height: height,
        pixelFormat: FaceMeshPixelFormat.bgra,
        bytesPerRow: plane.bytesPerRow,
      );
    }

    if (image.planes.length >= 3) {
      final y = image.planes[0];
      final u = image.planes[1];
      final v = image.planes[2];
      return FaceMeshNv21Image.tryFromYuv420Planes(
        width: width,
        height: height,
        yPlane: FaceMeshImagePlane(
          bytes: y.bytes,
          bytesPerRow: y.bytesPerRow,
          bytesPerPixel: y.bytesPerPixel,
        ),
        uPlane: FaceMeshImagePlane(
          bytes: u.bytes,
          bytesPerRow: u.bytesPerRow,
          bytesPerPixel: u.bytesPerPixel,
        ),
        vPlane: FaceMeshImagePlane(
          bytes: v.bytes,
          bytesPerRow: v.bytesPerRow,
          bytesPerPixel: v.bytesPerPixel,
        ),
      );
    }

    return null;
  }

  /// Turns the model's yaw into the user's own left and right.
  ///
  /// MediaPipe reports rotation about the sensor's vertical axis: a positive
  /// angle means the face is rotated toward the camera's right, which is the
  /// user's left when they look into a front-facing camera. The ML Kit path
  /// already negates for the same reason, and both libraries describe the same
  /// right-handed rotation, so the same negation applies here.
  ///
  /// The reconstruction does **not** depend on this sign: frames are binned by
  /// |yaw|, so a wrong sign would swap two on-screen prompts, not corrupt the
  /// geometry. Confirming it on a device is a one-minute check listed in
  /// `documentation/features/face_3d_scan.md`.
  static double _orientYaw(double rawYaw, {required bool front}) =>
      front ? -rawYaw : rawYaw;

  static int _rotationDegrees(CameraDescription camera) {
    final sensor = camera.sensorOrientation % 360;
    if (sensor == 0 || sensor == 90 || sensor == 180 || sensor == 270) {
      return sensor;
    }
    return 0;
  }

  /// Median absolute deviation of the z channel across the mesh.
  ///
  /// A cheap, honest read on how much relief the model reported for this frame.
  /// A shape statistic in normalised units — the scan screen shows it as
  /// "relative relief" and never as a depth.
  static double _relativeDepthSpread(List<MeshLandmark> landmarks) {
    if (landmarks.length < 8) return 0.0;
    final zs = <double>[for (final l in landmarks) l.z]..sort();
    final median = zs[zs.length ~/ 2];
    final deviations = <double>[for (final z in zs) (z - median).abs()]..sort();
    return deviations[deviations.length ~/ 2];
  }
}

/// Luma statistics of the frame region the on-screen guide asks the user to
/// fill, sampled once per candidate frame.
///
/// Built from the camera's own planes rather than a decode of a saved photo: a
/// scan rejects frames while they stream in, and decoding a 12 MP JPEG for each
/// candidate would cost far more than the mesh inference itself.
///
/// The region is the **centre half of the sensor frame** rather than the face
/// box, because the box comes back in the upright-rotated coordinate system
/// while these planes are in the sensor's own layout, and mapping between the
/// two would need an assumption about the rotation direction. The guide already
/// asks the user to centre their face, so the centre region is the face, and a
/// wrong guess here would only make a quality gate coarser — never a
/// measurement wrong.
class _LumaSamples {
  /// Samples per axis of the sampling grid.
  static const int gridSize = 64;

  /// Fraction of the frame width and height the sampled region covers.
  static const double regionFraction = 0.5;

  final Float32List luma;
  final int gridWidth;
  final int gridHeight;

  const _LumaSamples({
    required this.luma,
    required this.gridWidth,
    required this.gridHeight,
  });

  static _LumaSamples? capture(CameraImage image) {
    if (image.planes.isEmpty) return null;
    final plane = image.planes.first;
    final width = image.width;
    final height = image.height;
    if (width < 16 || height < 16) return null;

    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final isYPlane = isAndroid || image.planes.length >= 3;
    final bytesPerPixel = plane.bytesPerPixel ?? (isYPlane ? 1 : 4);
    final bytesPerRow = plane.bytesPerRow;

    final grid = Float32List(gridSize * gridSize);
    for (int gy = 0; gy < gridSize; gy++) {
      final y = ((gy + 0.5) * height / gridSize).floor().clamp(0, height - 1);
      for (int gx = 0; gx < gridSize; gx++) {
        final x = ((gx + 0.5) * width / gridSize).floor().clamp(0, width - 1);
        final offset = (y * bytesPerRow) + (x * bytesPerPixel);
        if (offset < 0) return null;
        if (isYPlane) {
          if (offset >= plane.bytes.length) return null;
          grid[(gy * gridSize) + gx] = plane.bytes[offset].toDouble();
        } else {
          if (offset + 2 >= plane.bytes.length) return null;
          // BGRA: blue, green, red, alpha.
          final b = plane.bytes[offset];
          final g = plane.bytes[offset + 1];
          final r = plane.bytes[offset + 2];
          grid[(gy * gridSize) + gx] =
              (0.114 * b) + (0.587 * g) + (0.299 * r);
        }
      }
    }

    return _LumaSamples(
      luma: grid,
      gridWidth: gridSize,
      gridHeight: gridSize,
    );
  }

  /// Sharpness (variance of the Laplacian), mean luminance and clipped fraction
  /// over the centre region.
  _FrameStats? statsForCenterRegion() {
    final halfWidth = (gridWidth * regionFraction / 2).floor();
    final halfHeight = (gridHeight * regionFraction / 2).floor();
    final x0 = math.max(1, (gridWidth ~/ 2) - halfWidth);
    final x1 = math.min(gridWidth - 2, (gridWidth ~/ 2) + halfWidth);
    final y0 = math.max(1, (gridHeight ~/ 2) - halfHeight);
    final y1 = math.min(gridHeight - 2, (gridHeight ~/ 2) + halfHeight);
    if (x1 - x0 < 4 || y1 - y0 < 4) return null;

    double sum = 0.0;
    double laplacianAbsSum = 0.0;
    int sampled = 0;
    int clipped = 0;

    for (int y = y0; y <= y1; y++) {
      for (int x = x0; x <= x1; x++) {
        final centre = luma[(y * gridWidth) + x];
        sum += centre;
        if (centre <= 3 || centre >= 252) clipped++;
        sampled++;

        final up = luma[((y - 1) * gridWidth) + x];
        final down = luma[((y + 1) * gridWidth) + x];
        final left = luma[(y * gridWidth) + (x - 1)];
        final right = luma[(y * gridWidth) + (x + 1)];
        final laplacian = (4 * centre) - up - down - left - right;
        laplacianAbsSum += laplacian * laplacian;
      }
    }

    if (sampled < 16) return null;
    return _FrameStats(
      sharpness: laplacianAbsSum / sampled,
      meanLuminance: sum / sampled,
      clippedFraction: clipped / sampled,
    );
  }
}

class _FrameStats {
  final double sharpness;
  final double meanLuminance;
  final double clippedFraction;

  const _FrameStats({
    required this.sharpness,
    required this.meanLuminance,
    required this.clippedFraction,
  });
}
