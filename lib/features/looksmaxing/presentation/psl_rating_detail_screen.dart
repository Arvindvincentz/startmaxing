// lib/features/looksmaxing/presentation/psl_rating_detail_screen.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:share_plus/share_plus.dart';

import '../../../services/profile_service.dart';
import '../../../util/design_constants.dart';
import '../../../widgets/common/summary_card.dart';
import '../data/look_photo_service.dart';
import '../domain/models/look_photo_entry.dart';
import '../domain/models/looksmax_tier.dart';
import 'widgets/segmented_equalizer_bar.dart';

/// Screen presenting the detailed breakdown of the last face scan.
///
/// The headline number is the proportion-agreement index scaled to 0-100, not a
/// PSL rating: it reports how close the measured proportions sat to documented
/// reference values and is not comparable with the internet PSL scale. The
/// screen keeps its file name, but nothing on it should read as a rank.
///
/// Designed to match the Ascend Max PSL detail interface (Image 2) while
/// adhering strictly to Startmaxing's design tokens and dark aesthetic.
class PslRatingDetailScreen extends StatelessWidget {
  final LookPhotoEntry? lookEntry;

  const PslRatingDetailScreen({
    super.key,
    this.lookEntry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final latest = lookEntry ?? LookPhotoService.instance.latestEntry;

    if (latest == null) {
      return Scaffold(
        backgroundColor:
            isDark ? const Color(0xFF0D0F14) : const Color(0xFFF9FAFB),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(LucideIcons.arrow_left),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Text('Proportion Scan Breakdown'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  LucideIcons.scan_face,
                  size: 64,
                  color: isDark
                      ? const Color(0xFF8E8E93)
                      : const Color(0xFF6B7280),
                ),
                const SizedBox(height: 16),
                Text(
                  'No face scans yet',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? const Color(0xFF8E8E93)
                        : const Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Scaled to 0-100 for display only. This is the proportion-agreement index
    // from the last scan — how close the measured proportions sat to documented
    // reference values — and it is not a PSL rating.
    final double pslScore = (latest.overallScore * 10);
    final int pslInt = pslScore.round();

    // Only dimensions with a real measurement behind them. Gone from this grid:
    // Potential (arithmetic on the current score, presented as a prediction),
    // Grooming and Cheekbones (no measurement of the named thing existed) and
    // Jawline Strength (a face-box ÷ eye-spacing ratio).
    final int? skinClearness = latest.skinClarityScore == null
        ? null
        : ((latest.skinClarityScore!) * 10).round();
    final int? symmetry =
        latest.symmetryScore == null ? null : ((latest.symmetryScore!) * 10).round();
    final int? eyeLevelness = latest.eyeHarmonyScore == null
        ? null
        : ((latest.eyeHarmonyScore!) * 10).round();

    final tier = LooksmaxTierExtension.fromScore(pslScore / 10.0);
    // Prefer the tier the scan engine actually stored: it is produced by the
    // same 5-band vocabulary as [LooksmaxTier]'s neutral labels, so the
    // headline cannot disagree with the recorded scan. Fall back to the band
    // only for entries saved before the field existed.
    final storedTier = latest.aestheticTier;
    final String tierDisplayName =
        (storedTier != null && storedTier.trim().isNotEmpty)
            ? storedTier
            : tier.displayName;
    final String archetype = latest.archetype ?? 'Unknown';

    // Profile details
    final profileService = ProfileService();
    // The user's own name, or nothing. This used to default to 'Arvind' (the
    // developer's name) for every user who had not set one.
    final String userName = profileService.userName.trim();

    // Resolve avatar image: only display recent scanned face image if available
    final bool hasScan = File(latest.imagePath).existsSync();
    final ImageProvider? avatarImage = hasScan ? FileImage(File(latest.imagePath)) : null;

    const Color primaryBlue = Color(0xFF3897F0);
    const Color trackBg = Color(0xFF22262E);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0D0F12) : const Color(0xFFF7F8FA),
      body: SafeArea(
        child: Column(
          children: [
            // Top App Bar with Close Button & Title
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DesignConstants.screenPaddingHorizontal,
                vertical: 12.0,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.05),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            LucideIcons.x,
                            size: 20,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: primaryBlue.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(
                          LucideIcons.sparkles,
                          size: 16,
                          color: primaryBlue,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Startmaxing',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Scrollable Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: DesignConstants.screenPaddingHorizontal,
                  vertical: 8.0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Profile Header Row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                userName.isEmpty ? 'Your Profile' : userName,
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 6),
                              // Only facts that came from a real scan. Age, height
                              // and weight were hardcoded (19 / 6'1" / 70 kg) and
                              // shown as if they were the user's own.
                              Text(
                                'Archetype: $archetype',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: isDark
                                      ? const Color(0xFF9E9E9E)
                                      : const Color(0xFF666666),
                                  height: 1.45,
                                  fontSize: 13.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        // Circular profile avatar
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: primaryBlue.withValues(alpha: 0.3),
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: primaryBlue.withValues(alpha: 0.15),
                                blurRadius: 16,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: avatarImage != null
                                ? Image(
                                    image: avatarImage,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      color: isDark ? const Color(0xFF1E222D) : Colors.grey.shade300,
                                      child: Center(
                                        child: Text(
                                          userName.isNotEmpty ? userName[0].toUpperCase() : 'U',
                                          style: const TextStyle(
                                            fontSize: 32,
                                            fontWeight: FontWeight.bold,
                                            color: primaryBlue,
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                : Container(
                                    color: isDark ? const Color(0xFF1E222D) : Colors.grey.shade300,
                                    child: Center(
                                      child: Text(
                                        userName.isNotEmpty ? userName[0].toUpperCase() : 'U',
                                        style: const TextStyle(
                                          fontSize: 32,
                                          fontWeight: FontWeight.bold,
                                          color: primaryBlue,
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 28),

                    // "Your Proportion Scan" Section Title
                    Text(
                      'Your Proportion Scan',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Big Featured PSL Rating Card
                    SummaryCard(
                      padding: const EdgeInsets.all(20),
                      backgroundColor: isDark
                          ? const Color(0xFF13161C)
                          : Colors.white,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tierDisplayName,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFFD1D5DB)
                                  : const Color(0xFF374151),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '$pslInt',
                            style: theme.textTheme.displayMedium?.copyWith(
                              fontWeight: FontWeight.w900,
                              fontSize: 48,
                              height: 1.1,
                              color: isDark ? Colors.white : Colors.black,
                            ),
                          ),
                          const SizedBox(height: 14),
                          // 16-Segment Equalizer Bar
                          SegmentedEqualizerBar(
                            value: (pslScore / 100.0).clamp(0.0, 1.0),
                            height: 24,
                            segmentCount: 16,
                            activeColor: primaryBlue,
                            inactiveColor: trackBg,
                            borderRadius: 3.0,
                            segmentSpacing: 3.5,
                            enableGlow: true,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Attribute Metrics Card (2-Column Grid)
                    SummaryCard(
                      padding: const EdgeInsets.all(20),
                      backgroundColor: isDark
                          ? const Color(0xFF13161C)
                          : Colors.white,
                      child: Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (symmetry != null)
                                Expanded(
                                  child: _buildAttributeItem(
                                    label: 'Symmetry',
                                    value: symmetry,
                                    theme: theme,
                                    isDark: isDark,
                                    activeColor: primaryBlue,
                                    trackColor: trackBg,
                                  ),
                                ),
                              if (symmetry != null && skinClearness != null)
                                const SizedBox(width: 24),
                              if (skinClearness != null)
                                Expanded(
                                  child: _buildAttributeItem(
                                    label: 'Dermal uniformity',
                                    value: skinClearness,
                                    theme: theme,
                                    isDark: isDark,
                                    activeColor: primaryBlue,
                                    trackColor: trackBg,
                                  ),
                                ),
                            ],
                          ),
                          // Eye-line levelness only when the scan measured it. A
                          // missing reading shows no tile rather than a zero bar.
                          if (eyeLevelness != null) ...[
                            const SizedBox(height: 20),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _buildAttributeItem(
                                    label: 'Eye-line levelness',
                                    value: eyeLevelness,
                                    theme: theme,
                                    isDark: isDark,
                                    activeColor: primaryBlue,
                                    trackColor: trackBg,
                                  ),
                                ),
                                const SizedBox(width: 24),
                                const Spacer(),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 28),
                  ],
                ),
              ),
            ),

            // Bottom Buttons Section
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DesignConstants.screenPaddingHorizontal,
                vertical: 12.0,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // "Compare With a Friend" Button
                  Material(
                    color: isDark ? Colors.white : const Color(0xFF1C1C1E),
                    borderRadius: BorderRadius.circular(28),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: () {
                        SharePlus.instance.share(
                          ShareParams(
                            // No "Potential" figure in the share text: it was
                            // arithmetic on the current score, and broadcasting it
                            // to friends as a predicted rating made it worse.
                            text: 'My Startmaxing scan measured a proportion agreement of $pslInt/100 ($tierDisplayName)'
                                '${symmetry == null ? '' : ' and a midline symmetry of $symmetry/100'}. Scan and compare with me!',
                            subject: 'Startmaxing proportion scan',
                          ),
                        );
                      },
                      child: Container(
                        height: 54,
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Spacer(),
                            Text(
                              'Compare With a Friend',
                              style: TextStyle(
                                color: isDark ? Colors.black : Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            Icon(
                              LucideIcons.send,
                              size: 18,
                              color: isDark ? Colors.black : Colors.white,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  // "Continue" Button
                  Material(
                    color: primaryBlue,
                    borderRadius: BorderRadius.circular(28),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        height: 54,
                        alignment: Alignment.center,
                        child: const Text(
                          'Continue',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Page Indicator Dots
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white : Colors.black,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.3) : Colors.black.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttributeItem({
    required String label,
    required int value,
    required ThemeData theme,
    required bool isDark,
    required Color activeColor,
    required Color trackColor,
  }) {
    final double ratio = (value / 100.0).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: isDark ? const Color(0xFF9E9E9E) : const Color(0xFF6B7280),
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$value',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            fontSize: 22,
          ),
        ),
        const SizedBox(height: 8),
        // Custom sleek Linear Bar
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Container(
            height: 6,
            color: trackColor,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: ratio,
              child: Container(
                decoration: BoxDecoration(
                  color: activeColor,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
