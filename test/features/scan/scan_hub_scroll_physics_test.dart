import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/scan/presentation/scan_hub_screen.dart';

void main() {
  group('Scan Hub Stabilization & Scroll Physics', () {
    testWidgets('ScanHubScreen locks vertical scroll movement with NeverScrollableScrollPhysics',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ScanHubScreen(),
          ),
        ),
      );

      final scrollViewFinder = find.byType(SingleChildScrollView);
      expect(scrollViewFinder, findsOneWidget);

      final SingleChildScrollView scrollView = tester.widget(scrollViewFinder);
      expect(scrollView.physics, isA<NeverScrollableScrollPhysics>());
    });

    testWidgets('Face scan empty tray shows only No Face Scans Yet without extra buttons or description',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ScanHubScreen(),
          ),
        ),
      );

      // Switch to Face tab
      final faceTabFinder = find.text('Face');
      expect(faceTabFinder, findsOneWidget);
      await tester.tap(faceTabFinder);
      await tester.pump(const Duration(milliseconds: 300));

      // Verify "No Face Scans Yet" appears
      expect(find.text('No Face Scans Yet'), findsOneWidget);

      // Verify no description or Take Scan button appears
      expect(find.text('Take Scan'), findsNothing);
      expect(
        find.text('Track symmetry and aesthetics over time with biometric scanning.'),
        findsNothing,
      );
    });

    testWidgets('Meal scan empty tray shows only No Meal Scans Yet', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ScanHubScreen(initialTab: ScanTabMode.meal),
          ),
        ),
      );

      // Verify "No Meal Scans Yet" appears in meal tab when empty
      expect(find.text('No Meal Scans Yet'), findsOneWidget);
    });
  });
}
