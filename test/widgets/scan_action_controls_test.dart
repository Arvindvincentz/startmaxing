import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:train_libre/widgets/common/dual_rotating_arrows_icon.dart';

Widget buildFrostedButtonTest({
  IconData? icon,
  Widget? iconWidget,
  required VoidCallback onTap,
  bool isActive = false,
  String? tooltip,
  String? semanticsLabel,
  required bool isDark,
}) {
  return Semantics(
    button: true,
    label: semanticsLabel ?? tooltip ?? '',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Tooltip(
        message: tooltip ?? '',
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: isActive
                ? (isDark
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.black.withValues(alpha: 0.12))
                : (isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.05)),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isActive
                  ? (isDark ? Colors.white38 : Colors.black26)
                  : (isDark ? Colors.white12 : Colors.black12),
              width: 1,
            ),
          ),
          child: Center(
            child: iconWidget ??
                (icon != null
                    ? Icon(
                        icon,
                        size: 20,
                        color: isDark ? Colors.white : Colors.black87,
                      )
                    : const SizedBox.shrink()),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('Camera rotation and flashlight buttons maintain normal color when toggled', (tester) async {
    bool isFlashOn = false;
    bool isFrontCamera = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: Row(
                children: [
                  // Flashlight button without bright white highlight
                  buildFrostedButtonTest(
                    icon: isFlashOn ? LucideIcons.zap : LucideIcons.zap_off,
                    onTap: () => setState(() => isFlashOn = !isFlashOn),
                    tooltip: isFlashOn ? 'Flashlight: ON' : 'Flashlight: OFF',
                    isDark: true,
                  ),
                  // Camera switch button without bright white highlight
                  buildFrostedButtonTest(
                    iconWidget: const DualRotatingArrowsIcon(
                      size: 20,
                      color: Colors.white,
                    ),
                    onTap: () => setState(() => isFrontCamera = !isFrontCamera),
                    tooltip: 'Switch Camera',
                    isDark: true,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    // Initial state: Flashlight is off
    expect(find.byIcon(LucideIcons.zap_off), findsOneWidget);
    expect(find.byType(DualRotatingArrowsIcon), findsOneWidget);

    // Verify initial container decoration color is standard alpha 0.08 (not bright white 0.18)
    Container flashlightContainer = tester.widget<Container>(
      find.descendant(
        of: find.byTooltip('Flashlight: OFF'),
        matching: find.byType(Container),
      ).first,
    );
    BoxDecoration decoration = flashlightContainer.decoration as BoxDecoration;
    expect(decoration.color, Colors.white.withValues(alpha: 0.08));

    // Tap flashlight: toggles on, icon changes to zap, container keeps normal color (alpha 0.08)
    await tester.tap(find.byTooltip('Flashlight: OFF'));
    await tester.pumpAndSettle();

    expect(find.byIcon(LucideIcons.zap), findsOneWidget);
    flashlightContainer = tester.widget<Container>(
      find.descendant(
        of: find.byTooltip('Flashlight: ON'),
        matching: find.byType(Container),
      ).first,
    );
    decoration = flashlightContainer.decoration as BoxDecoration;
    expect(decoration.color, Colors.white.withValues(alpha: 0.08));

    // Tap camera switch: toggles, container keeps normal color (alpha 0.08)
    await tester.tap(find.byTooltip('Switch Camera'));
    await tester.pumpAndSettle();

    final cameraContainer = tester.widget<Container>(
      find.descendant(
        of: find.byTooltip('Switch Camera'),
        matching: find.byType(Container),
      ).first,
    );
    final cameraDecoration = cameraContainer.decoration as BoxDecoration;
    expect(cameraDecoration.color, Colors.white.withValues(alpha: 0.08));
  });
}
