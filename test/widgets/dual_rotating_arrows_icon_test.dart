import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/widgets/common/dual_rotating_arrows_icon.dart';

void main() {
  testWidgets('DualRotatingArrowsIcon renders cleanly with default and custom properties', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: DualRotatingArrowsIcon(
              size: 24,
              color: Color(0xFF8B5CF6),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(DualRotatingArrowsIcon), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
  });
}
