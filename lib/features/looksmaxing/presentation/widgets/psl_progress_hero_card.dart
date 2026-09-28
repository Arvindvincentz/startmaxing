// lib/features/looksmaxing/presentation/widgets/psl_progress_hero_card.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../../services/haptic_feedback_service.dart';
import '../../../challenges/data/pvp_challenge_service.dart';
import '../../../challenges/presentation/challenges_sheet.dart';
import '../../data/look_photo_service.dart';
import '../../../scan/presentation/scan_hub_screen.dart';
import 'segmented_equalizer_bar.dart';

/// Top PSL Progress Hero Card displayed prominently at the top of the Home/Diary screen.
///
/// Merges the PSL metrics card and the narrower Challenges pill into one seamless,
/// cohesive card container matching the user's reference design.
class PslProgressHeroCard extends StatefulWidget {
  final bool showChallenges;

  const PslProgressHeroCard({
    super.key,
    this.showChallenges = true,
  });

  @override
  State<PslProgressHeroCard> createState() => _PslProgressHeroCardState();
}

class _PslProgressHeroCardState extends State<PslProgressHeroCard> {
  final GlobalKey _topKey = GlobalKey();
  double _topHeight = 84.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureTop());
  }

  void _measureTop() {
    final ctx = _topKey.currentContext;
    if (ctx != null) {
      final renderBox = ctx.findRenderObject() as RenderBox?;
      if (renderBox != null && renderBox.hasSize) {
        final h = renderBox.size.height;
        if ((h - _topHeight).abs() > 0.5) {
          setState(() {
            _topHeight = h;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ListenableBuilder(
      listenable: LookPhotoService.instance,
      builder: (context, _) {
        final latest = LookPhotoService.instance.latestEntry;

        // Scaled to 0-100 for display. This is the proportion-agreement index
        // from the last scan, not a PSL rating: it says how close the measured
        // proportions sat to reference values, and it is not comparable with the
        // internet PSL scale even though it is shown on 0-100.
        //
        // The "Potential" figure that used to sit beside it is gone. It was
        // `overall + (10-skin)*0.2 + (10-grooming)*0.2 + (10-jaw)*0.3`, i.e. the
        // current score plus a bonus for how far below 10 the other scores were,
        // presented as a predicted rating. It also depended on the jawline and
        // grooming scores, neither of which had a measurement behind it.
        final bool hasScan = latest != null;
        final double? pslScore = hasScan ? (latest.overallScore * 10) : null;
        final int? pslInt = pslScore?.round();
        final int? symmetryInt = hasScan && latest.symmetryScore != null
            ? (latest.symmetryScore! * 10).round()
            : null;

        // Resolve avatar: only display recent scanned face image if available; otherwise show biometric placeholder
        final bool hasRecentScan = latest != null && File(latest.imagePath).existsSync();
        final ImageProvider? avatarImage = hasRecentScan ? FileImage(File(latest.imagePath)) : null;

        const Color primaryBlue = Color(0xFF3897F0);
        const Color trackBg = Color(0xFF22262E);
        final Color cardBg = isDark ? const Color(0xFF14171D) : Colors.white;
        final Color borderColor = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06);

        // Top Section: PSL Metrics Row
        Widget buildTopSection() {
          return InkWell(
            key: _topKey,
            borderRadius: BorderRadius.circular(22),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const ScanHubScreen(initialTab: ScanTabMode.face),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 14.0, 16.0, 12.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // User Avatar: strictly shows recent scanned photo if present; otherwise an intuitive face scan reticle placeholder
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: primaryBlue.withValues(alpha: 0.4),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: primaryBlue.withValues(alpha: 0.15),
                          blurRadius: 10,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11.5),
                      child: avatarImage != null
                          ? Image(
                              image: avatarImage,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: isDark ? const Color(0xFF181B22) : const Color(0xFFE5E7EB),
                                child: Center(
                                  child: Icon(
                                    LucideIcons.scan_face,
                                    size: 24,
                                    color: primaryBlue.withValues(alpha: 0.85),
                                  ),
                                ),
                              ),
                            )
                          : Container(
                              color: isDark ? const Color(0xFF181B22) : const Color(0xFFE5E7EB),
                              child: Center(
                                child: Icon(
                                  LucideIcons.scan_face,
                                  size: 24,
                                  color: primaryBlue.withValues(alpha: 0.85),
                                ),
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(width: 14),

                  // Proportion and symmetry readings + Equalizer Bar
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Top Row: Labels + Scores + Divider
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Proportion',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: isDark
                                        ? const Color(0xFF8E8E93)
                                        : const Color(0xFF6B7280),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  pslInt != null ? '$pslInt' : '--',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 22,
                                    height: 1.1,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              width: 1,
                              height: 26,
                              margin: const EdgeInsets.symmetric(horizontal: 14),
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.12)
                                  : Colors.black.withValues(alpha: 0.1),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Symmetry',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: isDark
                                        ? const Color(0xFF8E8E93)
                                        : const Color(0xFF6B7280),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  symmetryInt != null ? '$symmetryInt' : '--',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 22,
                                    height: 1.1,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),

                        const SizedBox(height: 8),

                        // 14-Segment Equalizer Bar
                        SegmentedEqualizerBar(
                          value: pslScore != null
                              ? (pslScore / 100.0).clamp(0.0, 1.0)
                              : 0.0,
                          height: 11,
                          segmentCount: 14,
                          activeColor: primaryBlue,
                          inactiveColor: trackBg,
                          borderRadius: 2.5,
                          segmentSpacing: 2.5,
                          enableGlow: true,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 10),

                  // Clickable Right Arrow Chevron
                  Icon(
                    LucideIcons.chevron_right,
                    size: 20,
                    color: isDark ? const Color(0xFF8E8E93) : const Color(0xFFA1A1AA),
                  ),
                ],
              ),
            ),
          );
        }

        // If not showing challenges, just return standalone top card
        if (!widget.showChallenges) {
          return Container(
            margin: const EdgeInsets.only(bottom: 14.0),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: buildTopSection(),
          );
        }

        // Merged Composite Card with Narrower Challenges Section
        const double inset = 15.0;

        return ListenableBuilder(
          listenable: PvPChallengeService.instance,
          builder: (context, _) {
            final pvp = PvPChallengeService.instance;
            final activeChallenges = pvp.activeChallenges.length;
            final pendingInvites = pvp.pendingInvites.length;

            // Trigger re-measure if needed
            WidgetsBinding.instance.addPostFrameCallback((_) => _measureTop());

            return Container(
              margin: const EdgeInsets.only(bottom: 16.0),
              child: CustomPaint(
                painter: _MergedCardPainter(
                  backgroundColor: cardBg,
                  borderColor: borderColor,
                  borderWidth: 1.0,
                  topHeight: _topHeight,
                  inset: inset,
                  rTop: 22.0,
                  rOverhang: 15.0,
                  rBottom: 22.0,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. Top PSL Section (Full width)
                    buildTopSection(),

                    // 2. Bottom Challenges Row (narrower width, inset by 15px each side).
                    // Sole card in this area per design; "Daily Missions" opens exclusively
                    // from the streak flame icon in the top right header.
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: inset),
                      child: _HeroEntryRow(
                        isDark: isDark,
                        icon: LucideIcons.swords,
                        title: 'Challenges',
                        subtitle: activeChallenges > 0
                            ? '$activeChallenges in progress'
                            : (pendingInvites > 0
                                ? '$pendingInvites invite${pendingInvites == 1 ? '' : 's'} waiting'
                                : 'Challenge a friend to a 1v1 duel'),
                        trailing: '${activeChallenges + pendingInvites}',
                        onTap: () {
                          HapticFeedbackService.instance.lightImpact();
                          ChallengesSheet.showPvPDuels(context);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// A single tappable row in the hero card's lower section, used for the
/// "Challenges" entry.
class _HeroEntryRow extends StatelessWidget {
  final bool isDark;
  final IconData icon;
  final String title;
  final String subtitle;
  final String trailing;
  final VoidCallback onTap;

  const _HeroEntryRow({
    required this.isDark,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const Color tint = Color(0xFF3897F0);

    return InkWell(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(22)),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tint.withValues(alpha: isDark ? 0.14 : 0.10),
                border: Border.all(
                  color: tint.withValues(alpha: isDark ? 0.4 : 0.3),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: tint.withValues(alpha: isDark ? 0.22 : 0.1),
                    blurRadius: 8,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
              child: Center(
                child: Icon(icon, size: 17, color: tint),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: isDark
                          ? const Color(0xFF9CA3AF)
                          : const Color(0xFF6B7280),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              trailing,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              LucideIcons.chevron_right,
              size: 16,
              color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom painter that draws the unified composite shape of the merged PSL + Challenges card.
///
/// Features a full-width top card with rounded corners, an overhang with inward corner curves,
/// and a narrower bottom challenges pill seamlessly joined with no horizontal dividing line.
class _MergedCardPainter extends CustomPainter {
  final Color backgroundColor;
  final Color borderColor;
  final double borderWidth;
  final double topHeight;
  final double inset;
  final double rTop;
  final double rOverhang;
  final double rBottom;

  const _MergedCardPainter({
    required this.backgroundColor,
    required this.borderColor,
    this.borderWidth = 1.0,
    required this.topHeight,
    this.inset = 15.0,
    this.rTop = 22.0,
    this.rOverhang = 15.0,
    this.rBottom = 22.0,
  });

  Path _buildPath(Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path();

    // 1. Top-left starting point after curve
    path.moveTo(rTop, 0);

    // 2. Top horizontal edge
    path.lineTo(w - rTop, 0);

    // 3. Top-right corner
    path.arcToPoint(Offset(w, rTop), radius: Radius.circular(rTop), clockwise: true);

    // 4. Right vertical edge of top card down to overhang
    path.lineTo(w, topHeight - rOverhang);

    // 5. Overhang curve inward to meet narrower challenges pill
    path.arcToPoint(
      Offset(w - inset, topHeight),
      radius: Radius.circular(rOverhang),
      clockwise: true,
    );

    // 6. Right vertical edge of challenges pill down to bottom-right corner
    path.lineTo(w - inset, h - rBottom);

    // 7. Bottom-right corner of challenges pill
    path.arcToPoint(
      Offset(w - inset - rBottom, h),
      radius: Radius.circular(rBottom),
      clockwise: true,
    );

    // 8. Bottom horizontal edge of challenges pill
    path.lineTo(inset + rBottom, h);

    // 9. Bottom-left corner of challenges pill
    path.arcToPoint(
      Offset(inset, h - rBottom),
      radius: Radius.circular(rBottom),
      clockwise: true,
    );

    // 10. Left vertical edge of challenges pill up to topHeight
    path.lineTo(inset, topHeight);

    // 11. Overhang curve outward to meet top card left edge
    path.arcToPoint(
      Offset(0, topHeight - rOverhang),
      radius: Radius.circular(rOverhang),
      clockwise: true,
    );

    // 12. Left vertical edge of top card up to top-left corner
    path.lineTo(0, rTop);

    // 13. Top-left corner
    path.arcToPoint(Offset(rTop, 0), radius: Radius.circular(rTop), clockwise: true);

    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildPath(size);

    // Fill background
    final fillPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    // Stroke border
    final strokePaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth;
    canvas.drawPath(path, strokePaint);

    // Center hairline separator between top PSL card and Challenges section
    final w = size.width;
    canvas.drawLine(
      Offset(inset, topHeight),
      Offset(w - inset, topHeight),
      strokePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _MergedCardPainter oldDelegate) {
    return oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.borderWidth != borderWidth ||
        oldDelegate.topHeight != topHeight ||
        oldDelegate.inset != inset;
  }
}
