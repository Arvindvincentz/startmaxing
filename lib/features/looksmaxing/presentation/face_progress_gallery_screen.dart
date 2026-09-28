// lib/features/looksmaxing/presentation/face_progress_gallery_screen.dart

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:intl/intl.dart';

import '../../../../services/haptic_feedback_service.dart';
import '../../../../util/design_constants.dart';
import '../../../../widgets/common/app_button.dart';
import '../../../../widgets/common/global_app_bar.dart';
import '../data/facial_exercise_service.dart';
import '../data/look_photo_service.dart';
import '../domain/models/look_photo_entry.dart';
import '../domain/models/looksmax_tier.dart';
import '../../scan/presentation/scan_hub_screen.dart';
import 'facial_exercises_screen.dart';
import 'simulation_lab_screen.dart';
import 'widgets/facial_bloat_card.dart';
import 'widgets/gaussian_percentile_widget.dart';
import 'widgets/looksmax_tier_sheet.dart';
import 'widgets/psl_progress_hero_card.dart';
import 'widgets/segmented_equalizer_bar.dart';

class FaceProgressGalleryScreen extends StatefulWidget {
  const FaceProgressGalleryScreen({super.key});

  @override
  State<FaceProgressGalleryScreen> createState() => _FaceProgressGalleryScreenState();
}

class _FaceProgressGalleryScreenState extends State<FaceProgressGalleryScreen> {
  @override
  void initState() {
    super.initState();
    LookPhotoService.instance.init();
    FacialExerciseService.instance.init();
  }

  void _openAddPhoto() async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ScanHubScreen(initialTab: ScanTabMode.face)),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  void _openSimulationLab() {
    HapticFeedbackService.instance.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SimulationLabScreen()),
    );
  }

  void _openFacialExercises() {
    HapticFeedbackService.instance.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FacialExercisesScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: GlobalAppBar(
        title: "Face Progress",
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.sparkles),
            tooltip: "The Lab ✨ (Simulator)",
            onPressed: _openSimulationLab,
          ),
          IconButton(
            icon: const Icon(LucideIcons.dumbbell),
            tooltip: "Daily Facial Routines",
            onPressed: _openFacialExercises,
          ),
          IconButton(
            icon: const Icon(LucideIcons.camera),
            tooltip: "Add Look Photo",
            onPressed: _openAddPhoto,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: LookPhotoService.instance,
        builder: (context, _) {
          final entries = LookPhotoService.instance.allEntries;

          return ListView(
            padding: const EdgeInsets.all(DesignConstants.screenPaddingHorizontal),
            children: [
              // Top Feature Quick Actions (The Lab + Routines)
              _buildFeatureHubRow(theme, isDark),
              const SizedBox(height: DesignConstants.spacingL),

              if (entries.isEmpty) ...[
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: DesignConstants.spacingXL),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.scan_face,
                          size: 64,
                          color: theme.colorScheme.primary.withValues(alpha: 0.6),
                        ),
                        const SizedBox(height: DesignConstants.spacingL),
                        Text(
                          "No Face Progress Photos Yet",
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: DesignConstants.spacingS),
                        Text(
                          "Track your facial harmony, jawline angularity, skin clarity, and grooming over time.",
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: DesignConstants.spacingXL),
                        AppButton.primary(
                          semanticsLabel: "Take First Look Photo",
                          label: "Take First Look Photo",
                          icon: LucideIcons.camera,
                          onPressed: _openAddPhoto,
                        ),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                // Top PSL Progress Hero Card
                const PslProgressHeroCard(),
                const SizedBox(height: DesignConstants.spacingS),

                // Latest Entry Card
                _buildLatestHighlightCard(entries.first, theme, isDark),
                const SizedBox(height: DesignConstants.spacingM),

                // Modelled score-curve card (tap to view proportion bands)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => LooksmaxTierSheet.show(context, entries.first.overallScore),
                  child: GaussianPercentileWidget(
                    score: entries.first.overallScore,
                  ),
                ),
                const SizedBox(height: DesignConstants.spacingM),

                // Facial Bloat / Water Retention Card
                const FacialBloatCard(),
                const SizedBox(height: DesignConstants.spacingXL),

                // Gallery history header
                if (entries.length > 1) ...[
                  Row(
                    children: [
                      Icon(
                        LucideIcons.clock,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: DesignConstants.spacingS),
                      Text(
                        "PREVIOUS PROGRESS".toUpperCase(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: DesignConstants.sectionHeaderLetterSpacing,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: DesignConstants.spacingM),
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: entries.length - 1,
                    separatorBuilder: (_, __) => const SizedBox(height: DesignConstants.spacingM),
                    itemBuilder: (context, index) {
                      final item = entries[index + 1];
                      return _buildHistoryItemCard(item, theme, isDark);
                    },
                  ),
                ],
              ],
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _openAddPhoto,
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: theme.colorScheme.onPrimary,
        child: const Icon(LucideIcons.camera),
      ),
    );
  }

  Widget _buildFeatureHubRow(ThemeData theme, bool isDark) {
    return Row(
      children: [
        // The Lab card
        Expanded(
          child: InkWell(
            onTap: _openSimulationLab,
            borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF161B26), Color(0xFF10141D)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.3)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(LucideIcons.sparkles, color: Color(0xFF00E5FF), size: 16),
                      SizedBox(width: 6),
                      Text(
                        "THE LAB ✨",
                        style: TextStyle(
                          color: Color(0xFF00E5FF),
                          fontWeight: FontWeight.w900,
                          fontSize: 11,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 6),
                  Text(
                    "Facial Morph Simulator",
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    "Canthal tilt, jawline, fat %",
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: DesignConstants.spacingM),

        // Daily Routines card
        Expanded(
          child: InkWell(
            onTap: _openFacialExercises,
            borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF1E1C16), Color(0xFF161410)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                border: Border.all(color: const Color(0xFF5A6187).withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(LucideIcons.dumbbell, color: Color(0xFF5A6187), size: 16),
                      const SizedBox(width: 6),
                      Text(
                        "DAILY ROUTINES",
                        style: TextStyle(
                          color: const Color(0xFF5A6187),
                          fontWeight: FontWeight.w900,
                          fontSize: 11,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    "Mewing & Jaw Conditioning",
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 2),
                  ListenableBuilder(
                    listenable: FacialExerciseService.instance,
                    builder: (context, _) {
                      final count = FacialExerciseService.instance.completedToday.length;
                      return Text(
                        "$count/5 protocols completed",
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 10,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLatestHighlightCard(LookPhotoEntry entry, ThemeData theme, bool isDark) {
    final dateFormat = DateFormat.yMMMMd().add_jm();
    final tier = LooksmaxTierExtension.fromScore(entry.overallScore);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.15),
        ),
      ),
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Photo
              ClipRRect(
                borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                child: Image.file(
                  File(entry.imagePath),
                  width: 100,
                  height: 130,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: 100,
                    height: 130,
                    color: Colors.grey.shade800,
                    child: const Icon(LucideIcons.image_off),
                  ),
                ),
              ),
              const SizedBox(width: DesignConstants.spacingM),
              // Header Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Score Pill
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2C2C2E),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: const Color(0xFFFFD700).withValues(alpha: 0.8),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                LucideIcons.sparkles,
                                size: 13,
                                color: Color(0xFFFFD700),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                "${entry.overallScore.toStringAsFixed(1)} / 10",
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        // 7-Tier Rank Badge
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => LooksmaxTierSheet.show(context, entry.overallScore),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                            decoration: BoxDecoration(
                              color: tier.accentColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: tier.accentColor.withValues(alpha: 0.6)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(LucideIcons.crown, size: 12, color: tier.accentColor),
                                const SizedBox(width: 3),
                                Text(
                                  tier.badgeLabel,
                                  style: TextStyle(
                                    color: tier.accentColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      dateFormat.format(entry.createdAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      entry.summary,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: DesignConstants.spacingM),

          // 16-Segment Equalizer Gauge for Overall Score
          SegmentedEqualizerBar(
            value: (entry.overallScore / 10.0).clamp(0.0, 1.0),
            segmentCount: 16,
            height: 10,
            borderRadius: 2,
          ),

          const SizedBox(height: DesignConstants.spacingM),
          const Divider(height: 1, thickness: 0.5),
          const SizedBox(height: DesignConstants.spacingM),

          // Breakdown meters: only the dimensions a scan actually measured. The
          // Jawline and Grooming meters that used to sit here read fields with no
          // measurement behind them (a face-box ÷ eye-spacing ratio, and an
          // arithmetic blend of two other scores).
          // Each meter only appears when the scan stored that reading.
          if (entry.symmetryScore != null) ...[
            _buildMiniMeter("Symmetry", entry.symmetryScore!, theme),
            const SizedBox(height: 6),
          ],
          if (entry.skinClarityScore != null) ...[
            _buildMiniMeter("Dermal uniformity", entry.skinClarityScore!, theme),
            const SizedBox(height: 6),
          ],
          if (entry.eyeHarmonyScore != null) ...[
            const SizedBox(height: 6),
            _buildMiniMeter(
                "Eye-line levelness", entry.eyeHarmonyScore!, theme),
          ],

          if (entry.recommendations.isNotEmpty) ...[
            const SizedBox(height: DesignConstants.spacingM),
            const Divider(height: 1, thickness: 0.5),
            const SizedBox(height: DesignConstants.spacingM),
            Text(
              "Optimization Advice",
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 6),
            ...entry.recommendations.map(
              (tip) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      LucideIcons.check,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tip,
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHistoryItemCard(LookPhotoEntry entry, ThemeData theme, bool isDark) {
    final tier = LooksmaxTierExtension.fromScore(entry.overallScore);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.15),
        ),
      ),
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(DesignConstants.borderRadiusS),
            child: Image.file(
              File(entry.imagePath),
              width: 50,
              height: 65,
              fit: BoxFit.cover,
              // The entry is kept even when its file is unavailable, so a
              // missing image shows a placeholder rather than crashing the card.
              errorBuilder: (_, __, ___) => Container(
                width: 50,
                height: 65,
                color: Colors.grey.shade800,
                child: const Icon(LucideIcons.image_off),
              ),
            ),
          ),
          const SizedBox(width: DesignConstants.spacingM),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      DateFormat.yMMMd().format(entry.createdAt),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tier.badgeLabel,
                      style: TextStyle(
                        color: tier.accentColor,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  entry.summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  LucideIcons.sparkles,
                  size: 12,
                  color: Color(0xFFFFD700),
                ),
                const SizedBox(width: 4),
                Text(
                  entry.overallScore.toStringAsFixed(1),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniMeter(String label, double score, ThemeData theme) {
    final normalized = (score / 10.0).clamp(0.0, 1.0);
    return Row(
      children: [
        SizedBox(
          width: 80,
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
          ),
        ),
        Expanded(
          child: SegmentedEqualizerBar(
            value: normalized,
            segmentCount: 12,
            height: 6,
            borderRadius: 1.5,
            activeColor: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          score.toStringAsFixed(1),
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.bold,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
