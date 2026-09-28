// lib/features/looksmaxing/presentation/services/live_face_detector_service.dart

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// Structured telemetry result for a single camera frame from ML Kit.
class FaceTrackingResult {
  final bool isFaceDetected;
  final double headYaw; // Euler Y angle: > 0 = turning right, < 0 = turning left
  final double headPitch; // Euler X angle: looking up / down
  final double headRoll; // Euler Z angle: head tilt
  final Rect? boundingBox;
  final bool isCentered;
  final double normalizedYaw; // -1.0 (full left) to +1.0 (full right)

  const FaceTrackingResult({
    required this.isFaceDetected,
    this.headYaw = 0.0,
    this.headPitch = 0.0,
    this.headRoll = 0.0,
    this.boundingBox,
    this.isCentered = false,
    this.normalizedYaw = 0.0,
  });

  static const FaceTrackingResult empty = FaceTrackingResult(
    isFaceDetected: false,
  );
}

/// Service providing on-device real-time face tracking via Google ML Kit.
///
/// This is ML Kit Face Detection only — the 2D bounding box plus the head
/// Euler angles (X/Y/Z). There is no MediaPipe in the app: the 478-landmark
/// MediaPipe Tasks-Vision FaceLandmarker lives in the Python reconstruction
/// server under `server/`, and this service must not be described as if it had
/// that landmark topology available locally.
class LiveFaceDetectorService {
  LiveFaceDetectorService()
      : _detector = FaceDetector(
          options: FaceDetectorOptions(
            enableTracking: true,
            enableLandmarks: true,
            enableClassification: false,
            performanceMode: FaceDetectorMode.fast,
            minFaceSize: 0.15,
          ),
        );

  final FaceDetector _detector;
  bool _isProcessing = false;

  /// Processes a single [CameraImage] frame and returns the face tracking telemetry.
  /// Drops incoming frames if the previous frame is still processing to maintain UI fluidity.
  Future<FaceTrackingResult?> processImage(
    CameraImage image,
    CameraDescription camera,
  ) async {
    if (_isProcessing) return null;
    _isProcessing = true;

    try {
      final inputImage = _inputImageFromCameraImage(image, camera);
      if (inputImage == null) return null;

      final List<Face> faces = await _detector.processImage(inputImage);
      if (faces.isEmpty) {
        return FaceTrackingResult.empty;
      }

      // Pick the largest/most prominent face
      Face primaryFace = faces.first;
      if (faces.length > 1) {
        double maxArea = 0;
        for (final f in faces) {
          final area = f.boundingBox.width * f.boundingBox.height;
          if (area > maxArea) {
            maxArea = area;
            primaryFace = f;
          }
        }
      }

      final rawYaw = primaryFace.headEulerAngleY ?? 0.0;
      final pitch = primaryFace.headEulerAngleX ?? 0.0;
      final roll = primaryFace.headEulerAngleZ ?? 0.0;

      // In ML Kit, headEulerAngleY is relative to the camera sensor:
      // A face with a positive Euler Y angle is rotated to the right of the camera,
      // which corresponds to the person's left when looking into a front-facing camera.
      // Therefore, for front-facing camera, negate rawYaw so that:
      // positive = person turning to their right, negative = person turning to their left.
      final isFrontCamera = camera.lensDirection == CameraLensDirection.front;
      final yaw = isFrontCamera ? -rawYaw : rawYaw;

      // Normalize yaw between -30° and +30° into [-1.0, 1.0]
      final normalizedYaw = (yaw / 30.0).clamp(-1.0, 1.0);

      // Check if face is roughly centered in frame
      final isCentered = (pitch.abs() < 18.0) && (roll.abs() < 18.0);

      return FaceTrackingResult(
        isFaceDetected: true,
        headYaw: yaw,
        headPitch: pitch,
        headRoll: roll,
        boundingBox: primaryFace.boundingBox,
        isCentered: isCentered,
        normalizedYaw: normalizedYaw,
      );
    } catch (e) {
      debugPrint('[LiveFaceDetectorService] Frame processing error: $e');
      return null;
    } finally {
      _isProcessing = false;
    }
  }

  InputImage? _inputImageFromCameraImage(
    CameraImage image,
    CameraDescription camera,
  ) {
    // The app is portrait-locked (see `setPreferredOrientations` in main.dart),
    // so the sensor orientation is the whole rotation story here.
    final sensorOrientation = camera.sensorOrientation;
    InputImageRotation? rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    rotation ??= InputImageRotation.rotation0deg;

    // ML Kit cannot read the `camera` plugin's plane layout as-is. On Android it
    // describes its frames as `yuv420` (35) while `InputImage.fromBytes` expects
    // `nv21` (17) with `bytesPerRow == width`; handing it the raw value asked it
    // to reinterpret the buffer, which is the classic source of frames that are
    // "detected" one moment and garbage the next. The concatenated planes below
    // are exactly the NV21 layout ML Kit wants.
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final format = isAndroid
        ? InputImageFormat.nv21
        : (InputImageFormatValue.fromRawValue(image.format.raw) ??
            InputImageFormat.bgra8888);

    if (image.planes.length == 1) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: format,
          // A single-plane frame is already contiguous, so its own stride is
          // the correct one; the NV21-with-width rule applies to the
          // concatenated multi-plane path below.
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    final WriteBuffer allBytes = WriteBuffer();
    for (final Plane plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: isAndroid ? image.width : image.planes[0].bytesPerRow,
      ),
    );
  }

  void dispose() {
    _detector.close();
  }
}
