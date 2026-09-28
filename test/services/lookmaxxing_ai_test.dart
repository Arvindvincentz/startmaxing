import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/services/ai/coach_context_builder.dart';
import 'package:train_libre/services/ai/lookmaxxing_ai.dart';
import 'package:train_libre/services/ai/on_device/facial_landmark_analyzer.dart';
import 'package:train_libre/services/ai/on_device/lookmaxxing_on_device_engine.dart';
import 'package:train_libre/services/ai_service.dart';

// NOTE: this file used to contain `_createMockFaceImage` and
// `_createMockProfileFaceImage`, canvas drawings of a face that the old engine
// accepted as a real capture and scored above 8 — the drawing had skin-tone
// pixels and two dark circles, which was the entire bar. Those helpers are gone
// with that behaviour: detection now runs through ML Kit on the platform channel,
// so only a device or an integration test can supply a real face. The geometry
// downstream of detection is covered by the pure measurement tests below, which
// feed landmark coordinates in directly.
Future<File> _createBlankImage(Directory dir) async {
  final file = File('${dir.path}/blank.png');
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 160, 160));
  // Solid uniform gray wall
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 160, 160),
    Paint()..color = const Color(0xFF808080),
  );
  final picture = recorder.endRecording();
  final img = await picture.toImage(160, 160);
  final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
  file.writeAsBytesSync(byteData!.buffer.asUint8List());
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (methodCall) async {
      return null;
    });
  });

  group('LookMaxxing AI Architecture & On-Device Engine Tests', () {
    test('AiProvider includes lookMaxxingNative as first provider', () {
      expect(AiProvider.values.first, equals(AiProvider.lookMaxxingNative));
    });

    test('LookMaxxingOnDeviceEngine throws FaceNotDetectedException on empty or blank images', () async {
      final tempDir = Directory.systemTemp.createTempSync('face_test_blank_');
      final smallFile = File('${tempDir.path}/empty.jpg')..writeAsBytesSync([1, 2, 3]);
      final blankImage = await _createBlankImage(tempDir);

      expect(
        () => LookMaxxingOnDeviceEngine.instance.analyzeFace(frontImage: smallFile),
        throwsA(isA<FaceNotDetectedException>()),
      );

      expect(
        () => LookMaxxingOnDeviceEngine.instance.analyzeFace(frontImage: blankImage),
        throwsA(isA<FaceNotDetectedException>()),
      );

      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('geometry is measured from landmark coordinates and reacts to real asymmetry', () {
      // Landmarks in analysis-frame pixels for a mirrored face: eye centres on
      // one horizontal line, nose base on the vertical midline, cheeks and mouth
      // corners mirrored either side.
      FaceLandmarkSet symmetric() => const FaceLandmarkSet(
            faceBox: Rect.fromLTWH(20, 20, 120, 150),
            faceContourBounds: Rect.fromLTWH(20, 20, 120, 150),
            leftEye: Offset(55, 60),
            rightEye: Offset(105, 60),
            noseBase: Offset(80, 100),
            leftCheek: Offset(38, 80),
            rightCheek: Offset(122, 80),
            leftMouth: Offset(62, 118),
            rightMouth: Offset(98, 118),
            leftEyebrowBottomY: 50,
            rightEyebrowBottomY: 50,
            landmarkCount: 10,
            contourPointCount: 36,
          );

      // The same face with the nose base pushed off the midline, the left eye
      // sitting lower, and the cheeks no longer mirrored.
      FaceLandmarkSet skewed() => const FaceLandmarkSet(
            faceBox: Rect.fromLTWH(20, 20, 120, 150),
            faceContourBounds: Rect.fromLTWH(20, 20, 120, 150),
            leftEye: Offset(55, 64),
            rightEye: Offset(105, 60),
            noseBase: Offset(88, 100),
            leftCheek: Offset(30, 80),
            rightCheek: Offset(130, 80),
            leftMouth: Offset(62, 118),
            rightMouth: Offset(98, 118),
            leftEyebrowBottomY: 50,
            rightEyebrowBottomY: 50,
            landmarkCount: 10,
            contourPointCount: 36,
          );

      final mirrored = FacialLandmarkAnalyzer.measure(symmetric());
      final skewedFace = FacialLandmarkAnalyzer.measure(skewed());

      // A mirrored face has no midline asymmetry, and skewing it must show up.
      expect(mirrored.midlineAsymmetryPct, lessThan(0.5));
      expect(skewedFace.midlineAsymmetryPct,
          greaterThan(mirrored.midlineAsymmetryPct));
      expect(skewedFace.symmetryScore, lessThan(mirrored.symmetryScore));

      // The eye-line tilt is signed, and a lower left eye is a positive tilt.
      expect(mirrored.interocularLineTiltDeg, closeTo(0.0, 0.1));
      expect(skewedFace.interocularLineTiltDeg, greaterThan(0.0));
      expect(skewedFace.eyeLineLevelnessScore,
          lessThan(mirrored.eyeLineLevelnessScore));

      // Every reported number names how it was obtained and from what.
      expect(mirrored.measurements, isNotEmpty);
      for (final measurement in mirrored.measurements) {
        expect(measurement.source, isNotEmpty);
        expect(measurement.inputs, isNotEmpty);
        expect(measurement.unit, isNotEmpty);
        expect(measurement.confidence, inInclusiveRange(0.0, 1.0));
        // There is no scale reference in a photo, so a millimetre claim would be
        // invented, and nothing may carry one.
        expect(measurement.unit, isNot('mm'));
      }

      final keys = mirrored.measurementMap.keys.toSet();
      // Measured, so present.
      expect(keys.contains('facial_thirds'), isTrue);
      expect(keys.contains('interocular_line_tilt'), isTrue);
      expect(keys.contains('midline_asymmetry'), isTrue);
      expect(keys.contains('face_width_to_interocular_ratio'), isTrue);
      // Not measurable from one frontal frame, so absent — these were previously
      // produced by arithmetic on pixel ratios and shown as anthropometry.
      expect(keys.contains('gonial_angle'), isFalse);
      expect(keys.contains('bizygomatic_width'), isFalse);
      expect(keys.contains('bigonial_width'), isFalse);
      expect(keys.contains('canthal_tilt'), isFalse);
      expect(keys.contains('bilateral_symmetry'), isFalse);

      // Without pixel data the luminance statistic is omitted rather than set to
      // zero, which would read as a measured, terrible rating.
      expect(mirrored.cheekLuminanceStdDev, isNull);
      expect(mirrored.dermalUniformityScore, isNull);
      expect(keys.contains('cheek_luminance_std_dev'), isFalse);

      // Measuring is deterministic: the same landmarks give the same numbers.
      final again = FacialLandmarkAnalyzer.measure(symmetric());
      expect(again.proportionMatchScore, mirrored.proportionMatchScore);
      expect(again.midlineAsymmetryPct, mirrored.midlineAsymmetryPct);
      expect(again.interocularLineTiltDeg, mirrored.interocularLineTiltDeg);
    });

    test('proportionMatchScore compares against the documented references', () {
      // Exactly on every reference value.
      expect(
        FacialLandmarkAnalyzer.proportionMatchScore(
          widthToInterocularRatio: 0.45,
          upperThirdRatio: 1.0,
          lowerThirdRatio: 1.0,
          midlineAsymmetryPct: 0.0,
        ),
        10.0,
      );

      // Far from all four, and the scale is open at the bottom rather than
      // floored at a flattering 7 the way the old curves were.
      expect(
        FacialLandmarkAnalyzer.proportionMatchScore(
          widthToInterocularRatio: 2.0,
          upperThirdRatio: 0.4,
          lowerThirdRatio: 1.8,
          midlineAsymmetryPct: 20.0,
        ),
        lessThan(2.0),
      );
    });

    test('blank captures are rejected before the detector is ever asked', () async {
      final tempDir = Directory.systemTemp.createTempSync('face_test_multi_');
      final blankImage = await _createBlankImage(tempDir);

      // The blank-frame guard runs on the decoded pixels, before the platform
      // detector, so this is testable in a unit test. Whether an angled frame
      // really contains a face is the detector's answer and needs a device —
      // which is the honest limit of this suite. Note what that also means: the
      // engine can no longer be "passed" by a synthetic drawing, which is how the
      // old heuristic came to score a canvas blob above 8.
      expect(
        () => LookMaxxingOnDeviceEngine.instance.analyzeFace(
          frontImage: blankImage,
          leftProfileImage: blankImage,
        ),
        throwsA(isA<FaceNotDetectedException>()),
      );

      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('CoachContext formatting produces rich prompt segment', () {
      final context = CoachContext(
        name: 'Alex',
        age: 24,
        gender: 'male',
        heightCm: 182.0,
        weightKg: 78.5,
        bodyFatPercentage: 11.8,
        overallScore: 8.4,
        symmetryScore: 8.6,
        skinClarityScore: 8.2,
        aestheticTier: 'Close to reference proportions',
        archetype: 'Balanced width, even thirds',
        strengths: const ['Defined gonial angle', 'High symmetry'],
        recommendations: const ['[Dermal] SPF 50+', '[Structure] Mewing posture'],
        calorieGoal: 2600,
        proteinGoalGrams: 175,
        carbsGoalGrams: 280,
        fatGoalGrams: 70,
        targetSteps: 10000,
      );

      final summary = context.toPromptSummary();
      expect(summary, contains('Alex'));
      expect(summary, contains('182.0 cm'));
      expect(summary, contains('78.5 kg'));
      expect(summary, contains('11.8%'));
      expect(summary, contains('8.4 / 10.0'));
      expect(summary, contains('Close to reference proportions'));
      // The prompt no longer implies a jaw, cheekbone or grooming measurement
      // exists for a user who has none.
      expect(summary, contains('no jaw, cheekbone or grooming measurement'));
      expect(summary, contains('2600 kcal'));
      expect(summary, contains('175g'));
      expect(summary, contains('10000 steps'));
      // No active-routine source exists, so the prompt must not claim one.
      expect(summary, isNot(contains('Active Routine')));
    });

    test('LookMaxxingOnDeviceEngine consultCoach addresses jawline with tailored metrics', () async {
      // No jawline score exists to quote: a single frontal frame cannot measure
      // the mandible, so the coach reports the proportion index and says what it
      // does and does not cover.
      const context = CoachContext(
        name: 'Jordan',
        overallScore: 8.2,
        bodyFatPercentage: 12.0,
      );

      final response = await LookMaxxingOnDeviceEngine.instance.consultCoach(
        query: 'How can I improve my jawline and gonial angle?',
        context: context,
      );

      expect(response, contains('Jawline & Mandibular Definition Protocol'));
      expect(response, contains('8.2/10.0'));
      expect(response, contains('12.0%'));
      expect(response, contains('Orthotropic Palatal Posture'));
      expect(response, contains('Masseter Hypertrophy'));
    });

    test('LookMaxxingOnDeviceEngine consultCoach addresses water retention and bloat', () async {
      const context = CoachContext(
        weightKg: 75.0,
      );

      final response = await LookMaxxingOnDeviceEngine.instance.consultCoach(
        query: 'What should I do about facial water retention and puffiness?',
        context: context,
      );

      expect(response, contains('Facial Debloating & Lymphatic Drainage'));
      expect(response, contains('75.0 kg'));
      expect(response, contains('Lymphatic Flush'));
    });

    test('LookMaxxingAIService refuses to scan a frame with no decodable image', () async {
      final tempDir = Directory.systemTemp.createTempSync('ai_svc_test_');
      final emptyFile = File('${tempDir.path}/empty.jpg')..writeAsBytesSync([10, 20]);

      // A frame that cannot be decoded is refused before any detector runs, so
      // the scan produces no score rather than a plausible-looking one.
      expect(
        () => LookMaxxingAIService.instance.analyzeFace(frontImage: emptyFile),
        throwsA(isA<FaceNotDetectedException>()),
      );

      // Deliberately not covered here: a successful scan. Detection now runs
      // through ML Kit on the platform channel, so a real face needs a device or
      // an integration test. The geometry it feeds is covered by the pure
      // measurement tests above.
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('LookMaxxingAIService consultCoach executes on-device without API key', () async {
      const context = CoachContext(
        name: 'Sam',
        skinClarityScore: 8.0,
      );

      final answer = await LookMaxxingAIService.instance.consultCoach(
        query: 'How do I get clear glowing skin?',
        context: context,
      );

      expect(answer, contains('Dermal Luminosity'));
      expect(answer, contains('8.0/10.0'));
    });
  });
}
