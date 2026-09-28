// lib/features/looksmaxing/presentation/widgets/segmented_equalizer_bar.dart

import 'package:flutter/material.dart';

class SegmentedEqualizerBar extends StatelessWidget {
  final double value; // 0.0 to 1.0
  final int segmentCount;
  final Color? activeColor;
  final Color? inactiveColor;
  final double height;
  final double segmentSpacing;
  final double borderRadius;
  final bool enableGlow;

  const SegmentedEqualizerBar({
    super.key,
    required this.value,
    this.segmentCount = 16,
    this.activeColor,
    this.inactiveColor,
    this.height = 16.0,
    this.segmentSpacing = 3.0,
    this.borderRadius = 2.0,
    this.enableGlow = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final primary = activeColor ?? const Color(0xFF8B5CF6);
    final darkInactive = inactiveColor ?? (isDark ? const Color(0xFF1E222D) : Colors.grey.shade300);

    final clampedValue = value.clamp(0.0, 1.0);
    final activeSegments = (clampedValue * segmentCount).round();

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalSpacing = (segmentCount - 1) * segmentSpacing;
        final segmentWidth = (constraints.maxWidth - totalSpacing) / segmentCount;

        return SizedBox(
          height: height,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(segmentCount, (index) {
              final isActive = index < activeSegments;

              // Color interpolation from primary violet to soft radiant accent near peak
              Color barColor;
              if (isActive) {
                final ratio = index / segmentCount;
                if (ratio > 0.85) {
                  barColor = const Color(0xFFA78BFA); // Soft radiant violet near peak
                } else if (ratio > 0.7) {
                  barColor = const Color(0xFF9066FE); // Harmonized violet
                } else {
                  barColor = primary;
                }
              } else {
                barColor = darkInactive;
              }

              return Container(
                width: segmentWidth,
                height: height,
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: BorderRadius.circular(borderRadius),
                  boxShadow: (isActive && enableGlow)
                      ? [
                          BoxShadow(
                            color: barColor.withValues(alpha: 0.4),
                            blurRadius: 4,
                            spreadRadius: 0.5,
                          ),
                        ]
                      : null,
                ),
              );
            }),
          ),
        );
      },
    );
  }
}
