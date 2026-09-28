// lib/services/ai/on_device/facial_landmark_analyzer.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../lookmaxxing_ai.dart';

/// One measured quantity, carrying everything needed to audit it.
///
/// The `source`/`inputs` pair is the point of this class: a number the user
/// cannot trace back to specific landmarks should not reach the screen, and the
/// review screen renders exactly this record in its "Measured From" panel.
class FacialMeasurement {
  /// Payload key, snake_case to match the remote server's measurement keys.
  final String key;

  /// Human label.
  final String label;

  /// The measured value — a number, or an already-formatted ratio string.
  final Object value;

  /// Units, stating the reference frame when the value is scale-free.
  final String unit;

  /// How the value was obtained, in the code's own terms.
  final String source;

  /// The inputs it was computed from, in readable coordinates.
  final List<String> inputs;

  /// How much to trust this measurement. Deliberately in the 0.60-0.80 band:
  /// ML Kit's landmark positions come from a single 2D frame with no scale
  /// reference, and nothing here has been calibrated against labelled captures.
  /// Claiming higher would be the old bug in a new costume.
  final double confidence;

  const FacialMeasurement({
    required this.key,
    required this.label,
    required this.value,
    required this.unit,
    required this.source,
    required this.inputs,
    required this.confidence,
  });

  Map<String, dynamic> toJson() => {
        'value': value,
        'unit': unit,
        'confidence': confidence,
        'source': source,
        'label': label,
        'inputs': inputs,
      };
}

/// Landmark coordinates and detector metadata for a single frame.
///
/// Deliberately a plain value type with no Flutter plugin types in it: this is
/// what [FacialLandmarkAnalyzer.measure] consumes, which is what makes the
/// geometry testable without a device. The previous engine could be tested only
/// because it never called a real detector at all — a canvas-drawn blob passed
/// as a face and scored above 8, which was the bug.
///
/// All coordinates are in one consistent space, the analysed frame's pixels.
class FaceLandmarkSet {
  final Rect faceBox;
  final Offset leftEye;
  final Offset rightEye;
  final Offset noseBase;
  final Offset leftCheek;
  final Offset rightCheek;

  final Offset? leftMouth;
  final Offset? rightMouth;
  final Offset? leftEar;
  final Offset? rightEar;

  /// Face-oval contour bounds when the detector supplied contours. The lowest
  /// point is the chin and the highest the hairline boundary, which is what
  /// makes a vertical thirds measurement possible.
  final Rect? faceContourBounds;

  /// Mean y of the eyebrow contours, when available. Without them the eye line
  /// stands in as the brow boundary and the measurement says so.
  final double? leftEyebrowBottomY;
  final double? rightEyebrowBottomY;

  final double? headYawDeg;
  final double? headPitchDeg;
  final double? headRollDeg;

  final int landmarkCount;
  final int contourPointCount;

  const FaceLandmarkSet({
    required this.faceBox,
    required this.leftEye,
    required this.rightEye,
    required this.noseBase,
    required this.leftCheek,
    required this.rightCheek,
    this.leftMouth,
    this.rightMouth,
    this.leftEar,
    this.rightEar,
    this.faceContourBounds,
    this.leftEyebrowBottomY,
    this.rightEyebrowBottomY,
    this.headYawDeg,
    this.headPitchDeg,
    this.headRollDeg,
    this.landmarkCount = 0,
    this.contourPointCount = 0,
  });
}

/// Geometry measured from one captured frame.
///
/// Every field is a function of the coordinates in the [FaceLandmarkSet] it was
/// measured from. Nothing is a constant, a random draw, or an affine map of a
/// pixel found by hunting for the darkest spot — which is what this file
/// replaced. The old `biometric_face_detector.dart` located "eyes" as the
/// darkest pixel in a band, then produced six 0-10 ratings from those few
/// coordinates, two of which (`Cheekbone`, `Grooming`) contained no measurement
/// of the thing they were named after at all.
class FaceGeometry {
  final Rect faceBounds;
  final int landmarkCount;
  final int contourPointCount;

  /// Eye-centre to eye-centre distance, in pixels of the analysed frame.
  final double interocularDistancePx;

  /// Tilt of the line joining the eye centres, in degrees, measured from the eye
  /// that appears further left in the image to the one further right. Positive
  /// means the image-left eye sits lower in the frame.
  ///
  /// The direction is taken from the image, not from the landmark's anatomical
  /// name, because ML Kit labels eyes by the subject's own left and right — which
  /// flips between a front and a rear capture. Feeding the anatomical pair
  /// straight into `atan2` gave a level eye line a 180° reading.
  final double interocularLineTiltDeg;

  /// `|leftCheek - rightCheek|` in pixels: a landmark-based proxy for
  /// bizygomatic breadth. **Not** a width in millimetres — a single frontal frame
  /// carries no scale reference.
  final double bizygomaticWidthPx;

  final double faceWidthToHeightRatio;

  /// Face width expressed in interocular distances. Scale-free.
  final double faceWidthToInterocularRatio;

  /// Vertical thirds, each normalised by the middle third. The neoclassical canon
  /// is 1:1:1, so a value below 1.00 means that third is short.
  final double upperThirdRatio;
  final double lowerThirdRatio;

  /// Mean absolute asymmetry of paired landmarks about the facial midline, as a
  /// percentage of the interocular distance. A *deviation*, so lower is more
  /// symmetric — it is not a "symmetry score" rescaled into a percentage the way
  /// `bilateralSymmetryPct = score * 10.2` used to be.
  final double midlineAsymmetryPct;

  /// Standard deviation of luminance across the cheek patches. Null when no pixel
  /// data was supplied to [FacialLandmarkAnalyzer.measure].
  final double? cheekLuminanceStdDev;

  final double headYawDeg;
  final double headPitchDeg;
  final double headRollDeg;

  /// 0-10, derived from [midlineAsymmetryPct] only.
  final double symmetryScore;

  /// 0-10, derived from [interocularLineTiltDeg] only.
  final double eyeLineLevelnessScore;

  /// 0-10, derived from [cheekLuminanceStdDev] only. Null without pixel data.
  final double? dermalUniformityScore;

  /// 0-10 proportion-agreement index. See
  /// [FacialLandmarkAnalyzer.proportionMatchScore].
  final double proportionMatchScore;

  final List<FacialMeasurement> measurements;

  const FaceGeometry({
    required this.faceBounds,
    required this.landmarkCount,
    required this.contourPointCount,
    required this.interocularDistancePx,
    required this.interocularLineTiltDeg,
    required this.bizygomaticWidthPx,
    required this.faceWidthToHeightRatio,
    required this.faceWidthToInterocularRatio,
    required this.upperThirdRatio,
    required this.lowerThirdRatio,
    required this.midlineAsymmetryPct,
    required this.cheekLuminanceStdDev,
    required this.headYawDeg,
    required this.headPitchDeg,
    required this.headRollDeg,
    required this.symmetryScore,
    required this.eyeLineLevelnessScore,
    required this.dermalUniformityScore,
    required this.proportionMatchScore,
    required this.measurements,
  });

  Map<String, dynamic> get measurementMap => {
        for (final m in measurements) m.key: m.toJson(),
      };

  /// Looks one measurement up by key, for tests and callers that need a value.
  FacialMeasurement? measurement(String key) {
    for (final m in measurements) {
      if (m.key == key) return m;
    }
    return null;
  }
}

/// Measures facial geometry from real detector landmarks.
///
/// The still-image path used to ignore the detector entirely: ML Kit was wired up
/// for live pose tracking and its landmark output was discarded, while the scan
/// itself found features by looking for the darkest and reddest pixels. This
/// class runs the detector on the captured frame and reports only quantities that
/// the landmark coordinates support.
class FacialLandmarkAnalyzer {
  /// Longest edge of the frame used for luminance statistics. Small on purpose:
  /// the only pixel-level quantity reported is the cheek luminance deviation, and
  /// a 160px frame is plenty for it.
  static const int analysisEdge = 160;

  /// Rejects frames with almost no luminance variation. Wide open at 5.0: it only
  /// exists to catch a lens cap, a blank wall or a black frame, and the detector's
  /// own verdict is the real gate now.
  static const double _minFrameLuminanceStdDev = 5.0;

  static const double _minFaceSizeFraction = 0.15;

  /// Measures [imageFile].
  ///
  /// Throws [FaceNotDetectedException] when the frame is blank, when the detector
  /// finds no face, or when the face lacks the eye, nose and cheek landmarks this
  /// analysis depends on. It never falls back to a heuristic that would produce a
  /// score anyway — that fallback is what made a photo of a desk score 8.1.
  static Future<FaceGeometry> analyze(File imageFile) async {
    if (!imageFile.existsSync()) {
      throw const FaceNotDetectedException(
        'No face detected. Capture frame does not exist or was not saved.',
      );
    }

    final bytes = await imageFile.readAsBytes();
    if (bytes.length < 256) {
      throw const FaceNotDetectedException(
        'No face detected. Image frame contains insufficient data.',
      );
    }

    final frame = await _decodeForStatistics(bytes);
    try {
      _rejectBlankFrame(frame);

      final face = await detectFace(imageFile);

      // Landmarks are reported in the coordinates of the file handed to ML Kit;
      // the luminance statistics are computed on the downscaled frame, so every
      // landmark coordinate is rescaled rather than mixed across spaces.
      final scaleX = frame.image.width / frame.originalWidth;
      final scaleY = frame.image.height / frame.originalHeight;

      final landmarks = landmarkSetFrom(
        face: face,
        scaleX: scaleX,
        scaleY: scaleY,
      );

      return measure(
        landmarks,
        rgba: frame.rgba,
        frameWidth: frame.image.width,
        frameHeight: frame.image.height,
      );
    } finally {
      frame.dispose();
    }
  }

  /// Confirms that [imageFile] contains a detectable face, without measuring it.
  ///
  /// Used for the left/right captures of the 180° flow. Those frames verify that
  /// a face was present at that angle; they do not feed the geometry, and the old
  /// equivalent only proved the frame was not a blank wall.
  static Future<void> validateFacePresent(File imageFile) async {
    if (!imageFile.existsSync()) {
      throw const FaceNotDetectedException(
        'No face detected. Capture frame does not exist or was not saved.',
      );
    }
    final bytes = await imageFile.readAsBytes();
    if (bytes.length < 256) {
      throw const FaceNotDetectedException(
        'No face detected. Image frame contains insufficient data.',
      );
    }

    final frame = await _decodeForStatistics(bytes);
    try {
      _rejectBlankFrame(frame);
    } finally {
      frame.dispose();
    }

    final face = await detectFace(imageFile);
    if (face.landmarks.isEmpty) {
      throw const FaceNotDetectedException(
        'No face detected in this angle. Please keep your whole face inside the '
        'guide and turn slowly.',
      );
    }
  }

  /// Runs the detector on one file and returns its primary face.
  ///
  /// Public so the platform dependency stays in one place; everything downstream
  /// works on [FaceLandmarkSet], which needs no device.
  static Future<Face> detectFace(File imageFile) async {
    final detector = FaceDetector(
      options: FaceDetectorOptions(
        enableLandmarks: true,
        // Contours give the face oval and eyebrow lines, which is what makes the
        // vertical thirds measurable at all. Without them the top and bottom of
        // the face would have to come from the bounding box, which is a coarser
        // proxy, and the measurement records which one it used.
        enableContours: true,
        enableClassification: false,
        enableTracking: false,
        // Euler Y (head yaw) is only guaranteed in accurate mode, and the pose is
        // reported per capture now.
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: _minFaceSizeFraction,
      ),
    );

    try {
      final faces = await detector.processImage(
        InputImage.fromFilePath(imageFile.path),
      );
      if (faces.isEmpty) {
        throw const FaceNotDetectedException(
          'No face detected. Please ensure your face is well-lit and aligned '
          'inside the frame.',
        );
      }

      // Largest face wins: a bystander in the background should not be measured
      // instead of the subject.
      var primary = faces.first;
      for (final face in faces) {
        final area = face.boundingBox.width * face.boundingBox.height;
        final best = primary.boundingBox.width * primary.boundingBox.height;
        if (area > best) primary = face;
      }
      return primary;
    } finally {
      // `Face` holds plain coordinate and contour data, not a handle into the
      // native detector, so nothing is lost by releasing it here.
      detector.close();
    }
  }

  /// Converts detector output into the neutral [FaceLandmarkSet].
  ///
  /// Throws [FaceNotDetectedException] naming the missing landmark when one of
  /// the five the measurement depends on is absent, rather than measuring from an
  /// incomplete face.
  static FaceLandmarkSet landmarkSetFrom({
    required Face face,
    double scaleX = 1.0,
    double scaleY = 1.0,
  }) {
    Offset require(FaceLandmarkType type) {
      final landmark = face.landmarks[type];
      if (landmark == null) {
        throw FaceNotDetectedException(
          'No face detected. The ${_describe(type)} landmark could not be '
          'located in this frame, so no measurement is reported for it.',
        );
      }
      return Offset(
        landmark.position.x * scaleX,
        landmark.position.y * scaleY,
      );
    }

    Offset? optional(FaceLandmarkType type) {
      final landmark = face.landmarks[type];
      if (landmark == null) return null;
      return Offset(
        landmark.position.x * scaleX,
        landmark.position.y * scaleY,
      );
    }

    final faceContour = face.contours[FaceContourType.face];
    final contourBounds = _boundsOf(faceContour);

    return FaceLandmarkSet(
      faceBox: Rect.fromLTRB(
        face.boundingBox.left * scaleX,
        face.boundingBox.top * scaleY,
        face.boundingBox.right * scaleX,
        face.boundingBox.bottom * scaleY,
      ),
      leftEye: require(FaceLandmarkType.leftEye),
      rightEye: require(FaceLandmarkType.rightEye),
      noseBase: require(FaceLandmarkType.noseBase),
      leftCheek: require(FaceLandmarkType.leftCheek),
      rightCheek: require(FaceLandmarkType.rightCheek),
      leftMouth: optional(FaceLandmarkType.leftMouth),
      rightMouth: optional(FaceLandmarkType.rightMouth),
      leftEar: optional(FaceLandmarkType.leftEar),
      rightEar: optional(FaceLandmarkType.rightEar),
      faceContourBounds: contourBounds == null
          ? null
          : Rect.fromLTRB(
              contourBounds.left * scaleX,
              contourBounds.top * scaleY,
              contourBounds.right * scaleX,
              contourBounds.bottom * scaleY,
            ),
      leftEyebrowBottomY: _meanY(face.contours[FaceContourType.leftEyebrowBottom])
          ?.let((y) => y * scaleY),
      rightEyebrowBottomY:
          _meanY(face.contours[FaceContourType.rightEyebrowBottom])
              ?.let((y) => y * scaleY),
      headYawDeg: face.headEulerAngleY,
      headPitchDeg: face.headEulerAngleX,
      headRollDeg: face.headEulerAngleZ,
      landmarkCount: face.landmarks.length,
      contourPointCount: faceContour?.points.length ?? 0,
    );
  }

  /// Computes [FaceGeometry] from landmarks. Pure: no device, no plugin.
  ///
  /// Pass [rgba] with [frameWidth]/[frameHeight] to include the cheek luminance
  /// statistic; omit it and that one measurement is left out rather than faked.
  static FaceGeometry measure(
    FaceLandmarkSet landmarks, {
    ByteData? rgba,
    int frameWidth = 0,
    int frameHeight = 0,
  }) {
    final leftEye = landmarks.leftEye;
    final rightEye = landmarks.rightEye;
    final noseBase = landmarks.noseBase;
    final leftCheek = landmarks.leftCheek;
    final rightCheek = landmarks.rightCheek;

    final interocular = (rightEye - leftEye).distance;
    if (interocular < 6.0) {
      throw const FaceNotDetectedException(
        'No face detected. The detected eye landmarks are too close together to '
        'measure — please take a closer, well-lit frontal photo.',
      );
    }

    final eyeMid = Offset(
      (leftEye.dx + rightEye.dx) / 2.0,
      (leftEye.dy + rightEye.dy) / 2.0,
    );

    // --- Interocular axis ---------------------------------------------------
    // Signed, not absolute: which eye sits lower is information, and the sign is
    // what a later pose correction would need. Ordered by image position so the
    // horizontal component is positive by construction — otherwise a level eye
    // line whose anatomical left eye happens to sit on the image right reads as a
    // 180° tilt.
    final imageLeftEye = leftEye.dx <= rightEye.dx ? leftEye : rightEye;
    final imageRightEye = leftEye.dx <= rightEye.dx ? rightEye : leftEye;
    final tiltDeg =
        math.atan2(
              imageLeftEye.dy - imageRightEye.dy,
              imageRightEye.dx - imageLeftEye.dx,
            ) *
            180.0 /
            math.pi;

    // --- Vertical extent ----------------------------------------------------
    final contourBounds = landmarks.faceContourBounds;
    final top = contourBounds?.top ?? landmarks.faceBox.top;
    final bottom = contourBounds?.bottom ?? landmarks.faceBox.bottom;

    // Brow line: the eyebrow contours when available, else the eye line. Which
    // one was used is recorded in the measurement, because using the eye line as
    // the brow boundary changes what the upper third means.
    final browLeft = landmarks.leftEyebrowBottomY;
    final browRight = landmarks.rightEyebrowBottomY;
    final hasBrowContour = browLeft != null && browRight != null;
    final browLine = hasBrowContour
        ? (browLeft + browRight) / 2.0
        : math.min(leftEye.dy, rightEye.dy);

    final upperThird = (browLine - top).abs();
    final midThird = (noseBase.dy - browLine).abs();
    final lowerThird = (bottom - noseBase.dy).abs();
    final safeMid = midThird > 0.5 ? midThird : 1.0;
    final upperRatio = upperThird / safeMid;
    final lowerRatio = lowerThird / safeMid;
    final thirdsRatio = '${upperRatio.toStringAsFixed(2)} : 1.00 : '
        '${lowerRatio.toStringAsFixed(2)}';

    // --- Width --------------------------------------------------------------
    final bizygomatic = (rightCheek.dx - leftCheek.dx).abs();
    final faceWidth = contourBounds?.width ?? landmarks.faceBox.width;
    final faceHeight = (bottom - top).abs();
    final fwhr = faceHeight > 0 ? faceWidth / faceHeight : 0.0;
    final widthToInterocular =
        interocular > 0 ? bizygomatic / interocular : 0.0;
    // The proportion score's reference is written as IPD ÷ bizygomatic breadth
    // (~0.45: mean IPD ~63 mm against mean bizygomatic breadth ~140 mm), so that
    // is the form it is given. The measurement reported below is the reciprocal,
    // because a width reads as "the cheekbones are 2.2 pupils apart", and passing
    // the reciprocal into a comparison written the other way round marked every
    // face as a full tolerance out and held the whole index down.
    final interocularToBizygomatic =
        bizygomatic > 0 ? interocular / bizygomatic : 0.0;

    // --- Midline asymmetry ---------------------------------------------------
    // The midline runs from the midpoint of the eye centres to the nose base. For
    // each paired landmark the perpendicular distance from that line is compared
    // left against right: a perfectly symmetric face gives zero. This replaces a
    // single `|noseX - eyeMidX|` reading, which one bad coordinate could throw.
    final paired = <String, (Offset, Offset)>{
      'eye centres': (leftEye, rightEye),
      'cheek landmarks': (leftCheek, rightCheek),
      if (landmarks.leftMouth != null && landmarks.rightMouth != null)
        'mouth corners': (landmarks.leftMouth!, landmarks.rightMouth!),
      if (landmarks.leftEar != null && landmarks.rightEar != null)
        'ear landmarks': (landmarks.leftEar!, landmarks.rightEar!),
    };

    final midlineVector = noseBase - eyeMid;
    final midlineLength = midlineVector.distance;
    final axis = midlineLength < 1e-6
        ? const Offset(0.0, 1.0)
        : Offset(
            midlineVector.dx / midlineLength,
            midlineVector.dy / midlineLength,
          );

    double lateralOffset(Offset point) {
      final v = point - eyeMid;
      // Perpendicular of a unit axis: (-dy, dx).
      return v.dx * -axis.dy + v.dy * axis.dx;
    }

    double asymmetrySum = 0.0;
    final asymmetryInputs = <String>[];
    for (final entry in paired.entries) {
      final left = lateralOffset(entry.value.$1);
      final right = lateralOffset(entry.value.$2);
      asymmetrySum += (left.abs() - right.abs()).abs();
      asymmetryInputs.add(
        '${entry.key}: ${left.abs().toStringAsFixed(1)}px left vs '
        '${right.abs().toStringAsFixed(1)}px right',
      );
    }
    final asymmetryPct =
        (asymmetrySum / paired.length / interocular * 100.0).clamp(0.0, 100.0);

    // --- Cheek luminance deviation ------------------------------------------
    final cheekStdDev = (rgba == null || frameWidth <= 0 || frameHeight <= 0)
        ? null
        : _cheekLuminanceStdDev(
            rgba: rgba,
            frameWidth: frameWidth,
            frameHeight: frameHeight,
            leftCheek: leftCheek,
            rightCheek: rightCheek,
            interocular: interocular,
          );

    // --- Ratings -------------------------------------------------------------
    // Each rating is a single, stated function of a single measured quantity. The
    // old curves (`9.6 - deviation * 8.5` and friends) mixed several inputs
    // through constants nobody calibrated, and their floors meant no photo could
    // score below roughly 7.
    //
    // Tolerances are in the measurement's own units and say what they assume: a
    // 6% of interocular-distance midline asymmetry reads as fully asymmetric, a
    // 4° eye-line tilt likewise, and a cheek luminance deviation of 28 (of 255)
    // reads as fully non-uniform.
    const asymmetryTolerancePct = 6.0;
    const tiltToleranceDeg = 4.0;
    const luminanceTolerance = 28.0;

    final symmetryScore = _score(
      1.0 - (asymmetryPct / asymmetryTolerancePct).clamp(0.0, 1.0),
    );
    final eyeScore = _score(
      1.0 - (tiltDeg.abs() / tiltToleranceDeg).clamp(0.0, 1.0),
    );
    final dermalScore = cheekStdDev == null
        ? null
        : _score(1.0 - (cheekStdDev / luminanceTolerance).clamp(0.0, 1.0));

    final proportionMatch = proportionMatchScore(
      widthToInterocularRatio: interocularToBizygomatic,
      upperThirdRatio: upperRatio,
      lowerThirdRatio: lowerRatio,
      midlineAsymmetryPct: asymmetryPct,
    );

    final measurements = <FacialMeasurement>[
      FacialMeasurement(
        key: 'facial_thirds',
        label: 'Vertical facial thirds',
        value: thirdsRatio,
        unit: 'ratio (upper : mid : lower, mid normalised to 1.00)',
        source: hasBrowContour
            ? 'eyebrow + face-oval contours + nose base landmark'
            : 'eye line (no brow contour) + face-oval contour + nose base landmark',
        inputs: [
          'face top ${top.toStringAsFixed(1)}px, brow line '
              '${browLine.toStringAsFixed(1)}px, nose base '
              '${noseBase.dy.toStringAsFixed(1)}px, face bottom '
              '${bottom.toStringAsFixed(1)}px',
        ],
        confidence: hasBrowContour ? 0.70 : 0.62,
      ),
      FacialMeasurement(
        key: 'face_width_to_height_ratio',
        label: 'Face width to height (fWHR)',
        value: fwhr.toStringAsFixed(2),
        unit: 'ratio (unscaled pixels)',
        source: (landmarks.contourPointCount > 0)
            ? 'face-oval contour bounding box'
            : 'detector bounding box',
        inputs: [
          'width ${faceWidth.toStringAsFixed(1)}px, height '
              '${faceHeight.toStringAsFixed(1)}px',
        ],
        confidence: 0.72,
      ),
      FacialMeasurement(
        key: 'face_width_to_interocular_ratio',
        label: 'Bizygomatic proxy ÷ interocular',
        value: widthToInterocular.toStringAsFixed(2),
        unit: '× interocular distance (uncalibrated)',
        source: 'leftCheek / rightCheek landmarks against eye centres',
        inputs: [
          'leftCheek (${leftCheek.dx.toStringAsFixed(1)}, '
              '${leftCheek.dy.toStringAsFixed(1)}), rightCheek '
              '(${rightCheek.dx.toStringAsFixed(1)}, '
              '${rightCheek.dy.toStringAsFixed(1)}), interocular '
              '${interocular.toStringAsFixed(1)}px',
        ],
        confidence: 0.74,
      ),
      FacialMeasurement(
        key: 'interocular_line_tilt',
        label: 'Interocular line tilt',
        value: tiltDeg.toStringAsFixed(1),
        unit: 'degrees',
        source: 'angle between the detected eye centres',
        inputs: [
          'leftEye (${leftEye.dx.toStringAsFixed(1)}, '
              '${leftEye.dy.toStringAsFixed(1)}), rightEye '
              '(${rightEye.dx.toStringAsFixed(1)}, '
              '${rightEye.dy.toStringAsFixed(1)})',
        ],
        confidence: 0.76,
      ),
      FacialMeasurement(
        key: 'midline_asymmetry',
        label: 'Midline asymmetry',
        value: asymmetryPct.toStringAsFixed(1),
        unit: '% of interocular distance (lower is more symmetric)',
        source: 'paired landmarks against the eye-centre / nose-base midline',
        inputs: asymmetryInputs,
        confidence: 0.68,
      ),
      if (cheekStdDev != null)
        FacialMeasurement(
          key: 'cheek_luminance_std_dev',
          label: 'Cheek luminance deviation',
          value: cheekStdDev.toStringAsFixed(1),
          unit: 'std dev of 0-255 luminance',
          source: 'cheek patch pixel statistics on the analysis frame',
          inputs: [
            'patches centred on the cheek landmarks, width '
                '${(interocular * 0.5).toStringAsFixed(1)}px',
          ],
          confidence: 0.75,
        ),
      FacialMeasurement(
        key: 'head_pose',
        label: 'Head pose (this capture)',
        value:
            'yaw ${landmarks.headYawDeg?.toStringAsFixed(1) ?? '—'}°, '
            'pitch ${landmarks.headPitchDeg?.toStringAsFixed(1) ?? '—'}°, '
            'roll ${landmarks.headRollDeg?.toStringAsFixed(1) ?? '—'}°',
        unit: 'degrees',
        source: 'detector Euler angles for this frame',
        inputs: ['face bounding box ${landmarks.faceBox}'],
        confidence: 0.80,
      ),
    ];

    return FaceGeometry(
      faceBounds: landmarks.faceBox,
      landmarkCount: landmarks.landmarkCount,
      contourPointCount: landmarks.contourPointCount,
      interocularDistancePx: interocular,
      interocularLineTiltDeg: double.parse(tiltDeg.toStringAsFixed(1)),
      bizygomaticWidthPx: double.parse(bizygomatic.toStringAsFixed(1)),
      faceWidthToHeightRatio: double.parse(fwhr.toStringAsFixed(2)),
      faceWidthToInterocularRatio:
          double.parse(widthToInterocular.toStringAsFixed(2)),
      upperThirdRatio: double.parse(upperRatio.toStringAsFixed(2)),
      lowerThirdRatio: double.parse(lowerRatio.toStringAsFixed(2)),
      midlineAsymmetryPct: double.parse(asymmetryPct.toStringAsFixed(1)),
      cheekLuminanceStdDev:
          cheekStdDev == null ? null : double.parse(cheekStdDev.toStringAsFixed(1)),
      headYawDeg: landmarks.headYawDeg ?? 0.0,
      headPitchDeg: landmarks.headPitchDeg ?? 0.0,
      headRollDeg: landmarks.headRollDeg ?? 0.0,
      symmetryScore: symmetryScore,
      eyeLineLevelnessScore: eyeScore,
      dermalUniformityScore: dermalScore,
      proportionMatchScore: proportionMatch,
      measurements: measurements,
    );
  }

  /// The proportion-agreement index, on the 0-10 scale the app already stores.
  ///
  /// **What this is:** for each measured proportion, how far it sits from a
  /// documented reference value, divided by a stated tolerance, averaged, and
  /// turned into a 0-10 agreement figure. Higher means closer to the references.
  ///
  /// **What this is not:** an attractiveness rating. The references are population
  /// averages and the classical neoclassical canon, not values derived from any
  /// labelled dataset of "good" faces, and nothing here claims that sitting at the
  /// average is desirable. The previous code hid that distinction behind tier
  /// names, and its floors put nearly every photo in the top band.
  ///
  /// Proportions a single frontal frame cannot supply — gonial angle in degrees,
  /// mandibular length, true volumetric symmetry — are absent by design, so they
  /// cannot contribute here.
  static double proportionMatchScore({
    required double widthToInterocularRatio,
    required double upperThirdRatio,
    required double lowerThirdRatio,
    required double midlineAsymmetryPct,
  }) {
    // measured, reference, tolerance — each reference is named in the comment
    // beside it so nothing here is a magic number.
    final comparisons = <(double, double, double)>[
      // Inter-pupillary distance is roughly 0.44-0.46 of bizygomatic breadth in
      // adult population averages (mean IPD ~63 mm against mean bizygomatic
      // breadth ~140 mm). The tolerance is generous because both ends are landmark
      // proxies in this app.
      (widthToInterocularRatio, 0.45, 0.12),
      // Neoclassical canon: the face divides 1:1:1 between hairline-brow,
      // brow-subnasale and subnasale-chin. Only the outer thirds are compared,
      // since the middle third is the normalising denominator.
      (upperThirdRatio, 1.0, 0.25),
      (lowerThirdRatio, 1.0, 0.25),
      // A perfectly symmetric face measures 0% midline asymmetry.
      (midlineAsymmetryPct, 0.0, 5.0),
    ];

    double total = 0.0;
    for (final c in comparisons) {
      total += ((c.$1 - c.$2).abs() / c.$3).clamp(0.0, 1.0);
    }

    return _score(1.0 - (total / comparisons.length));
  }

  // ---------------------------------------------------------------------------
  // Frame decode and guards
  // ---------------------------------------------------------------------------

  static Future<_DecodedFrame> _decodeForStatistics(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    // Source dimensions come from the descriptor rather than a full-resolution
    // decode: ML Kit reports landmark coordinates in the original pixel space, and
    // this is how they are mapped onto the small analysis frame without decoding a
    // 12 MP image twice.
    final originalWidth = descriptor.width.toDouble();
    final originalHeight = descriptor.height.toDouble();

    final codec = await descriptor.instantiateCodec(
      targetWidth: analysisEdge,
      targetHeight: analysisEdge,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);

    descriptor.dispose();
    buffer.dispose();
    codec.dispose();

    if (byteData == null) {
      image.dispose();
      throw const FaceNotDetectedException(
        'No face detected. Frame bitmap could not be decoded.',
      );
    }

    return _DecodedFrame(
      image: image,
      rgba: byteData,
      originalWidth: originalWidth,
      originalHeight: originalHeight,
    );
  }

  static void _rejectBlankFrame(_DecodedFrame frame) {
    final width = frame.image.width;
    final height = frame.image.height;
    final total = width * height;

    double sum = 0.0;
    double sumSq = 0.0;
    for (int i = 0; i < total; i++) {
      final lum = _luminanceAt(frame.rgba, i);
      sum += lum;
      sumSq += lum * lum;
    }

    final mean = sum / total;
    final variance = (sumSq / total) - (mean * mean);
    final stdDev = variance > 0 ? math.sqrt(variance) : 0.0;

    if (stdDev < _minFrameLuminanceStdDev || mean < 4.0 || mean > 252.0) {
      throw const FaceNotDetectedException(
        'No face detected. Frame contains a blank or uniform surface. Please '
        'align your face inside the circle.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Maps a 0-1 agreement fraction onto the app's 1.0-10.0 rating scale.
  ///
  /// Deliberately linear and open-ended downward: a photo far from every reference
  /// value lands at 1.0, rather than the old floors of 6.5-7.0 that guaranteed a
  /// flattering number no matter what was captured.
  static double _score(double fraction) {
    final clamped = fraction.clamp(0.0, 1.0);
    return double.parse(
      (1.0 + (clamped * 9.0)).clamp(1.0, 10.0).toStringAsFixed(1),
    );
  }

  static double _luminanceAt(ByteData rgba, int pixelIndex) {
    final offset = pixelIndex * 4;
    final r = rgba.getUint8(offset);
    final g = rgba.getUint8(offset + 1);
    final b = rgba.getUint8(offset + 2);
    return (0.299 * r) + (0.587 * g) + (0.114 * b);
  }

  static Rect? _boundsOf(FaceContour? contour) {
    if (contour == null || contour.points.isEmpty) return null;
    double minX = double.infinity;
    double maxX = -double.infinity;
    double minY = double.infinity;
    double maxY = -double.infinity;
    for (final point in contour.points) {
      final x = point.x.toDouble();
      final y = point.y.toDouble();
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static double? _meanY(FaceContour? contour) {
    if (contour == null || contour.points.isEmpty) return null;
    var sum = 0;
    for (final point in contour.points) {
      sum += point.y;
    }
    return sum / contour.points.length;
  }

  /// Standard deviation of luminance across two square patches centred on the
  /// cheek landmarks.
  ///
  /// Anchored on the landmarks rather than a band of the frame, so it measures the
  /// part of this face it claims to. It still responds to shadows, facial hair and
  /// gloss as much as to skin itself, which is why the review screen names it a
  /// luminance deviation rather than a skin-quality rating.
  static double _cheekLuminanceStdDev({
    required ByteData rgba,
    required int frameWidth,
    required int frameHeight,
    required Offset leftCheek,
    required Offset rightCheek,
    required double interocular,
  }) {
    final half = math.max(2, (interocular * 0.25).round());
    double sum = 0.0;
    double sumSq = 0.0;
    int count = 0;

    for (final centre in [leftCheek, rightCheek]) {
      final cx = centre.dx.round();
      final cy = centre.dy.round();
      for (int y = cy - half; y <= cy + half; y++) {
        if (y < 0 || y >= frameHeight) continue;
        for (int x = cx - half; x <= cx + half; x++) {
          if (x < 0 || x >= frameWidth) continue;
          final lum = _luminanceAt(rgba, (y * frameWidth) + x);
          sum += lum;
          sumSq += lum * lum;
          count++;
        }
      }
    }

    if (count < 10) return 0.0;
    final mean = sum / count;
    final variance = (sumSq / count) - (mean * mean);
    return variance > 0 ? math.sqrt(variance) : 0.0;
  }

  static String _describe(FaceLandmarkType type) {
    switch (type) {
      case FaceLandmarkType.leftEye:
        return 'left eye';
      case FaceLandmarkType.rightEye:
        return 'right eye';
      case FaceLandmarkType.noseBase:
        return 'nose base';
      case FaceLandmarkType.leftCheek:
        return 'left cheek';
      case FaceLandmarkType.rightCheek:
        return 'right cheek';
      case FaceLandmarkType.leftMouth:
        return 'left mouth corner';
      case FaceLandmarkType.rightMouth:
        return 'right mouth corner';
      case FaceLandmarkType.bottomMouth:
        return 'lower lip';
      case FaceLandmarkType.leftEar:
        return 'left ear';
      case FaceLandmarkType.rightEar:
        return 'right ear';
    }
  }
}

/// Small extension so the eyebrow-mean lookups read as a single expression.
extension _NullableMap<T> on T? {
  R? let<R>(R Function(T value) transform) {
    final value = this;
    return value == null ? null : transform(value);
  }
}

/// A decoded analysis frame, its raw RGBA bytes, and the source image size.
class _DecodedFrame {
  final ui.Image image;
  final ByteData rgba;
  final double originalWidth;
  final double originalHeight;

  const _DecodedFrame({
    required this.image,
    required this.rgba,
    required this.originalWidth,
    required this.originalHeight,
  });

  void dispose() => image.dispose();
}
