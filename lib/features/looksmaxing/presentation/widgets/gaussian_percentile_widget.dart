// lib/features/looksmaxing/presentation/widgets/gaussian_percentile_widget.dart

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../util/design_constants.dart';
import '../../domain/models/looksmax_tier.dart';

class GaussianPercentileWidget extends StatelessWidget {
  final double score; // e.g. 7.8
  final double? customPercentile; // optional override (0 to 100)
  final Color? accentColor;

  const GaussianPercentileWidget({
    super.key,
    required this.score,
    this.customPercentile,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = accentColor ?? const Color(0xFF8B5CF6);
    final percentile = customPercentile ?? LooksmaxTierExtension.calculatePercentile(score);

    return Container(
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.15),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(LucideIcons.chart_spline, size: 16, color: primary),
              const SizedBox(width: 8),
              Text(
                "SCORE DISTRIBUTION (MODELLED)".toUpperCase(),
                style: TextStyle(
                  color: primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: primary.withValues(alpha: 0.4)),
                ),
                child: Text(
                  // Modelled, not a measured population percentile.
                  "MODELLED: ABOVE ${percentile.toStringAsFixed(1)}%",
                  style: TextStyle(
                    color: primary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Bell curve canvas
          SizedBox(
            height: 120,
            child: CustomPaint(
              painter: _GaussianCurvePainter(
                percentile: percentile / 100.0,
                accentColor: primary,
                isDark: isDark,
              ),
            ),
          ),

          const SizedBox(height: 8),
          Center(
            child: Text(
              // Modelled, not measured: there is no population sample behind
              // this number, so it must not claim to describe one.
              "Modelled position on the 0–10 proportion-agreement scale: above ${percentile.toStringAsFixed(1)}% of a normal score curve",
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GaussianCurvePainter extends CustomPainter {
  final double percentile; // 0.0 to 1.0
  final Color accentColor;
  final bool isDark;

  _GaussianCurvePainter({
    required this.percentile,
    required this.accentColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Normal curve bounds
    const minZ = -3.0;
    const maxZ = 3.0;
    const stepCount = 120;

    double gaussian(double z) => math.exp(-0.5 * z * z);

    final points = <Offset>[];
    for (int i = 0; i <= stepCount; i++) {
      final t = i / stepCount;
      final z = minZ + t * (maxZ - minZ);
      final yNorm = gaussian(z); // 0.0 to 1.0 peak
      final px = t * w;
      final py = h - (yNorm * (h - 26)) - 10;
      points.add(Offset(px, py));
    }

    // Draw baseline
    final baselinePaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.12)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, h - 10), Offset(w, h - 10), baselinePaint);

    // Build shaded area path up to user percentile
    final userT = percentile.clamp(0.02, 0.98);
    final userX = userT * w;

    final fillPath = Path();
    fillPath.moveTo(0, h - 10);

    Offset? userPinPoint;
    for (int i = 0; i < points.length; i++) {
      final p = points[i];
      if (p.dx <= userX) {
        fillPath.lineTo(p.dx, p.dy);
        userPinPoint = p;
      } else {
        break;
      }
    }
    if (userPinPoint != null) {
      fillPath.lineTo(userPinPoint.dx, h - 10);
    }
    fillPath.close();

    // Gradient fill under curve
    final fillGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        accentColor.withValues(alpha: 0.35),
        accentColor.withValues(alpha: 0.05),
      ],
    );
    final fillPaint = Paint()
      ..shader = fillGradient.createShader(Rect.fromLTWH(0, 0, userX, h));
    canvas.drawPath(fillPath, fillPaint);

    // Draw full curve line
    final curvePath = Path();
    curvePath.moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      curvePath.lineTo(points[i].dx, points[i].dy);
    }
    final curvePaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    canvas.drawPath(curvePath, curvePaint);

    // Draw illuminated portion of curve up to userX
    final litPath = Path();
    litPath.moveTo(points.first.dx, points.first.dy);
    for (final p in points) {
      if (p.dx <= userX) {
        litPath.lineTo(p.dx, p.dy);
      } else {
        break;
      }
    }
    final litPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(litPath, litPaint);

    // Draw user pin indicator
    if (userPinPoint != null) {
      // Vertical beacon line
      final beaconPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.7)
        ..strokeWidth = 1.5;
      canvas.drawLine(userPinPoint, Offset(userPinPoint.dx, h - 10), beaconPaint);

      // Glowing dot
      final glowPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawCircle(userPinPoint, 6, glowPaint);

      final dotPaint = Paint()..color = accentColor;
      canvas.drawCircle(userPinPoint, 3.5, dotPaint);

      final centerDot = Paint()..color = Colors.white;
      canvas.drawCircle(userPinPoint, 1.5, centerDot);
    }
  }

  @override
  bool shouldRepaint(covariant _GaussianCurvePainter oldDelegate) {
    return oldDelegate.percentile != percentile ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.isDark != isDark;
  }
}
