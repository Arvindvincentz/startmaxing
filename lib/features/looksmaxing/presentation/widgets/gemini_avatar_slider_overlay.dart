// lib/features/looksmaxing/presentation/widgets/gemini_avatar_slider_overlay.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

enum GeminiVerificationPhase {
  ready,
  turnRight,
  returnCenterFromRight,
  turnLeft,
  returnCenterFromLeft,
  uploading,
  complete,
}

/// Interactive head-turn biometric verification slider overlay matching
/// Google Gemini Avatar verification flow from the reference video.
class GeminiAvatarSliderOverlay extends StatelessWidget {
  final GeminiVerificationPhase phase;
  final double normalizedYaw; // -1.0 (left) to +1.0 (right)
  final bool isTargetReached;
  final bool isHoldingStill;
  final bool isStepVerified;
  final double holdStillProgress; // 0.0 to 1.0

  const GeminiAvatarSliderOverlay({
    super.key,
    required this.phase,
    required this.normalizedYaw,
    this.isTargetReached = false,
    this.isHoldingStill = false,
    this.isStepVerified = false,
    this.holdStillProgress = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    if (phase == GeminiVerificationPhase.ready) {
      return const SizedBox.shrink();
    }

    if (phase == GeminiVerificationPhase.uploading) {
      return Center(
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            shape: BoxShape.circle,
          ),
          child: const SizedBox(
            width: 36,
            height: 36,
            child: CircularProgressIndicator(
              strokeWidth: 3.0,
              color: Color(0xFF60A5FA),
            ),
          ),
        ),
      );
    }

    if (phase == GeminiVerificationPhase.complete) {
      return Center(
        child: Container(
          width: 54,
          height: 54,
          decoration: const BoxDecoration(
            color: Color(0xFF22C55E),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_rounded,
            color: Colors.white,
            size: 34,
          ),
        ),
      );
    }

    // Slider Capsule Track width and height
    const double trackWidth = 230.0;
    const double trackHeight = 52.0;
    const double pillSize = 44.0;
    const double maxOffset = (trackWidth - pillSize) / 2 - 4.0;

    // Calculate pill position on track based on physical head rotation.
    // As user turns right, normalizedYaw is positive (0.0 to 1.0), pill slides right (+maxOffset).
    // As user turns left, normalizedYaw is negative (0.0 to -1.0), pill slides left (-maxOffset).
    double pillX = 0.0;
    switch (phase) {
      case GeminiVerificationPhase.turnRight:
      case GeminiVerificationPhase.returnCenterFromRight:
        // As user turns right, normalizedYaw is positive, pill slides right towards right edge
        pillX = (normalizedYaw.clamp(0.0, 1.0) * maxOffset);
        break;
      case GeminiVerificationPhase.turnLeft:
      case GeminiVerificationPhase.returnCenterFromLeft:
        // As user turns left, normalizedYaw is negative, pill slides left towards left edge
        pillX = (normalizedYaw.clamp(-1.0, 0.0) * maxOffset);
        break;
      default:
        pillX = 0.0;
    }

    // Directional arrow inside pill points toward the target direction:
    // - turnRight: points right (arrow_right)
    // - returnCenterFromRight: points left (arrow_left) back to center
    // - turnLeft: points left (arrow_left)
    // - returnCenterFromLeft: points right (arrow_right) back to center
    final isPointingRight = phase == GeminiVerificationPhase.turnRight ||
        phase == GeminiVerificationPhase.returnCenterFromLeft;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1. Horizontal Capsule Track
          Container(
            width: trackWidth,
            height: trackHeight,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.58),
              borderRadius: BorderRadius.circular(trackHeight / 2),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Directional Sliding Pill
                Transform.translate(
                  offset: Offset(pillX, 0),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutQuad,
                    width: pillSize,
                    height: pillSize,
                    decoration: BoxDecoration(
                      color: isStepVerified
                          ? const Color(0xFF22C55E)
                          : (isHoldingStill
                              ? const Color(0xFF1E293B)
                              : const Color(0xFF93C5FD)),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: isStepVerified
                              ? const Color(0xFF22C55E).withValues(alpha: 0.45)
                              : Colors.black.withValues(alpha: 0.30),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Center(
                      child: isStepVerified
                          ? const Icon(
                              Icons.check_rounded,
                              color: Colors.white,
                              size: 26,
                            )
                          : (isHoldingStill
                              ? SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    value: holdStillProgress > 0 ? holdStillProgress : null,
                                    strokeWidth: 2.4,
                                    color: const Color(0xFF60A5FA),
                                  ),
                                )
                              : Icon(
                                  isPointingRight
                                      ? LucideIcons.arrow_right
                                      : LucideIcons.arrow_left,
                                  color: const Color(0xFF0F172A),
                                  size: 22,
                                )),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // 2. "Hold still" Status Pill
          AnimatedOpacity(
            opacity: isHoldingStill && !isStepVerified ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 180),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: const Text(
                'Hold still',
                style: TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
