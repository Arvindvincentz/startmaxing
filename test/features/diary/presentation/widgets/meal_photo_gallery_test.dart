import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/diary/presentation/widgets/meal_photo_widget.dart';

void main() {
  testWidgets('MealPhotoWidget renders horizontal swipable gallery for multiple photos',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('meal_test_');
    final file1 = File('${tempDir.path}/meal1.jpg')..writeAsBytesSync([1, 2, 3]);
    final file2 = File('${tempDir.path}/meal2.jpg')..writeAsBytesSync([4, 5, 6]);
    final file3 = File('${tempDir.path}/meal3.jpg')..writeAsBytesSync([7, 8, 9]);

    try {
      int? reportedPage;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MealPhotoWidget(
              photoFiles: [file1, file2, file3],
              height: 280,
              onPageChanged: (idx) => reportedPage = idx,
            ),
          ),
        ),
      );

      // Verify horizontal PageView is present
      final pageViewFinder = find.byType(PageView);
      expect(pageViewFinder, findsOneWidget);
      final pageView = tester.widget<PageView>(pageViewFinder);
      expect(pageView.scrollDirection, Axis.horizontal);

      // Verify photo counter badge shows "1 / 3"
      expect(find.text('1 / 3'), findsOneWidget);

      // Verify next chevron is visible
      expect(find.byIcon(LucideIcons.chevron_right), findsOneWidget);

      // Tap next chevron to advance page
      await tester.tap(find.byIcon(LucideIcons.chevron_right));
      await tester.pumpAndSettle();

      expect(reportedPage, 1);
      expect(find.text('2 / 3'), findsOneWidget);

      // Now both left and right chevrons are visible
      expect(find.byIcon(LucideIcons.chevron_left), findsOneWidget);
      expect(find.byIcon(LucideIcons.chevron_right), findsOneWidget);

      // Swipe left-right horizontally using fling gesture
      await tester.fling(pageViewFinder, const Offset(-500, 0), 1000);
      await tester.pumpAndSettle();

      expect(reportedPage, 2);
      expect(find.text('3 / 3'), findsOneWidget);

      // On last page, next chevron is hidden and left chevron remains
      expect(find.byIcon(LucideIcons.chevron_left), findsOneWidget);
      expect(find.byIcon(LucideIcons.chevron_right), findsNothing);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('MealPhotoWidget securely handles non-existent or corrupted files without throwing',
      (tester) async {
    final missingFile1 = File('non_existent_1.jpg');
    final missingFile2 = File('non_existent_2.jpg');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MealPhotoWidget(
            photoFiles: [missingFile1, missingFile2],
            height: 280,
          ),
        ),
      ),
    );

    // Verify it builds without throwing any unhandled exceptions
    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
  });

  testWidgets('MealPhotoWidget single photo renders without pagination controls',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('single_meal_test_');
    final file = File('${tempDir.path}/single.jpg')..writeAsBytesSync([1, 2, 3]);

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MealPhotoWidget(
              photoFile: file,
              height: 280,
            ),
          ),
        ),
      );

      // Single photo: no PageView, no counter pill, no chevrons
      expect(find.byType(PageView), findsNothing);
      expect(find.text('1 / 1'), findsNothing);
      expect(find.byIcon(LucideIcons.chevron_right), findsNothing);
      expect(find.byIcon(LucideIcons.chevron_left), findsNothing);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });
}
