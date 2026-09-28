import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/coach/presentation/coach_screen.dart';

void main() {
  testWidgets('CoachScreen renders with dark aesthetic theme and icons', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CoachScreen(),
      ),
    );
    await tester.pump();

    // Verify main header and sections are present
    expect(find.text('Your coach'), findsOneWidget);
    expect(find.text('Ask me anything'), findsOneWidget);
    expect(find.text('Learn how to...'), findsOneWidget);

    // Verify guide card titles
    expect(find.text('Improve your overall look'), findsOneWidget);
    expect(find.text('Gain more muscle'), findsOneWidget);
    expect(find.text('Lose body fat'), findsOneWidget);
    expect(find.text('Get clear skin'), findsOneWidget);
    expect(find.text('Sharpen your jawline'), findsOneWidget);

    // Verify dark aesthetic gradient colors on containers
    final containers = tester.widgetList<Container>(find.byType(Container));
    for (final c in containers) {
      if (c.decoration is BoxDecoration) {
        final box = c.decoration as BoxDecoration;
        if (box.gradient is LinearGradient) {
          final gradient = box.gradient as LinearGradient;
          // Gradient colors should be dark aesthetic tones
          for (final color in gradient.colors) {
            expect(color.toARGB32() != 0xFF7C3AED, isTrue, reason: 'Must not use bright violet 0xFF7C3AED');
            expect(color.toARGB32() != 0xFF8B5CF6, isTrue, reason: 'Must not use bright violet 0xFF8B5CF6');
            expect(color.toARGB32() != 0xFF6D28D9, isTrue, reason: 'Must not use bright violet 0xFF6D28D9');
            expect(color.toARGB32() != 0xFF7928CA, isTrue, reason: 'Must not use bright violet 0xFF7928CA');
            expect(color.toARGB32() != 0xFFB800FF, isTrue, reason: 'Must not use bright violet 0xFFB800FF');
          }
        }
      }
    }
  });
}
