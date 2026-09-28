// lib/features/looksmaxing/presentation/widgets/gemini_avatar_face_scanner.dart

import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Premium, minimal biometric face-verification viewport overlay.
///
/// Complies with biometric face-verification specifications:
/// - Clean, unobstructed camera feed (NO dark aperture vignette, NO giant oval cutout).
/// - Zero polygon/wireframe face meshes or artificial facial lines over the user's real face.
/// - Thin, subtle circular face guide around the user's face in restrained lavender/purple.
/// - Compact dark translucent status pill with subtle indicator dot for head-turn prompts.
/// - Minimal, subtle "Hold still" status badge and smooth check transitions.
class GeminiAvatarFaceScanner extends StatefulWidget {
  final double yawOffset; // -1.0 (left) to +1.0 (right)
  final double pitchOffset; // -1.0 (up) to +1.0 (down)
  final bool isTracking;
  final String statusText;
  final String? instruction;
  final double progress; // 0.0 to 1.0
  final int activeStep; // 0: front, 1: left, 2: right, 3: analyzing
  final Set<int> completedSteps;
  final bool showTopStatusPill;

  const GeminiAvatarFaceScanner({
    super.key,
    this.yawOffset = 0.0,
    this.pitchOffset = 0.0,
    this.isTracking = true,
    this.statusText = "Position face in circle",
    this.instruction,
    this.progress = 0.0,
    this.activeStep = 0,
    this.completedSteps = const {},
    this.showTopStatusPill = true,
  });

  @override
  State<GeminiAvatarFaceScanner> createState() => _GeminiAvatarFaceScannerState();
}

class _GeminiAvatarFaceScannerState extends State<GeminiAvatarFaceScanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breatheController;

  @override
  void initState() {
    super.initState();
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _breatheController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTurnLeft = widget.activeStep == 1 || widget.yawOffset < -0.15;
    final isTurnRight = widget.activeStep == 2 || widget.yawOffset > 0.15;
    final isAnalyzing = widget.activeStep == 3;
    final isHoldStill = widget.statusText.toLowerCase().contains("hold still");

    return AnimatedBuilder(
      animation: _breatheController,
      builder: (context, child) {
        return Stack(
          fit: StackFit.expand,
          children: [
            // 1. Subtle, Minimal Circular Biometric Face Guide
            CustomPaint(
              painter: MinimalCircularFaceGuidePainter(
                breatheValue: _breatheController.value,
                progress: widget.progress,
                activeStep: widget.activeStep,
                completedSteps: widget.completedSteps,
                isAnalyzing: isAnalyzing,
              ),
            ),

            // 2. Compact Directional Head-Turn Pill (Over/Near lower-mid area)
            if ((isTurnLeft || isTurnRight) && !isAnalyzing)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: Center(
                  child: _buildHeadTurnPill(isLeft: isTurnLeft),
                ),
              ),

            // 3. Subtle "Hold still" Status Indicator
            if (isHoldStill && !isAnalyzing && !isTurnLeft && !isTurnRight)
              Positioned(
                left: 0,
                right: 0,
                bottom: 22,
                child: Center(
                  child: _buildHoldStillBadge(),
                ),
              ),

            // 4. Subtle Analyzing / Uploading Transition Indicator
            if (isAnalyzing)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: Center(
                  child: _buildAnalyzingPill(),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeadTurnPill({required bool isLeft}) {
    final isStepDone = isLeft
        ? widget.completedSteps.contains(1)
        : widget.completedSteps.contains(2);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isStepDone
              ? const Color(0xFF22C55E).withValues(alpha: 0.8)
              : Colors.white.withValues(alpha: 0.16),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Status indicator dot or subtle checkmark
          if (isStepDone)
            const Icon(
              Icons.check_rounded,
              size: 13,
              color: Color(0xFF22C55E),
            )
          else
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                color: Colors.white70,
                shape: BoxShape.circle,
              ),
            ),
          const SizedBox(width: 8),
          Text(
            isLeft ? "← TURN LEFT" : "TURN RIGHT →",
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHoldStillBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white24,
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: Colors.white.withValues(
                alpha: 0.5 + 0.5 * _breatheController.value,
              ),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 7),
          const Text(
            "HOLD STILL",
            style: TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnalyzingPill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white24,
          width: 1.0,
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: Colors.white,
            ),
          ),
          SizedBox(width: 9),
          Text(
            "ANALYZING BIOMETRICS...",
            style: TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// Draws a thin, subtle circular guide around the user's face.
///
/// Features:
/// - Precise circular ring in restrained lavender/purple.
/// - Unobstructed center aperture: real face remains 100% visible.
/// - Subtle 3-segment progress indicator along the outer circle track.
/// - Zero polygon/wireframe face meshes and zero sci-fi HUD clutter.
class MinimalCircularFaceGuidePainter extends CustomPainter {
  final double breatheValue;
  final double progress;
  final int activeStep;
  final Set<int> completedSteps;
  final bool isAnalyzing;

  MinimalCircularFaceGuidePainter({
    required this.breatheValue,
    required this.progress,
    required this.activeStep,
    required this.completedSteps,
    required this.isAnalyzing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.44);
    // Subtle circular guide: responsive radius (expanded so user face fits comfortably)
    final radius = (math.min(size.width, size.height) * 0.41).clamp(130.0, 175.0);

    // 1. Base Subtle Circular Guide Track
    final baseGuidePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(center, radius, baseGuidePaint);

    // 2. Subtle Accent Breathing Ring
    final accentOpacity = (0.28 + (0.16 * breatheValue)).clamp(0.0, 1.0);
    final accentPaint = Paint()
      ..color = Colors.white.withValues(alpha: accentOpacity * 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(center, radius, accentPaint);

    // Small 4-point subtle biometric alignment notches (Top, Bottom, Left, Right)
    const notchLen = 6.0;
    final notchPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35 + (0.25 * breatheValue))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;

    // Top notch
    canvas.drawLine(
      Offset(center.dx, center.dy - radius - 3),
      Offset(center.dx, center.dy - radius - 3 - notchLen),
      notchPaint,
    );
    // Bottom notch
    canvas.drawLine(
      Offset(center.dx, center.dy + radius + 3),
      Offset(center.dx, center.dy + radius + 3 + notchLen),
      notchPaint,
    );
    // Left notch
    canvas.drawLine(
      Offset(center.dx - radius - 3, center.dy),
      Offset(center.dx - radius - 3 - notchLen, center.dy),
      notchPaint,
    );
    // Right notch
    canvas.drawLine(
      Offset(center.dx + radius + 3, center.dy),
      Offset(center.dx + radius + 3 + notchLen, center.dy),
      notchPaint,
    );

    // 3. Subtle 3-Segment Progress Tracking Arc (Center, Left, Right)
    const gapAngle = 0.22;
    const sweepAngle = ((2 * math.pi) / 3) - gapAngle;

    final startAngles = [
      -math.pi / 2 - (sweepAngle / 2),
      -math.pi / 2 + (2 * math.pi / 3) - (sweepAngle / 2),
      -math.pi / 2 + (4 * math.pi / 3) - (sweepAngle / 2),
    ];

    final progressRect = Rect.fromCircle(center: center, radius: radius + 4);

    for (int i = 0; i < 3; i++) {
      final startAngle = startAngles[i];
      final isDone = completedSteps.contains(i);
      final isActive = activeStep == i;

      if (isDone) {
        final completedPaint = Paint()
          ..color = const Color(0xFF22C55E)
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawArc(progressRect, startAngle, sweepAngle, false, completedPaint);
      } else if (isActive && !isAnalyzing) {
        final frac = progress.clamp(0.08, 1.0);
        final activePaint = Paint()
          ..color = Colors.white.withValues(alpha: 0.70 + (0.25 * breatheValue))
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawArc(progressRect, startAngle, sweepAngle * frac, false, activePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant MinimalCircularFaceGuidePainter oldDelegate) {
    return oldDelegate.breatheValue != breatheValue ||
        oldDelegate.progress != progress ||
        oldDelegate.activeStep != activeStep ||
        oldDelegate.completedSteps != completedSteps ||
        oldDelegate.isAnalyzing != isAnalyzing;
  }
}
