// lib/widgets/common/dual_rotating_arrows_icon.dart

import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Clean dual semi-circular rotating arrows vector glyph matching
/// reference asset (clockwise circular curved arrows with arrowheads).
class DualRotatingArrowsIcon extends StatelessWidget {
  final double size;
  final Color color;
  final double strokeWidth;

  const DualRotatingArrowsIcon({
    super.key,
    this.size = 20.0,
    required this.color,
    this.strokeWidth = 2.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _DualRotatingArrowsPainter(
          color: color,
          strokeWidth: strokeWidth,
        ),
      ),
    );
  }
}

class _DualRotatingArrowsPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;

  const _DualRotatingArrowsPainter({
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    // Leave room for stroke and arrowheads
    final radius = (size.width - strokeWidth * 2.2) / 2;

    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final arrowPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Arrowhead size scaled to overall glyph size
    final arrowSize = size.width * 0.26;

    // Arc 1: Top-Right clockwise sweep
    // Sweep from -math.pi * 0.90 to -math.pi * 0.14 (approx 140 degrees)
    const startAngle1 = -math.pi * 0.90;
    const sweepAngle1 = math.pi * 0.76;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle1,
      sweepAngle1,
      false,
      arcPaint,
    );

    // Arrowhead 1 at the end of Arc 1
    final endAngle1 = startAngle1 + sweepAngle1;
    final tip1 = Offset(
      center.dx + radius * math.cos(endAngle1),
      center.dy + radius * math.sin(endAngle1),
    );
    // Tangent angle in direction of clockwise rotation is endAngle1 + pi / 2
    _drawArrowHead(canvas, tip1, endAngle1 + math.pi / 2, arrowPaint, arrowSize);

    // Arc 2: Bottom-Left clockwise sweep
    // Sweep from math.pi * 0.10 to math.pi * 0.86 (approx 140 degrees)
    const startAngle2 = math.pi * 0.10;
    const sweepAngle2 = math.pi * 0.76;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle2,
      sweepAngle2,
      false,
      arcPaint,
    );

    // Arrowhead 2 at the end of Arc 2
    final endAngle2 = startAngle2 + sweepAngle2;
    final tip2 = Offset(
      center.dx + radius * math.cos(endAngle2),
      center.dy + radius * math.sin(endAngle2),
    );
    _drawArrowHead(canvas, tip2, endAngle2 + math.pi / 2, arrowPaint, arrowSize);
  }

  void _drawArrowHead(
    Canvas canvas,
    Offset tip,
    double tangentAngle,
    Paint paint,
    double arrowSize,
  ) {
    final path = Path();
    // Triangular arrowhead pointing along tangentAngle
    const spread = 0.50; // spread angle in radians
    final wing1 = Offset(
      tip.dx - arrowSize * math.cos(tangentAngle - spread),
      tip.dy - arrowSize * math.sin(tangentAngle - spread),
    );
    final wing2 = Offset(
      tip.dx - arrowSize * math.cos(tangentAngle + spread),
      tip.dy - arrowSize * math.sin(tangentAngle + spread),
    );

    path.moveTo(tip.dx, tip.dy);
    path.lineTo(wing1.dx, wing1.dy);
    path.lineTo(wing2.dx, wing2.dy);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _DualRotatingArrowsPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
  }
}
