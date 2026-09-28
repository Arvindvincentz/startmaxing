// test/features/looksmaxing/no_fabricated_face_metrics_test.dart

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/domain/models/look_photo_entry.dart';
import 'package:train_libre/features/looksmaxing/presentation/look_review_screen.dart';

/// Guards the face-scan review surface against the fabrications it used to carry.
///
/// The scan used to display six ratings, two of which (Cheekbone, Grooming) were
/// arithmetic blends of other scores with no measurement of the named thing
/// behind them, plus a "Potential" figure computed from the current score. Each
/// one is asserted absent here so a future edit cannot quietly reintroduce them.
void main() {
  group('LookPhotoEntry persistence', () {
    test('a legacy entry carrying the removed dimensions still parses', () {
      // Written before jawline/grooming/cheekbone were dropped. Those keys must
      // be tolerated and ignored, not crash the read.
      final legacy = <String, dynamic>{
        'id': 'legacy-1',
        'imagePath': '/tmp/legacy.jpg',
        'createdAt': DateTime(2026, 1, 2).toIso8601String(),
        'overallScore': 8.4,
        'symmetryScore': 8.6,
        'skinClarityScore': 8.1,
        'jawlineScore': 8.7,
        'groomingScore': 8.5,
        'cheekboneScore': 8.3,
        'summary': 'Legacy heuristic scan',
        'recommendations': <String>['[Dermal] SPF'],
      };

      final entry = LookPhotoEntry.fromJson(legacy);

      expect(entry.overallScore, 8.4);
      expect(entry.symmetryScore, 8.6);
      expect(entry.skinClarityScore, 8.1);
      // No engine recorded, so it must not be presented as a landmark measurement.
      expect(entry.isLandmarkMeasured, isFalse);
    });

    test('a saved entry no longer writes the unmeasured dimensions', () {
      final entry = LookPhotoEntry(
        id: 'new-1',
        imagePath: '/tmp/new.jpg',
        createdAt: DateTime(2026, 5, 1),
        overallScore: 7.2,
        summary: 'Measured',
        recommendations: [],
        engine: 'On-Device Landmark Geometry (local)',
      );

      final json = entry.toJson();

      expect(json.containsKey('jawlineScore'), isFalse);
      expect(json.containsKey('groomingScore'), isFalse);
      expect(json.containsKey('cheekboneScore'), isFalse);
      expect(entry.isLandmarkMeasured, isTrue);
    });

    test('a dimension the scan did not measure is absent rather than substituted', () {
      final entry = LookPhotoEntry(
        id: 'no-dims',
        imagePath: '/tmp/none.jpg',
        createdAt: DateTime(2026, 5, 2),
        overallScore: 6.0,
        summary: 'Partial',
        recommendations: [],
      );

      expect(entry.symmetryScore, isNull);
      expect(entry.skinClarityScore, isNull);
      expect(entry.eyeHarmonyScore, isNull);

      final json = entry.toJson();
      expect(json.containsKey('symmetryScore'), isFalse);
      expect(json.containsKey('skinClarityScore'), isFalse);
      expect(json.containsKey('eyeHarmonyScore'), isFalse);
    });
  });

  group('LookReviewScreen surface', () {
    late Directory tempDir;
    late File dummyImage;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('look_review_guard_');
      dummyImage = File('${tempDir.path}/face.png')
        ..writeAsBytesSync(List<int>.filled(64, 0));
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> pumpReview(
      WidgetTester tester, {
      double? symmetryScore,
      double? skinClarityScore,
      double? eyeHarmonyScore,
      Map<String, dynamic>? measurements,
      String? engineDetail,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LookReviewScreen(
            imageFile: dummyImage,
            overallScore: 7.5,
            symmetryScore: symmetryScore,
            skinClarityScore: skinClarityScore,
            eyeHarmonyScore: eyeHarmonyScore,
            aestheticTier: '',
            archetype: '',
            strengths: const [],
            summary: '',
            recommendations: const [],
            measurements: measurements,
            engineDetail: engineDetail,
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('never shows the removed dimensions or a Potential figure',
        (tester) async {
      await pumpReview(tester, symmetryScore: 7.0, skinClarityScore: 6.5);

      // Case-insensitive because the section headers render uppercase.
      //
      // 'Grooming' alone is deliberately not on this list: it still labels a
      // category of general protocol text ('[Grooming] temple taper...'), which
      // is advice, not a rating. The banned entry is the metric row label.
      for (final banned in const [
        'Jawline',
        'Cheekbone',
        'Grooming & Hair Styling',
        'Potential',
        'S-TIER',
        'GODLIKE',
        'GOD-TIER',
        'top 1.5%',
      ]) {
        expect(
          find.textContaining(RegExp(RegExp.escape(banned), caseSensitive: false)),
          findsNothing,
          reason: '"$banned" is a rating with no measurement behind it',
        );
      }
    });

    testWidgets('hides a dimension the scan did not produce', (tester) async {
      await pumpReview(tester, symmetryScore: 7.0);

      // Exact row labels, since the caption text also names these quantities.
      expect(find.text('Midline Symmetry'), findsOneWidget);
      // Eye-line levelness and dermal uniformity were not measured, so neither
      // row may appear.
      expect(find.text('Eye-Line Levelness'), findsNothing);
      expect(find.text('Dermal Uniformity'), findsNothing);
    });

    testWidgets('shows each number with the landmarks it came from',
        (tester) async {
      await pumpReview(
        tester,
        measurements: {
          'interocular_line_tilt': {
            'label': 'Interocular line tilt',
            'value': '1.2',
            'unit': 'degrees',
            'source': 'angle between the detected eye centres',
            'inputs': ['leftEye (55.0, 60.0), rightEye (105.0, 60.0)'],
            'confidence': 0.76,
          },
        },
        engineDetail: 'ML Kit Face Detection · 10 landmarks and 36 face-oval '
            'contour points',
      );

      expect(find.textContaining(RegExp('Measured From', caseSensitive: false)),
          findsOneWidget);
      expect(
        find.textContaining('angle between the detected eye centres'),
        findsOneWidget,
      );
      expect(find.textContaining('leftEye (55.0, 60.0)'), findsOneWidget);
      expect(find.textContaining('ML Kit Face Detection'), findsOneWidget);
    });
  });
}
