// test/features/diary/presentation/diary_placeholder_gate_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/diary/presentation/diary_screen.dart';

/// Regression guard for the fabricated food/water rows on an empty current day.
///
/// The diary cards used to substitute a sample meal (250 kcal) and 250 ml of
/// water whenever `hasDataForSelectedDate` was false. On today the surrounding
/// Skeletonizer is disabled, so those invented values rendered as real entries.
/// The placeholder is only legitimate when the skeleton is masking it.
void main() {
  group('shouldShowDiaryPlaceholders', () {
    test('today with no data and the skeleton disabled shows nothing', () {
      expect(
        shouldShowDiaryPlaceholders(hasData: false, skeletonEnabled: false),
        isFalse,
      );
    });

    test('an older empty day with the skeleton enabled may show placeholders',
        () {
      expect(
        shouldShowDiaryPlaceholders(hasData: false, skeletonEnabled: true),
        isTrue,
      );
    });

    test('a day with real data never shows placeholders', () {
      expect(
        shouldShowDiaryPlaceholders(hasData: true, skeletonEnabled: false),
        isFalse,
      );
      expect(
        shouldShowDiaryPlaceholders(hasData: true, skeletonEnabled: true),
        isFalse,
      );
    });
  });
}
