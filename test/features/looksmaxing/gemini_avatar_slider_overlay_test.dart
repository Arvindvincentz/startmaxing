import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/presentation/widgets/gemini_avatar_slider_overlay.dart';

void main() {
  Widget buildSubject({
    required GeminiVerificationPhase phase,
    double normalizedYaw = 0.0,
    bool isStepVerified = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: GeminiAvatarSliderOverlay(
            phase: phase,
            normalizedYaw: normalizedYaw,
            isTargetReached: false,
            isHoldingStill: false,
            isStepVerified: isStepVerified,
          ),
        ),
      ),
    );
  }

  group('GeminiAvatarSliderOverlay Directional Arrow Logic', () {
    testWidgets('turnRight points right (arrow_right)', (tester) async {
      await tester.pumpWidget(buildSubject(phase: GeminiVerificationPhase.turnRight));
      expect(find.byIcon(LucideIcons.arrow_right), findsOneWidget);
      expect(find.byIcon(LucideIcons.arrow_left), findsNothing);
    });

    testWidgets('returnCenterFromRight points left (arrow_left) back towards center', (tester) async {
      await tester.pumpWidget(buildSubject(phase: GeminiVerificationPhase.returnCenterFromRight));
      expect(find.byIcon(LucideIcons.arrow_left), findsOneWidget);
      expect(find.byIcon(LucideIcons.arrow_right), findsNothing);
    });

    testWidgets('turnLeft points left (arrow_left)', (tester) async {
      await tester.pumpWidget(buildSubject(phase: GeminiVerificationPhase.turnLeft));
      expect(find.byIcon(LucideIcons.arrow_left), findsOneWidget);
      expect(find.byIcon(LucideIcons.arrow_right), findsNothing);
    });

    testWidgets('returnCenterFromLeft points right (arrow_right) back towards center', (tester) async {
      await tester.pumpWidget(buildSubject(phase: GeminiVerificationPhase.returnCenterFromLeft));
      expect(find.byIcon(LucideIcons.arrow_right), findsOneWidget);
      expect(find.byIcon(LucideIcons.arrow_left), findsNothing);
    });

    testWidgets('verified step displays checkmark instead of arrow', (tester) async {
      await tester.pumpWidget(
        buildSubject(
          phase: GeminiVerificationPhase.turnRight,
          isStepVerified: true,
        ),
      );
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.byIcon(LucideIcons.arrow_right), findsNothing);
      expect(find.byIcon(LucideIcons.arrow_left), findsNothing);
    });
  });
}
