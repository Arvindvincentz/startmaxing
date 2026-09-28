// test/features/looksmaxing/looksmax_tier_vocabulary_test.dart

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/features/looksmaxing/domain/models/look_photo_entry.dart';
import 'package:train_libre/features/looksmaxing/domain/models/looksmax_tier.dart';
import 'package:train_libre/features/looksmaxing/presentation/psl_rating_detail_screen.dart';

/// Guards the proportion-agreement UI against the population-rank vocabulary it
/// used to carry.
///
/// The underlying index is uncalibrated: it reports how close the measured
/// proportions sat to documented reference values and has no population sample
/// behind it. Rank labels ("Chad", "Giga Chad", tiers) and percentile-of-people
/// claims imply a calibrated ranking that does not exist, so each one is
/// asserted absent here.
void main() {
  group('LooksmaxTier vocabulary', () {
    test('no band claims a population rank', () {
      const banned = [
        'chad',
        'tier',
        'league',
        'godlike',
        'god',
        'elite',
        'apex',
        'superior',
      ];

      for (final tier in LooksmaxTier.values) {
        for (final text in [tier.displayName, tier.badgeLabel, tier.description]) {
          final lower = text.toLowerCase();
          for (final word in banned) {
            expect(
              lower.contains(word),
              isFalse,
              reason: '"$text" still claims a rank via "$word"',
            );
          }
        }
      }
    });

    test('band labels describe agreement with reference proportions', () {
      for (final tier in LooksmaxTier.values) {
        expect(tier.displayName.toLowerCase(), contains('reference'));
      }
    });

    test('fromScore returns a band for every score in range', () {
      for (var score = 0.0; score <= 10.0; score += 0.1) {
        expect(LooksmaxTierExtension.fromScore(score), isA<LooksmaxTier>());
      }
    });
  });

  group('PslRatingDetailScreen label', () {
    late Directory tempDir;
    late File dummyImage;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tempDir = Directory.systemTemp.createTempSync('psl_tier_guard_');
      dummyImage = File('${tempDir.path}/face.png')
        ..writeAsBytesSync(List<int>.filled(64, 0));
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    testWidgets('shows the tier the scan stored, not a derived rank',
        (tester) async {
      final entry = LookPhotoEntry(
        id: 'tier-1',
        imagePath: dummyImage.path,
        createdAt: DateTime(2026, 5, 1),
        overallScore: 8.4,
        summary: 'Measured',
        recommendations: const [],
        symmetryScore: 8.0,
        aestheticTier: 'Mostly near reference proportions',
        archetype: 'Balanced width, even thirds',
      );

      await tester.pumpWidget(
        MaterialApp(home: PslRatingDetailScreen(lookEntry: entry)),
      );
      await tester.pump();

      expect(find.text('Mostly near reference proportions'), findsOneWidget);
      for (final banned in const ['Chad', 'Tier', 'League', 'Percentile']) {
        expect(
          find.textContaining(RegExp(RegExp.escape(banned), caseSensitive: false)),
          findsNothing,
          reason: '"$banned" is a rank claim with no calibration behind it',
        );
      }
    });
  });
}
