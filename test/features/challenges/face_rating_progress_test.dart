import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/challenges/domain/face_rating_progress.dart';
import 'package:train_libre/features/looksmaxing/domain/models/look_photo_entry.dart';

/// Builds a face scan at [daysAgo] before [now] with the given overall score.
LookPhotoEntry scan({
  required DateTime now,
  required int daysAgo,
  required double score,
  String id = 'scan',
}) {
  return LookPhotoEntry(
    id: '$id-$daysAgo',
    imagePath: '/tmp/$id-$daysAgo.jpg',
    createdAt: now.subtract(Duration(days: daysAgo)),
    overallScore: score,
    symmetryScore: 5,
    skinClarityScore: 5,
    summary: 'summary',
    recommendations: const [],
  );
}

void main() {
  final now = DateTime(2026, 9, 19, 12);
  final startedAt = now.subtract(const Duration(days: 7));

  group('computeFaceRatingProgress', () {
    test('reads as not started with zero or one scan in the window', () {
      expect(
        computeFaceRatingProgress(startedAt: startedAt, entries: const []),
        0.0,
      );
      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [scan(now: now, daysAgo: 1, score: 6.0)],
        ),
        0.0,
      );
    });

    test('scales against the +1.0 point target', () {
      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 6, score: 6.0, id: 'a'),
            scan(now: now, daysAgo: 1, score: 6.5, id: 'b'),
          ],
        ),
        0.5,
      );

      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 6, score: 6.0, id: 'a'),
            scan(now: now, daysAgo: 1, score: 7.0, id: 'b'),
          ],
        ),
        1.0,
      );
    });

    test('clamps a gain larger than the target to 1.0', () {
      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 6, score: 6.0, id: 'a'),
            scan(now: now, daysAgo: 1, score: 9.5, id: 'b'),
          ],
        ),
        1.0,
      );
    });

    test('a lower score never reads as negative progress', () {
      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 6, score: 7.0, id: 'a'),
            scan(now: now, daysAgo: 1, score: 5.0, id: 'b'),
          ],
        ),
        0.0,
      );
    });

    test('ignores scans taken before the challenge started', () {
      // Only one scan falls inside the window, so progress is still zero even
      // though an older scan would otherwise supply a baseline.
      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 30, score: 4.0, id: 'old'),
            scan(now: now, daysAgo: 2, score: 5.0, id: 'new'),
          ],
        ),
        0.0,
      );
    });

    test('uses the best score in the window, not just the latest', () {
      // 6.0 -> 6.8 -> 6.4: the peak inside the window is 6.8.
      expect(
        computeFaceRatingProgress(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 6, score: 6.0, id: 'a'),
            scan(now: now, daysAgo: 3, score: 6.8, id: 'b'),
            scan(now: now, daysAgo: 1, score: 6.4, id: 'c'),
          ],
        ),
        closeTo(0.8, 1e-9),
      );
    });
  });

  group('faceRatingGain', () {
    test('is null until two scans exist in the window', () {
      expect(
        faceRatingGain(
          startedAt: startedAt,
          entries: [scan(now: now, daysAgo: 1, score: 6.0)],
        ),
        isNull,
      );
    });

    test('reports the signed improvement', () {
      expect(
        faceRatingGain(
          startedAt: startedAt,
          entries: [
            scan(now: now, daysAgo: 6, score: 6.0, id: 'a'),
            scan(now: now, daysAgo: 1, score: 6.4, id: 'b'),
          ],
        ),
        closeTo(0.4, 1e-9),
      );
    });
  });
}
