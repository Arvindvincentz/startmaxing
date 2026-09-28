// lib/features/diary/presentation/widgets/photo_progress_placeholder_stack.dart

import 'package:flutter/material.dart';

/// Stacked empty-photo placeholder used behind the "No progress pics yet"
/// text in a photo-progress card.
///
/// Ultra-dark and borderless by design: no strokes, outlines, rims, bevels,
/// or highlights — it should blend into the surrounding dark card rather
/// than read as a distinct frame.
class PhotoProgressPlaceholderStack extends StatelessWidget {
  const PhotoProgressPlaceholderStack({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Slightly lighter than the card background so the stack is visible in
    // dark mode, without any border/stroke to create a hard edge.
    final fillColor = isDark
        ? Colors.white.withValues(alpha: 0.04)
        : Colors.black.withValues(alpha: 0.04);

    Widget tile({required double angle, required double size}) {
      return Transform.rotate(
        angle: angle,
        child: Container(
          width: size,
          height: size * 1.15,
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      );
    }

    return SizedBox(
      width: 90,
      height: 90,
      child: Stack(
        alignment: Alignment.center,
        children: [
          tile(angle: -0.18, size: 60),
          tile(angle: 0.10, size: 60),
          tile(angle: -0.02, size: 62),
        ],
      ),
    );
  }
}
